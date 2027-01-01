//! The files only this app knows how to merge, when both sides changed one: the course's
//! records (state, journal, overlays), conversations, older notes and paper records. The
//! course's mastery and review cards are rebuilt by replaying both devices' answers, oldest
//! first, with the app's own engine (R31.8).

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::sync::Arc;

use learning_studio_core::sync::{Conflict, Tree};
use serde_json::{json, Map, Value};

use crate::app::Installed;
use crate::engine;
use crate::fsrs;
use crate::reducer::{self, Draft};
use crate::util::{f, flag, list, num, parse_iso, s, set, sha, strs};

pub(super) struct Merger {
    /// The installed courses of the series this device has records of.
    pub courses: HashMap<String, Arc<Installed>>,
    pub now_ms: i64,
    /// Titles of older notes of which both texts were kept.
    pub kept_notes: Vec<String>,
}

fn json_of(tree: &Tree, path: &str) -> Value {
    let bytes = tree.get(path).map_or(&[][..], Vec::as_slice);
    serde_json::from_slice(bytes).unwrap_or_default()
}

fn lines_of(tree: &Tree, path: &str) -> Vec<Value> {
    let bytes = tree.get(path).map_or(&[][..], Vec::as_slice);
    bytes
        .split(|&b| b == b'\n')
        .filter_map(|line| serde_json::from_slice(line).ok())
        .collect()
}

fn written(lines: &[Value]) -> Vec<u8> {
    lines
        .iter()
        .map(|v| format!("{v}\n"))
        .collect::<String>()
        .into()
}

fn pretty(value: &Value) -> Vec<u8> {
    crate::util::pretty(value)
}

/// What an entry of a list is known by: its id in the lists that have one, else all of it.
fn identity(list: &str, item: &Value) -> String {
    let named: &[&str] = match list {
        "ops" => &["op_id"],
        "op_refs" => &["lecture_id", "op_id", "slot"],
        "pins" => &["pin_id"],
        _ => &[],
    };
    let id: Vec<&str> = named.iter().filter_map(|key| s(item, key)).collect();
    match id.is_empty() {
        true => item.to_string(),
        false => id.join("|"),
    }
}

/// Which of two records was changed last, where they say.
fn newer(ours: &Value, theirs: &Value, otherwise: bool) -> bool {
    ["updated_at", "answered_at", "reconciled_at"]
        .iter()
        .find_map(|key| Some(s(theirs, key)? > s(ours, key)?))
        .unwrap_or(otherwise)
}

/// A three-way merge of JSON. What one side alone changed is that side's; what both changed
/// is merged member by member, and a single value from the side changed last.
fn three(name: &str, base: Option<&Value>, ours: &Value, theirs: &Value, late: bool) -> Value {
    if ours == theirs || base == Some(theirs) {
        return ours.clone();
    }
    if base == Some(ours) {
        return theirs.clone();
    }
    match (ours, theirs) {
        (Value::Object(o), Value::Object(t)) => {
            let late = newer(ours, theirs, late);
            let mut out = Map::new();
            for key in o.keys().chain(t.keys().filter(|k| !o.contains_key(*k))) {
                let was = base.and_then(|b| b.get(key));
                let kept = match (o.get(key), t.get(key)) {
                    (Some(o), Some(t)) => Some(three(key, was, o, t, late)),
                    // Removed on one side, unchanged on the other: removed.
                    (Some(one), None) | (None, Some(one)) => {
                        (was != Some(one)).then(|| one.clone())
                    }
                    (None, None) => None,
                };
                if let Some(value) = kept {
                    out.insert(key.clone(), value);
                }
            }
            Value::Object(out)
        }
        (Value::Array(o), Value::Array(t)) => {
            let keyed = |all: &[Value]| -> HashMap<String, Value> {
                all.iter().map(|v| (identity(name, v), v.clone())).collect()
            };
            let was = base.and_then(Value::as_array).map(|b| keyed(b));
            let was = |id: &str| was.as_ref().and_then(|b| b.get(id));
            let (mine, others) = (keyed(o), keyed(t));
            let mut out = Vec::new();
            for item in o {
                let id = identity(name, item);
                match others.get(&id) {
                    Some(other) => out.push(three(name, was(&id), item, other, late)),
                    None if was(&id) == Some(item) => {}
                    None => out.push(item.clone()),
                }
            }
            for item in t {
                let id = identity(name, item);
                if !mine.contains_key(&id) && was(&id) != Some(item) {
                    out.push(item.clone());
                }
            }
            Value::Array(out)
        }
        _ if late => theirs.clone(),
        _ => ours.clone(),
    }
}

