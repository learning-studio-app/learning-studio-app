//! What the learner knows (R30, PLAN increment 9): the events, topics and beliefs of
//! `learning-studio-core`, written beside the course's own records and never into them.
//!
//! Events are made from the course records (the journal and the committed predictions) after
//! those are saved, so a failure here costs no answer: what was not recorded is recorded the
//! next time. Ids come from the record, so converting it twice adds nothing.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::Ordering;
use std::sync::Arc;

use learning_studio_core::files::check_path;
use learning_studio_core::proto::{self, event::What, Context, Event, Source, Topic};
use learning_studio_core::rules::{Beliefs, History, Params};
use learning_studio_core::time::{event_time, local_day, timestamp};
use learning_studio_core::{erase, events, topics, Error, Files};
use serde_json::{json, Value};

use crate::api::types::{
    BeliefReason, Confidence, Evidence, EvidenceKind, FluencyLevel, TopicBelief, TopicStanding,
};
use crate::app::{lock, Core, Installed};
use crate::course::{self, Course, Lecture};
use crate::error::{err, Result};
use crate::storage::{atomic_write, Faults, Layout};
use crate::util::{entries, list, parse_iso, s, sha, sha256_hex, strs, uuid_v4};

/// How far each series' records have been made into events. Safe to delete.
const CONVERTED: &str = "local/converted.json";
const BELIEFS: &str = "local/beliefs.json";
/// How long saved beliefs stand when nothing they were calculated from has changed. Recall
/// falls by the day, so an hour loses nothing a screen shows.
const BELIEFS_STAND_MS: i64 = 3_600_000;
/// The last instant the core's files can hold: the end of the year 9999.
const LAST_MS: i64 = 253_402_300_799_999;
/// No offset has been given. No place is this far from UTC.
pub(crate) const NO_OFFSET: i32 = i32::MIN;

// ------------------------------------------------------------------- files

/// The core's files in the app's own storage: `learner_repo/` and `local/` under the
/// learner's root.
pub(crate) struct LearnerFiles<'a> {
    root: &'a Path,
    faults: &'a Faults,
}

fn files_error(e: std::io::Error) -> Error {
    Error::Files(e.to_string())
}

impl LearnerFiles<'_> {
    /// A path inside the root that goes through no link.
    fn at(&self, path: &str) -> learning_studio_core::Result<PathBuf> {
        check_path(path)?;
        let mut full = self.root.to_path_buf();
        for part in path.split('/') {
            full.push(part);
            if fs::symlink_metadata(&full).is_ok_and(|m| m.is_symlink()) {
                return Err(Error::Refused(format!("{path} goes through a link")));
            }
        }
        Ok(full)
    }
}

impl Files for LearnerFiles<'_> {
    fn read(&self, path: &str) -> learning_studio_core::Result<Option<String>> {
        match fs::read(self.at(path)?) {
            // A damaged byte costs its line, not the file.
            Ok(bytes) => Ok(Some(String::from_utf8_lossy(&bytes).into_owned())),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
            Err(e) => Err(files_error(e)),
        }
    }

    fn write(&mut self, path: &str, text: &str) -> learning_studio_core::Result<()> {
        atomic_write(&self.at(path)?, text.as_bytes(), self.faults).map_err(files_error)
    }

    fn append(&mut self, path: &str, lines: &str) -> learning_studio_core::Result<()> {
        let full = self.at(path)?;
        let write = || {
            if let Some(dir) = full.parent() {
                fs::create_dir_all(dir)?;
            }
            self.faults.hit()?;
            let mut file = OpenOptions::new().create(true).append(true).open(&full)?;
            file.write_all(lines.as_bytes())?;
            file.sync_all()
        };
        write().map_err(files_error)
    }

    fn remove(&mut self, path: &str) -> learning_studio_core::Result<()> {
        match fs::remove_file(self.at(path)?) {
            Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(files_error(e)),
            _ => Ok(()),
        }
    }

    fn list(&self, folder: &str) -> learning_studio_core::Result<Vec<String>> {
        let mut found = Vec::new();
        let mut folders = vec![(self.at(folder)?, folder.to_string())];
        while let Some((dir, name)) = folders.pop() {
            let entries = match fs::read_dir(dir) {
                Ok(entries) => entries,
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => continue,
                Err(e) => return Err(files_error(e)),
            };
            for entry in entries {
                let entry = entry.map_err(files_error)?;
                let kind = entry.file_type().map_err(files_error)?;
                let Ok(file) = entry.file_name().into_string() else {
                    continue;
                };
                let child = format!("{name}/{file}");
                if kind.is_dir() {
                    folders.push((entry.path(), child));
                } else if kind.is_file() && !file.ends_with(".tmp") {
                    found.push(child);
                }
            }
        }
        found.sort();
        Ok(found)
    }
}

