//! Port of the state reducers in `inbox_reducer.mjs` (and the transaction bookkeeping of
//! `studio.mjs`). Learner state and overlays are JSON values so that unknown keys written
//! by the plugin survive.

use std::collections::{BTreeMap, BTreeSet};

use serde_json::{json, Map, Value};

use crate::api::types::ErrorKind;
use crate::course::{Course, Lecture, PopQuestion};
use crate::engine::{self, Analysis, PlanOp, Record, REMEDIAL_TYPES};
use crate::error::{err, invalid, Result};
use crate::fsrs;
use crate::util::{
    arr, at, entries, f, flag, int, iso, list, num, obj, opt_num, parse_iso, push_str_unique, s,
    set, sha, string, strs,
};

const PENDING_TTL_MS: i64 = 14 * 24 * 3600 * 1000;
const MAX_QUESTIONS: usize = 400;
const RECENT_QUESTIONS: usize = 60;
const QUIZ_WINDOW_MS: i64 = 15 * 60_000;

pub fn new_state(now: &str, course: &Course) -> Value {
    json!({
        "schema_version": 1,
        "learner_id": "local",
        "course_id": course.course_id,
        "course_version": course.version,
        "version": 0,
        "created_at": now,
        "updated_at": now,
        "current": { "lecture_id": null, "segment_id": null, "media_id": null, "media_time_s": null },
        "pace": { "mode": "standard" },
        "lecture_progress": {},
        "concept_mastery": {},
        "gaps": {},
        "review_queue": [],
        "fsrs_cards": {},
        "probe_history": [],
        "proposition_mastery": {},
        "active_probe": null,
        "counters": { "next_event_seq": 1, "next_op_seq": 1, "next_gap_seq": 1, "next_question_seq": 1 },
        "questions": {},
        "requests": {},
        "attempts": {},
        "changes": [],
    })
}

/// Fills missing members. A member of the wrong type is corruption rather than something to
/// overwrite (the plugin replaces it).
pub fn normalize_state(state: &mut Value, course: &Course, now: &str) -> Result<()> {
    if state["version"].as_u64().is_none() {
        return Err(crate::error::corrupt("learner state has no version"));
    }
    let base = new_state(now, course);
    for (key, default) in obj(&mut base.clone()) {
        match state.get(key.as_str()) {
            None => set(state, key, default.take()),
            Some(Value::Null) => set(state, key, default.take()),
            Some(v)
                if !default.is_null()
                    && std::mem::discriminant(v) != std::mem::discriminant(default) =>
            {
                return Err(crate::error::corrupt(format!("learner state member {key}")));
            }
            Some(_) => {}
        }
    }
    let counters = at(state, "counters");
    for key in [
        "next_event_seq",
        "next_op_seq",
        "next_gap_seq",
        "next_question_seq",
    ] {
        if counters[key].as_u64().is_none() {
            set(counters, key, 1);
        }
    }
    Ok(())
}

pub fn empty_overlay(course: &Course, lecture: &Lecture) -> Value {
    json!({
        "schema_version": 1,
        "lecture_id": lecture.lecture_id,
        "base_version": lecture.base_version,
        "base_sha256": lecture.base_sha256,
        "revision": 0,
        "updated_at": "",
        "time_budget": {
            "base_min": num(lecture.duration_min),
            "added_min": 0,
            "cap_min": num(course.policy.overlay_cap_min),
            "overflow_op_ids": [],
        },
        "ops": [],
    })
}

pub(crate) fn sync_budget(course: &Course, overlay: &mut Value) {
    let base = course
        .lecture(s(overlay, "lecture_id").unwrap_or_default())
        .map_or(120.0, |l| l.duration_min);
    let overflow: Vec<Value> = list(overlay, "ops")
        .iter()
        .filter(|o| s(o, "status") == Some("overflow"))
        .map(|o| o["op_id"].clone())
        .collect();
    let budget = json!({
        "base_min": num(base),
        "added_min": num(engine::overlay_minutes(overlay)),
        "cap_min": num(course.policy.overlay_cap_min),
        "overflow_op_ids": overflow,
    });
    set(overlay, "time_budget", budget);
}

/// Re-points an overlay at the installed lecture. Ops whose base step vanished become
/// `orphaned`; anchors are never guessed.
pub fn rebase_overlay(course: &Course, overlay: &mut Value) -> bool {
    let Some(lecture) = course.lecture(s(overlay, "lecture_id").unwrap_or_default()) else {
        return false;
    };
    if s(overlay, "base_sha256") == Some(&lecture.base_sha256) {
        return false;
    }
    for op in arr(at(overlay, "ops")) {
        let gone = op
            .get("anchor")
            .and_then(|a| s(a, "segment_id"))
            .is_some_and(|id| lecture.segment(id).is_none());
        if gone && matches!(s(op, "status"), Some("active" | "completed")) {
            let prior = op["status"].clone();
            set(op, "prior_status", prior);
            set(op, "status", "orphaned");
        }
    }
    set(overlay, "base_version", lecture.base_version.clone());
    set(overlay, "base_sha256", lecture.base_sha256.clone());
    let revision = int(overlay, "revision") + 1;
    set(overlay, "revision", revision);
    sync_budget(course, overlay);
    true
}

/// Mastery with evidence, or `None` when the concept has none.
pub fn evidence_mastery(state: &Value, concept: &str) -> Option<f64> {
    let entry = state.get("concept_mastery")?.get(concept)?;
    (f(entry, "evidence_count").unwrap_or(0.0) > 0.0).then_some(f(entry, "mastery"))?
}

/// `progressOf`: the lecture's progress record, completed in place.
pub fn progress_of<'a>(state: &'a mut Value, lecture: &str) -> &'a mut Value {
    let p = at(at(state, "lecture_progress"), lecture);
    let defaults = [
        ("status", json!("not_started")),
        ("segments_done", json!([])),
        ("segments_visited", json!([])),
        ("exercises", json!({})),
        ("quizzes", json!({})),
        ("overlay_added_min", json!(0)),
    ];
    for (key, value) in defaults {
        let slot = at(p, key);
        if slot.is_null() {
            *slot = value;
        }
    }
    p
}

pub fn progress<'a>(state: &'a Value, lecture: &str) -> &'a Value {
    state
        .get("lecture_progress")
        .and_then(|p| p.get(lecture))
        .unwrap_or(&Value::Null)
}

pub fn segments_done(state: &Value, lecture: &str) -> BTreeSet<String> {
    strs(progress(state, lecture), "segments_done")
        .into_iter()
        .collect()
}

/// `opQuizKey`: results are graded and revealed per op generation.
pub fn op_quiz_key(op: &Value, quiz_id: Option<&str>) -> String {
    let mut key = string(op, "op_id");
    if let Some(q) = quiz_id {
        key = format!("{key}:{q}");
    }
    let generation = int(op, "generation");
    if generation > 0 {
        key = format!("{key}:g{generation}");
    }
    key
}

/// `#showWhen` in `studio.mjs`.
pub fn show_when(course: &Course, state: &Value, lecture: &str, rule: Option<&Value>) -> bool {
    let Some(rule) = rule else { return true };
    let conditions = list(rule, "conditions");
    if s(rule, "mode") == Some("always") || conditions.is_empty() {
        return true;
    }
    let quizzes = &progress(state, lecture)["quizzes"];
    let test = |c: &Value| {
        let entry = s(c, "concept_id").and_then(|id| state["concept_mastery"].get(id));
        let rec = s(c, "quiz_id").and_then(|id| quizzes.get(id));
        match s(c, "type") {
            Some("gap_open") => entry.is_some_and(|e| !list(e, "open_gap_ids").is_empty()),
            // Only evidence counts: an untouched concept unlocks nothing.
            Some("mastery_below") => entry.is_some_and(|e| {
                f(e, "evidence_count").unwrap_or(0.0) > 0.0
                    && f(e, "mastery")
                        .is_some_and(|m| m < f(c, "threshold").unwrap_or(course.policy.proficient))
            }),
            Some("missed") => rec.is_some_and(|r| {
                int(r, "attempts") > 0 && (!flag(r, "correct") || r["first_try"] == json!(false))
            }),
            Some("correct") => rec.is_some_and(|r| flag(r, "correct")),
            _ => false,
        }
    };
    if s(rule, "mode") == Some("if_all") {
        conditions.iter().all(test)
    } else {
        conditions.iter().any(test)
    }
}

struct SlottedOp {
    op: PlanOp,
    slot: String,
}

#[derive(Default)]
struct OpResults {
    added: Vec<Value>,
    kept: Vec<Value>,
    overflow: Vec<Value>,
}

impl OpResults {
    fn ids(refs: &[Vec<Value>]) -> Vec<Value> {
        refs.iter().flatten().map(|r| r["op_id"].clone()).collect()
    }
}

struct Applied {
    gap_id: Option<String>,
    res: OpResults,
}

/// What an answer did.
pub struct AnswerOutcome {
    pub correct: bool,
    pub answer_index: u32,
    pub correct_index: u32,
    pub explanation: String,
    pub high_confidence_miss: bool,
    pub concept_ids: Vec<String>,
    pub closed_gaps: Vec<String>,
    pub opened_gaps: Vec<String>,
    pub next_due_at: Option<String>,
}