fn time_of(record: &Value) -> i64 {
    s(record, "ts")
        .or_else(|| s(record, "created_at"))
        .and_then(parse_iso)
        .unwrap_or_default()
}

/// Two logs in time order, each keeping its own order, without repeating what both have.
fn interleave(ours: Vec<Value>, theirs: Vec<Value>, id: &str) -> Vec<Value> {
    let key = |v: &Value| s(v, id).map_or_else(|| v.to_string(), str::to_string);
    let have: HashSet<String> = ours.iter().map(&key).collect();
    let mut out = ours;
    let mut from = 0;
    for item in theirs.into_iter().filter(|v| !have.contains(&key(v))) {
        let at = time_of(&item);
        let later = out[from..].iter().position(|v| time_of(v) > at);
        let place = later.map_or(out.len(), |n| from + n);
        out.insert(place, item);
        from = place + 1;
    }
    out
}

/// Both devices' journals as one, numbered again.
fn journal(c: &Conflict, path: &str) -> Vec<Value> {
    let mut all = interleave(lines_of(c.ours, path), lines_of(c.theirs, path), "event_id");
    for (n, event) in all.iter_mut().enumerate() {
        if event.get("seq").is_some() {
            set(event, "seq", n + 1);
        }
    }
    all
}

/// One thing a device saw of the learner since the two last agreed.
struct Seen {
    at: i64,
    id: String,
    theirs: bool,
    what: What,
}

enum What {
    Answer(Value),
    Question { concept: String, weight: Value },
}

fn new_evidence(c: &Conflict, series: &str, base: &Value) -> Vec<Seen> {
    let path = format!("state/{series}/gap_journal.jsonl");
    let known: HashSet<String> = lines_of(c.base, &path)
        .iter()
        .filter_map(|e| s(e, "event_id").map(str::to_string))
        .collect();
    let mut all: BTreeMap<String, Seen> = BTreeMap::new();
    let state = format!("state/{series}/learner_state.json");
    for (theirs, tree) in [(false, c.ours), (true, c.theirs)] {
        for event in lines_of(tree, &path) {
            let Some(id) = s(&event, "event_id").map(str::to_string) else {
                continue;
            };
            if s(&event, "type") != Some("quiz_answered") || known.contains(&id) {
                continue;
            }
            all.entry(id.clone())
                .and_modify(|seen| seen.theirs |= theirs)
                .or_insert(Seen {
                    at: time_of(&event),
                    id,
                    theirs,
                    what: What::Answer(event),
                });
        }
        let side = json_of(tree, &state);
        for (id, q) in crate::util::entries(&side, "questions") {
            let Some(concept) = s(&q["evidence"], "concept_id") else {
                continue;
            };
            if base["questions"].get(id).is_some() {
                continue;
            }
            let weight = q["local"]["record"]["probe_weight"].clone();
            all.entry(id.clone()).or_insert(Seen {
                at: s(q, "asked_at").and_then(parse_iso).unwrap_or_default(),
                id: id.clone(),
                theirs,
                what: What::Question {
                    concept: concept.to_string(),
                    weight: if weight.is_number() { weight } else { 1.into() },
                },
            });
        }
    }
    let mut all: Vec<Seen> = all.into_values().collect();
    all.sort_by(|a, b| a.at.cmp(&b.at).then_with(|| a.id.cmp(&b.id)));
    all
}

