//! Read models for the shell, computed from the installed course and learner data.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;

use serde_json::Value;

use crate::api::types::*;
use crate::app::{lecture_of, Core, Installed};
use crate::course::{self, Course, Lecture, MediaKind, PopQuestion, Prediction, Quiz, Segment};
use crate::download;
use crate::engine;
use crate::error::{err, Result};
use crate::figures;
use crate::fsrs;
use crate::reducer;
use crate::sources;
use crate::storage::SeriesData;
use crate::util::{entries, f, flag, int, list, s, string, strs};

/// `TEST_COMMAND_RE` of the plugin: the only commands the app will show to copy.
pub fn is_test_command(command: &str) -> bool {
    let rest = command.strip_prefix("LAB_STARTER=1 ").unwrap_or(command);
    let Some(args) = rest
        .strip_prefix("python -m pytest ")
        .or_else(|| rest.strip_prefix("python3 -m pytest "))
    else {
        return false;
    };
    !args.is_empty()
        && args
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"_./:-".contains(&b))
}

/// `NAME=value rest` is not PowerShell syntax.
pub fn powershell(command: &str) -> String {
    let named = command.split_once(' ').and_then(|(head, rest)| {
        let (name, value) = head.split_once('=')?;
        let ok = !name.is_empty()
            && name
                .bytes()
                .all(|b| b.is_ascii_uppercase() || b.is_ascii_digit() || b == b'_');
        ok.then(|| format!("$env:{name}=\"{value}\"; {rest}"))
    });
    named.unwrap_or_else(|| command.to_string())
}

pub fn concept_ref(course: &Course, id: &str) -> Option<ConceptRef> {
    course.graph.get(id).map(|c| ConceptRef {
        concept_id: c.concept_id.clone(),
        title: c.title.clone(),
    })
}

/// The lecture a review card belongs to.
pub fn card_lecture(course: &Course, card: &Value) -> Option<String> {
    s(card, "lecture_id")
        .filter(|l| !l.is_empty())
        .map(str::to_string)
        .or_else(|| {
            let index = s(card, "concept_id")
                .and_then(|c| course.first_taught(c))
                .unwrap_or(0);
            course.lecture_ids.get(index).cloned()
        })
        .filter(|l| course.lecture(l).is_some())
}

pub fn prediction_view(p: &Prediction, record: Option<&Value>) -> PredictionView {
    let status = match record.and_then(|r| s(r, "status")) {
        Some("committed") => PredictionStatus::Committed,
        Some("skipped") => PredictionStatus::Skipped,
        _ => PredictionStatus::Open,
    };
    PredictionView {
        prompt_md: p.prompt_md.clone(),
        hint_md: p.hint_md.clone(),
        status,
        text: record.and_then(|r| s(r, "text")).map(str::to_string),
        confidence: record.and_then(|r| s(r, "confidence")).and_then(confidence),
        key_idea_md: p
            .key_idea_md
            .clone()
            .filter(|_| status != PredictionStatus::Open),
        self_rating: record
            .and_then(|r| s(r, "self_rating"))
            .and_then(self_rating),
    }
}

fn self_rating(name: &str) -> Option<SelfRating> {
    match name {
        "had_it" => Some(SelfRating::HadIt),
        "partly" => Some(SelfRating::Partly),
        "missed_it" => Some(SelfRating::MissedIt),
        _ => None,
    }
}

fn confidence(name: &str) -> Option<Confidence> {
    match name {
        "low" => Some(Confidence::Low),
        "medium" => Some(Confidence::Medium),
        "high" => Some(Confidence::High),
        _ => None,
    }
}

fn op_kind(name: &str) -> Option<OpKind> {
    Some(match name {
        "insert_bridge_card" => OpKind::Bridge,
        "insert_pop_question" => OpKind::Check,
        "add_warmup_review" => OpKind::Warmup,
        "add_prereq_gate" => OpKind::Gate,
        "insert_stretch_card" => OpKind::Stretch,
        "annotate_segment" => OpKind::Annotation,
        "insert_resource" => OpKind::Resource,
        "suggest_skip" => OpKind::SuggestSkip,
        _ => return None,
    })
}

fn op_status(name: &str) -> OpStatus {
    match name {
        "active" => OpStatus::Active,
        "completed" => OpStatus::Completed,
        "overflow" => OpStatus::Overflow,
        "orphaned" => OpStatus::Orphaned,
        _ => OpStatus::Dismissed,
    }
}

pub fn severity(name: &str) -> Severity {
    match name {
        "stretch" => Severity::Stretch,
        "on_level" => Severity::OnLevel,
        "minor" => Severity::Minor,
        "moderate" => Severity::Moderate,
        "severe" => Severity::Severe,
        _ => Severity::Tangent,
    }
}

fn classification(course: &Course, record: &Value) -> Option<Classification> {
    let id = s(record, "concept_id")?;
    Some(Classification {
        concept: concept_ref(course, id)?,
        probe: match s(record, "probe") {
            Some("definitional") => Probe::Definitional,
            Some("procedural") => Probe::Procedural,
            Some("conceptual") => Probe::Conceptual,
            _ => Probe::Analytical,
        },
        relation: relation(s(record, "relation").unwrap_or_default()),
        severity: severity(s(record, "severity").unwrap_or_default()),
        depth: f(record, "depth").unwrap_or(0.0),
        probe_weight: f(record, "probe_weight").unwrap_or(0.0),
        mastery_before: f(record, "mastery_before").unwrap_or(course.policy.mastery_prior),
        gap_score: f(record, "gap_score").unwrap_or(0.0),
        taught_in: course.taught_in(id),
    })
}

pub(crate) fn relation(name: &str) -> Relation {
    match name {
        "taught" => Relation::Taught,
        "reviewed" => Relation::Reviewed,
        "assumed" => Relation::Assumed,
        "ancestor" => Relation::Ancestor,
        "future" => Relation::Future,
        _ => Relation::Unrelated,
    }
}

/// A medium as `content`'s step shows it, with its clip range.
pub(crate) fn media_view(
    m: &course::Media,
    content: &Value,
    media_dir: &std::path::Path,
) -> MediaView {
    let file = m.file.as_ref().map(|file| download::MediaFile {
        file: file.clone(),
        bytes: m.bytes,
    });
    let clip = (m.kind == MediaKind::Youtube)
        .then_some(m.youtube_id.as_ref())
        .flatten()
        .map(|id| {
            let start_s = f(content, "start_s").unwrap_or(m.start_s).max(0.0);
            ClipView {
                url: sources::youtube_clip_url(id, start_s),
                credit: m.credit.clone(),
                start_s,
                end_s: f(content, "end_s").or(m.end_s),
            }
        });
    MediaView {
        media_id: m.media_id.clone(),
        title: m.title.clone(),
        alt: m.alt.clone(),
        transcript_md: Some(m.transcript_md.clone()).filter(|t| !t.is_empty()),
        duration_s: m.duration_s,
        chapters: m
            .chapters
            .iter()
            .map(|(t_s, title)| Chapter {
                t_s: *t_s,
                title: title.clone(),
            })
            .collect(),
        bytes: m.bytes.unwrap_or(0),
        local_path: file
            .and_then(|f| download::cached(media_dir, &f))
            .map(|p| p.to_string_lossy().into_owned()),
        clip,
    }
}