pub struct Answer<'a> {
    pub lecture_id: &'a str,
    pub quiz_id: &'a str,
    pub op_id: Option<&'a str>,
    pub attempt_id: &'a str,
    pub answer_index: u32,
    pub confidence: Option<&'a str>,
    pub reasoning: Option<&'a str>,
}

struct Resolved {
    key: PopQuestion,
    concept_ids: Vec<String>,
    record_id: String,
    op_id: Option<String>,
    rq_id: Option<String>,
    fsrs_tracked: bool,
}

/// A mutable working copy of one series' learner data.
pub struct Draft<'a> {
    pub course: &'a Course,
    pub state: Value,
    overlays: BTreeMap<String, Value>,
    dirty_overlays: BTreeSet<String>,
    pub events: Vec<Value>,
    pub now_ms: i64,
    now: String,
    pub dirty: bool,
}

impl<'a> Draft<'a> {
    pub fn new(
        course: &'a Course,
        state: Value,
        overlays: BTreeMap<String, Value>,
        now_ms: i64,
    ) -> Self {
        Draft {
            course,
            state,
            overlays,
            dirty_overlays: BTreeSet::new(),
            events: Vec::new(),
            now_ms,
            now: iso(now_ms),
            dirty: false,
        }
    }

    pub fn now(&self) -> &str {
        &self.now
    }

    pub fn touch(&mut self) {
        self.dirty = true;
    }

    /// `version + 1`, question trimming, and the parts to persist.
    pub fn finish(mut self, version: u64) -> (Value, BTreeMap<String, Value>, Vec<Value>) {
        set(&mut self.state, "version", version + 1);
        let now = self.now.clone();
        set(&mut self.state, "updated_at", now);
        self.trim();
        let dirty = std::mem::take(&mut self.dirty_overlays);
        self.overlays.retain(|id, _| dirty.contains(id));
        (self.state, self.overlays, self.events)
    }

    pub fn overlay(&self, lecture: &str) -> Option<&Value> {
        self.overlays.get(lecture)
    }

    /// The overlay for a lecture of this course, created empty when none exists.
    fn overlay_mut(&mut self, lecture: &str) -> Option<&mut Value> {
        if !self.overlays.contains_key(lecture) {
            let l = self.course.lecture(lecture)?;
            self.overlays
                .insert(lecture.to_string(), empty_overlay(self.course, l));
        }
        self.overlays.get_mut(lecture)
    }

    pub fn rebase_all(&mut self) {
        for (id, overlay) in &mut self.overlays {
            if rebase_overlay(self.course, overlay) {
                self.dirty_overlays.insert(id.clone());
                self.dirty = true;
            }
        }
    }

    /// Queues a journal event whose id is stable across retries.
    fn emit(&mut self, event_type: &str, fields: Value, key: &str) {
        let counters = at(&mut self.state, "counters");
        let seq = int(counters, "next_event_seq");
        set(counters, "next_event_seq", seq + 1);
        let mut event = json!({
            "schema_version": 1,
            "event_id": format!("E-{}", sha(&format!("{event_type}|{key}"), 16)),
            "seq": seq,
            "ts": self.now,
            "type": event_type,
        });
        if let Value::Object(fields) = fields {
            obj(&mut event).extend(fields);
        }
        self.events.push(event);
        self.dirty = true;
    }

    /// `#trim`: keeps the state file bounded.
    fn trim(&mut self) {
        let questions = at(&mut self.state, "questions");
        if obj(questions).len() <= MAX_QUESTIONS {
            return;
        }
        let mut all: Vec<(String, String, String)> = obj(questions)
            .iter()
            .map(|(id, q)| {
                let activity = q["tutor"]["reconciled_at"]
                    .as_str()
                    .or_else(|| s(q, "asked_at"))
                    .unwrap_or_default();
                (id.clone(), activity.to_string(), string(q, "status"))
            })
            .collect();
        all.sort_by(|a, b| a.1.cmp(&b.1));
        let recent_from = all.len() - RECENT_QUESTIONS;
        let mut ranked: Vec<(u8, String)> = all
            .into_iter()
            .enumerate()
            .map(|(i, (id, _, status))| {
                let priority = match status.as_str() {
                    "expired" => 0,
                    _ if i >= recent_from => 3,
                    "pending_tutor" | "invalid_proposal" => 2,
                    _ => 1,
                };
                (priority, id)
            })
            .collect();
        ranked.sort_by_key(|(priority, _)| *priority);
        let excess = ranked.len() - MAX_QUESTIONS;
        for (_, id) in ranked.into_iter().take(excess) {
            let Some(q) = obj(at(&mut self.state, "questions")).shift_remove(&id) else {
                continue;
            };
            if let Some(request) = s(&q, "request_id") {
                obj(at(&mut self.state, "requests")).shift_remove(request);
                let tombstone = json!({ "question_id": id, "request_hash": q["request_hash"] });
                set(
                    at(&mut self.state, "request_tombstones"),
                    request,
                    tombstone,
                );
            }
        }
        if let Some(retired) = self.state.get_mut("request_tombstones") {
            let map = obj(retired);
            while map.len() > MAX_QUESTIONS {
                let Some(first) = map.keys().next().cloned() else {
                    break;
                };
                map.shift_remove(&first);
            }
        }
    }

    pub fn expire_questions(&mut self) {
        let cutoff = self.now_ms - PENDING_TTL_MS;
        let mut expired = false;
        for q in obj(at(&mut self.state, "questions")).values_mut() {
            let pending = matches!(s(q, "status"), Some("pending_tutor" | "invalid_proposal"));
            if pending
                && s(q, "asked_at")
                    .and_then(parse_iso)
                    .is_some_and(|t| t < cutoff)
            {
                set(q, "status", "expired");
                expired = true;
            }
        }
        self.dirty |= expired;
    }

    // ------------------------------------------------------------ concepts and gaps

    fn concept_entry(&mut self, concept: &str) -> &mut Value {
        let prior = num(self.course.policy.mastery_prior);
        let entry = at(at(&mut self.state, "concept_mastery"), concept);
        if !entry.is_object() {
            *entry = json!({
                "mastery": prior,
                "evidence_count": 0,
                "consecutive_correct": 0,
                "status": "unknown",
                "open_gap_ids": [],
                "last_evidence_at": null,
            });
        }
        entry
    }

    fn refresh_concept(&mut self, concept: &str) {
        let open: Vec<(Value, String)> = entries(&self.state, "gaps")
            .filter(|(_, g)| {
                s(g, "concept_id") == Some(concept)
                    && matches!(s(g, "status"), Some("open" | "remediating"))
            })
            .map(|(_, g)| (g["gap_id"].clone(), string(g, "status")))
            .collect();
        let severe = entries(&self.state, "gaps").any(|(_, g)| {
            s(g, "severity") == Some("severe")
                && matches!(s(g, "status"), Some("open" | "remediating"))
        });
        let (proficient, mastered) = (self.course.policy.proficient, self.course.policy.mastered);
        let entry = self.concept_entry(concept);
        let mastery = f(entry, "mastery").unwrap_or(0.0);
        let status = if open.iter().any(|(_, s)| s == "open") {
            "gap_open"
        } else if !open.is_empty() {
            "remediating"
        } else if int(entry, "evidence_count") == 0 {
            "unknown"
        } else if mastery >= mastered {
            "mastered"
        } else if mastery >= proficient {
            "proficient"
        } else {
            "developing"
        };
        set(
            entry,
            "open_gap_ids",
            open.into_iter().map(|(id, _)| id).collect::<Vec<_>>(),
        );
        set(entry, "status", status);
        // Severe open gaps switch the learner to a remedial pace until they close.
        let mode = if severe { "remedial" } else { "standard" };
        set(at(&mut self.state, "pace"), "mode", mode);
    }

