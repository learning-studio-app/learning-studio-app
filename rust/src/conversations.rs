//! The conversation record (R24): one JSON line per message in
//! `learner_repo/conversations/<series_id>/<lecture_id>.jsonl`. Lines are only ever added,
//! and the file is replaced atomically, so a crash leaves the previous thread whole.
//! Scripted opening lines are regenerated from the course, never stored.

use std::collections::HashSet;
use std::fs;
use std::path::Path;

use serde_json::{json, Value};

use crate::api::types::*;
use crate::app::{lecture_of, lock, provider_kind, Core, Installed};
use crate::cards::Resolver;
use crate::course::{is_lecture_id, Course, Lecture};
use crate::error::{err, invalid, io, Result};
use crate::storage::{atomic_write, Faults};
use crate::util::{f, flag, list, s, set, string, strs, uuid_v4};
use crate::views::LectureData;

const UNREADABLE: &str = "I can't read free text without a model. \
    I looked for course concepts in your question and found none.";

/// Under what arrived of a reply whose connection was lost.
const INTERRUPTED: &str = "*Interrupted: the reply was cut off.*";

/// Every readable message, oldest first. A damaged line is skipped, not fatal.
pub fn read(path: &Path) -> Result<Vec<Value>> {
    let bytes = match fs::read(path) {
        Ok(b) => b,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(e) => return Err(io(e)),
    };
    Ok(bytes
        .split(|&b| b == b'\n')
        .filter_map(|line| serde_json::from_slice::<Value>(line).ok())
        .filter(|v| s(v, "msg_id").is_some())
        .collect())
}

/// Adds messages to the end of a thread file; what is already there is kept byte for byte.
pub fn append(path: &Path, messages: &[Value], faults: &Faults) -> Result<()> {
    add(path, None, messages, faults)
}

/// What a reply is stored under, so that it reads there whatever arrived while it streamed.
#[derive(Debug, Clone, Copy)]
pub(crate) enum Under<'a> {
    /// A question: its message and what followed at once.
    Question(&'a str),
    /// The learner's message that asked for the turn, by `msg_id`.
    Prompt(&'a str),
}

/// `append`, but a reply goes right after what it answers.
pub(crate) fn add(
    path: &Path,
    under: Option<Under>,
    messages: &[Value],
    faults: &Faults,
) -> Result<()> {
    if messages.is_empty() {
        return Ok(());
    }
    let mut bytes = match fs::read(path) {
        Ok(b) => b,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Vec::new(),
        Err(e) => return Err(io(e)),
    };
    if bytes.last().is_some_and(|&b| b != b'\n') {
        bytes.push(b'\n');
    }
    let mut at = bytes.len();
    if let Some(under) = under {
        let mut end = 0;
        let mut found = false;
        for line in bytes.split_inclusive(|&b| b == b'\n') {
            end += line.len();
            let record = serde_json::from_slice::<Value>(line).unwrap_or_default();
            let (head, follows) = match under {
                Under::Question(id) => {
                    let same = s(&record, "question_id") == Some(id);
                    (same, same)
                }
                Under::Prompt(id) => (
                    s(&record, "msg_id") == Some(id),
                    s(&record, "reply_to") == Some(id),
                ),
            };
            if (!found && head) || (found && follows) {
                found = true;
                at = end;
            } else if found {
                break;
            }
        }
    }
    let lines: String = messages.iter().map(|m| format!("{m}\n")).collect();
    bytes.splice(at..at, lines.into_bytes());
    atomic_write(path, &bytes, faults).map_err(io)
}

/// The page a message belongs to: a segment id or a stop id.
fn page_of(record: &Value) -> &str {
    s(record, "segment_id")
        .or_else(|| s(record, "op_stop"))
        .unwrap_or_default()
}

/// The questions a model has replied to, or the course in its place (R29.22a).
fn answered(records: &[Value]) -> HashSet<&str> {
    records
        .iter()
        .filter(|m| s(m, "source") == Some("model") || flag(m, "open_check"))
        .filter(|m| !flag(m, "interrupted"))
        .filter_map(|m| s(m, "question_id"))
        .collect()
}

/// R23.10: an on-device result that matched nothing is no turn once a model has answered.
/// Until then it stands, so that a failed reply leaves the full result.
fn unmatched(record: &Value, answered: &HashSet<&str>) -> bool {
    is_unread(record) && s(record, "question_id").is_some_and(|id| answered.contains(id))
}

/// The on-device line that says it could not read the question.
pub(crate) fn is_unread(record: &Value) -> bool {
    s(record, "source") == Some("engine") && s(record, "text_md") == Some(UNREADABLE)
}

/// The concept the learner picked under the `LostMe` card of `record`, from what followed.
fn picked(course: &Course, record: &Value, later: &[Value]) -> Option<String> {
    let offered = lost_ids(record)?;
    later
        .iter()
        .filter(|m| page_of(m) == page_of(record))
        .take_while(|m| lost_ids(m).is_none())
        .filter(|m| s(m, "kind") == Some("lost_me") && s(m, "role") == Some("learner"))
        .find_map(|m| {
            offered
                .iter()
                .find(|id| {
                    course
                        .graph
                        .get(id)
                        .is_some_and(|c| s(m, "text_md") == Some(&c.title))
                })
                .cloned()
        })
}

/// The concepts of a record's `LostMe` card.
fn lost_ids(record: &Value) -> Option<Vec<String>> {
    list(record, "cards")
        .iter()
        .find(|c| s(c, "card") == Some("LostMe"))
        .map(|c| strs(c, "concept_ids"))
}

/// Replies per page id: the teacher's messages, not the learner's own.
pub fn counts(records: &[Value]) -> std::collections::HashMap<String, u32> {
    let mut out = std::collections::HashMap::new();
    let answered = answered(records);
    let replies = records
        .iter()
        .filter(|r| s(r, "role") != Some("learner") && !unmatched(r, &answered));
    for record in replies {
        *out.entry(page_of(record).to_string()).or_insert(0) += 1;
    }
    out
}

fn op_kind_name(kind: OpKind) -> &'static str {
    match kind {
        OpKind::Bridge => "bridge",
        OpKind::Check => "check",
        OpKind::Warmup => "warmup",
        OpKind::Gate => "gate",
        OpKind::Stretch => "stretch",
        OpKind::Annotation => "annotation",
        OpKind::Resource => "resource",
        OpKind::SuggestSkip => "suggest_skip",
    }
}