/// The tutor's record when one exists, else the local one.
fn question_record(q: &Value) -> &Value {
    let tutor = &q["tutor"]["record"];
    if tutor.is_object() {
        tutor
    } else {
        &q["local"]["record"]
    }
}

pub(crate) fn stop_id(lecture: &Lecture, anchor: &Value) -> String {
    let segment = s(anchor, "segment_id").filter(|id| lecture.segment(id).is_some());
    match (s(anchor, "position"), segment) {
        (Some("start"), _) => "start".to_string(),
        (Some("before"), Some(id)) => format!("before:{id}"),
        (Some("end"), _) | (_, None) => "end".to_string(),
        (_, Some(id)) => format!("after:{id}"),
    }
}

pub(crate) fn after_step_number(lecture: &Lecture, stop: &str) -> u32 {
    if let Some(id) = stop.strip_prefix("after:") {
        lecture.segment_number(id).unwrap_or(0)
    } else if let Some(id) = stop.strip_prefix("before:") {
        lecture.segment_number(id).map_or(0, |n| n - 1)
    } else if stop == "end" {
        lecture.segments.len() as u32
    } else {
        0
    }
}

fn verdict(record: &Value, key: &PopQuestion) -> Option<QuizVerdict> {
    (int(record, "attempts") > 0).then(|| {
        let correct = flag(record, "last_correct");
        QuizVerdict {
            correct,
            answer_index: int(record, "last_answer_index").max(0) as u32,
            correct_index: key.answer_index as u32,
            explanation: key.explanation.clone(),
            high_confidence_miss: !correct && s(record, "last_confidence") == Some("high"),
        }
    })
}

pub(crate) fn quiz_view(
    quiz_id: &str,
    op_id: Option<&str>,
    key: &PopQuestion,
    record: &Value,
) -> QuizView {
    QuizView {
        quiz_id: quiz_id.to_string(),
        op_id: op_id.map(str::to_string),
        prompt: key.prompt.clone(),
        choices: key.choices.clone(),
        attempts: int(record, "attempts").max(0) as u32,
        last: verdict(record, key),
        follow_up: false,
    }
}

/// Whether a lesson check is there because of an earlier answer: its rule is conditional and
/// either it has been answered, or what holds came from answering a check of this lesson.
pub(crate) fn follow_up(course: &Course, state: &Value, lecture: &Lecture, quiz: &Quiz) -> bool {
    let Some(rule) = quiz.show_when.as_ref() else {
        return false;
    };
    let conditions = list(rule, "conditions");
    if s(rule, "mode") == Some("always") || conditions.is_empty() {
        return false;
    }
    let records = &reducer::progress(state, &lecture.lecture_id)["quizzes"];
    let answered = |id: &str| int(&records[id], "attempts") > 0;
    answered(&quiz.quiz_id)
        || conditions.iter().any(|c| {
            let one = serde_json::json!({ "conditions": [c] });
            let from_answer = match s(c, "concept_id") {
                Some(concept) => lecture
                    .quizzes
                    .iter()
                    .any(|q| answered(&q.quiz_id) && q.concept_ids.iter().any(|id| id == concept)),
                None => true,
            };
            from_answer && reducer::show_when(course, state, &lecture.lecture_id, Some(&one))
        })
}

/// The question a due card can be reviewed with.
pub(crate) fn card_question<'a>(course: &'a Course, card: &Value) -> Option<&'a PopQuestion> {
    let quiz = s(card, "quiz_id")?;
    let lecture = card_lecture(course, card)?;
    let key = match course.lecture(&lecture).and_then(|l| l.quiz(quiz)) {
        Some(q) => &q.key,
        None => course.graph.remedial(quiz)?.1,
    };
    (!key.numeric).then_some(key)
}

/// A resource reference from an op payload.
fn payload_resource(course: &Course, r: &Value) -> Option<ResourceView> {
    let own = s(r, "resource_id").and_then(|id| course.lectures().find_map(|l| l.resource(id)));
    let url = course::https_url(s(r, "url"))
        .or_else(|| s(r, "youtube_id").map(sources::youtube_url))
        .or_else(|| own.and_then(|o| o.url.clone()));
    let title = s(r, "title")
        .map(str::to_string)
        .or_else(|| own.map(|o| o.title.clone()))
        .or_else(|| url.clone())?;
    Some(ResourceView {
        kind: s(r, "kind")
            .map(str::to_string)
            .or_else(|| own.map(|o| o.kind.clone()))
            .unwrap_or_else(|| "doc".to_string()),
        authors: own.and_then(|o| o.authors.clone()),
        year: own.and_then(|o| o.year),
        paper: paper_ref(
            own.map(|o| o.resource_id.as_str()),
            s(r, "kind").or_else(|| own.map(|o| o.kind.as_str())),
            own.and_then(|o| o.arxiv_id.as_deref()),
            url.as_deref(),
            own.and_then(|o| o.pdf_url.as_deref()),
            &title,
        ),
        title,
        url,
    })
}

fn resource_view(r: &course::Resource) -> ResourceView {
    ResourceView {
        title: r.title.clone(),
        kind: r.kind.clone(),
        authors: r.authors.clone(),
        year: r.year,
        url: r.url.clone(),
        paper: paper_ref(
            Some(&r.resource_id),
            Some(&r.kind),
            r.arxiv_id.as_deref(),
            r.url.as_deref(),
            r.pdf_url.as_deref(),
            &r.title,
        ),
    }
}

/// `Some` when the resource passes the paper test and has something to open (R29.4).
fn paper_ref(
    resource_id: Option<&str>,
    kind: Option<&str>,
    arxiv_id: Option<&str>,
    url: Option<&str>,
    pdf_url: Option<&str>,
    title: &str,
) -> Option<PaperRef> {
    let kind = kind.unwrap_or("");
    crate::papers::is_paper(kind, arxiv_id, url, pdf_url).then(|| PaperRef {
        resource_id: resource_id.map(str::to_string),
        title: title.to_string(),
        url: url
            .or(pdf_url)
            .map(str::to_string)
            .or_else(|| crate::paper_source::arxiv(arxiv_id?).map(|a| a.abs_url)),
        section: None,
        saved_paper_id: None,
    })
}

/// Everything a lecture's views are computed from.
pub(crate) struct LectureData<'a> {
    pub(crate) course: &'a Course,
    pub(crate) lecture: &'a Lecture,
    pub(crate) data: &'a SeriesData,
    pub(crate) state: &'a Value,
    pub(crate) done: BTreeSet<String>,
}

/// The most figures shown on one step.
const MAX_STEP_FIGURES: usize = 6;

impl<'a> LectureData<'a> {
    pub(crate) fn new(course: &'a Course, lecture: &'a Lecture, data: &'a SeriesData) -> Self {
        let state = data.state.as_ref().unwrap_or(&Value::Null);
        LectureData {
            course,
            lecture,
            data,
            state,
            done: reducer::segments_done(state, &lecture.lecture_id),
        }
    }