impl learning_studio_core::sync::Store for LearnerFiles<'_> {
    fn read_bytes(&self, path: &str) -> learning_studio_core::Result<Option<Vec<u8>>> {
        match fs::read(self.at(path)?) {
            Ok(bytes) => Ok(Some(bytes)),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
            Err(e) => Err(files_error(e)),
        }
    }

    fn write_bytes(&mut self, path: &str, bytes: &[u8]) -> learning_studio_core::Result<()> {
        atomic_write(&self.at(path)?, bytes, self.faults).map_err(files_error)
    }
}

// ------------------------------------------------------------------ topics

/// The concept id as a topic id: as it is, unless it has what a topic id can't.
fn topic_id(concept_id: &str) -> String {
    let plain = |c: char| c.is_alphanumeric() || matches!(c, '-' | '_' | '.');
    let id: String = concept_id
        .to_lowercase()
        .chars()
        .map(|c| if plain(c) { c } else { '-' })
        .take(100)
        .collect();
    if topics::check_topic_id(&id).is_ok() {
        id
    } else {
        format!("t-{}", sha(concept_id, 12))
    }
}

fn area_of(concept_id: &str) -> &str {
    concept_id.split_once('.').map_or("", |(area, _)| area)
}

/// R30.1: each concept of the course gets a topic, or a link to the topic that already has
/// its id. Returns concept to topic.
pub(crate) fn course_topics(
    files: &mut LearnerFiles,
    series: &str,
    course: &Course,
) -> learning_studio_core::Result<HashMap<String, String>> {
    let mut known: HashMap<String, Topic> = topics::read(files)?
        .items
        .into_iter()
        .map(|t| (t.topic_id.clone(), t))
        .collect();
    let mut ids: HashMap<String, String> = known
        .values()
        .flat_map(|t| t.concepts.iter().map(move |c| (t, c)))
        .filter(|(_, c)| c.course_id == series && c.confirmed)
        .map(|(t, c)| (c.concept_id.clone(), t.topic_id.clone()))
        .collect();
    let new: Vec<_> = course
        .graph
        .list
        .iter()
        .filter(|c| !ids.contains_key(&c.concept_id))
        .collect();
    for concept in &new {
        ids.insert(concept.concept_id.clone(), topic_id(&concept.concept_id));
    }
    for concept in new {
        let id = ids[&concept.concept_id].clone();
        let link = proto::ConceptRef {
            course_id: series.to_string(),
            concept_id: concept.concept_id.clone(),
            confirmed: true,
        };
        let topic = match known.get(&id) {
            Some(there) => {
                let mut topic = there.clone();
                topic.concepts.push(link);
                topic
            }
            None => Topic {
                topic_id: id.clone(),
                name: concept.title.clone(),
                area_id: area_of(&concept.concept_id).to_string(),
                concepts: vec![link],
                prerequisites: concept
                    .prerequisites
                    .iter()
                    .filter_map(|p| ids.get(p).cloned())
                    .collect(),
            },
        };
        topics::put(files, &topic)?;
        known.insert(id, topic);
    }
    Ok(ids)
}

// ------------------------------------------------------------------ events

/// One course record to make into events.
struct Record {
    /// What its events' ids are made from.
    key: String,
    /// The record's own name, to tell one written just now from an old one.
    name: String,
    at: i64,
    /// Where the learner was, when the stored time says.
    offset: Option<i32>,
    value: Value,
}

/// The IANA name of the device's zone, such as `Europe/Berlin`; empty when it can't be told.
pub(crate) fn time_zone() -> String {
    iana_time_zone::get_timezone().unwrap_or_default()
}

/// Crockford base32 of the time and a hash of the record, so ids sort by time.
pub(crate) fn event_id(at: i64, key: &str) -> String {
    const DIGITS: &[u8] = b"0123456789ABCDEFGHJKMNPQRSTVWXYZ";
    let mut out: Vec<u8> = (0..10)
        .rev()
        .map(|i| DIGITS[((at.max(0) >> (5 * i)) & 31) as usize])
        .collect();
    let hash = sha256_hex(key.as_bytes());
    out.extend_from_slice(&hash.as_bytes()[..16]);
    String::from_utf8_lossy(&out).into_owned()
}

pub(crate) fn confidence(name: Option<&str>) -> proto::Confidence {
    match name {
        Some("low") => proto::Confidence::Low,
        Some("medium") => proto::Confidence::Medium,
        Some("high") => proto::Confidence::High,
        _ => proto::Confidence::Unspecified,
    }
}

/// The offset a stored time carries. `Z` only says the time is in UTC, not where the
/// learner was.
fn stored_offset(at: &str) -> Option<i32> {
    let tail = at.get(at.len().checked_sub(6)?..)?.as_bytes();
    let sign = match tail[0] {
        b'+' => 1,
        b'-' => -1,
        _ => return None,
    };
    let two = |i: usize| -> Option<i32> {
        let (a, b) = (tail[i], tail[i + 1]);
        (a.is_ascii_digit() && b.is_ascii_digit())
            .then(|| i32::from(a - b'0') * 10 + i32::from(b - b'0'))
    };
    let minutes = sign * (two(1)? * 60 + two(4)?);
    (tail[3] == b':' && minutes.abs() <= 14 * 60).then_some(minutes)
}