const OP_KINDS: [OpKind; 8] = [
    OpKind::Bridge,
    OpKind::Check,
    OpKind::Warmup,
    OpKind::Gate,
    OpKind::Stretch,
    OpKind::Annotation,
    OpKind::Resource,
    OpKind::SuggestSkip,
];

fn probe_name(probe: Probe) -> &'static str {
    match probe {
        Probe::Definitional => "definitional",
        Probe::Procedural => "procedural",
        Probe::Conceptual => "conceptual",
        Probe::Analytical => "analytical",
    }
}

fn relation_name(relation: Relation) -> &'static str {
    match relation {
        Relation::Taught => "taught",
        Relation::Reviewed => "reviewed",
        Relation::Assumed => "assumed",
        Relation::Ancestor => "ancestor",
        Relation::Future => "future",
        Relation::Unrelated => "unrelated",
    }
}

fn severity_name(severity: Severity) -> &'static str {
    match severity {
        Severity::Tangent => "tangent",
        Severity::Stretch => "stretch",
        Severity::OnLevel => "on_level",
        Severity::Minor => "minor",
        Severity::Moderate => "moderate",
        Severity::Severe => "severe",
    }
}

/// The on-device result as it was shown, so a reopened thread does not change.
fn result_to_json(r: &AskResult) -> Value {
    let classification = r.classification.as_ref().map(|c| {
        json!({
            "concept_id": c.concept.concept_id, "title": c.concept.title,
            "probe": probe_name(c.probe), "relation": relation_name(c.relation),
            "severity": severity_name(c.severity), "depth": c.depth,
            "probe_weight": c.probe_weight, "mastery_before": c.mastery_before,
            "gap_score": c.gap_score, "taught_in": c.taught_in,
        })
    });
    let added: Vec<Value> = r
        .added
        .iter()
        .map(|a| {
            json!({
                "op_id": a.op_id, "kind": op_kind_name(a.kind), "lecture_id": a.lecture_id,
                "est_min": a.est_min, "overflow": a.overflow, "diagnostic": a.diagnostic,
            })
        })
        .collect();
    let also_named: Vec<Value> = r
        .also_named
        .iter()
        .map(|c| json!({ "concept_id": c.concept_id, "title": c.title }))
        .collect();
    json!({
        "question_id": r.question_id, "classification": classification, "also_named": also_named,
        "low_confidence": r.low_confidence, "short_explanation_md": r.short_explanation_md,
        "added": added, "already_in_place": r.already_in_place, "stop_id": r.stop_id,
        "stop_min": r.stop_min, "added_min": r.added_min,
    })
}