    pub(crate) fn overlay(&self) -> &'a Value {
        self.data
            .overlays
            .get(&self.lecture.lecture_id)
            .unwrap_or(&Value::Null)
    }

    pub(crate) fn progress(&self) -> &'a Value {
        reducer::progress(self.state, &self.lecture.lecture_id)
    }

    pub(crate) fn status(&self) -> LectureStatus {
        let progress = self.progress();
        match s(progress, "status") {
            Some("completed") => LectureStatus::Completed,
            Some("in_progress") => LectureStatus::InProgress,
            _ if !self.done.is_empty() || !list(progress, "segments_visited").is_empty() => {
                LectureStatus::InProgress
            }
            _ => LectureStatus::NotStarted,
        }
    }

    /// Where to continue: the saved position in this lecture, else where the learner last was
    /// in it, else the first step not done.
    pub(crate) fn resume(&self) -> Option<&'a Segment> {
        let current = &self.state["current"];
        let saved = (s(current, "lecture_id") == Some(&self.lecture.lecture_id))
            .then(|| s(current, "segment_id").and_then(|id| self.lecture.segment(id)))
            .flatten();
        let last = || {
            let id = s(&self.data.positions, &self.lecture.lecture_id)?;
            // A position from before progress was reset or replaced is not in the record.
            list(self.progress(), "segments_visited")
                .iter()
                .any(|v| v.as_str() == Some(id))
                .then(|| self.lecture.segment(id))
                .flatten()
        };
        saved.or_else(last).or_else(|| {
            self.lecture
                .segments
                .iter()
                .find(|s| !self.done.contains(&s.segment_id))
                .or_else(|| self.lecture.segments.first())
        })
    }

    pub(crate) fn resume_number(&self) -> u32 {
        self.resume()
            .and_then(|s| self.lecture.segment_number(&s.segment_id))
            .unwrap_or(1)
    }

    pub(crate) fn minutes_left(&self) -> f64 {
        self.lecture
            .segments
            .iter()
            .filter(|s| !self.done.contains(&s.segment_id))
            .map(|s| s.duration_min)
            .sum()
    }

    fn active_minutes(&self) -> f64 {
        list(self.overlay(), "ops")
            .iter()
            .filter(|o| owed(self.state, o))
            .map(|o| f(o, "est_min").unwrap_or(0.0))
            .sum()
    }

    pub(crate) fn row(&self, media_cached: bool) -> LectureRow {
        let l = self.lecture;
        LectureRow {
            lecture_id: l.lecture_id.clone(),
            number: l.number,
            short_title: l.short_title.clone(),
            duration_min: l.duration_min,
            status: self.status(),
            added_min: self.active_minutes(),
            media_cached,
            spine: l
                .segments
                .iter()
                .map(|seg| SpineStep {
                    segment_id: seg.segment_id.clone(),
                    kind: seg.kind,
                    duration_min: seg.duration_min,
                    done: self.done.contains(&seg.segment_id),
                })
                .collect(),
        }
    }

    fn question_view(&self, q: &Value) -> QuestionView {
        question_view(self.course, q)
    }

    fn questions(&self) -> Vec<QuestionView> {
        let mut found: Vec<&Value> = entries(self.state, "questions")
            .map(|(_, q)| q)
            .filter(|q| {
                s(q, "kind") == Some("question")
                    && s(q, "lecture_id") == Some(&self.lecture.lecture_id)
            })
            .collect();
        found.sort_by(|a, b| s(b, "asked_at").cmp(&s(a, "asked_at")));
        found.into_iter().map(|q| self.question_view(q)).collect()
    }

    /// The checks an op carries, with what has been answered.
    fn op_quizzes(&self, op: &Value) -> Vec<QuizView> {
        let op_id = s(op, "op_id").unwrap_or_default();
        let records = &self.progress()["quizzes"];
        match s(op, "type") {
            Some("insert_pop_question") => {
                let Some(key) = reducer::payload_question(&op["payload"]) else {
                    return Vec::new();
                };
                if key.numeric {
                    return Vec::new();
                }
                let quiz_id = s(&op["payload"], "quiz_id").unwrap_or(op_id);
                let record = &records[reducer::op_quiz_key(op, None)];
                vec![quiz_view(quiz_id, Some(op_id), &key, record)]
            }
            Some("add_warmup_review" | "add_prereq_gate") => strs(&op["payload"], "quiz_ids")
                .iter()
                .filter_map(|id| {
                    let (_, key) = self.course.graph.remedial(id)?;
                    let record = &records[reducer::op_quiz_key(op, Some(id))];
                    (!key.numeric).then(|| quiz_view(id, Some(op_id), key, record))
                })
                .collect(),
            _ => Vec::new(),
        }
    }

    fn op_view(&self, op: &Value) -> Option<OpView> {
        let kind = op_kind(s(op, "type")?)?;
        let payload = &op["payload"];
        let status = op_status(s(op, "status").unwrap_or_default());
        let concept_id = s(&op["origin"], "concept_id").or_else(|| s(payload, "concept_id"));
        let concept = concept_id.and_then(|id| concept_ref(self.course, id));
        let quizzes = self.op_quizzes(op);
        let mut body = ["body_md", "note_md", "reason_md"]
            .iter()
            .find_map(|k| s(payload, k))
            .unwrap_or_default()
            .to_string();
        let (mut min_correct, mut gate_passed) = (None, None);
        if kind == OpKind::Gate {
            let need =
                f(&payload["pass_rule"], "min_correct").map_or(quizzes.len(), |n| n as usize);
            min_correct = Some(need as u32);
            let records = &self.progress()["quizzes"];
            let right = strs(payload, "quiz_ids")
                .iter()
                .filter(|id| flag(&records[reducer::op_quiz_key(op, Some(id))], "correct"))
                .count();
            if status == OpStatus::Completed {
                gate_passed = Some(true);
            } else if !quizzes.is_empty() && quizzes.iter().all(|q| q.attempts > 0) {
                gate_passed = Some(right >= need);
            }
            // The bridge the gate promises is shown with it; the stored op is unchanged.
            let summary = concept_id
                .and_then(|id| self.course.graph.get(id))
                .map(|c| c.summary.as_str())
                .filter(|s| !s.is_empty());
            if let (Some(false), Some(summary)) = (gate_passed, summary) {
                body = format!("{body}\n\n**Short bridge**\n\n{summary}");
            }
        }
        let gap_id = s(&op["origin"], "gap_id").map(str::to_string);
        let question = s(&op["origin"], "question_id")
            .and_then(|id| self.state["questions"].get(id))
            .filter(|q| s(q, "kind") == Some("question"));
        let title = match (s(payload, "title"), kind) {
            (Some(t), _) => t.to_string(),
            (None, OpKind::Check) => concept
                .as_ref()
                .map_or_else(|| "Check".to_string(), |c| format!("Check: {}", c.title)),
            (None, _) => reducer::op_title(op),
        };
        Some(OpView {
            op_id: string(op, "op_id"),
            kind,
            status,
            title,
            body_md: body,
            est_min: f(op, "est_min").unwrap_or(0.0),
            resources: list(payload, "resources")
                .iter()
                .filter_map(|r| payload_resource(self.course, r))
                .collect(),
            quizzes,
            min_correct,
            gate_passed,
            diagnostic: flag(payload, "diagnostic"),
            gap_id,
            // "That lost me" stores a question the learner never typed, so none is quoted.
            question_text: question
                .filter(|q| s(q, "origin") != Some("lost_me"))
                .map(|q| string(q, "question_text")),
            question_lecture_id: question.and_then(|q| s(q, "lecture_id").map(str::to_string)),
            taught_in: concept_id.and_then(|id| self.course.taught_in(id)),
            concept,
        })
    }

    /// One review stop of this lesson by its id.
    pub(crate) fn review_stop(&self, id: &str) -> Option<ReviewStop> {
        let timeline = engine::compose(self.lecture, self.overlay());
        let ops = match id {
            "start" => &timeline.start,
            "end" => &timeline.end,
            _ => {
                let (place, segment) = id.split_once(':')?;
                let at = self
                    .lecture
                    .segments
                    .iter()
                    .position(|s| s.segment_id == segment)?;
                let (before, after) = &timeline.segments[at];
                if place == "before" {
                    before
                } else {
                    after
                }
            }
        };
        match self.stop(id.to_string(), ops)? {
            TimelineItem::Stop(stop) => Some(stop),
            TimelineItem::Step(_) => None,
        }
    }

    fn stop(&self, stop: String, ops: &[&Value]) -> Option<TimelineItem> {
        let items: Vec<OpView> = ops.iter().filter_map(|op| self.op_view(op)).collect();
        if items.is_empty() {
            return None;
        }
        let place = match stop.as_str() {
            "start" => StopPlace::Start,
            "end" => StopPlace::End,
            _ => StopPlace::AfterStep,
        };
        // What the review is for: the concepts of the gaps behind it, not of its first item,
        // which may be a warm-up check on a prerequisite.
        let owing: Vec<&str> = ops
            .iter()
            .filter(|op| owed(self.state, op))
            .filter_map(|op| s(op, "op_id"))
            .collect();
        let done = |i: &OpView| {
            i.status == OpStatus::Completed
                || (i.status == OpStatus::Active && !owing.contains(&i.op_id.as_str()))
        };
        // Only what is still open is named; once all is done, all of it.
        let mut named: Vec<&OpView> = items.iter().filter(|i| !done(i)).collect();
        if named.is_empty() {
            named = items.iter().collect();
        }
        let mut concepts: Vec<ConceptRef> = Vec::new();
        for item in &named {
            let concept = item.gap_id.as_deref().and_then(|id| {
                let gap = &self.state["gaps"][id];
                concept_ref(self.course, s(gap, "concept_id")?)
            });
            if let Some(c) = concept {
                if !concepts.iter().any(|k| k.concept_id == c.concept_id) {
                    concepts.push(c);
                }
            }
        }
        if concepts.is_empty() {
            concepts.extend(named.iter().find_map(|i| i.concept.clone()));
        }
        let titles: Vec<&str> = concepts.iter().map(|c| c.title.as_str()).collect();
        let concept_title = (!titles.is_empty()).then(|| up_to_two(&titles));
        Some(TimelineItem::Stop(ReviewStop {
            concept: concepts.into_iter().next(),
            concept_title,
            place,
            after_step_number: after_step_number(self.lecture, &stop),
            est_min: items
                .iter()
                .filter(|i| owing.contains(&i.op_id.as_str()))
                .map(|i| i.est_min)
                .sum(),
            complete: items.iter().all(done),
            stop_id: stop,
            items,
            opening: None,
            reply_count: 0,
        }))
    }
}