    /// Inserts, replaces or removes one question's observation in ask order, replaying only
    /// the later ones so EMA rounding and streaks match.
    fn record_observation(&mut self, concept: &str, observation: Value, remove: bool) {
        self.concept_entry(concept);
        let mut log: Vec<Value> = match self.state["mastery_replay"][concept].as_array() {
            Some(a) => a.clone(),
            None => Vec::new(),
        };
        let seq = f(&observation, "seq").unwrap_or(0.0);
        let index = log.iter().position(|o| f(o, "seq").unwrap_or(0.0) >= seq);
        let start = index.unwrap_or(log.len());
        if let Some(i) = index {
            let before = log[i]["before"].as_object().cloned();
            let entry = self.concept_entry(concept);
            obj(entry).extend(before.into_iter().flatten());
        }
        let question = s(&observation, "question_id").map(str::to_string);
        if question.is_some()
            && log.get(start).and_then(|o| s(o, "question_id")) == question.as_deref()
        {
            log.remove(start);
        }
        if !remove {
            log.insert(start, observation);
        }
        let policy = self.course.policy.clone();
        for o in log.iter_mut().skip(start) {
            let entry = self.concept_entry(concept).clone();
            let mastery = f(&entry, "mastery");
            let evidence = int(&entry, "evidence_count");
            let streak = int(&entry, "consecutive_correct");
            set(
                o,
                "before",
                json!({
                    "mastery": entry["mastery"],
                    "evidence_count": entry["evidence_count"],
                    "consecutive_correct": entry["consecutive_correct"],
                    "last_evidence_at": entry["last_evidence_at"],
                }),
            );
            let target = f(o, "target").unwrap_or(0.0);
            let after = num(engine::update_mastery(
                &policy,
                mastery,
                target,
                f(o, "weight").unwrap_or(1.0),
                f(o, "alpha"),
            ));
            let at_time = o["at"].clone();
            let entry = self.concept_entry(concept);
            set(entry, "mastery", after.clone());
            set(entry, "evidence_count", evidence + 1);
            set(
                entry,
                "consecutive_correct",
                if target == 1.0 { streak + 1 } else { 0 },
            );
            set(entry, "last_evidence_at", at_time);
            if let Some(q) = s(o, "question_id") {
                if let Some(q) = self.state.get_mut("questions").and_then(|m| m.get_mut(q)) {
                    set(
                        q,
                        "evidence",
                        json!({
                            "concept_id": concept,
                            "mastery_before": opt_num(mastery),
                            "mastery_after": after,
                        }),
                    );
                }
            }
        }
        // Keep only history a pending question could still revise.
        let oldest = entries(&self.state, "questions")
            .filter(|(_, q)| matches!(s(q, "status"), Some("pending_tutor" | "invalid_proposal")))
            .filter_map(|(_, q)| f(q, "observation_seq"))
            .fold(f64::INFINITY, f64::min);
        let keep = log
            .iter()
            .position(|o| f(o, "seq").unwrap_or(0.0) >= oldest);
        let logs = obj(at(&mut self.state, "mastery_replay"));
        match keep {
            None => {
                logs.shift_remove(concept);
            }
            Some(k) => {
                logs.insert(concept.to_string(), Value::Array(log.split_off(k)));
            }
        }
        self.refresh_concept(concept);
    }

    pub fn mastery_before_question(&self, question: &Value, concept: &str) -> Option<f64> {
        let seq = f(question, "observation_seq");
        let checkpoint = seq.and_then(|seq| {
            self.state["mastery_replay"][concept]
                .as_array()?
                .iter()
                .find(|o| f(o, "seq").unwrap_or(0.0) >= seq)?
                .get("before")
        });
        if let Some(before) = checkpoint {
            return (int(before, "evidence_count") > 0).then(|| f(before, "mastery"))?;
        }
        if s(&question["evidence"], "concept_id") == Some(concept) {
            return f(&question["evidence"], "mastery_before");
        }
        evidence_mastery(&self.state, concept)
    }

    fn meets_resolution(&mut self, concept: &str) -> bool {
        let (streak, min) = (
            self.course.policy.consecutive_correct,
            self.course.policy.min_mastery,
        );
        let entry = self.concept_entry(concept);
        f(entry, "consecutive_correct").unwrap_or(0.0) >= streak
            && f(entry, "mastery").unwrap_or(0.0) >= min
    }

    fn gap_mut(&mut self, gap: &str) -> Option<&mut Value> {
        self.state.get_mut("gaps")?.get_mut(gap)
    }

    fn gap_ids(&self, concept: &str) -> Vec<String> {
        entries(&self.state, "gaps")
            .filter(|(_, g)| s(g, "concept_id") == Some(concept))
            .map(|(id, _)| id.clone())
            .collect()
    }

    fn maybe_resolve(&mut self, gap_id: &str, lecture: &str) -> bool {
        let Some(gap) = self.state["gaps"].get(gap_id) else {
            return false;
        };
        if !matches!(s(gap, "status"), Some("open" | "remediating")) {
            return false;
        }
        let concept = string(gap, "concept_id");
        let reopened = int(gap, "reopened_count");
        if !self.meets_resolution(&concept) {
            return false;
        }
        let now = self.now.clone();
        if let Some(gap) = self.gap_mut(gap_id) {
            set(gap, "status", "resolved");
            set(gap, "resolved_at", now.clone());
            set(gap, "updated_at", now);
        }
        self.refresh_concept(&concept);
        let mastery = self.concept_entry(&concept)["mastery"].clone();
        let rule = format!(
            "{} consecutive correct and mastery >= {}",
            num(self.course.policy.consecutive_correct),
            num(self.course.policy.min_mastery)
        );
        self.emit(
            "gap_resolved",
            json!({
                "lecture_id": lecture, "gap_id": gap_id, "concept_id": concept,
                "mastery": mastery, "rule": rule,
            }),
            &format!("resolve|{gap_id}|{reopened}"),
        );
        true
    }

    // ------------------------------------------------------------ two devices' answers

    /// Rebuilds a concept from what both devices last shared plus what each saw since,
    /// oldest first. Each observation's `seq` must rise.
    pub fn replay_concept(&mut self, concept: &str, shared: Option<&Value>, since: Vec<Value>) {
        let entries = obj(at(&mut self.state, "concept_mastery"));
        match shared {
            Some(entry) => {
                entries.insert(concept.to_string(), entry.clone());
            }
            None => {
                entries.shift_remove(concept);
            }
        }
        obj(at(&mut self.state, "mastery_replay")).shift_remove(concept);
        for observation in since {
            self.record_observation(concept, observation, false);
        }
        for gap in self.gap_ids(concept) {
            let lecture = self.state["gaps"][&gap]["first_lecture_id"]
                .as_str()
                .unwrap_or_default()
                .to_string();
            self.maybe_resolve(&gap, &lecture);
        }
        self.refresh_concept(concept);
    }

    // ------------------------------------------------------------ overlay ops

    pub fn find_op(&self, lecture: &str, op_id: &str) -> Option<&Value> {
        list(self.overlays.get(lecture)?, "ops")
            .iter()
            .find(|o| s(o, "op_id") == Some(op_id))
    }

    /// Applies `change` to an op, then bumps its overlay and budget.
    fn edit_op(&mut self, lecture: &str, op_id: &str, change: impl FnOnce(&mut Value)) {
        let Some(overlay) = self.overlays.get_mut(lecture) else {
            return;
        };
        let ops = arr(at(overlay, "ops"));
        if let Some(op) = ops.iter_mut().find(|o| s(o, "op_id") == Some(op_id)) {
            change(op);
            self.touch_overlay(lecture);
        }
    }

    fn touch_overlay(&mut self, lecture: &str) {
        let now = self.now.clone();
        let Some(overlay) = self.overlays.get_mut(lecture) else {
            return;
        };
        let revision = int(overlay, "revision") + 1;
        set(overlay, "revision", revision);
        set(overlay, "updated_at", now);
        sync_budget(self.course, overlay);
        let added = overlay["time_budget"]["added_min"].clone();
        set(
            progress_of(&mut self.state, lecture),
            "overlay_added_min",
            added,
        );
        self.dirty_overlays.insert(lecture.to_string());
        self.dirty = true;
    }

    fn set_op_status(&mut self, lecture: &str, op_id: &str, status: &str, reason: Option<&str>) {
        let now = self.now.clone();
        self.edit_op(lecture, op_id, |op| {
            set(op, "status", status);
            set(op, "updated_at", now.clone());
            if let Some(r) = reason {
                set(op, "dismissed_reason", r);
            }
            if status == "active" {
                obj(op).shift_remove("dismissed_reason");
            }
            if status == "completed" {
                set(op, "completed_at", now);
            }
        });
    }

    fn drop_review(&mut self, op_id: &str) {
        arr(at(&mut self.state, "review_queue")).retain(|r| s(r, "op_id") != Some(op_id));
    }

    fn queue_review(&mut self, op: &Value, lecture: &str) {
        let kind = string(op, "type");
        if kind != "add_warmup_review" && kind != "add_prereq_gate" {
            return;
        }
        let op_id = string(op, "op_id");
        self.drop_review(&op_id);
        let entry = json!({
            "concept_id": op["origin"]["concept_id"],
            "due_lecture_id": lecture,
            "gap_id": op["origin"]["gap_id"],
            "op_id": op_id,
            "kind": kind,
        });
        arr(at(&mut self.state, "review_queue")).push(entry);
    }

    fn link_op(&mut self, gap_id: Option<&str>, lecture: &str, op_id: &str) {
        let Some(gap) = gap_id.and_then(|id| self.gap_mut(id)) else {
            return;
        };
        if push_str_unique(at(gap, "op_ids"), op_id) {
            arr(at(gap, "op_refs")).push(json!({ "lecture_id": lecture, "op_id": op_id }));
        }
    }

    /// Op identity for de-duplication (`withSlots`).
    fn with_slots(ops: &[PlanOp], question_id: &str) -> Vec<SlottedOp> {
        ops.iter()
            .map(|op| {
                let concept = s(&op.payload, "concept_id").unwrap_or("-");
                let lecture = &op.lecture_id;
                let kind = op.op_type;
                let slot = match s(&op.payload, "quiz_id") {
                    Some(quiz) if kind == "insert_pop_question" => {
                        format!("{concept}|{lecture}|{kind}|{quiz}")
                    }
                    _ if concept != "-" => format!("{concept}|{lecture}|{kind}"),
                    _ => format!("{question_id}|{lecture}|{kind}|0"),
                };
                SlottedOp {
                    op: op.clone(),
                    slot,
                }
            })
            .collect()
    }