/// The step of a lecture that shows a check or an exercise.
fn step_showing(lecture: Option<&Lecture>, id: &str) -> String {
    lecture
        .into_iter()
        .flat_map(|l| &l.segments)
        .find(|seg| {
            ["quiz_ids", "exercise_ids"]
                .iter()
                .any(|k| strs(&seg.content, k).iter().any(|x| x == id))
                || s(&seg.content, "exercise_id") == Some(id)
        })
        .map(|seg| seg.segment_id.clone())
        .unwrap_or_default()
}

/// The course's own records of one series that are not events yet.
struct Records<'a> {
    series: &'a str,
    course: &'a Course,
    ids: HashMap<String, String>,
    state: Value,
    layout: &'a Layout,
}

impl Records<'_> {
    fn topics<'c>(&self, concepts: impl IntoIterator<Item = &'c str>) -> Vec<String> {
        let mut out: Vec<String> = Vec::new();
        for id in concepts.into_iter().filter_map(|c| self.ids.get(c)) {
            if !out.contains(id) {
                out.push(id.clone());
            }
        }
        out
    }

    fn context(&self, lecture: &str, step: &str) -> Context {
        Context {
            course_id: self.series.to_string(),
            lecture_id: lecture.to_string(),
            step_id: step.to_string(),
            ..Context::default()
        }
    }

    /// A step the plan put into a lecture.
    fn op(&self, lecture: &str, op_id: &str) -> Option<(Value, Value)> {
        if !course::is_lecture_id(lecture) {
            return None;
        }
        let path = self.layout.overlay_file(self.series, lecture);
        let overlay = crate::storage::read_object(&path).ok().flatten()?;
        let op = list(&overlay, "ops")
            .iter()
            .find(|o| s(o, "op_id") == Some(op_id))?
            .clone();
        Some((op, overlay))
    }

    /// R30: a check is cued when its explanation was put right in front of it: a warm-up,
    /// which opens with it, or a check placed after its bridge. A gate and a diagnostic
    /// check are cold, like the course's own checks.
    fn cued(&self, lecture: &str, op_id: Option<&str>) -> bool {
        let Some((op, overlay)) = op_id.and_then(|id| self.op(lecture, id)) else {
            return false;
        };
        let concept = |o: &Value| s(&o["payload"], "concept_id").map(str::to_string);
        match s(&op, "type") {
            Some("add_warmup_review") => true,
            Some("insert_pop_question") => {
                op["payload"]["diagnostic"] != json!(true)
                    && list(&overlay, "ops").iter().any(|o| {
                        s(o, "type") == Some("insert_bridge_card") && concept(o) == concept(&op)
                    })
            }
            _ => false,
        }
    }

    /// The events one record stands for, each with the topics it is about.
    fn events(&self, record: &Record, known: &[Event]) -> Vec<(What, Context, Vec<String>)> {
        let v = &record.value;
        let lecture_id = s(v, "lecture_id").unwrap_or_default();
        let lecture = self.course.lecture(lecture_id);
        let text = |k: &str| s(v, k).unwrap_or_default().to_string();
        match s(v, "type") {
            Some("quiz_answered") => {
                let quiz = text("quiz_id");
                let context = self.context(lecture_id, &step_showing(lecture, &quiz));
                // A first try is the first of that check on the learner's day.
                let before = known.iter().filter(|e| {
                    matches!(&e.what, Some(What::Answer(a)) if a.check_id == quiz)
                        && event_time(e).map(|at| local_day(at, e.utc_offset_minutes))
                            == Some(local_day(record.at, record.offset))
                        && e.context.as_ref().is_some_and(|c| {
                            c.course_id == self.series && c.lecture_id == lecture_id
                        })
                });
                let answer = proto::Answer {
                    correct: v["correct"] == json!(true),
                    confidence: confidence(s(v, "confidence")).into(),
                    reasoning: text("reasoning_md"),
                    attempt: before.count() as i32 + 1,
                    cued: self.cued(lecture_id, s(v, "op_id")),
                    check_id: quiz,
                    expected_recall: None,
                };
                let concepts = strs(v, "concept_ids");
                let topics = self.topics(concepts.iter().map(String::as_str));
                vec![(What::Answer(answer), context, topics)]
            }
            Some("question_asked") => {
                let context = self.context(lecture_id, &text("segment_id"));
                let topics = self.topics(s(v, "primary_concept_id"));
                let question = proto::Question {
                    text: text("question_text"),
                };
                let asked = &self.state["questions"][&text("question_id")];
                let mut out = vec![(What::Question(question), context.clone(), topics.clone())];
                if s(asked, "origin") == Some("lost_me") {
                    let help = proto::HelpUsed {
                        kind: "stepping_back".to_string(),
                    };
                    out.push((What::Help(help), context, topics));
                }
                out
            }
            // Reading a bridge or detour the plan offered.
            Some("op_completed") if s(v, "evidence") == Some("self_report") => {
                let target = text("target_lecture_id");
                let gap = &self.state["gaps"][&text("gap_id")];
                let op = self.op(&target, &text("op_id"));
                let kind = match op.as_ref().and_then(|(op, _)| s(op, "type")) {
                    Some("insert_bridge_card") => "short_bridge",
                    Some("add_warmup_review") => "warm_up",
                    // Going further is not help.
                    Some("insert_stretch_card") => return Vec::new(),
                    _ => "detour",
                };
                let help = proto::HelpUsed {
                    kind: kind.to_string(),
                };
                let context = self.context(&target, "");
                vec![(What::Help(help), context, self.topics(s(gap, "concept_id")))]
            }
            Some("exercise_updated") => {
                let id = text("exercise_id");
                let context = self.context(lecture_id, &step_showing(lecture, &id));
                let concepts = lecture
                    .into_iter()
                    .flat_map(|l| &l.exercises)
                    .filter(|e| e.exercise_id == id)
                    .flat_map(|e| strs(&e.raw, "concept_ids"))
                    .collect::<Vec<_>>();
                let topics = self.topics(concepts.iter().map(String::as_str));
                let exercise = proto::Exercise {
                    exercise_id: id,
                    status: text("status"),
                };
                vec![(What::Exercise(exercise), context, topics)]
            }
            Some("prediction") => {
                let step = text("segment_id");
                let concepts = lecture
                    .and_then(|l| l.segment(&step))
                    .map(|seg| seg.concept_ids.clone())
                    .unwrap_or_default();
                let topics = self.topics(concepts.iter().map(String::as_str));
                let prediction = proto::Prediction {
                    text: text("text"),
                    confidence: confidence(s(v, "confidence")).into(),
                };
                let context = self.context(lecture_id, &step);
                vec![(What::Prediction(prediction), context, topics)]
            }
            _ => Vec::new(),
        }
    }
}