fn result_from_json(v: &Value) -> Option<AskResult> {
    let owned = |v: &Value, key: &str| s(v, key).map(str::to_string);
    let c = &v["classification"];
    let classification = s(c, "concept_id").map(|id| Classification {
        concept: ConceptRef {
            concept_id: id.to_string(),
            title: string(c, "title"),
        },
        probe: [Probe::Definitional, Probe::Procedural, Probe::Conceptual]
            .into_iter()
            .find(|p| Some(probe_name(*p)) == s(c, "probe"))
            .unwrap_or(Probe::Analytical),
        relation: [
            Relation::Taught,
            Relation::Reviewed,
            Relation::Assumed,
            Relation::Ancestor,
            Relation::Future,
        ]
        .into_iter()
        .find(|r| Some(relation_name(*r)) == s(c, "relation"))
        .unwrap_or(Relation::Unrelated),
        severity: crate::views::severity(s(c, "severity").unwrap_or_default()),
        depth: f(c, "depth").unwrap_or(0.0),
        probe_weight: f(c, "probe_weight").unwrap_or(0.0),
        mastery_before: f(c, "mastery_before").unwrap_or(0.0),
        gap_score: f(c, "gap_score").unwrap_or(0.0),
        taught_in: owned(c, "taught_in"),
    });
    Some(AskResult {
        question_id: owned(v, "question_id")?,
        classification,
        also_named: list(v, "also_named")
            .iter()
            .filter_map(|c| {
                Some(ConceptRef {
                    concept_id: owned(c, "concept_id")?,
                    title: owned(c, "title")?,
                })
            })
            .collect(),
        low_confidence: flag(v, "low_confidence"),
        short_explanation_md: owned(v, "short_explanation_md"),
        added: list(v, "added")
            .iter()
            .filter_map(|a| {
                Some(AddedOp {
                    op_id: owned(a, "op_id")?,
                    kind: OP_KINDS
                        .into_iter()
                        .find(|k| Some(op_kind_name(*k)) == s(a, "kind"))?,
                    lecture_id: owned(a, "lecture_id")?,
                    est_min: f(a, "est_min").unwrap_or(0.0),
                    overflow: flag(a, "overflow"),
                    diagnostic: flag(a, "diagnostic"),
                })
            })
            .collect(),
        already_in_place: flag(v, "already_in_place"),
        stop_id: owned(v, "stop_id"),
        stop_min: f(v, "stop_min"),
        added_min: f(v, "added_min"),
    })
}