    fn note_ref(&mut self, question_id: &str, reference: &Value, action: &str) {
        let Some(q) = self
            .state
            .get_mut("questions")
            .and_then(|m| m.get_mut(question_id))
        else {
            return;
        };
        let refs = arr(at(q, "op_refs"));
        if let Some(hit) = refs.iter_mut().find(|r| r["op_id"] == reference["op_id"]) {
            if s(hit, "action") == Some("kept") {
                set(hit, "action", action);
            }
            return;
        }
        refs.push(json!({
            "lecture_id": reference["lecture_id"], "op_id": reference["op_id"],
            "type": reference["type"], "slot": reference["slot"], "action": action,
        }));
    }

    /// `correction` lets the same question revive what it superseded.
    fn upsert_ops(
        &mut self,
        gap_id: Option<&str>,
        question_id: &str,
        ops: Vec<SlottedOp>,
        record: &Record,
        correction: bool,
    ) -> OpResults {
        let cap = self.course.policy.overlay_cap_min;
        let source_lecture = string(&self.state["questions"][question_id], "lecture_id");
        let mut res = OpResults::default();
        for SlottedOp { op, slot } in ops {
            let lecture = op.lecture_id.clone();
            let no_checks =
                op.op_type == "add_prereq_gate" && list(&op.payload, "quiz_ids").is_empty();
            let Some(overlay) = self.overlay_mut(&lecture) else {
                continue;
            };
            if no_checks {
                continue;
            }
            let existing = list(overlay, "ops")
                .iter()
                .find(|o| s(o, "slot") == Some(&slot))
                .cloned();
            let minutes = engine::overlay_minutes(overlay);
            let next_seq = list(overlay, "ops")
                .iter()
                .map(|o| int(o, "seq"))
                .max()
                .unwrap_or(0)
                .max(0)
                + 1;
            // A withdrawal is specific to its question, not a learner preference.
            let replace = existing.as_ref().is_some_and(|e| {
                s(e, "status") == Some("dismissed")
                    && s(e, "dismissed_reason") == Some("superseded_by_tutor")
                    && (correction || s(&e["origin"], "question_id") != Some(question_id))
            });
            let mut reference = json!({
                "lecture_id": lecture, "op_id": null, "type": op.op_type, "slot": slot,
                "concept_id": s(&op.payload, "concept_id"),
            });
            if let Some(e) = existing.as_ref().filter(|_| !replace) {
                let op_id = string(e, "op_id");
                set(&mut reference, "op_id", op_id.clone());
                self.link_op(gap_id, &lecture, &op_id);
                set(&mut reference, "status", e["status"].clone());
                self.note_ref(question_id, &reference, "kept");
                res.kept.push(reference);
                continue;
            }
            let concept = s(&op.payload, "concept_id")
                .map(str::to_string)
                .or_else(|| record.concept_id.clone());
            let op_id = format!("OP-{}", sha(&format!("{slot}|{lecture}"), 10));
            set(&mut reference, "op_id", op_id.clone());
            let fits = !(op.est_min > 0 && minutes + op.est_min as f64 > cap);
            let (seq, created, generation) = match &existing {
                Some(e) => (
                    int(e, "seq"),
                    string(e, "created_at"),
                    int(e, "generation") + 1,
                ),
                None => (next_seq, self.now.clone(), 0),
            };
            let anchor = json!({ "segment_id": op.segment_id, "position": op.position });
            let origin = json!({
                "gap_id": gap_id, "question_id": question_id, "source_lecture_id": source_lecture,
                "concept_id": concept, "severity": record.severity, "stage": "local",
            });
            let next = json!({
                "op_id": op_id, "seq": seq, "created_at": created, "updated_at": self.now,
                "origin": origin, "slot": slot, "type": op.op_type, "generation": generation,
                "anchor": anchor, "status": if fits { "active" } else { "overflow" },
                "est_min": op.est_min, "payload": op.payload,
            });
            if existing.is_none() {
                let counters = at(&mut self.state, "counters");
                let n = int(counters, "next_op_seq");
                set(counters, "next_op_seq", n + 1);
            }
            if let Some(overlay) = self.overlays.get_mut(&lecture) {
                let all = arr(at(overlay, "ops"));
                match all.iter_mut().find(|o| s(o, "slot") == Some(&slot)) {
                    Some(o) => *o = next.clone(),
                    None => all.push(next.clone()),
                }
            }
            self.touch_overlay(&lecture);
            self.link_op(gap_id, &lecture, &op_id);
            if fits {
                self.queue_review(&next, &lecture);
            }
            let mut event = json!({
                "lecture_id": source_lecture, "gap_id": gap_id, "op_id": op_id,
                "target_lecture_id": lecture, "op_type": op.op_type, "est_min": op.est_min,
                "source": "local_heuristic", "anchor": next["anchor"], "title": op_title(&next),
            });
            if !fits {
                set(&mut event, "status", "overflow");
                set(&mut event, "cap_min", num(cap));
            }
            self.emit(
                "overlay_op_applied",
                event,
                &format!("apply|{op_id}|local|{question_id}"),
            );
            self.note_ref(question_id, &reference, "added");
            if fits {
                res.added.push(reference);
            } else {
                res.overflow.push(reference);
            }
        }
        res
    }

    fn dismiss_superseded(&mut self, gap: Value, question_id: &str, lecture: &str, op_id: &str) {
        let source = string(&self.state["questions"][question_id], "lecture_id");
        self.set_op_status(lecture, op_id, "dismissed", Some("superseded_by_tutor"));
        self.drop_review(op_id);
        self.emit(
            "op_dismissed",
            json!({
                "lecture_id": source, "gap_id": gap, "op_id": op_id,
                "target_lecture_id": lecture, "reason": "superseded_by_tutor",
            }),
            &format!("dismiss|{op_id}|superseded_by_tutor|{question_id}"),
        );
    }

    /// Removes a question from its gap; a gap with no evidence left goes with its ops.
    fn detach_from_gap(&mut self, question_id: &str) {
        let now = self.now.clone();
        let Some(q) = self
            .state
            .get_mut("questions")
            .and_then(|m| m.get_mut(question_id))
        else {
            return;
        };
        let gap_id = s(q, "gap_id").map(str::to_string);
        set(q, "gap_id", Value::Null);
        let Some(gap_id) = gap_id else { return };
        let Some(gap) = self.gap_mut(&gap_id) else {
            return;
        };
        arr(at(gap, "question_ids")).retain(|q| q.as_str() != Some(question_id));
        obj(at(gap, "evidence")).shift_remove(question_id);
        set(gap, "updated_at", now);
        let concept = string(gap, "concept_id");
        if !list(gap, "question_ids").is_empty() {
            let severity = gap_severity(gap);
            set(gap, "severity", severity);
        } else {
            set(gap, "status", "dismissed");
            set(gap, "dismissed_reason", "superseded_by_tutor");
            for r in list(&gap.clone(), "op_refs") {
                let (lecture, op_id) = (string(r, "lecture_id"), string(r, "op_id"));
                let live = self.find_op(&lecture, &op_id).is_some_and(|op| {
                    s(&op["origin"], "gap_id") == Some(&gap_id)
                        && matches!(s(op, "status"), Some("active" | "overflow"))
                });
                if live {
                    self.dismiss_superseded(json!(gap_id), question_id, &lecture, &op_id);
                }
            }
        }
        self.refresh_concept(&concept);
    }

    fn reopen_gap(&mut self, gap_id: &str, lecture: &str, question_id: &str) {
        let Some(gap) = self.gap_mut(gap_id) else {
            return;
        };
        set(gap, "status", "open");
        set(gap, "resolved_at", Value::Null);
        let count = int(gap, "reopened_count") + 1;
        set(gap, "reopened_count", count);
        let refs = list(gap, "op_refs").to_vec();
        for r in refs {
            let (target, op_id) = (string(&r, "lecture_id"), string(&r, "op_id"));
            let revive = self.find_op(&target, &op_id).is_some_and(|op| {
                s(op, "status") == Some("completed")
                    && REMEDIAL_TYPES.contains(&s(op, "type").unwrap_or_default())
            });
            if !revive {
                continue;
            }
            let now = self.now.clone();
            self.edit_op(&target, &op_id, |op| {
                let generation = int(op, "generation") + 1;
                set(op, "generation", generation);
                obj(op).shift_remove("completed_at");
                set(op, "status", "active");
                set(op, "updated_at", now);
            });
            if let Some(op) = self.find_op(&target, &op_id).cloned() {
                self.queue_review(&op, &target);
            }
            self.emit(
                "op_restored",
                json!({
                    "lecture_id": lecture, "gap_id": gap_id, "op_id": op_id,
                    "target_lecture_id": target, "reason": "recurrence",
                }),
                &format!("restore|{op_id}|{question_id}"),
            );
        }
    }