/// Journal lines after `seq`, and the highest seq in the file.
fn journal_records(path: &Path, series: &str, after: u64) -> (Vec<Record>, u64) {
    let bytes = fs::read(path).unwrap_or_default();
    let values: Vec<Value> = bytes
        .split(|&b| b == b'\n')
        .filter_map(|line| serde_json::from_slice(line).ok())
        .collect();
    let last = values.iter().filter_map(|v| v["seq"].as_u64()).max();
    let last = last.unwrap_or(0);
    // A journal that starts over, after a reset or an import, is read from the start.
    let after = if last < after { 0 } else { after };
    let records = values
        .into_iter()
        .filter(|v| v["seq"].as_u64().is_none_or(|seq| seq > after))
        .filter_map(|value| {
            let name = s(&value, "event_id")?.to_string();
            let ts = s(&value, "ts")?;
            let at = parse_iso(ts).filter(|at| (0..=LAST_MS).contains(at))?;
            Some(Record {
                key: format!("{series}|{name}|{at}"),
                name,
                at,
                offset: stored_offset(ts),
                value,
            })
        })
        .collect();
    (records, last)
}

/// Predictions are not journalled; they are kept by this device.
fn prediction_records(all: &Value, series: &str, from: &str) -> Vec<Record> {
    entries(&json!({ "all": all }), "all")
        .filter_map(|(key, p)| {
            let (lecture, segment) = key
                .strip_prefix(series)?
                .strip_prefix(':')?
                .split_once(':')?;
            let stored = s(p, "at")?;
            if s(p, "status") != Some("committed") || stored < from {
                return None;
            }
            let at = parse_iso(stored).filter(|at| (0..=LAST_MS).contains(at))?;
            let mut value = p.clone();
            crate::util::set(&mut value, "type", "prediction");
            crate::util::set(&mut value, "lecture_id", lecture);
            crate::util::set(&mut value, "segment_id", segment);
            Some(Record {
                key: format!("{key}|{at}"),
                name: key.clone(),
                at,
                offset: stored_offset(stored),
                value,
            })
        })
        .collect()
}