fn question_view(course: &Course, q: &Value) -> QuestionView {
    let lecture_id = string(q, "lecture_id");
    let segment = s(&q["context"], "segment_id").map(str::to_string);
    QuestionView {
        question_id: string(q, "question_id"),
        asked_at: string(q, "asked_at"),
        step_number: segment
            .as_deref()
            .and_then(|id| course.lecture(&lecture_id)?.segment_number(id)),
        lecture_id,
        segment_id: segment,
        question_text: string(q, "question_text"),
        classification: classification(course, question_record(q)),
        answer_md: None,
    }
}

impl Core {
    pub(crate) fn media_cached(
        &self,
        series: &str,
        installed: &Installed,
        lecture: &Lecture,
    ) -> bool {
        let dir = self.media_dir(series, installed);
        Core::media_files(&[lecture])
            .iter()
            .all(|m| download::cached(&dir, m).is_some())
    }

    /// Declared and cached media bytes.
    fn media_bytes(
        &self,
        series: &str,
        installed: &Installed,
        lectures: &[&Lecture],
    ) -> (u64, u64) {
        let dir = self.media_dir(series, installed);
        Core::media_files(lectures)
            .iter()
            .fold((0, 0), |(total, cached), m| {
                let bytes = m.bytes.unwrap_or(0);
                let have = download::cached(&dir, m).map_or(0, |_| bytes);
                (total + bytes, cached + have)
            })
    }

    pub fn library(&self) -> Result<Vec<LibraryCourse>> {
        let mut out = Vec::new();
        for entry in self.catalog.courses() {
            let series = string(entry, "series_id");
            if !course::is_series_id(&series) || !self.entitlements.allows(&series) {
                continue;
            }
            let installed = self.installed_pin(&series);
            let pinned = self.pinned(&series);
            let availability = if installed.is_some() {
                Availability::Installed
            } else if s(entry, "status") == Some("available") && pinned.is_some() {
                Availability::Available
            } else {
                Availability::InDevelopment
            };
            // Unreadable learner data is reported by the course's own calls.
            let lectures_completed = installed
                .as_ref()
                .and_then(|_| {
                    let course = self.installed(&series).ok()?;
                    let data = self.snapshot(&series, &course).ok()?;
                    let state = data.state.as_ref()?;
                    Some(completed(&course.course, state))
                })
                .unwrap_or(0);
            out.push(LibraryCourse {
                title: string(entry, "title"),
                subtitle: string(entry, "subtitle"),
                excerpt: string(entry, "excerpt"),
                level: string(entry, "level"),
                lecture_count: int(entry, "lecture_count").max(0) as u32,
                estimated_hours: f(entry, "estimated_hours").unwrap_or(0.0),
                highlights: strs(entry, "highlights"),
                availability,
                lectures_completed,
                update_available: installed
                    .zip(pinned)
                    .is_some_and(|(i, p)| i.commit != p.commit),
                series_id: series,
            });
        }
        out.sort_by_key(|c| c.availability != Availability::Installed);
        Ok(out)
    }

    pub fn storage(&self) -> Result<Vec<CourseStorage>> {
        let mut out = Vec::new();
        for entry in self.catalog.courses() {
            let series = string(entry, "series_id");
            if self.installed_pin(&series).is_none() {
                continue;
            }
            let installed = self.installed(&series)?;
            let lectures: Vec<&Lecture> = installed.course.lectures().collect();
            let (total, cached) = self.media_bytes(&series, &installed, &lectures);
            out.push(CourseStorage {
                title: installed.course.title.clone(),
                text_bytes: dir_bytes(&installed.dir),
                media_bytes_cached: cached,
                media_bytes_total: total,
                series_id: series,
            });
        }
        Ok(out)
    }