    /// One gap record per concept: created, advanced or reopened.
    fn attach_to_gap(&mut self, question_id: &str, record: &Record) -> Option<String> {
        let concept = record.concept_id.clone()?;
        let now = self.now.clone();
        let q = self.state["questions"][question_id].clone();
        let lecture = string(&q, "lecture_id");
        let existing = entries(&self.state, "gaps")
            .find(|(_, g)| {
                s(g, "concept_id") == Some(&concept) && s(g, "status") != Some("dismissed")
            })
            .map(|(id, _)| id.clone());
        let gap_id = match existing {
            Some(id) => id,
            None => {
                let id = format!("G-{}", sha(&format!("{concept}|{question_id}"), 10));
                let gap = json!({
                    "gap_id": id, "concept_id": concept, "status": "open",
                    "severity": record.severity, "first_lecture_id": lecture,
                    "first_segment_id": q["context"]["segment_id"], "question_ids": [],
                    "op_ids": [], "op_refs": [], "evidence": {}, "opened_at": now,
                    "updated_at": now, "resolved_at": null, "reopened_count": 0,
                });
                set(at(&mut self.state, "gaps"), &id, gap);
                let counters = at(&mut self.state, "counters");
                let n = int(counters, "next_gap_seq");
                set(counters, "next_gap_seq", n + 1);
                id
            }
        };
        let gap = self.gap_mut(&gap_id)?;
        if push_str_unique(at(gap, "question_ids"), question_id)
            && s(gap, "status") == Some("resolved")
        {
            self.reopen_gap(&gap_id, &lecture, question_id);
        }
        let mut evidence = json!({
            "stage": "local", "lecture_id": lecture, "segment_id": q["context"]["segment_id"],
        });
        if let Value::Object(fields) = record.to_json() {
            obj(&mut evidence).extend(fields);
        }
        let gap = self.gap_mut(&gap_id)?;
        set(at(gap, "evidence"), question_id, evidence);
        let severity = gap_severity(gap);
        set(gap, "severity", severity);
        set(gap, "updated_at", now);
        if let Some(q) = self
            .state
            .get_mut("questions")
            .and_then(|m| m.get_mut(question_id))
        {
            set(q, "gap_id", gap_id.clone());
        }
        self.refresh_concept(&concept);
        Some(gap_id)
    }

    /// `applyClassification`. `correction` marks the learner re-choosing the concept, which
    /// behaves like the plugin's second stage: replace the evidence and retire what no
    /// longer applies.
    fn apply_classification(
        &mut self,
        question_id: &str,
        record: &Record,
        ops: &[PlanOp],
        count_evidence: bool,
        correction: bool,
    ) -> Applied {
        let cid = record.concept_id.clone();
        let q = self.state["questions"][question_id].clone();
        let previous = s(&q["evidence"], "concept_id").map(str::to_string);
        let was_eligible = cid.as_deref().is_some_and(|c| {
            self.state["concept_mastery"].get(c).is_some() && self.meets_resolution(c)
        });
        let want = count_evidence
            && cid.is_some()
            && record.relation != "taught"
            && record.relation != "future";
        let seq =
            f(&q, "observation_seq").unwrap_or_else(|| (int(&self.state, "version") + 1) as f64);
        let observation = json!({
            "question_id": question_id, "seq": num(seq), "at": q["asked_at"],
            "target": 0, "weight": num(record.probe_weight),
        });
        if let Some(previous) = &previous {
            if !want || Some(previous) != cid.as_ref() {
                self.record_observation(previous, observation.clone(), true);
                if let Some(q) = self
                    .state
                    .get_mut("questions")
                    .and_then(|m| m.get_mut(question_id))
                {
                    set(q, "evidence", Value::Null);
                }
            }
        }
        if let (true, Some(cid)) = (want, cid.as_deref()) {
            self.record_observation(cid, observation, false);
        }

        let is_gap = engine::is_gap_severity(&record.severity);
        let prior = s(&self.state["questions"][question_id], "gap_id").map(str::to_string);
        if let Some(prior) = prior {
            let same = self.state["gaps"]
                .get(&prior)
                .and_then(|g| s(g, "concept_id"))
                == cid.as_deref();
            if !is_gap || !same {
                self.detach_from_gap(question_id);
            }
        }
        let gap_id = if is_gap {
            self.attach_to_gap(question_id, record)
        } else {
            None
        };

        if correction {
            for concept in [previous.as_deref(), cid.as_deref()].into_iter().flatten() {
                for id in self.gap_ids(concept) {
                    let resolved = s(&self.state["gaps"][&id], "status") == Some("resolved");
                    if resolved
                        && was_eligible
                        && gap_id.as_ref() == Some(&id)
                        && !self.meets_resolution(concept)
                    {
                        let lecture = string(&q, "lecture_id");
                        self.reopen_gap(&id, &lecture, question_id);
                        self.refresh_concept(concept);
                    } else {
                        let lecture = string(&q, "lecture_id");
                        self.maybe_resolve(&id, &lecture);
                    }
                }
            }
        }

        let slotted = Self::with_slots(ops, question_id);
        let wanted: BTreeSet<&str> = slotted.iter().map(|o| o.slot.as_str()).collect();
        // Retire what this question added before and no longer warrants, unless another
        // question still relies on the gap.
        let refs = list(&self.state["questions"][question_id], "op_refs").to_vec();
        for r in refs {
            if s(&r, "action") != Some("added") || wanted.contains(s(&r, "slot").unwrap_or("")) {
                continue;
            }
            let (lecture, op_id) = (string(&r, "lecture_id"), string(&r, "op_id"));
            let Some(op) = self.find_op(&lecture, &op_id) else {
                continue;
            };
            if !matches!(s(op, "status"), Some("active" | "overflow")) {
                continue;
            }
            let gap = op["origin"]["gap_id"].clone();
            let shared = gap
                .as_str()
                .and_then(|id| self.state["gaps"].get(id))
                .is_some_and(|g| {
                    s(g, "status") != Some("dismissed")
                        && list(g, "question_ids")
                            .iter()
                            .any(|q| q.as_str() != Some(question_id))
                });
            if !shared {
                self.dismiss_superseded(gap, question_id, &lecture, &op_id);
            }
        }
        let res = self.upsert_ops(gap_id.as_deref(), question_id, slotted, record, correction);
        Applied { gap_id, res }
    }

    // ------------------------------------------------------------ questions

    fn mastery_after(&mut self, concept: Option<&str>) -> Value {
        let mut out = Map::new();
        if let Some(c) = concept {
            out.insert(c.to_string(), self.concept_entry(c)["mastery"].clone());
        }
        Value::Object(out)
    }

    fn emit_classified(&mut self, event_type: &str, mut fields: Value, record: &Record, key: &str) {
        set(
            &mut fields,
            "mastery_after",
            self.mastery_after(record.concept_id.as_deref()),
        );
        let map = obj(&mut fields);
        if let Value::Object(record) = record.to_json() {
            for (k, v) in record {
                let k = if k == "concept_id" {
                    "primary_concept_id".to_string()
                } else {
                    k
                };
                map.insert(k, v);
            }
        }
        self.emit(event_type, fields, key);
    }

    /// `askQuestion` inside the transaction: stores the question and applies Stage 1.
    pub fn ask(&mut self, question: Value, analysis: &Analysis) {
        let qid = string(&question, "question_id");
        let lecture = string(&question, "lecture_id");
        let request = string(&question, "request_id");
        let segment = question["context"]["segment_id"].clone();
        let context = question["context"].clone();
        set(at(&mut self.state, "questions"), &qid, question.clone());
        set(at(&mut self.state, "requests"), &request, qid.clone());
        let counters = at(&mut self.state, "counters");
        let n = int(counters, "next_question_seq");
        set(counters, "next_question_seq", n + 1);
        if self.state["current"]["lecture_id"].is_null() {
            set(&mut self.state, "current", context.clone());
        }
        let progress = progress_of(&mut self.state, &lecture);
        if s(progress, "status") == Some("not_started") {
            set(progress, "status", "in_progress");
        }
        let record = &analysis.record;
        self.emit(
            "question_asked",
            json!({
                "lecture_id": lecture, "question_id": qid, "segment_id": segment,
                "media_id": context["media_id"], "media_time_s": context["media_time_s"],
                "question_text": question["question_text"],
                "objective_id": question["objective"]["objective_id"].clone(),
                "probe": analysis.probe, "t_lec": num(record.t_lec),
                "primary_concept_id": record.concept_id, "relation": record.relation,
                "contrast_delta": opt_num(record.contrast_delta), "severity": record.severity,
            }),
            &format!("ask|{qid}"),
        );
        self.apply_local_analysis(&qid, analysis);
    }