/// What a message says of itself, in a lesson or beside a paper. The facts that come from
/// course and learner records are left for the caller.
pub(crate) fn bare_view(record: &Value) -> ThreadMessage {
    let role = match s(record, "role") {
        Some("learner") => MessageRole::Learner,
        _ => MessageRole::Teacher,
    };
    let source = match (role, s(record, "source")) {
        (MessageRole::Learner, _) => MessageSource::Learner,
        (_, Some("engine")) => MessageSource::OnDeviceCheck,
        (_, Some("model")) => MessageSource::Model,
        _ => MessageSource::Course,
    };
    let usage = &record["usage"];
    let model = s(record, "provider_kind")
        .and_then(provider_kind)
        .map(|provider| ModelTag {
            provider,
            model: string(record, "model"),
            host: match s(record, "host") {
                Some("this_device") => HostClass::ThisDevice,
                Some("your_network") => HostClass::YourNetwork,
                _ => HostClass::Internet,
            },
            input_tokens: usage["input_tokens"].as_u64(),
            output_tokens: usage["output_tokens"].as_u64(),
            cost_usd: f(usage, "cost_usd"),
            read_pages: flag(record, "read_pages"),
        });
    ThreadMessage {
        page: record["page"].as_u64().and_then(|p| u32::try_from(p).ok()),
        pin_id: s(record, "pin_id").map(str::to_string),
        quote: s(record, "quote").map(str::to_string),
        practice: flag(record, "practice"),
        about: s(record, "about").map(str::to_string),
        msg_id: string(record, "msg_id"),
        at: string(record, "ts"),
        page_id: page_of(record).to_string(),
        role,
        source,
        text_md: if flag(record, "interrupted") {
            format!("{}\n\n{INTERRUPTED}", string(record, "text_md"))
        } else {
            string(record, "text_md")
        },
        ask_result: None,
        plan_updated: record["plan_updated"].as_bool(),
        check: None,
        step_link: None,
        model,
        stopped: flag(record, "stopped"),
        retry_question_id: None,
        cards: Vec::new(),
        why_concept_id: s(record, "why_concept_id").map(str::to_string),
        suggestions: strs(record, "suggestions"),
    }
}

/// A lesson's record as it reads now: `chosen` is the concept picked under its `LostMe` card.
pub(crate) fn view(record: &Value, resolve: &Resolver, chosen: Option<&str>) -> ThreadMessage {
    let lecture = resolve.view.lecture;
    let quizzes = &resolve.view.progress()["quizzes"];
    let mut out = bare_view(record);
    let step_link = s(record, "step_link").and_then(|id| {
        Some(StepLink {
            segment_id: id.to_string(),
            number: lecture.segment_number(id)?,
            title: lecture.segment(id)?.title.clone(),
        })
    });
    let ask_result = record.get("ask_result").and_then(result_from_json);
    let mut refs: Vec<Value> = Vec::new();
    if out.role == MessageRole::Teacher {
        if ask_result.is_some() {
            refs.push(json!({ "card": "Result" }));
        }
        refs.extend(list(record, "cards").iter().cloned());
    }
    let cards = refs
        .iter()
        .filter_map(|c| resolve.card(c, ask_result.as_ref(), record, chosen))
        .collect();
    out.cards = cards;
    out.check = s(record, "check")
        .and_then(|id| lecture.quiz(id))
        .filter(|q| !q.key.numeric)
        .map(|q| crate::views::quiz_view(&q.quiz_id, None, &q.key, &quizzes[&q.quiz_id]));
    out.step_link = step_link;
    out.ask_result = ask_result;
    out
}

impl Core {
    pub(crate) fn message(&self, page: Option<&str>, role: &str, kind: &str, text: &str) -> Value {
        let mut out = json!({
            "schema_version": 1, "msg_id": uuid_v4(),
            "ts": crate::util::iso(self.now_ms()), "segment_id": null,
            "role": role, "source": "course", "kind": kind, "text_md": text,
        });
        match page {
            Some(p) if p == "start" || p == "end" || p.contains(':') => {
                if let Value::Object(o) = &mut out {
                    o.shift_remove("segment_id");
                }
                set(&mut out, "op_stop", p);
            }
            Some(p) => set(&mut out, "segment_id", p),
            None => {}
        }
        out
    }

    pub(crate) fn result_message(
        &self,
        lecture: &Lecture,
        page: Option<&str>,
        result: &AskResult,
    ) -> Value {
        let text = match &result.classification {
            Some(c) if !result.low_confidence => {
                format!("I matched your question to **{}**.", c.concept.title)
            }
            _ => UNREADABLE.to_string(),
        };
        let mut out = self.message(page, "teacher", "on_device_result", &text);
        set(&mut out, "source", "engine");
        set(&mut out, "question_id", result.question_id.clone());
        set(&mut out, "ask_result", result_to_json(result));
        // What this lesson teaches on another step is one tap away (R22.8).
        let taught = result
            .classification
            .as_ref()
            .filter(|c| !result.low_confidence && c.relation == Relation::Taught)
            .and_then(|c| {
                lecture
                    .segments
                    .iter()
                    .find(|s| s.concept_ids.contains(&c.concept.concept_id))
            })
            .filter(|s| Some(s.segment_id.as_str()) != page);
        if let Some(segment) = taught {
            let card = json!({ "card": "StepLink", "segment_id": segment.segment_id });
            set(&mut out, "cards", json!([card]));
        }
        out
    }