    pub fn course_overview(&self, series: &str) -> Result<CourseOverview> {
        let installed = self.installed(series)?;
        let course = &installed.course;
        let data = self.snapshot(series, &installed)?;
        let state = data.state.as_ref().unwrap_or(&Value::Null);

        let mut hours = 0.0;
        for lecture in course.lectures() {
            let done = reducer::segments_done(state, &lecture.lecture_id);
            hours += lecture
                .segments
                .iter()
                .filter(|s| done.contains(&s.segment_id))
                .map(|s| s.duration_min)
                .sum::<f64>()
                / 60.0;
        }

        let phases = course
            .phases
            .iter()
            .map(|p| PhaseView {
                phase_id: p.phase_id.clone(),
                title: p.title.clone(),
                summary: p.summary.clone(),
                lectures: p
                    .lecture_ids
                    .iter()
                    .filter_map(|id| {
                        let index = course.index_of(id)?;
                        Some(match course.lecture(id) {
                            Some(l) => LectureData::new(course, l, &data)
                                .row(self.media_cached(series, &installed, l)),
                            None => LectureRow {
                                lecture_id: id.clone(),
                                number: index as u32 + 1,
                                short_title: course
                                    .index_titles
                                    .get(index)
                                    .cloned()
                                    .unwrap_or_default(),
                                duration_min: 0.0,
                                status: LectureStatus::Unreadable,
                                added_min: 0.0,
                                media_cached: false,
                                spine: Vec::new(),
                            },
                        })
                    })
                    .collect(),
            })
            .collect();

        let readable: Vec<LectureData> = course
            .lectures()
            .map(|l| LectureData::new(course, l, &data))
            .collect();
        let open = |l: &&LectureData| l.status() != LectureStatus::Completed;
        let current = s(&state["current"], "lecture_id");
        let at = readable
            .iter()
            .position(|l| Some(l.lecture.lecture_id.as_str()) == current);
        let target = at
            .and_then(|i| readable[i..].iter().find(open))
            .or_else(|| readable.iter().find(open))
            .or_else(|| readable.first());
        // Left at its end, a lesson gives way to the next one, as on Today.
        let here = s(&state["current"], "segment_id");
        let following = target
            .filter(|t| {
                Some(t.lecture.lecture_id.as_str()) == current
                    && here.is_some()
                    && here == t.lecture.segments.last().map(|s| s.segment_id.as_str())
            })
            .and_then(|t| {
                readable
                    .iter()
                    .skip_while(|l| l.lecture.lecture_id != t.lecture.lecture_id)
                    .skip(1)
                    .find(|l| open(l) && !l.lecture.segments.is_empty())
            });
        let target = following.or(target);
        let resume = target.map(|l| ResumePoint {
            lecture_id: l.lecture.lecture_id.clone(),
            lecture_short_title: l.lecture.short_title.clone(),
            segment_id: l.resume().map(|s| s.segment_id.clone()),
            step_number: l.resume_number(),
            step_count: l.lecture.segments.len() as u32,
            minutes_left: l.minutes_left(),
            started: l.status() != LectureStatus::NotStarted,
        });

        let due = self
            .due(state)
            .iter()
            .filter(|c| card_question(course, c).is_some())
            .count();
        let gaps = entries(state, "gaps")
            .filter(|(_, g)| matches!(s(g, "status"), Some("open" | "remediating")))
            .filter_map(|(_, g)| self.gap_view(course, &data, g))
            .filter(|g| g.target.is_some())
            .count();
        Ok(CourseOverview {
            series_id: series.to_string(),
            title: course.title.clone(),
            subtitle: course.subtitle.clone(),
            git_url: installed.pin.git_url.clone(),
            commit: installed.pin.commit.clone(),
            lectures_completed: completed(course, state),
            lectures_total: course.lecture_ids.len() as u32,
            hours_done: hours,
            core_hours: course.core_hours,
            resume,
            remedial_pace: s(&state["pace"], "mode") == Some("remedial"),
            review_badge: (due + gaps) as u32,
            phases,
        })
    }

    pub fn lecture_detail(&self, series: &str, lecture_id: &str) -> Result<LectureDetail> {
        let installed = self.installed(series)?;
        let course = &installed.course;
        let lecture = lecture_of(course, lecture_id)?;
        let data = self.snapshot(series, &installed)?;
        let view = LectureData::new(course, lecture, &data);
        let (total, cached) = self.media_bytes(series, &installed, &[lecture]);
        let mut resources: Vec<_> = lecture.resources.iter().map(resource_view).collect();
        self.mark_saved(series, course, &mut resources);
        Ok(LectureDetail {
            row: view.row(self.media_cached(series, &installed, lecture)),
            title: lecture.title.clone(),
            summary: lecture.summary.clone(),
            objectives: objectives(lecture),
            builds_on_math: lecture.builds_on_math.clone(),
            builds_on_mental_model: lecture.builds_on_mental_model.clone(),
            teaches: lecture
                .teaches
                .iter()
                .filter_map(|id| concept_ref(course, id))
                .collect(),
            resources,
            media_bytes: total,
            media_bytes_cached: cached,
            resume_segment_id: view.resume().map(|s| s.segment_id.clone()),
            resume_step_number: view.resume_number(),
            questions: view.questions(),
            notes: self.notes(series, lecture_id)?,
        })
    }

    pub fn lecture_view(&self, series: &str, lecture_id: &str) -> Result<LectureView> {
        let installed = self.installed(series)?;
        let course = &installed.course;
        let lecture = lecture_of(course, lecture_id)?;
        let data = self.snapshot(series, &installed)?;
        let view = LectureData::new(course, lecture, &data);
        let predictions = self.predictions();
        let notes = self.notes(series, lecture_id)?;
        let media_dir = self.media_dir(series, &installed);
        let timeline = engine::compose(lecture, view.overlay());

        let mut items = Vec::new();
        items.extend(view.stop("start".to_string(), &timeline.start));
        for (i, (seg, (before, after))) in
            lecture.segments.iter().zip(&timeline.segments).enumerate()
        {
            items.extend(view.stop(format!("before:{}", seg.segment_id), before));
            let mut step = self.step_view(series, &view, seg, &predictions, &media_dir);
            step.number = i as u32 + 1;
            step.note_count = notes
                .iter()
                .filter(|n| n.segment_id.as_ref() == Some(&seg.segment_id))
                .count() as u32;
            items.push(TimelineItem::Step(step));
            items.extend(view.stop(format!("after:{}", seg.segment_id), after));
        }
        items.extend(view.stop("end".to_string(), &timeline.end));

        let status = view.status();
        let here = s(&view.state["current"], "lecture_id") == Some(lecture_id);
        let resume_index = view
            .resume()
            .filter(|_| here || status != LectureStatus::NotStarted)
            .and_then(|seg| {
                items.iter().position(
                    |i| matches!(i, TimelineItem::Step(s) if s.segment_id == seg.segment_id),
                )
            })
            .unwrap_or(0) as u32;
        self.add_teacher(series, &view, &mut items, &predictions)?;
        for item in &mut items {
            match item {
                TimelineItem::Step(step) => {
                    if let Some(paper) = &mut step.paper {
                        self.mark_paper(series, course, paper);
                    }
                    self.mark_saved(series, course, &mut step.sources);
                }
                TimelineItem::Stop(stop) => {
                    let resources = stop.items.iter_mut().flat_map(|op| &mut op.resources);
                    self.mark_saved(series, course, resources);
                }
            }
        }
        let next = course
            .index_of(lecture_id)
            .and_then(|i| course.lecture_ids.get(i + 1))
            .filter(|id| course.lecture(id).is_some())
            .cloned();
        Ok(LectureView {
            series_id: series.to_string(),
            lecture_id: lecture_id.to_string(),
            number: lecture.number,
            title: lecture.title.clone(),
            short_title: lecture.short_title.clone(),
            duration_min: lecture.duration_min,
            status,
            added_min: engine::overlay_minutes(view.overlay()),
            pending_review_min: view.active_minutes(),
            objectives: objectives(lecture),
            items,
            resume_index,
            next_lecture_id: next,
        })
    }