    fn apply_local_analysis(&mut self, qid: &str, analysis: &Analysis) {
        let seq = int(&self.state, "version") + 1;
        let primary = analysis.candidates.first();
        let record = &analysis.record;
        let candidates: Vec<Value> = analysis
            .candidates
            .iter()
            .take(5)
            .map(|c| {
                json!({
                    "concept_id": c.hit.concept_id, "title": c.title, "t_q": opt_num(c.record.t_q),
                    "relation": c.record.relation, "contrast_delta": opt_num(c.record.contrast_delta),
                    "severity": c.record.severity, "gap_score": num(c.record.gap_score),
                    "confidence": num(c.hit.confidence), "matched": c.hit.matched,
                })
            })
            .collect();
        let local = json!({
            "probe": analysis.probe, "clear": analysis.clear, "actionable": analysis.actionable,
            "record": record.to_json(), "title": primary.map(|p| &p.title),
            "confidence": primary.map(|p| num(p.hit.confidence)),
            "matched": primary.map(|p| &p.hit.matched), "candidates": candidates,
            "frontier_concept_ids": analysis.plan.frontier, "gap_id": null, "summary": "",
        });
        if let Some(q) = self.state.get_mut("questions").and_then(|m| m.get_mut(qid)) {
            set(q, "observation_seq", seq);
            set(q, "local", local);
        }
        self.dirty = true;
        if !analysis.clear || primary.is_none() {
            return;
        }
        let ops: &[PlanOp] = if analysis.actionable {
            &analysis.plan.ops
        } else {
            &[]
        };
        let applied = self.apply_classification(qid, record, ops, true, false);
        let res = applied.res;
        let q = self.state["questions"][qid].clone();
        if let Some(gap_id) = &applied.gap_id {
            if let Some(q) = self.state.get_mut("questions").and_then(|m| m.get_mut(qid)) {
                set(at(q, "local"), "gap_id", gap_id.clone());
            }
            let detected: Vec<Value> = analysis
                .candidates
                .iter()
                .take(5)
                .map(|c| {
                    json!({
                        "concept_id": c.hit.concept_id, "probe": analysis.probe,
                        "confidence": num(c.hit.confidence),
                    })
                })
                .collect();
            let op_ids = OpResults::ids(&[res.added, res.kept, res.overflow]);
            self.emit_classified(
                "gap_detected",
                json!({
                    "lecture_id": q["lecture_id"], "question_id": qid, "gap_id": gap_id,
                    "source": "local_heuristic", "segment_id": q["context"]["segment_id"],
                    "detected_concepts": detected,
                    "frontier_concept_ids": analysis.plan.frontier, "op_ids": op_ids,
                }),
                record,
                &format!(
                    "gap|{qid}|{}|local",
                    record.concept_id.as_deref().unwrap_or("null")
                ),
            );
        }
    }

    /// R9.6: the learner names the concept; replace this question's evidence and plan.
    pub fn choose_concept(&mut self, qid: &str, concept: &str) {
        let q = self.state["questions"][qid].clone();
        let lecture = string(&q, "lecture_id");
        let segment = q["context"]["segment_id"].as_str().map(str::to_string);
        let probe = string(&q["local"], "probe");
        let probe = crate::policy::probe_name(&probe).unwrap_or(self.course.policy.default_probe);
        let mastery = self.mastery_before_question(&q, concept);
        let record = engine::classify(
            self.course,
            &lecture,
            segment.as_deref(),
            Some(concept),
            probe,
            mastery,
        );
        let plan = engine::plan_ops(self.course, &lecture, segment.as_deref(), &record, &|c| {
            if c == concept {
                mastery
            } else {
                evidence_mastery(&self.state, c)
            }
        });
        let applied = self.apply_classification(qid, &record, &plan.ops, true, true);
        let title = self.course.graph.get(concept).map(|c| c.title.clone());
        if let Some(q) = self.state.get_mut("questions").and_then(|m| m.get_mut(qid)) {
            let local = at(q, "local");
            set(local, "record", record.to_json());
            set(local, "title", title);
            set(local, "clear", true);
            set(local, "actionable", !plan.ops.is_empty());
            set(local, "confidence", 1);
            set(local, "matched", Value::Null);
            set(local, "frontier_concept_ids", plan.frontier.clone());
            set(local, "gap_id", applied.gap_id.clone());
        }
        let seq = int(&self.state, "version") + 1;
        let op_ids: Vec<Value> = list(&self.state["questions"][qid], "op_refs")
            .iter()
            .map(|r| r["op_id"].clone())
            .collect();
        let mut fields = json!({
            "lecture_id": lecture, "question_id": qid, "source": "local_heuristic",
            "op_ids": op_ids, "frontier_concept_ids": plan.frontier,
        });
        if let Some(gap) = &applied.gap_id {
            set(&mut fields, "gap_id", gap.clone());
        }
        self.emit_classified(
            "gap_revised",
            fields,
            &record,
            &format!("revise|{qid}|{concept}|{seq}"),
        );
    }

    /// A missed diagnostic or gate check: a definitional question at that position.
    fn open_gap_from_miss(
        &mut self,
        lecture: &str,
        op: &Value,
        concept: &str,
        mastery_before: Option<f64>,
        trigger: &str,
        prompt: &str,
    ) -> Option<String> {
        let segment = op["anchor"]["segment_id"].as_str().map(str::to_string);
        let record = engine::classify(
            self.course,
            lecture,
            segment.as_deref(),
            Some(concept),
            "definitional",
            mastery_before,
        );
        let id = format!(
            "D-{}",
            sha(&format!("{}|{concept}", op_quiz_key(op, None)), 10)
        );
        if self.state["questions"].get(&id).is_none() {
            let question = json!({
                "question_id": id, "kind": trigger, "lecture_id": lecture,
                "context": { "lecture_id": lecture, "segment_id": segment, "media_id": null, "media_time_s": null },
                "pin": { "segment_id": segment }, "question_text": prompt, "objective": null,
                "asked_at": self.now, "status": "reconciled", "local": null, "tutor": null,
                "evidence": null, "gap_id": null, "op_refs": [], "source_op_id": op["op_id"],
            });
            set(at(&mut self.state, "questions"), &id, question);
        }
        let plan = engine::plan_ops(self.course, lecture, segment.as_deref(), &record, &|c| {
            evidence_mastery(&self.state, c)
        });
        // The wrong answer already moved mastery; do not count it twice.
        let applied = self.apply_classification(&id, &record, &plan.ops, false, false);
        let title = self.course.graph.get(concept).map(|c| c.title.clone());
        let local = json!({
            "probe": "definitional", "clear": true, "actionable": !plan.ops.is_empty(),
            "record": record.to_json(), "title": title, "confidence": 1, "matched": null,
            "candidates": [], "frontier_concept_ids": plan.frontier, "gap_id": applied.gap_id,
            "summary": "",
        });
        if let Some(q) = self.state.get_mut("questions").and_then(|m| m.get_mut(&id)) {
            set(q, "local", local);
        }
        let gap_id = applied.gap_id?;
        let res = applied.res;
        let op_ids = OpResults::ids(&[res.added, res.kept, res.overflow]);
        self.emit_classified(
            "gap_detected",
            json!({
                "lecture_id": lecture, "question_id": id, "gap_id": gap_id,
                "source": "local_heuristic", "trigger": trigger, "segment_id": segment,
                "frontier_concept_ids": plan.frontier, "op_ids": op_ids,
            }),
            &record,
            &format!("gap|{id}|{concept}|local"),
        );
        Some(gap_id)
    }

    // ------------------------------------------------------------ answering

    fn home_lecture(&self, concept: &str) -> Option<String> {
        let i = self.course.first_taught(concept).unwrap_or(0);
        self.course.lecture_ids.get(i).cloned()
    }

    /// `resolveQuiz`: a base quiz, an injected pop question, or a check inside a
    /// warm-up or gate.
    fn resolve_quiz(
        &mut self,
        lecture: &str,
        quiz_id: &str,
        op_id: Option<&str>,
    ) -> Option<Resolved> {
        if op_id.is_none() {
            if let Some(q) = self.course.lecture(lecture).and_then(|l| l.quiz(quiz_id)) {
                return Some(Resolved {
                    key: q.key.clone(),
                    concept_ids: q.concept_ids.clone(),
                    record_id: quiz_id.to_string(),
                    op_id: None,
                    rq_id: None,
                    fsrs_tracked: false,
                });
            }
        }
        let wanted = op_id.unwrap_or(quiz_id);
        let op = self
            .overlays
            .get(lecture)
            .into_iter()
            .flat_map(|o| list(o, "ops"))
            .find(|o| {
                s(o, "op_id") == Some(wanted)
                    && matches!(s(o, "status"), Some("active" | "completed"))
            });
        let Some(op) = op else {
            if op_id.is_some() {
                return None;
            }
            // A tracked remedial card may be reviewed without its op.
            let (concept, question) = self.course.graph.remedial(quiz_id)?;
            let home = self.home_lecture(&concept.concept_id);
            let tracked = entries(&self.state, "fsrs_cards").any(|(_, c)| {
                s(c, "quiz_id") == Some(quiz_id)
                    && match s(c, "lecture_id").filter(|l| !l.is_empty()) {
                        Some(l) => l == lecture,
                        None => home.as_deref() == Some(lecture),
                    }
            });
            return tracked.then(|| Resolved {
                key: question.clone(),
                concept_ids: vec![concept.concept_id.clone()],
                record_id: format!("fsrs:{quiz_id}"),
                op_id: None,
                rq_id: Some(quiz_id.to_string()),
                fsrs_tracked: true,
            });
        };
        let kind = s(op, "type").unwrap_or_default();
        if kind == "insert_pop_question" {
            let p = &op["payload"];
            return Some(Resolved {
                key: payload_question(p)?,
                concept_ids: s(p, "concept_id").map(str::to_string).into_iter().collect(),
                record_id: op_quiz_key(op, None),
                op_id: Some(string(op, "op_id")),
                rq_id: s(p, "quiz_id").map(str::to_string),
                fsrs_tracked: false,
            });
        }
        let embedded = matches!(kind, "add_warmup_review" | "add_prereq_gate")
            && strs(&op["payload"], "quiz_ids")
                .iter()
                .any(|q| q == quiz_id);
        if !embedded {
            return None;
        }
        let (concept, question) = self.course.graph.remedial(quiz_id)?;
        Some(Resolved {
            key: question.clone(),
            concept_ids: vec![concept.concept_id.clone()],
            record_id: op_quiz_key(op, Some(quiz_id)),
            op_id: Some(string(op, "op_id")),
            rq_id: Some(quiz_id.to_string()),
            fsrs_tracked: false,
        })
    }