impl Core {
    pub(crate) fn learner_files(&self) -> LearnerFiles<'_> {
        LearnerFiles {
            root: &self.layout.root,
            faults: &self.faults,
        }
    }

    /// This device's name in events. Made once and kept on the device only.
    fn device_id(&self) -> learning_studio_core::Result<String> {
        let mut files = LearnerFiles {
            root: &self.data_root,
            faults: &self.faults,
        };
        const PATH: &str = "local/device_id";
        if let Some(id) = files.read(PATH)?.filter(|id| topics::check_id(id).is_ok()) {
            return Ok(id);
        }
        let id = uuid_v4();
        files.write(PATH, &id)?;
        Ok(id)
    }

    /// R30.2: where the learner is now, for the events written from here on.
    pub fn set_utc_offset(&self, minutes: i32) {
        let known = (-14 * 60..=14 * 60).contains(&minutes);
        let minutes = if known { minutes } else { NO_OFFSET };
        self.utc_offset.store(minutes, Ordering::Relaxed);
    }

    pub(crate) fn utc_offset(&self) -> Option<i32> {
        Some(self.utc_offset.load(Ordering::Relaxed)).filter(|m| *m != NO_OFFSET)
    }

    pub(crate) fn source(&self) -> learning_studio_core::Result<Source> {
        Ok(Source {
            device_id: self.device_id()?,
            client: "app".to_string(),
            client_version: env!("CARGO_PKG_VERSION").to_string(),
        })
    }

    /// Makes events of what the series' records hold and the events don't yet. `live` names
    /// the records written just now, which get where the learner is and, for an answer, the
    /// guess made before it.
    /// Never fails the caller: the records are saved, and the next call tries again.
    /// Call with the data lock held.
    pub(crate) fn record_learning(
        &self,
        series: &str,
        installed: &Installed,
        live: &HashSet<String>,
    ) {
        if let Err(e) = self.try_record_learning(series, installed, live) {
            log::warn!("learning events of {series} were not written: {e}");
        }
    }

    fn try_record_learning(
        &self,
        series: &str,
        installed: &Installed,
        live: &HashSet<String>,
    ) -> learning_studio_core::Result<()> {
        let course = &installed.course;
        let mut files = self.learner_files();
        let ids = course_topics(&mut files, series, course)?;

        let mut converted: Value = files
            .read(CONVERTED)?
            .and_then(|t| serde_json::from_str(&t).ok())
            .filter(Value::is_object)
            .unwrap_or_else(|| json!({}));
        let seq = converted[series]["seq"].as_u64().unwrap_or(0);
        let predicted = s(&converted[series], "predictions").unwrap_or_default();
        let (mut records, last) = journal_records(&self.layout.journal(series), series, seq);
        let predictions = self.predictions();
        records.extend(prediction_records(&predictions, series, predicted));
        let newest = records
            .iter()
            .filter(|r| r.value["type"] == json!("prediction"))
            .map(|r| crate::util::iso(r.at))
            .fold(predicted.to_string(), String::max);
        records.sort_by_key(|r| r.at);

        if !records.is_empty() {
            let state = crate::storage::read_object(&self.layout.state_file(series))
                .ok()
                .flatten()
                .unwrap_or_default();
            let from = Records {
                series,
                course,
                ids,
                state,
                layout: &self.layout,
            };
            let source = self.source()?;
            let topics_known = topics::read(&files)?.items;
            let mut known = events::read(&files, None, None)?.items;
            let mut have: HashSet<String> = known.iter().map(|e| e.event_id.clone()).collect();
            // One replay of what came before serves every answer given just now.
            let params = Params::default();
            let guesses: Vec<Option<f64>> = {
                let history = History::new(&known, &topics_known, &params);
                records
                    .iter()
                    .map(|r| {
                        if !live.contains(&r.name) {
                            return None;
                        }
                        let topic = strs(&r.value, "concept_ids")
                            .iter()
                            .find_map(|c| from.ids.get(c).cloned())?;
                        history.expected_recall(&topic, r.at)
                    })
                    .collect()
            };
            let mut new = Vec::new();
            for (record, guess) in records.iter().zip(guesses) {
                let just_now = live.contains(&record.name);
                let offset = record
                    .offset
                    .or_else(|| self.utc_offset().filter(|_| just_now));
                let placed = Record {
                    offset,
                    key: record.key.clone(),
                    name: record.name.clone(),
                    at: record.at,
                    value: record.value.clone(),
                };
                let parts = from.events(&placed, &known);
                for (n, (mut what, mut context, topic_ids)) in parts.into_iter().enumerate() {
                    let id = event_id(record.at, &format!("{}|{n}", record.key));
                    if !have.insert(id.clone()) {
                        continue;
                    }
                    if just_now {
                        context.course_commit = installed.pin.commit.clone();
                    }
                    if let What::Answer(a) = &mut what {
                        a.expected_recall = guess;
                    }
                    let event = Event {
                        event_id: id,
                        at: Some(timestamp(record.at)),
                        source: Some(source.clone()),
                        context: Some(context),
                        topic_ids,
                        utc_offset_minutes: offset,
                        // Where an older record was made is not known.
                        time_zone: if just_now { time_zone() } else { String::new() },
                        what: Some(what),
                    };
                    known.push(event.clone());
                    new.push(event);
                }
            }
            // One write a month, nothing twice, and nothing that was erased.
            events::append_all(&mut files, &new)?;
        }

        let now_at = json!({ "seq": last, "predictions": newest });
        if converted[series] != now_at {
            crate::util::set(&mut converted, series, now_at);
            files.write(CONVERTED, &converted.to_string())?;
        }
        Ok(())
    }

    /// Help that the course's records don't hold: a hint shown, or a step explained again.
    /// `once` makes it count one time a day. Never fails the caller.
    pub(crate) fn record_help(
        &self,
        series: &str,
        lecture_id: &str,
        segment_id: &str,
        kind: &str,
        once: bool,
    ) {
        let Ok(installed) = self.installed(series) else {
            return;
        };
        let Some(segment) = installed
            .course
            .lecture(lecture_id)
            .and_then(|l| l.segment(segment_id))
        else {
            return;
        };
        let _guard = lock(&self.inner);
        let write = || -> learning_studio_core::Result<()> {
            let mut files = self.learner_files();
            let ids = course_topics(&mut files, series, &installed.course)?;
            let at = self.now_ms().clamp(0, LAST_MS);
            let offset = self.utc_offset();
            // Once a day: the id is made from the day, not the instant.
            let stamp = if once {
                let day = local_day(at, offset);
                (day * 86_400_000).max(0)
            } else {
                at
            };
            let key = format!("help|{series}|{lecture_id}|{segment_id}|{kind}|{stamp}");
            let mut topic_ids: Vec<String> = Vec::new();
            for id in segment.concept_ids.iter().filter_map(|c| ids.get(c)) {
                if !topic_ids.contains(id) {
                    topic_ids.push(id.clone());
                }
            }
            let event = Event {
                event_id: event_id(stamp, &key),
                at: Some(timestamp(at)),
                source: Some(self.source()?),
                context: Some(Context {
                    course_id: series.to_string(),
                    course_commit: installed.pin.commit.clone(),
                    lecture_id: lecture_id.to_string(),
                    step_id: segment_id.to_string(),
                    ..Context::default()
                }),
                topic_ids,
                utc_offset_minutes: offset,
                time_zone: time_zone(),
                what: Some(What::Help(proto::HelpUsed {
                    kind: kind.to_string(),
                })),
            };
            events::append_all(&mut files, &[event])
        };
        if let Err(e) = write() {
            log::warn!("help on {series} was not recorded: {e}");
        }
    }

    /// The learner opened the hint of a step's prediction or exercise.
    pub fn hint_shown(&self, series: &str, lecture_id: &str, segment_id: &str) {
        self.record_help(series, lecture_id, segment_id, "hint", true);
    }

    /// The learner's erasures as they stand, to carry into a tree that replaces this one.
    pub(crate) fn erasure_record(&self) -> Option<String> {
        self.learner_files().read(erase::RECORD).ok().flatten()
    }

    /// R30.15: an older copy of the learner's data must not undo an erasure. The record in
    /// `root` becomes the union of its own and `kept`, and what it covers is removed.
    pub(crate) fn keep_erasures(
        &self,
        root: &Path,
        kept: &str,
    ) -> learning_studio_core::Result<()> {
        let mut files = LearnerFiles {
            root,
            faults: &self.faults,
        };
        let there = files.read(erase::RECORD)?.unwrap_or_default();
        files.write(erase::RECORD, &events::merge(&there, kept))?;
        erase::sweep(&mut files)?;
        Ok(())
    }

    /// Forgets how far a series, or every series, was converted, when its records are
    /// replaced. Ids keep the next conversion from adding anything twice.
    pub(crate) fn forget_converted(&self, series: Option<&str>) {
        let mut files = self.learner_files();
        let mut converted: Value = files
            .read(CONVERTED)
            .ok()
            .flatten()
            .and_then(|t| serde_json::from_str(&t).ok())
            .unwrap_or_else(|| json!({}));
        let result = match (series, converted.as_object_mut()) {
            (Some(series), Some(all)) => {
                all.shift_remove(series);
                files.write(CONVERTED, &converted.to_string())
            }
            _ => files.remove(CONVERTED),
        };
        if let Err(e) = result {
            log::warn!("{CONVERTED} could not be reset: {e}");
        }
    }

    // ------------------------------------------------------------- beliefs

    /// The installed courses that have learner records, which loading them converts.
    pub(crate) fn courses_with_records(&self) -> Vec<(String, Arc<Installed>)> {
        fs::read_dir(self.layout.repo().join("state"))
            .into_iter()
            .flatten()
            .flatten()
            .filter_map(|e| e.file_name().into_string().ok())
            .filter(|series| course::is_series_id(series))
            .filter_map(|series| {
                let installed = self.installed(&series).ok()?;
                Some((series, installed))
            })
            .collect()
    }

    /// Everything the events suggest, as of now: as saved in `local/beliefs.json` while that
    /// is current, and calculated and saved otherwise.
    pub(crate) fn believed(&self) -> Result<Believed> {
        let courses = self.courses_with_records();
        let _guard = lock(&self.inner);
        let mut files = self.learner_files();
        let failed = |e: Error| err(crate::api::types::ErrorKind::Io, e.to_string());
        let events = events::read(&files, None, None).map_err(failed)?.items;
        let topics = topics::read(&files).map_err(failed)?.items;
        let now = self.now_ms();
        let inputs = sha256_hex(json!([events, topics]).to_string().as_bytes());
        let saved: Value = files
            .read(BELIEFS)
            .ok()
            .flatten()
            .and_then(|t| serde_json::from_str(&t).ok())
            .unwrap_or_default();
        let standing = saved["inputs"] == json!(inputs)
            && saved["at"]
                .as_i64()
                .is_some_and(|at| (at..at.saturating_add(BELIEFS_STAND_MS)).contains(&now));
        let beliefs = serde_json::from_value::<Beliefs>(saved)
            .ok()
            .filter(|b| standing && b.is_current())
            .unwrap_or_else(|| {
                let params = Params::default();
                let beliefs = History::new(&events, &topics, &params).beliefs(now);
                if let Ok(mut out) = serde_json::to_value(&beliefs) {
                    crate::util::set(&mut out, "inputs", inputs);
                    crate::util::set(&mut out, "at", now);
                    if let Err(e) = files.write(BELIEFS, &out.to_string()) {
                        log::warn!("beliefs were not cached: {e}");
                    }
                }
                beliefs
            });
        let weak = {
            let params = Params::default();
            let history = History::new(&events, &topics, &params);
            let weak = topics.iter().filter(|t| history.is_weak(&t.topic_id, now));
            weak.map(|t| t.topic_id.clone()).collect()
        };
        let subjects = Subjects::of(&courses, topics.clone());
        Ok(Believed {
            beliefs,
            weak,
            topics: topics
                .into_iter()
                .map(|t| (t.topic_id.clone(), t))
                .collect(),
            events: events
                .into_iter()
                .map(|e| (e.event_id.clone(), e))
                .collect(),
            subjects,
            courses,
        })
    }

    /// What is believed about every topic with any evidence, by topic id.
    pub fn topic_beliefs(&self) -> Result<Vec<TopicBelief>> {
        let all = self.believed()?;
        Ok(all
            .beliefs
            .topics
            .iter()
            .map(|b| all.view(&b.topic_id))
            .collect())
    }

    /// "Why this?" for a concept of a course: its topic with the reasons and what was
    /// answered. `None` when the concept has no topic.
    pub fn why_this(&self, series: &str, concept_id: &str) -> Result<Option<TopicBelief>> {
        self.installed(series)?;
        if self.paused() {
            return Ok(None);
        }
        let all = self.believed()?;
        let topic = all.topics.values().find(|t| {
            t.concepts
                .iter()
                .any(|c| c.confirmed && c.course_id == series && c.concept_id == concept_id)
        });
        Ok(topic.map(|t| all.view(&t.topic_id)))
    }
}