/// Where both devices answered on a concept or a card: rebuilt from what they shared, with
/// every answer since, in the order given.
fn replay(merged: &mut Value, base: &Value, sides: [&Value; 2], seen: &[Seen], with: Replay) {
    let policy = with.course.course.policy.clone();
    let mut concepts: BTreeMap<String, (Vec<Value>, [bool; 2])> = BTreeMap::new();
    let mut cards: BTreeMap<String, (Value, [bool; 2])> = BTreeMap::new();
    let mut solved: HashSet<String> = HashSet::new();
    let mut seq = with.version;
    let mut note = |concept: &str, mut observation: Value, theirs: bool| {
        seq += 1;
        set(&mut observation, "seq", seq);
        let entry = concepts.entry(concept.to_string()).or_default();
        entry.0.push(observation);
        entry.1[usize::from(theirs)] = true;
    };
    for event in seen {
        match &event.what {
            What::Question { concept, weight } => {
                let observation = json!({
                    "question_id": event.id, "at": crate::util::iso(event.at),
                    "target": 0, "weight": weight,
                });
                note(concept, observation, event.theirs);
            }
            What::Answer(answer) => {
                if !flag(answer, "counted") {
                    continue;
                }
                let lecture = s(answer, "lecture_id").unwrap_or_default();
                let quiz = s(answer, "quiz_id").unwrap_or_default();
                let named = strs(answer, "concept_ids");
                let first = named.first().map(String::as_str);
                let card_id = fsrs::card_id(first, Some(quiz), Some(lecture));
                let correct = flag(answer, "correct");
                let confidence = s(answer, "confidence");
                let (card, by) = cards.entry(card_id.clone()).or_insert_with(|| {
                    let shared = base["fsrs_cards"].get(&card_id).cloned();
                    let fresh = || fsrs::new_card(&card_id, first, Some(quiz), Some(lecture));
                    (shared.unwrap_or_else(fresh), [false; 2])
                });
                let quiz_record = &base["lecture_progress"][lecture]["quizzes"][quiz];
                let was_solved = solved.contains(&card_id) || flag(quiz_record, "correct");
                // As in one app: a solved check counts again only when its card is due.
                if was_solved && !fsrs::is_due(card, event.at) {
                    continue;
                }
                let rating = fsrs::rating_from_outcome(correct, confidence);
                *card = fsrs::review_card(card, rating, event.at);
                by[usize::from(event.theirs)] = true;
                if correct {
                    solved.insert(card_id.clone());
                }
                for concept in &named {
                    let mut observation = json!({
                        "at": crate::util::iso(event.at), "target": i32::from(correct), "weight": 1,
                    });
                    if confidence.is_some() {
                        let alpha =
                            engine::confidence_adjusted_alpha(policy.alpha, correct, confidence);
                        set(&mut observation, "alpha", num(alpha));
                    }
                    note(concept, observation, event.theirs);
                }
            }
        }
    }
    for (id, (card, by)) in cards {
        if by == [true, true] {
            set(crate::util::at(merged, "fsrs_cards"), &id, card);
        }
    }
    let both: Vec<_> = concepts
        .into_iter()
        .filter(|(id, (_, by))| {
            let [ours, theirs] = sides.map(|side| side["concept_mastery"].get(id));
            *by == [true, true] && ours != theirs
        })
        .collect();
    if both.is_empty() {
        return;
    }
    let mut draft = Draft::new(
        &with.course.course,
        std::mem::take(merged),
        BTreeMap::new(),
        with.now_ms,
    );
    for (concept, (observations, _)) in both {
        let shared = base["concept_mastery"].get(&concept);
        draft.replay_concept(&concept, shared, observations);
    }
    *merged = draft.state;
}

struct Replay<'a> {
    course: &'a Installed,
    version: u64,
    now_ms: i64,
}

fn rank(status: Option<&str>) -> u8 {
    match status {
        Some("completed") => 2,
        Some("in_progress") => 1,
        _ => 0,
    }
}