    /// `applyQuizAnswer`. The plugin's per-window retry limit is not enforced.
    pub fn answer(&mut self, a: &Answer) -> Result<AnswerOutcome> {
        let hit = self
            .resolve_quiz(a.lecture_id, a.quiz_id, a.op_id)
            .ok_or_else(|| err(ErrorKind::NotFound, "unknown quiz"))?;
        if hit.key.numeric || a.answer_index as usize >= hit.key.choices.len() {
            return Err(invalid("invalid answer"));
        }
        let lecture = a.lecture_id;
        let correct = a.answer_index as usize == hit.key.answer_index;
        let now = self.now.clone();

        let progress = progress_of(&mut self.state, lecture);
        if s(progress, "status") == Some("not_started") {
            set(progress, "status", "in_progress");
        }
        let prior = progress["quizzes"]
            .get(&hit.record_id)
            .cloned()
            .unwrap_or_else(|| json!({ "attempts": 0, "correct": false, "first_try": null }));

        let mut concepts: Vec<String> = Vec::new();
        for c in &hit.concept_ids {
            if self.course.graph.has(c) && !concepts.contains(c) {
                concepts.push(c.clone());
            }
        }
        let quiz_id = hit.rq_id.clone().unwrap_or_else(|| a.quiz_id.to_string());
        let card_id = fsrs::card_id(
            concepts.first().map(String::as_str),
            Some(&quiz_id),
            Some(lecture),
        );
        self.migrate_card(
            concepts.first().map(String::as_str),
            &quiz_id,
            lecture,
            &card_id,
        );
        let card = self.state["fsrs_cards"].get(&card_id).cloned();
        let card_due = card.as_ref().is_some_and(|c| fsrs::is_due(c, self.now_ms));
        // A solved question counts again only when its card is due.
        let counted = if hit.fsrs_tracked {
            card_due
        } else {
            !flag(&prior, "correct") || card_due
        };

        let mut rec = prior.clone();
        let first_attempt = int(&rec, "attempts") == 0;
        let window = s(&rec, "window_started_at").and_then(parse_iso);
        let expired = card_due || window.is_none_or(|w| self.now_ms - w >= QUIZ_WINDOW_MS);
        let (tries, wrong) = if expired {
            (0, 0)
        } else {
            (int(&rec, "window_attempts"), int(&rec, "window_wrong"))
        };
        let attempts = int(&rec, "attempts") + 1;
        set(&mut rec, "attempts", attempts);
        if expired {
            set(&mut rec, "window_started_at", now.clone());
        }
        set(&mut rec, "window_attempts", tries + 1);
        set(&mut rec, "window_wrong", wrong + i64::from(!correct));
        set(&mut rec, "last_answer_index", a.answer_index);
        set(&mut rec, "last_answer", a.answer_index);
        set(&mut rec, "last_correct", correct);
        set(&mut rec, "answered_at", now.clone());
        match a.confidence {
            Some(c) => set(&mut rec, "last_confidence", c),
            // Unlike the plugin, a verdict never shows an earlier answer's confidence.
            None => {
                obj(&mut rec).shift_remove("last_confidence");
            }
        }
        if let Some(r) = a.reasoning.filter(|r| !r.is_empty()) {
            set(&mut rec, "last_reasoning_md", r);
        }
        if correct && !flag(&rec, "correct") {
            set(&mut rec, "correct", true);
            set(&mut rec, "first_try", first_attempt);
        }
        set(
            at(progress_of(&mut self.state, lecture), "quizzes"),
            &hit.record_id,
            rec,
        );

        let policy = self.course.policy.clone();
        let alpha = a
            .confidence
            .map(|c| engine::confidence_adjusted_alpha(policy.alpha, correct, Some(c)));
        let miss = !correct && a.confidence == Some("high");
        let mut before: BTreeMap<String, Option<f64>> = BTreeMap::new();
        let mut after = Map::new();
        if counted {
            for cid in &concepts {
                before.insert(cid.clone(), evidence_mastery(&self.state, cid));
                let seq = int(&self.state, "version") + 1;
                let mut observation = json!({
                    "seq": seq, "at": now, "target": i32::from(correct), "weight": 1,
                });
                if let Some(alpha) = alpha {
                    set(&mut observation, "alpha", num(alpha));
                }
                self.record_observation(cid, observation, false);
                after.insert(cid.clone(), self.concept_entry(cid)["mastery"].clone());
                for id in self.gap_ids(cid) {
                    if let Some(gap) = self.gap_mut(&id) {
                        if s(gap, "status") == Some("open") {
                            set(gap, "status", "remediating");
                            set(gap, "updated_at", now.clone());
                        }
                    }
                }
                self.refresh_concept(cid);
            }
        }

        let card = match card {
            Some(c) if !counted => c,
            existing => {
                let existing = existing.unwrap_or_else(|| {
                    fsrs::new_card(
                        &card_id,
                        concepts.first().map(String::as_str),
                        Some(&quiz_id),
                        Some(lecture),
                    )
                });
                let rating = fsrs::rating_from_outcome(correct, a.confidence);
                let updated = fsrs::review_card(&existing, rating, self.now_ms);
                set(at(&mut self.state, "fsrs_cards"), &card_id, updated.clone());
                updated
            }
        };

        let op = hit
            .op_id
            .as_deref()
            .and_then(|id| self.find_op(lecture, id))
            .cloned();
        if let Some(op) = op.as_ref().filter(|o| s(o, "status") == Some("active")) {
            let op_id = string(op, "op_id");
            if s(op, "type") == Some("insert_pop_question") {
                if correct {
                    self.set_op_status(lecture, &op_id, "completed", None);
                }
            } else {
                // A warm-up or gate completes once enough of its checks are right.
                let ids = strs(&op["payload"], "quiz_ids");
                let quizzes = &self::progress(&self.state, lecture)["quizzes"];
                let right = ids
                    .iter()
                    .filter(|id| {
                        quizzes
                            .get(op_quiz_key(op, Some(id)))
                            .is_some_and(|r| flag(r, "correct"))
                    })
                    .count();
                let need =
                    f(&op["payload"]["pass_rule"], "min_correct").map_or(ids.len(), |n| n as usize);
                if !ids.is_empty() && right >= need {
                    self.set_op_status(lecture, &op_id, "completed", None);
                    self.drop_review(&op_id);
                    let revision = self.overlays.get(lecture).map_or(0, |o| int(o, "revision"));
                    self.emit(
                        "op_completed",
                        json!({
                            "lecture_id": lecture, "gap_id": op["origin"]["gap_id"], "op_id": op_id,
                            "target_lecture_id": lecture, "evidence": "checks_passed",
                        }),
                        &format!("complete|{op_id}|{revision}"),
                    );
                }
            }
        }

        let mut event = json!({
            "lecture_id": lecture,
            "gap_id": op.as_ref().map(|o| o["origin"]["gap_id"].clone()),
        });
        if let Some(op) = &op {
            set(&mut event, "op_id", op["op_id"].clone());
        }
        obj(&mut event).extend(
            [
                ("quiz_id", json!(quiz_id)),
                ("attempt_id", json!(a.attempt_id)),
                ("correct", json!(correct)),
                ("attempts", json!(attempts)),
                ("counted", json!(counted)),
                ("answer_index", json!(a.answer_index)),
                ("concept_ids", json!(concepts)),
                ("mastery_after", Value::Object(after)),
            ]
            .map(|(k, v)| (k.to_string(), v)),
        );
        if let Some(c) = a.confidence {
            set(&mut event, "confidence", c);
        }
        if let Some(r) = a.reasoning.filter(|r| !r.is_empty()) {
            set(&mut event, "reasoning_md", r);
        }
        if miss {
            set(&mut event, "high_confidence_misconception", true);
        }
        self.emit("quiz_answered", event, &format!("quiz|{}", a.attempt_id));

        let mut resolved = Vec::new();
        let mut opened: Vec<String> = Vec::new();
        if counted && correct {
            for cid in &concepts {
                for id in self.gap_ids(cid) {
                    if self.maybe_resolve(&id, lecture) {
                        resolved.push(cid.clone());
                    }
                }
            }
        }
        if let (true, false, Some(op), Some(cid)) = (counted, correct, &op, concepts.first()) {
            let kind = s(op, "type").unwrap_or_default();
            let diagnostic = kind == "insert_pop_question" && flag(&op["payload"], "diagnostic");
            if diagnostic || matches!(kind, "add_prereq_gate" | "add_warmup_review") {
                let prompt = s(&op["payload"], "prompt")
                    .or_else(|| s(&op["payload"], "title"))
                    .unwrap_or("Check question")
                    .to_string();
                let trigger = if diagnostic {
                    "diagnostic_miss"
                } else {
                    "review_miss"
                };
                let mastery = before.get(cid).copied().flatten();
                if self
                    .open_gap_from_miss(lecture, op, cid, mastery, trigger, &prompt)
                    .is_some()
                {
                    opened.push(cid.clone());
                }
            }
        }
        if counted && !correct && card_due {
            for cid in &concepts {
                for id in self.gap_ids(cid) {
                    let resolved_gap = s(&self.state["gaps"][&id], "status") == Some("resolved");
                    if resolved_gap && !opened.contains(cid) {
                        self.reopen_gap(&id, lecture, &format!("FSRS-{}", a.attempt_id));
                        if let Some(gap) = self.gap_mut(&id) {
                            set(gap, "updated_at", now.clone());
                        }
                        self.refresh_concept(cid);
                        opened.push(cid.clone());
                    }
                }
            }
        }
        Ok(AnswerOutcome {
            correct,
            answer_index: a.answer_index,
            correct_index: hit.key.answer_index as u32,
            explanation: hit.key.explanation,
            high_confidence_miss: miss,
            concept_ids: concepts,
            closed_gaps: resolved,
            opened_gaps: opened,
            next_due_at: s(&card, "due_at").map(str::to_string),
        })
    }