/// Subject titles from the course's optional `areas.json`, named by `files.areas`.
pub(crate) fn area_titles(installed: &Installed) -> BTreeMap<String, String> {
    let json = |path: &str| -> Option<Value> {
        let bytes = crate::download::read_dir_file(&installed.dir, path)?;
        serde_json::from_slice(&bytes).ok()
    };
    let file = json("course.json")
        .and_then(|index| json(s(&index["files"], "areas")?))
        .unwrap_or_default();
    list(&file, "areas")
        .iter()
        .filter_map(|a| Some((s(a, "area_id")?.to_string(), s(a, "title")?.to_string())))
        .collect()
}

/// What the subjects of the installed courses are called in a line or on a screen.
pub(crate) struct Subjects {
    titles: BTreeMap<String, String>,
    topics: Vec<Topic>,
}

impl Subjects {
    pub(crate) fn of(courses: &[(String, Arc<Installed>)], topics: Vec<Topic>) -> Subjects {
        Subjects {
            titles: courses.iter().flat_map(|(_, c)| area_titles(c)).collect(),
            topics,
        }
    }

    /// The course's title for the subject, else the core's words; never the raw id.
    pub(crate) fn name(&self, area: &str) -> String {
        let title = self.titles.get(area).map(String::as_str);
        topics::subject_name(&self.topics, area, title)
    }
}