    fn step_view(
        &self,
        series: &str,
        view: &LectureData,
        seg: &Segment,
        predictions: &Value,
        media_dir: &std::path::Path,
    ) -> StepView {
        let lecture = view.lecture;
        let content = &seg.content;
        let text = |key: &str| s(content, key).map(str::to_string);
        let mut resource_ids = strs(content, "resource_ids");
        resource_ids.extend(text("resource_id"));
        let media = s(content, "media_id")
            .and_then(|id| lecture.media(id))
            .map(|m| media_view(m, content, media_dir));
        let records = &view.progress()["quizzes"];
        let quizzes = step_quizzes(view.course, view.state, lecture, seg)
            .into_iter()
            .map(|q| QuizView {
                follow_up: follow_up(view.course, view.state, lecture, q),
                ..quiz_view(&q.quiz_id, None, &q.key, &records[&q.quiz_id])
            })
            .collect();
        let exercise = s(content, "exercise_id")
            .and_then(|id| lecture.exercises.iter().find(|e| e.exercise_id == id))
            .map(|e| self.exercise_view(series, view, e));
        let prediction = seg.prediction.as_ref().map(|p| {
            let key = format!("{series}:{}:{}", lecture.lecture_id, seg.segment_id);
            prediction_view(p, predictions.get(&key))
        });
        StepView {
            segment_id: seg.segment_id.clone(),
            number: 0,
            kind: seg.kind,
            title: seg.title.clone(),
            start_min: seg.start_min,
            duration_min: seg.duration_min,
            objective_id: seg.objective_ids.first().cloned(),
            done: view.done.contains(&seg.segment_id),
            body_md: ["body_md", "notes_md", "excerpt_md"]
                .iter()
                .find_map(|k| text(k))
                .map(|body| crate::teacher::spoken(&body))
                .unwrap_or_default(),
            attribution: text("attribution"),
            paper_section: text("section"),
            paper: (seg.kind == StepKind::Paper)
                .then(|| text("resource_id"))
                .flatten()
                .and_then(|id| lecture.resource(&id))
                .and_then(|r| resource_view(r).paper)
                .map(|p| PaperRef {
                    section: text("section"),
                    ..p
                }),
            sources: resource_ids
                .iter()
                .filter_map(|id| lecture.resource(id))
                .map(resource_view)
                .collect(),
            media,
            prediction,
            quizzes,
            exercise,
            concepts: seg
                .concept_ids
                .iter()
                .filter_map(|id| concept_ref(view.course, id))
                .collect(),
            note_count: 0,
            opening: None,
            reply_count: 0,
            // One that fails its checks, or a card this build doesn't know, is left out.
            figures: list(content, "figures")
                .iter()
                .filter_map(figures::drawn)
                .take(MAX_STEP_FIGURES)
                .collect(),
        }
    }

    fn exercise_view(
        &self,
        series: &str,
        view: &LectureData,
        exercise: &course::Exercise,
    ) -> ExerciseView {
        let raw = &exercise.raw;
        let text = |key: &str| string(raw, key);
        let optional = |key: &str| s(raw, key).filter(|v| !v.is_empty()).map(str::to_string);
        let command = s(raw, "test_command").filter(|c| is_test_command(c));
        let cwd = s(raw, "test_command_cwd")
            .unwrap_or_default()
            .trim_matches('/');
        let commands = |shell: fn(&str) -> String| {
            let (Some(command), Some(pin)) = (command, self.installed_pin(series)) else {
                return Vec::new();
            };
            if !cwd.is_empty() && !course::is_safe_path(cwd) {
                return Vec::new();
            }
            let repo = pin.repo().to_string();
            let mut out = vec![
                format!("git clone {}", pin.git_url),
                format!("git -C {repo} checkout {}", pin.commit),
                if cwd.is_empty() {
                    format!("cd {repo}")
                } else {
                    format!("cd {repo}/{cwd}")
                },
            ];
            out.push(shell(command));
            out
        };
        let status = view.progress()["exercises"][&exercise.exercise_id]["status"].as_str();
        ExerciseView {
            exercise_id: exercise.exercise_id.clone(),
            difficulty: text("difficulty"),
            est_min: f(raw, "est_min").unwrap_or(0.0),
            homework_min: f(raw, "homework_min").unwrap_or(0.0),
            brief_md: text("brief_md"),
            done_when_md: text("done_when_md"),
            hints_md: match &raw["hints_md"] {
                Value::Array(a) => Some(
                    a.iter()
                        .filter_map(Value::as_str)
                        .map(|h| format!("- {h}"))
                        .collect::<Vec<_>>()
                        .join("\n"),
                )
                .filter(|h| !h.is_empty()),
                _ => optional("hints_md"),
            },
            functions: strs(raw, "functions"),
            starter_file: optional("starter_file"),
            test_file: optional("test_file"),
            commands_posix: commands(str::to_string),
            commands_powershell: commands(powershell),
            status: match status {
                Some("in_progress") => ExerciseStatus::InProgress,
                Some("self_reported_done") => ExerciseStatus::SelfReportedDone,
                Some("tests_passed") => ExerciseStatus::TestsPassed,
                _ => ExerciseStatus::NotStarted,
            },
        }
    }

    pub(crate) fn ask_result(
        &self,
        series: &str,
        installed: &Installed,
        question_id: &str,
    ) -> Result<AskResult> {
        let course = &installed.course;
        let data = self.snapshot(series, installed)?;
        let state = data.state.as_ref().unwrap_or(&Value::Null);
        let q = &state["questions"][question_id];
        let lecture = lecture_of(course, &string(q, "lecture_id"))?;
        let record = question_record(q);
        let classified = classification(course, record);

        let find = |r: &Value| {
            let target = s(r, "lecture_id")?;
            let overlay = data.overlays.get(target)?;
            let op = list(overlay, "ops")
                .iter()
                .find(|o| o["op_id"] == r["op_id"])?;
            let withdrawn = s(op, "status") == Some("dismissed")
                && s(op, "dismissed_reason") == Some("superseded_by_tutor");
            (!withdrawn).then_some((target.to_string(), op))
        };
        let mut added = Vec::new();
        let mut kept = Vec::new();
        for r in list(q, "op_refs") {
            let Some((target, op)) = find(r) else {
                continue;
            };
            if s(r, "action") == Some("kept") {
                kept.push((target, op));
            } else {
                added.push((target, op));
            }
        }
        let already_in_place =
            added.is_empty() && kept.iter().any(|(_, op)| s(op, "status") == Some("active"));
        let stop = added
            .iter()
            .chain(&kept)
            .find(|(target, op)| *target == lecture.lecture_id && s(op, "status") == Some("active"))
            .map(|(_, op)| stop_id(lecture, &op["anchor"]));
        let explanation = classified
            .as_ref()
            .and_then(|c| course.graph.get(&c.concept.concept_id))
            .map(|c| c.summary.clone())
            .filter(|s| !s.is_empty());
        let also_named = classified.as_ref().map_or_else(Vec::new, |c| {
            list(&q["local"], "candidates")
                .iter()
                .filter(|other| {
                    f(other, "confidence").unwrap_or(0.0) >= course.policy.local_confidence_min
                })
                .filter_map(|other| s(other, "concept_id"))
                .filter(|id| *id != c.concept.concept_id)
                .filter_map(|id| concept_ref(course, id))
                .collect()
        });
        let mut result = AskResult {
            also_named,
            question_id: question_id.to_string(),
            low_confidence: classified.is_some() && q["local"]["clear"] != Value::Bool(true),
            classification: classified,
            short_explanation_md: explanation,
            added: added
                .iter()
                .filter_map(|(target, op)| {
                    Some(AddedOp {
                        op_id: string(op, "op_id"),
                        kind: op_kind(s(op, "type")?)?,
                        lecture_id: target.clone(),
                        est_min: f(op, "est_min").unwrap_or(0.0),
                        overflow: s(op, "status") == Some("overflow"),
                        diagnostic: flag(&op["payload"], "diagnostic"),
                    })
                })
                .collect(),
            already_in_place,
            added_min: None,
            stop_min: stop.as_deref().map(|id| {
                let overlay = data.overlays.get(&lecture.lecture_id);
                list(overlay.unwrap_or(&Value::Null), "ops")
                    .iter()
                    .filter(|o| owed(state, o))
                    .filter(|o| stop_id(lecture, &o["anchor"]) == id)
                    .map(|o| f(o, "est_min").unwrap_or(0.0))
                    .sum()
            }),
            stop_id: stop,
        };
        result.added_min = Some(new_minutes(&result.added, &lecture.lecture_id, None));
        Ok(result)
    }