/// Lecture progress that both devices moved: the further of each, and every step done.
fn progress(
    merged: &mut Value,
    base: &Value,
    ours: &Value,
    theirs: &Value,
    course: Option<&Installed>,
) {
    let lectures: Vec<String> = merged["lecture_progress"]
        .as_object()
        .map(|m| m.keys().cloned().collect())
        .unwrap_or_default();
    for id in lectures {
        let was = &base["lecture_progress"][&id];
        let (o, t) = (
            &ours["lecture_progress"][&id],
            &theirs["lecture_progress"][&id],
        );
        if o == t || o == was || t == was {
            continue;
        }
        let entry = &mut merged["lecture_progress"][&id];
        let (a, b) = (s(o, "status"), s(t, "status"));
        if let Some(status) = if rank(b) > rank(a) { b } else { a } {
            set(entry, "status", status);
        }
        if let Some(lecture) = course.and_then(|c| c.course.lecture(&id)) {
            let done = strs(entry, "segments_done");
            let ordered: Vec<&String> = lecture
                .segments
                .iter()
                .map(|s| &s.segment_id)
                .filter(|s| done.contains(s))
                .collect();
            if ordered.len() == lecture.segments.len() && !ordered.is_empty() {
                set(entry, "status", "completed");
            }
            set(entry, "segments_done", json!(ordered));
        }
        let quizzes: Vec<String> = entry["quizzes"]
            .as_object()
            .map(|m| m.keys().cloned().collect())
            .unwrap_or_default();
        for quiz in quizzes {
            let (was, o, t) = (
                &was["quizzes"][&quiz],
                &o["quizzes"][&quiz],
                &t["quizzes"][&quiz],
            );
            if o.is_null() || t.is_null() || o == was || t == was {
                continue;
            }
            let count = |v: &Value| v["attempts"].as_i64().unwrap_or(0);
            let record = &mut entry["quizzes"][&quiz];
            set(record, "attempts", count(o) + count(t) - count(was));
            if flag(o, "correct") || flag(t, "correct") {
                set(record, "correct", true);
            }
            let first = if s(o, "answered_at") <= s(t, "answered_at") {
                o
            } else {
                t
            };
            if let Some(first_try) = was["first_try"].as_bool().or(first["first_try"].as_bool()) {
                set(record, "first_try", first_try);
            }
        }
    }
}

/// The further of two places in the course.
fn furthest<'a>(ours: &'a Value, theirs: &'a Value, course: Option<&Installed>) -> &'a Value {
    let place = |v: &Value| {
        let lecture = s(v, "lecture_id").unwrap_or_default();
        let step = s(v, "segment_id").unwrap_or_default();
        let at = course.and_then(|c| c.course.index_of(lecture));
        let on = course
            .and_then(|c| c.course.lecture(lecture))
            .and_then(|l| l.segments.iter().position(|s| s.segment_id == step));
        (at, lecture.to_string(), on, step.to_string())
    };
    if place(theirs) > place(ours) {
        theirs
    } else {
        ours
    }
}

impl Merger {
    pub(super) fn resolve(&mut self, c: &Conflict) -> Option<Vec<u8>> {
        let parts: Vec<&str> = c.path.split('/').collect();
        match parts.as_slice() {
            ["state", series, "learner_state.json"] => self.state(c, series),
            ["state", _, "gap_journal.jsonl"] => Some(written(&journal(c, c.path))),
            ["overlays", series, _] => self.overlay(c, series),
            ["conversations", _, _] => Some(written(&interleave(
                lines_of(c.ours, c.path),
                lines_of(c.theirs, c.path),
                "msg_id",
            ))),
            ["propositions", _] => Some(written(&interleave(
                lines_of(c.ours, c.path),
                lines_of(c.theirs, c.path),
                "proposition_id",
            ))),
            ["notes", _] => Some(self.older_notes(c)),
            ["papers", _, "paper.json"] => {
                let [base, ours, theirs] = [c.base, c.ours, c.theirs].map(|t| json_of(t, c.path));
                (ours.is_object() && theirs.is_object())
                    .then(|| pretty(&three("", Some(&base), &ours, &theirs, false)))
            }
            _ => None,
        }
    }

    fn state(&mut self, c: &Conflict, series: &str) -> Option<Vec<u8>> {
        let [base, ours, theirs] = [c.base, c.ours, c.theirs].map(|t| json_of(t, c.path));
        if !ours.is_object() || !theirs.is_object() {
            // Unreadable is never merged over: theirs is set aside.
            return None;
        }
        let late = s(&theirs, "updated_at") > s(&ours, "updated_at");
        let mut merged = three("", Some(&base), &ours, &theirs, late);
        let course = self.courses.get(series).map(Arc::as_ref);
        progress(&mut merged, &base, &ours, &theirs, course);
        if ours["current"] != base["current"] && theirs["current"] != base["current"] {
            let current = furthest(&ours["current"], &theirs["current"], course).clone();
            set(&mut merged, "current", current);
        }
        if let Some(counters) = merged["counters"].as_object_mut() {
            for (key, value) in counters {
                let of = |side: &Value| side["counters"][key].as_u64().unwrap_or(0);
                *value = of(&ours).max(of(&theirs)).into();
            }
        }
        let path = format!("state/{series}/gap_journal.jsonl");
        let events = journal(c, &path).len();
        set(
            crate::util::at(&mut merged, "counters"),
            "next_event_seq",
            events + 1,
        );

        let version = |side: &Value| side["version"].as_u64().unwrap_or(0);
        let mut next = version(&ours).max(version(&theirs)) + 1;
        if let Some(course) = course {
            let seen = new_evidence(c, series, &base);
            let with = Replay {
                course,
                version: next,
                now_ms: self.now_ms,
            };
            replay(&mut merged, &base, [&ours, &theirs], &seen, with);
            next += seen.len() as u64;
        }
        set(&mut merged, "version", next);
        if let Some(at) = s(&ours, "updated_at").max(s(&theirs, "updated_at")) {
            set(&mut merged, "updated_at", at);
        }
        Some(pretty(&merged))
    }