    /// Cards created before ids were prefixed with the lecture (`findOrMigrateFsrsCard`).
    fn migrate_card(&mut self, concept: Option<&str>, quiz: &str, lecture: &str, card_id: &str) {
        if self.state["fsrs_cards"].get(card_id).is_some() {
            return;
        }
        let legacy = fsrs::card_id(concept, Some(quiz), None);
        let Some(card) = self.state["fsrs_cards"].get(&legacy) else {
            return;
        };
        if legacy != card_id && s(card, "lecture_id").is_none_or(|l| l == lecture) {
            let cards = obj(at(&mut self.state, "fsrs_cards"));
            if let Some(mut card) = cards.shift_remove(&legacy) {
                set(&mut card, "card_id", card_id);
                set(&mut card, "lecture_id", lecture);
                cards.insert(card_id.to_string(), card);
            }
        }
    }

    // ------------------------------------------------------------ learner actions

    /// `setOpStatus`: dismiss, restore or complete. Repeats do nothing.
    pub fn op_action(&mut self, lecture: &str, op_id: &str, action: OpAction) -> Result<()> {
        let op = self
            .find_op(lecture, op_id)
            .cloned()
            .ok_or_else(|| err(ErrorKind::NotFound, "unknown op"))?;
        let gap_id = s(&op["origin"], "gap_id").map(str::to_string);
        let status = s(&op, "status").unwrap_or_default();
        let base = json!({
            "lecture_id": op["origin"]["source_lecture_id"], "gap_id": gap_id,
            "op_id": op_id, "target_lecture_id": lecture,
        });
        let revision = |d: &Draft| d.overlays.get(lecture).map_or(0, |o| int(o, "revision"));
        let mut event = base;
        match action {
            OpAction::Dismiss => {
                if status == "dismissed" {
                    return Ok(());
                }
                if !matches!(status, "active" | "overflow" | "orphaned") {
                    return Err(invalid("op is not active"));
                }
                self.set_op_status(lecture, op_id, "dismissed", Some("learner"));
                self.drop_review(op_id);
                set(&mut event, "reason", "learner");
                let key = format!("dismiss|{op_id}|{}", revision(self));
                self.emit("op_dismissed", event, &key);
            }
            OpAction::Restore => {
                if status == "active" {
                    return Ok(());
                }
                if !matches!(status, "dismissed" | "overflow") {
                    return Err(invalid("op is not dismissed"));
                }
                let est = f(&op, "est_min").unwrap_or(0.0);
                let minutes = self
                    .overlays
                    .get(lecture)
                    .map_or(0.0, engine::overlay_minutes);
                if est > 0.0 && minutes + est > self.course.policy.overlay_cap_min {
                    return Err(err(
                        ErrorKind::CapReached,
                        "lecture is at its extra minutes",
                    ));
                }
                self.set_op_status(lecture, op_id, "active", None);
                self.queue_review(&op, lecture);
                set(&mut event, "reason", "learner");
                let key = format!("restore|{op_id}|{}", revision(self));
                self.emit("op_restored", event, &key);
            }
            OpAction::Complete => {
                if status == "completed" {
                    return Ok(());
                }
                if status != "active" {
                    return Err(invalid("op is not active"));
                }
                if matches!(
                    s(&op, "type"),
                    Some("insert_pop_question" | "add_prereq_gate")
                ) {
                    return Err(invalid("answer required"));
                }
                self.set_op_status(lecture, op_id, "completed", None);
                self.drop_review(op_id);
                let open = gap_id.as_deref().and_then(|id| {
                    let gap = self.state["gaps"].get(id)?;
                    (s(gap, "status") == Some("open")).then(|| string(gap, "concept_id"))
                });
                if let (Some(concept), Some(id)) = (open, gap_id.as_deref()) {
                    if let Some(gap) = self.gap_mut(id) {
                        set(gap, "status", "remediating");
                    }
                    self.refresh_concept(&concept);
                }
                // Reading a bridge is never mastery evidence.
                set(&mut event, "evidence", "self_report");
                let key = format!("complete|{op_id}|{}", revision(self));
                self.emit("op_completed", event, &key);
            }
        }
        let now = self.now.clone();
        if let Some(gap) = gap_id.as_deref().and_then(|id| self.gap_mut(id)) {
            set(gap, "updated_at", now);
        }
        Ok(())
    }

    /// "Not needed" on a suggested review: every pending op of the gap, then the gap.
    pub fn dismiss_gap(&mut self, gap_id: &str) -> Result<()> {
        let gap = self.state["gaps"]
            .get(gap_id)
            .cloned()
            .ok_or_else(|| err(ErrorKind::NotFound, "unknown gap"))?;
        if s(&gap, "status") == Some("dismissed") {
            return Ok(());
        }
        for r in list(&gap, "op_refs") {
            let (lecture, op_id) = (string(r, "lecture_id"), string(r, "op_id"));
            let pending = self.find_op(&lecture, &op_id).is_some_and(|op| {
                matches!(s(op, "status"), Some("active" | "overflow" | "orphaned"))
            });
            if pending {
                self.op_action(&lecture, &op_id, OpAction::Dismiss)?;
            }
        }
        let now = self.now.clone();
        let concept = string(&gap, "concept_id");
        if let Some(gap) = self.gap_mut(gap_id) {
            set(gap, "status", "dismissed");
            set(gap, "dismissed_reason", "learner");
            set(gap, "updated_at", now);
        }
        self.refresh_concept(&concept);
        self.dirty = true;
        Ok(())
    }

    /// Marks a base step done or not, keeping the lecture status in step.
    pub fn set_done(&mut self, lecture: &Lecture, segment: &str, done: bool) {
        let id = &lecture.lecture_id;
        let mut set_now = segments_done(&self.state, id);
        let changed = if done {
            set_now.insert(segment.to_string())
        } else {
            set_now.remove(segment)
        };
        if !changed {
            return;
        }
        let ordered: Vec<&String> = lecture
            .segments
            .iter()
            .map(|s| &s.segment_id)
            .filter(|s| set_now.contains(*s))
            .collect();
        let all = ordered.len() == lecture.segments.len() && !lecture.segments.is_empty();
        let progress = progress_of(&mut self.state, id);
        set(progress, "segments_done", json!(ordered));
        set(
            progress,
            "status",
            if all { "completed" } else { "in_progress" },
        );
        self.dirty = true;
    }

    pub fn set_exercise(&mut self, lecture: &str, exercise: &str, status: &str) {
        let version = int(&self.state, "version");
        let now = self.now.clone();
        let progress = progress_of(&mut self.state, lecture);
        if s(progress, "status") == Some("not_started") {
            set(progress, "status", "in_progress");
        }
        set(
            at(progress, "exercises"),
            exercise,
            json!({ "status": status, "evidence": "self_report", "updated_at": now }),
        );
        self.emit(
            "exercise_updated",
            json!({
                "lecture_id": lecture, "exercise_id": exercise, "status": status,
                "evidence": "self_report",
            }),
            &format!("exercise|{lecture}|{exercise}|{status}|{version}"),
        );
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OpAction {
    Dismiss,
    Restore,
    Complete,
}

/// A pop question stored in an op payload.
pub fn payload_question(p: &Value) -> Option<PopQuestion> {
    let numeric = s(p, "type") == Some("numeric");
    let choices = strs(p, "choices");
    let answer_index = p["answer_index"].as_u64().unwrap_or(u64::MAX) as usize;
    if !numeric && answer_index >= choices.len() {
        return None;
    }
    Some(PopQuestion {
        quiz_id: string(p, "quiz_id"),
        numeric,
        prompt: string(p, "prompt"),
        explanation: string(p, "explanation"),
        choices,
        answer_index,
        answer: f(p, "answer").unwrap_or(0.0),
        tolerance: f(p, "tolerance").unwrap_or(0.0),
    })
}

fn gap_severity(gap: &Value) -> String {
    let mut best = "on_level";
    for (_, e) in entries(gap, "evidence") {
        let sev = s(e, "severity").unwrap_or_default();
        if engine::severity_rank(sev) > engine::severity_rank(best) {
            best = sev;
        }
    }
    best.to_string()
}

pub fn op_title(op: &Value) -> String {
    let p = &op["payload"];
    ["title", "prompt", "note_md", "reason_md"]
        .iter()
        .find_map(|k| s(p, k).filter(|v| !v.is_empty()))
        .or_else(|| s(op, "type"))
        .unwrap_or_default()
        .to_string()
}