    pub(crate) fn gap_view(
        &self,
        course: &Course,
        data: &SeriesData,
        gap: &Value,
    ) -> Option<GapView> {
        let state = data.state.as_ref()?;
        let concept = s(gap, "concept_id")?;
        // The most severe evidence explains the gap.
        let record = entries(gap, "evidence")
            .map(|(_, e)| e)
            .max_by_key(|e| engine::severity_rank(s(e, "severity").unwrap_or_default()))?;
        let mut record = record.clone();
        crate::util::set(&mut record, "concept_id", concept);

        let mut ops: Vec<(usize, String, &Value)> = list(gap, "op_refs")
            .iter()
            .filter_map(|r| {
                let lecture = s(r, "lecture_id")?;
                let op = list(data.overlays.get(lecture)?, "ops")
                    .iter()
                    .find(|o| o["op_id"] == r["op_id"])?;
                Some((course.index_of(lecture)?, lecture.to_string(), op))
            })
            .collect();
        ops.sort_by_key(|(index, _, op)| (*index, int(op, "seq")));
        let active = ops.iter().filter(|(_, _, op)| owed(state, op));
        let named = active.clone().next().map(|(_, lecture, _)| lecture);
        let minutes_left = active
            .clone()
            .filter(|(_, lecture, _)| Some(lecture) == named)
            .map(|(_, _, op)| f(op, "est_min").unwrap_or(0.0))
            .sum();
        let target = active.clone().find_map(|(_, lecture_id, op)| {
            let lecture = course.lecture(lecture_id)?;
            let stop = stop_id(lecture, &op["anchor"]);
            Some(StopTarget {
                lecture_id: lecture_id.clone(),
                after_step_number: after_step_number(lecture, &stop),
                stop_id: stop,
            })
        });
        let question = strs(gap, "question_ids")
            .iter()
            .rev()
            .filter_map(|id| state["questions"].get(id))
            .find(|q| s(q, "kind") == Some("question"))
            .map(|q| question_view(course, q));
        Some(GapView {
            gap_id: string(gap, "gap_id"),
            classification: classification(course, &record)?,
            minutes_left,
            target,
            question,
            ops: ops
                .iter()
                .filter_map(|(_, lecture, op)| {
                    Some(GapOp {
                        op_id: string(op, "op_id"),
                        lecture_id: lecture.clone(),
                        kind: op_kind(s(op, "type")?)?,
                        status: op_status(s(op, "status").unwrap_or_default()),
                        title: reducer::op_title(op),
                        est_min: f(op, "est_min").unwrap_or(0.0),
                    })
                })
                .collect(),
            opened_at: string(gap, "opened_at"),
            resolved_at: s(gap, "resolved_at").map(str::to_string),
        })
    }

    pub fn review_overview(&self, series: &str) -> Result<ReviewOverview> {
        let installed = self.installed(series)?;
        let course = &installed.course;
        let data = self.snapshot(series, &installed)?;
        let state = data.state.as_ref().unwrap_or(&Value::Null);

        let mut open: Vec<&Value> = Vec::new();
        let mut resolved: Vec<&Value> = Vec::new();
        for (_, gap) in entries(state, "gaps") {
            match s(gap, "status") {
                Some("open" | "remediating") => open.push(gap),
                Some("resolved") => resolved.push(gap),
                _ => {}
            }
        }
        let rank = |g: &Value| engine::severity_rank(s(g, "severity").unwrap_or_default());
        open.sort_by(|a, b| {
            rank(b)
                .cmp(&rank(a))
                .then_with(|| s(a, "opened_at").cmp(&s(b, "opened_at")))
        });
        resolved.sort_by(|a, b| s(b, "resolved_at").cmp(&s(a, "resolved_at")));

        let reviewable: Vec<&Value> = entries(state, "fsrs_cards")
            .map(|(_, c)| c)
            .filter(|c| card_question(course, c).is_some())
            .collect();
        let now = self.now_ms();
        let mut days: BTreeMap<i64, (i64, u32)> = BTreeMap::new();
        for card in reviewable.iter().filter(|c| !fsrs::is_due(c, now)) {
            if let Some(due) = fsrs::due_ms(card) {
                let day = days.entry(due.div_euclid(86_400_000)).or_insert((due, 0));
                day.0 = day.0.min(due);
                day.1 += 1;
            }
        }
        let views = |gaps: Vec<&Value>| -> Vec<GapView> {
            gaps.into_iter()
                .filter_map(|g| self.gap_view(course, &data, g))
                .collect()
        };
        Ok(ReviewOverview {
            // A gap with nothing scheduled is listed too, and says why it has no review.
            suggested: views(open),
            due_count: reviewable.iter().filter(|c| fsrs::is_due(c, now)).count() as u32,
            card_count: reviewable.len() as u32,
            upcoming: days
                .into_values()
                .map(|(due, count)| UpcomingDue {
                    due_at: crate::util::iso(due),
                    count,
                })
                .collect(),
            closed: views(resolved),
        })
    }

    pub fn due_cards(&self, series: &str) -> Result<Vec<DueCard>> {
        let installed = self.installed(series)?;
        let data = self.snapshot(series, &installed)?;
        let state = data.state.as_ref().unwrap_or(&Value::Null);
        Ok(self
            .due(state)
            .into_iter()
            .filter_map(|card| {
                let key = card_question(&installed.course, card)?;
                let quiz = s(card, "quiz_id")?;
                Some(DueCard {
                    card_id: string(card, "card_id"),
                    quiz: quiz_view(quiz, None, key, &Value::Null),
                })
            })
            .collect())
    }

    pub fn concepts(&self, series: &str) -> Result<Vec<ConceptRow>> {
        let installed = self.installed(series)?;
        let data = self.snapshot(series, &installed)?;
        let state = data.state.as_ref().unwrap_or(&Value::Null);
        Ok(installed
            .course
            .graph
            .list
            .iter()
            .map(|c| concept_row(&installed.course, state, &c.concept_id))
            .collect())
    }