    /// The learner's turn and its on-device result, once per question: a repeated request
    /// adds nothing, and one whose first write was lost is completed.
    #[allow(clippy::too_many_arguments)]
    pub(crate) fn record_exchange(
        &self,
        series: &str,
        lecture: &str,
        page: Option<&str>,
        kind: &str,
        text: &str,
        result: &AskResult,
        about: Option<&str>,
    ) -> Result<()> {
        let installed = self.installed(series)?;
        let at = lecture_of(&installed.course, lecture)?;
        let path = self.layout.conversation_file(series, lecture);
        // Only then is an answer owed, and offered again if it never comes.
        let for_model = self.settings().active_provider.is_some();
        let _guard = lock(&self.inner);
        let known = read(&path)?
            .iter()
            .any(|m| s(m, "question_id") == Some(&result.question_id));
        if known {
            return Ok(());
        }
        let mut turn = self.message(page, "learner", kind, text);
        set(&mut turn, "question_id", result.question_id.clone());
        if for_model {
            set(&mut turn, "for_model", true);
        }
        if let Some(about) = about {
            set(&mut turn, "about", about);
        }
        append(
            &path,
            &[turn, self.result_message(at, page, result)],
            &self.faults,
        )
    }

    /// After "Choose a concept": the choice and the revised result, on the question's page.
    pub(crate) fn record_choice(
        &self,
        series: &str,
        installed: &Installed,
        result: &AskResult,
        concept_id: &str,
        page_id: Option<&str>,
    ) -> Result<()> {
        let data = self.snapshot(series, installed)?;
        let state = data.state.as_ref().unwrap_or(&Value::Null);
        let question = &state["questions"][&result.question_id];
        let lecture = string(question, "lecture_id");
        if !is_lecture_id(&lecture) {
            return Ok(());
        }
        let page = page_id.or_else(|| s(&question["context"], "segment_id"));
        let title = installed
            .course
            .graph
            .get(concept_id)
            .map_or_else(String::new, |c| c.title.clone());
        let mut turn = self.message(page, "learner", "concept_choice", &title);
        set(&mut turn, "question_id", result.question_id.clone());
        let at = lecture_of(&installed.course, &lecture)?;
        let _guard = lock(&self.inner);
        append(
            &self.layout.conversation_file(series, &lecture),
            &[turn, self.result_message(at, page, result)],
            &self.faults,
        )
    }

    pub(crate) fn conversation(&self, series: &str, lecture: &str) -> Result<Vec<Value>> {
        let _guard = lock(&self.inner);
        read(&self.layout.conversation_file(series, lecture))
    }

    pub fn lesson_transcript(&self, series: &str, lecture_id: &str) -> Result<Vec<ThreadMessage>> {
        let installed = self.installed(series)?;
        let lecture = lecture_of(&installed.course, lecture_id)?;
        let data = self.snapshot(series, &installed)?;
        let resolve = Resolver {
            view: LectureData::new(&installed.course, lecture, &data),
            media_dir: self.media_dir(series, &installed),
        };
        let records = self.conversation(series, lecture_id)?;
        let answered = answered(&records);
        Ok(records
            .iter()
            .enumerate()
            .filter(|(_, m)| !unmatched(m, &answered))
            .map(|(i, m)| {
                let chosen = picked(&installed.course, m, &records[i + 1..]);
                let mut out = view(m, &resolve, chosen.as_deref());
                if matches!(s(m, "kind"), Some("question" | "lost_me")) {
                    out.retry_question_id = s(m, "question_id")
                        .filter(|_| flag(m, "for_model"))
                        .filter(|id| out.role == MessageRole::Learner && !answered.contains(id))
                        .map(str::to_string);
                }
                out
            })
            .collect())
    }