    fn overlay(&self, c: &Conflict, series: &str) -> Option<Vec<u8>> {
        let [base, ours, theirs] = [c.base, c.ours, c.theirs].map(|t| json_of(t, c.path));
        if !ours.is_object() || !theirs.is_object() {
            return None;
        }
        let late = s(&theirs, "updated_at") > s(&ours, "updated_at");
        let mut merged = three("", Some(&base), &ours, &theirs, late);
        // A step finished or turned down on either device stays so.
        let status = |side: &Value, id: &str| {
            let op = list(side, "ops").iter().find(|o| s(o, "op_id") == Some(id));
            op.and_then(|o| s(o, "status")).map(str::to_string)
        };
        let settled = |name: &str| matches!(name, "dismissed" | "completed");
        for op in crate::util::arr(crate::util::at(&mut merged, "ops")) {
            let id = s(op, "op_id").unwrap_or_default().to_string();
            let sides = [status(&ours, &id), status(&theirs, &id)];
            let was = status(&base, &id);
            let found = sides.into_iter().flatten().find(|n| settled(n));
            if let Some(found) = found.filter(|_| !was.as_deref().is_some_and(settled)) {
                set(op, "status", found);
            }
        }
        let revision = |side: &Value| f(side, "revision").unwrap_or(0.0) as u64;
        set(
            &mut merged,
            "revision",
            revision(&ours).max(revision(&theirs)) + 1,
        );
        if let Some(course) = self.courses.get(series) {
            reducer::sync_budget(&course.course, &mut merged);
        }
        Some(pretty(&merged))
    }

    /// `notes/<series>.jsonl`, by note. A line removed on one side and left alone on the
    /// other stays removed; two different edits of one note become two notes.
    fn older_notes(&mut self, c: &Conflict) -> Vec<u8> {
        let by_id = |tree: &Tree| -> BTreeMap<String, Value> {
            lines_of(tree, c.path)
                .into_iter()
                .filter_map(|n| Some((s(&n, "note_id")?.to_string(), n)))
                .collect()
        };
        let (base, ours, theirs) = (by_id(c.base), by_id(c.ours), by_id(c.theirs));
        let ids: BTreeSet<&String> = ours.keys().chain(theirs.keys()).collect();
        let mut out = Vec::new();
        for id in ids {
            let was = base.get(id);
            match (ours.get(id), theirs.get(id)) {
                (Some(o), Some(t)) if o == t || was == Some(t) => out.push(o.clone()),
                (Some(o), Some(t)) if was == Some(o) => out.push(t.clone()),
                (Some(o), Some(t)) => {
                    out.push(o.clone());
                    let mut second = t.clone();
                    let time = id.split('-').nth(1).unwrap_or_default();
                    set(
                        &mut second,
                        "note_id",
                        format!("N-{time}-{}", sha(&t.to_string(), 8)),
                    );
                    let title = s(t, "title").unwrap_or_default();
                    set(
                        &mut second,
                        "title",
                        format!("{title} (from another device)").trim(),
                    );
                    self.kept_notes.push(title.to_string());
                    out.push(second);
                }
                (Some(one), None) | (None, Some(one)) => {
                    if was != Some(one) {
                        out.push(one.clone());
                    }
                }
                (None, None) => {}
            }
        }
        out.sort_by_key(time_of);
        written(&out)
    }
}