    pub fn concept_detail(&self, series: &str, concept_id: &str) -> Result<ConceptDetail> {
        let installed = self.installed(series)?;
        let course = &installed.course;
        let concept = course
            .graph
            .get(concept_id)
            .ok_or_else(|| err(ErrorKind::NotFound, "unknown concept"))?;
        let data = self.snapshot(series, &installed)?;
        let state = data.state.as_ref().unwrap_or(&Value::Null);
        let rows = |ids: &[String]| {
            ids.iter()
                .filter(|id| course.graph.has(id))
                .map(|id| concept_row(course, state, id))
                .collect()
        };
        let mut detail = ConceptDetail {
            row: concept_row(course, state, concept_id),
            summary_md: concept.summary.clone(),
            prerequisites: rows(&concept.prerequisites),
            dependents: rows(
                course
                    .graph
                    .dependents
                    .get(concept_id)
                    .map_or(&[][..], Vec::as_slice),
            ),
            resources: concept
                .resources
                .iter()
                .filter_map(|r| payload_resource(course, r))
                .collect(),
            open_gap_id: entries(state, "gaps")
                .find(|(_, g)| {
                    s(g, "concept_id") == Some(concept_id)
                        && matches!(s(g, "status"), Some("open" | "remediating"))
                })
                .map(|(id, _)| id.clone()),
        };
        self.mark_saved(series, course, &mut detail.resources);
        Ok(detail)
    }

    /// Says which of a course's papers are saved already.
    fn mark_saved<'a>(
        &self,
        series: &str,
        course: &Course,
        resources: impl IntoIterator<Item = &'a mut ResourceView>,
    ) {
        for paper in resources.into_iter().filter_map(|r| r.paper.as_mut()) {
            self.mark_paper(series, course, paper);
        }
    }

    fn mark_paper(&self, series: &str, course: &Course, paper: &mut PaperRef) {
        let resource = paper
            .resource_id
            .as_deref()
            .and_then(|id| course.lectures().find_map(|l| l.resource(id)));
        let links: Vec<String> = match resource {
            Some(r) => [r.arxiv_id.clone(), r.url.clone(), r.pdf_url.clone()]
                .into_iter()
                .flatten()
                .collect(),
            None => paper.url.clone().into_iter().collect(),
        };
        let title = resource.map_or(&paper.title, |r| &r.title);
        paper.saved_paper_id =
            self.saved_paper(&links, series, paper.resource_id.as_deref(), title);
    }
}

/// The checks a step shows: those its conditions allow now, and every answered one, so a
/// verdict never vanishes when the answer itself changes the conditions.
pub(crate) fn step_quizzes<'a>(
    course: &Course,
    state: &Value,
    lecture: &'a Lecture,
    seg: &Segment,
) -> Vec<&'a Quiz> {
    let records = &reducer::progress(state, &lecture.lecture_id)["quizzes"];
    strs(&seg.content, "quiz_ids")
        .iter()
        .filter_map(|id| lecture.quiz(id))
        .filter(|q| {
            !q.key.numeric
                && (!records[&q.quiz_id].is_null()
                    || reducer::show_when(course, state, &lecture.lecture_id, q.show_when.as_ref()))
        })
        .collect()
}

pub(crate) fn concept_row(course: &Course, state: &Value, id: &str) -> ConceptRow {
    let concept = course.graph.get(id);
    let entry = &state["concept_mastery"][id];
    let tier = concept.map_or(0, |c| c.tier.max(0.0) as u32);
    let severity_of_open = entries(state, "gaps")
        .filter(|(_, g)| {
            s(g, "concept_id") == Some(id) && matches!(s(g, "status"), Some("open" | "remediating"))
        })
        .filter_map(|(_, g)| s(g, "severity"))
        .max_by_key(|sev| engine::severity_rank(sev))
        .map(severity);
    ConceptRow {
        concept_id: id.to_string(),
        title: concept.map(|c| c.title.clone()).unwrap_or_default(),
        tier,
        tier_name: course
            .tiers
            .iter()
            .find(|(t, _)| *t == tier)
            .map(|(_, name)| name.clone())
            .unwrap_or_default(),
        status: match s(entry, "status") {
            Some("developing") => ConceptStatus::Developing,
            Some("proficient") => ConceptStatus::Proficient,
            Some("mastered") => ConceptStatus::Mastered,
            Some("gap_open") => ConceptStatus::GapOpen,
            Some("remediating") => ConceptStatus::Remediating,
            _ => ConceptStatus::Unknown,
        },
        open_gap_severity: severity_of_open,
        evidence_count: int(entry, "evidence_count").max(0) as u32,
        taught_in: course.taught_in(id),
        keywords: concept.map(|c| c.keywords.clone()).unwrap_or_default(),
    }
}

fn objectives(lecture: &Lecture) -> Vec<Objective> {
    lecture
        .objectives
        .iter()
        .map(|(id, text)| Objective {
            objective_id: id.clone(),
            text: text.clone(),
        })
        .collect()
}

fn completed(course: &Course, state: &Value) -> u32 {
    course
        .lecture_ids
        .iter()
        .filter(|id| s(reducer::progress(state, id), "status") == Some("completed"))
        .count() as u32
}

fn dir_bytes(dir: &std::path::Path) -> u64 {
    fs::read_dir(dir)
        .into_iter()
        .flatten()
        .flatten()
        .map(|e| match e.metadata() {
            Ok(m) if m.is_dir() => dir_bytes(&e.path()),
            Ok(m) => m.len(),
            Err(_) => 0,
        })
        .sum()
}

/// An active op still to do. A lesson's own bridge and question stop being owed once every
/// gap they were added for is resolved, by whatever evidence: the plugin's `maybeResolveGap`
/// closes the gap and leaves the ops, so the files keep them and only the totals drop them.
/// Warm-ups and gates stay owed; they are the course's later retention checks.
pub(crate) fn owed(state: &Value, op: &Value) -> bool {
    if s(op, "status") != Some("active") {
        return false;
    }
    if !matches!(
        s(op, "type"),
        Some("insert_bridge_card" | "insert_pop_question")
    ) {
        return true;
    }
    let op_id = s(op, "op_id").unwrap_or_default();
    let origin = s(&op["origin"], "gap_id");
    let mut statuses = entries(state, "gaps")
        .filter(|(id, g)| {
            Some(id.as_str()) == origin || strs(g, "op_ids").iter().any(|o| o == op_id)
        })
        .map(|(_, g)| s(g, "status"))
        .peekable();
    statuses.peek().is_none() || !statuses.all(|status| status == Some("resolved"))
}

/// "A", "A and B", "A, B and 1 more".
pub(crate) fn up_to_two(titles: &[&str]) -> String {
    match titles {
        [] => String::new(),
        [a] => a.to_string(),
        [a, b] => format!("{a} and {b}"),
        [a, b, rest @ ..] => format!("{a}, {b} and {} more", rest.len()),
    }
}

/// Minutes of the ops scheduled in `lecture` that `before` did not already have.
pub(crate) fn new_minutes(added: &[AddedOp], lecture: &str, before: Option<&AskResult>) -> f64 {
    added
        .iter()
        .filter(|a| !a.overflow && a.lecture_id == lecture)
        .filter(|a| {
            !before.is_some_and(|b| {
                b.added
                    .iter()
                    .any(|o| o.op_id == a.op_id && o.lecture_id == a.lecture_id)
            })
        })
        .fold(0.0, |sum, a| sum + a.est_min)
}