    pub fn thread(
        &self,
        series: &str,
        lecture_id: &str,
        page_id: &str,
    ) -> Result<Vec<ThreadMessage>> {
        if page_id.is_empty() {
            return Err(invalid("a thread belongs to a page"));
        }
        let mut all = self.lesson_transcript(series, lecture_id)?;
        all.retain(|m| m.page_id == page_id);
        Ok(all)
    }

    /// "That lost me" (R22.3, UX 6.4): the teacher asks which idea is shaky, in the thread.
    /// Asking again before picking adds nothing. Pick with `lost_on`.
    pub fn lost_me(
        &self,
        series: &str,
        lecture_id: &str,
        segment_id: &str,
        page_id: Option<&str>,
    ) -> Result<ThreadMessage> {
        self.check_page(series, lecture_id, page_id)?;
        let concepts: Vec<String> = self
            .lost_candidates(series, lecture_id, segment_id)?
            .into_iter()
            .map(|c| c.concept_id)
            .collect();
        let text = if concepts.is_empty() {
            "Then tell me what is unclear, in your own words."
        } else {
            "This step leans on a few earlier ideas. Which one feels shaky?"
        };
        let page = page_id.unwrap_or(segment_id);
        let mut message = self.message(Some(page), "teacher", "lost_me_offer", text);
        if !concepts.is_empty() {
            let card = json!({ "card": "LostMe", "concept_ids": concepts });
            set(&mut message, "cards", json!([card]));
        }
        let path = self.layout.conversation_file(series, lecture_id);
        let id = {
            let _guard = lock(&self.inner);
            let records = read(&path)?;
            let standing = records
                .iter()
                .rev()
                .find(|m| page_of(m) == page)
                .filter(|m| s(m, "text_md") == Some(text) && m["cards"] == message["cards"]);
            match standing {
                Some(earlier) => string(earlier, "msg_id"),
                None => {
                    append(&path, std::slice::from_ref(&message), &self.faults)?;
                    string(&message, "msg_id")
                }
            }
        };
        self.lesson_transcript(series, lecture_id)?
            .into_iter()
            .find(|m| m.msg_id == id)
            .ok_or_else(|| err(ErrorKind::NotFound, "unknown message"))
    }

    /// R22.8: says that an answer added a review, with the way to it.
    pub(crate) fn offer_review(
        &self,
        series: &str,
        lecture_id: &str,
        page: &str,
        stop_id: &str,
        concept: &ConceptRef,
    ) -> Result<()> {
        let text = format!("I added a short review of **{}**.", concept.title);
        let mut message = self.message(Some(page), "teacher", "review_added", &text);
        let card = json!({
            "card": "ReviewOffer", "stop_id": stop_id, "concept_id": concept.concept_id,
        });
        set(&mut message, "cards", json!([card]));
        let _guard = lock(&self.inner);
        append(
            &self.layout.conversation_file(series, lecture_id),
            &[message],
            &self.faults,
        )
    }

    /// R24.2: `limit` messages ending just before `before`, or at the end.
    pub fn lesson_thread(
        &self,
        series: &str,
        lecture_id: &str,
        before: Option<&str>,
        limit: u32,
    ) -> Result<ThreadPage> {
        let mut all = self.lesson_transcript(series, lecture_id)?;
        if let Some(id) = before {
            let at = all.iter().position(|m| m.msg_id == id);
            all.truncate(at.ok_or_else(|| err(ErrorKind::NotFound, "unknown message"))?);
        }
        let from = all.len().saturating_sub(limit.clamp(1, 200) as usize);
        let messages = all.split_off(from);
        Ok(ThreadPage {
            messages,
            has_more: from > 0,
        })
    }

    /// Removes one lesson's conversation; questions, gaps and progress are untouched.
    pub fn clear_conversation(&self, series: &str, lecture_id: &str) -> Result<()> {
        // The course need not be installed or readable to delete the learner's own words.
        if !crate::course::is_series_id(series) || !is_lecture_id(lecture_id) {
            return Err(err(ErrorKind::NotFound, "unknown lecture"));
        }
        let _guard = lock(&self.inner);
        match fs::remove_file(self.layout.conversation_file(series, lecture_id)) {
            Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(io(e)),
            _ => Ok(()),
        }
    }
}