pub(crate) struct Believed {
    beliefs: Beliefs,
    topics: HashMap<String, Topic>,
    pub(crate) events: HashMap<String, Event>,
    subjects: Subjects,
    /// Topics that have gone wrong on several days, and lately.
    weak: HashSet<String>,
    /// By series id, which is what events name.
    courses: Vec<(String, Arc<Installed>)>,
}

impl Believed {
    pub(crate) fn view(&self, topic_id: &str) -> TopicBelief {
        let topic = self.topics.get(topic_id);
        let area_id = topic.map(|t| t.area_id.clone()).unwrap_or_default();
        let belief = self.beliefs.topics.iter().find(|b| b.topic_id == topic_id);
        // A subject can have a declared level before this topic has any evidence.
        let area = self.beliefs.areas.iter().find(|a| a.area_id == area_id);
        TopicBelief {
            topic_id: topic_id.to_string(),
            name: topic.map_or_else(|| topic_id.to_string(), |t| t.name.clone()),
            area_title: self.subjects.name(&area_id),
            area_id,
            weak: self.weak.contains(topic_id),
            mix_up: self.beliefs.mix_ups.iter().any(|m| m.topic_id == topic_id),
            state: belief.map_or(TopicStanding::NotSeen, |b| standing(b.state())),
            declared: area.map_or(FluencyLevel::Unsaid, |a| fluency(a.declared)),
            shown: area.map_or(FluencyLevel::Unsaid, |a| fluency(a.shown)),
            recall_now: belief.and_then(|b| b.recall_now),
            expected_by: belief
                .and_then(|b| b.fading.as_ref()?.expected_by.as_ref())
                .and_then(learning_studio_core::time::millis)
                .map(crate::util::iso),
            reasons: belief
                .into_iter()
                .flat_map(|b| &b.reasons)
                .map(|r| BeliefReason {
                    text: r.text.clone(),
                    evidence: r
                        .event_ids
                        .iter()
                        .filter_map(|id| self.events.get(id))
                        .map(|e| self.evidence(e))
                        .collect(),
                })
                .collect(),
        }
    }

    pub(crate) fn evidence(&self, event: &Event) -> Evidence {
        let context = event.context.clone().unwrap_or_default();
        let course = self
            .courses
            .iter()
            .find(|(series, _)| *series == context.course_id)
            .map(|(_, c)| &c.course);
        let lecture = course.and_then(|c| c.lecture(&context.lecture_id));
        let mut out = Evidence {
            event_id: event.event_id.clone(),
            at: event_time(event).map(crate::util::iso).unwrap_or_default(),
            kind: EvidenceKind::Other,
            course_id: context.course_id,
            lecture_id: context.lecture_id,
            lecture_title: lecture.map(|l| l.title.clone()).unwrap_or_default(),
            text: String::new(),
            reasoning: None,
            correct: None,
            confidence: None,
        };
        let said = |c: proto::Confidence| match c {
            proto::Confidence::Low => Some(Confidence::Low),
            proto::Confidence::Medium => Some(Confidence::Medium),
            proto::Confidence::High => Some(Confidence::High),
            proto::Confidence::Unspecified => None,
        };
        match &event.what {
            Some(What::Answer(a)) => {
                out.kind = EvidenceKind::Answer;
                out.text = lecture
                    .and_then(|l| l.quiz(&a.check_id))
                    .map(|q| &q.key)
                    .or_else(|| course?.graph.remedial(&a.check_id).map(|(_, q)| q))
                    .map(|q| q.prompt.clone())
                    .unwrap_or_default();
                out.reasoning = Some(a.reasoning.clone()).filter(|r| !r.is_empty());
                out.correct = Some(a.correct);
                out.confidence = said(a.confidence());
            }
            Some(What::Question(q)) => {
                out.kind = EvidenceKind::Question;
                out.text = q.text.clone();
            }
            Some(What::Prediction(p)) => {
                out.kind = EvidenceKind::Prediction;
                out.text = p.text.clone();
                out.confidence = said(p.confidence());
            }
            Some(What::Help(h)) => {
                out.kind = EvidenceKind::Help;
                out.text = h.kind.clone();
            }
            Some(What::Exercise(x)) => {
                out.kind = EvidenceKind::Exercise;
                out.text = x.status.clone();
            }
            Some(What::Declared(d)) => {
                out.kind = EvidenceKind::Declared;
                out.text = d.area_id.clone();
            }
            Some(What::Correction(c)) => {
                out.kind = EvidenceKind::Correction;
                out.text = c.claim.clone();
            }
            _ => {}
        }
        out
    }
}

fn standing(state: proto::TopicState) -> TopicStanding {
    use proto::TopicState as S;
    match state {
        S::Unspecified => TopicStanding::NotSeen,
        S::Developing => TopicStanding::Developing,
        S::Strong => TopicStanding::Strong,
        S::Shaky => TopicStanding::Shaky,
        S::Fading => TopicStanding::Fading,
    }
}

pub(crate) fn fluency(level: proto::Fluency) -> FluencyLevel {
    use proto::Fluency as F;
    match level {
        F::Unspecified => FluencyLevel::Unsaid,
        F::New => FluencyLevel::New,
        F::Some => FluencyLevel::Met,
        F::Working => FluencyLevel::Uses,
        F::Fluent => FluencyLevel::Teaches,
    }
}

#[cfg(test)]
mod subject_tests {
    use super::*;

    #[test]
    fn a_subject_with_no_course_title_is_never_called_by_its_id() {
        let topic = Topic {
            topic_id: "jax.jit".into(),
            name: "JIT".into(),
            area_id: "jax".into(),
            ..Topic::default()
        };
        let subjects = Subjects::of(&[], vec![topic]);
        assert_eq!(subjects.name("jax"), "JIT and related topics");
        assert_eq!(subjects.name("zzz"), "this subject");
    }
}
