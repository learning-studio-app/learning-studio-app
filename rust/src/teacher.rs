//! The scripted teacher (R22, R25): opening lines, "That lost me", recap facts and Today.
//! Every sentence is assembled from authored course text and engine state (UX 8.8); nothing
//! here claims to have read or understood the learner's own words.

use std::collections::{BTreeSet, HashSet};

use serde_json::Value;

use crate::api::types::*;
use crate::app::{lecture_of, lock, segment_of, Core, Installed};
use crate::course::{Course, Lecture, Segment};
use crate::engine;
use crate::error::Result;
use crate::reducer;
use crate::util::{entries, flag, list, parse_iso, s, string, strs};
use crate::views::{card_question, concept_row, LectureData};

const REENTRY_MS: i64 = 30 * 60_000;
const DAY_MS: i64 = 86_400_000;
const MAX_SENTENCES: usize = 3;
const MAX_QUOTE_CHARS: usize = 80;

/// `text` with a full stop, unless it already ends a sentence.
fn closed(text: &str) -> String {
    let text = text.trim();
    if text.ends_with(['.', '?', '!']) {
        text.to_string()
    } else {
        format!("{text}.")
    }
}

/// Sentences in authored prose, for the three-sentence limit.
fn sentences(text: &str) -> usize {
    let mut chars = text.trim().chars().peekable();
    let mut n = 0;
    while let Some(c) = chars.next() {
        if matches!(c, '.' | '?' | '!') && chars.peek().is_none_or(|c| c.is_whitespace()) {
            n += 1;
        }
    }
    n.max(1)
}

fn quoted(question: &str) -> String {
    let text = question.split_whitespace().collect::<Vec<_>>().join(" ");
    if text.chars().count() <= MAX_QUOTE_CHARS {
        return text;
    }
    let cut: String = text.chars().take(MAX_QUOTE_CHARS - 1).collect();
    format!("{}…", cut.trim_end())
}

/// "A", "A and B", "A, B and C".
fn joined(items: &[&str]) -> String {
    match items {
        [] => String::new(),
        [one] => one.to_string(),
        [head @ .., last] => format!("{} and {last}", head.join(", ")),
    }
}

fn count(n: usize, one: &str, many: &str) -> String {
    format!("{n} {}", if n == 1 { one } else { many })
}

/// Minutes as the teacher says them.
fn minutes(m: f64) -> String {
    format!("{}", (m * 10.0).round() / 10.0)
}

fn title_of<'a>(course: &'a Course, concept: &str) -> Option<&'a str> {
    course.graph.get(concept).map(|c| c.title.as_str())
}

/// Concepts with an open or remediating gap, most severe first.
pub(crate) fn open_gaps(state: &Value) -> Vec<&str> {
    let mut gaps: Vec<&Value> = entries(state, "gaps")
        .map(|(_, g)| g)
        .filter(|g| matches!(s(g, "status"), Some("open" | "remediating")))
        .collect();
    gaps.sort_by_key(|g| {
        std::cmp::Reverse(engine::severity_rank(s(g, "severity").unwrap_or_default()))
    });
    gaps.into_iter()
        .filter_map(|g| s(g, "concept_id"))
        .collect()
}

/// Gaps with a review item still to do in this lecture, most severe first: only these
/// are called "still open" on a page.
fn reviewable_gaps<'a>(view: &LectureData<'a>) -> Vec<&'a str> {
    let active: HashSet<&str> = list(view.overlay(), "ops")
        .iter()
        .filter(|o| s(o, "status") == Some("active"))
        .filter_map(|o| s(&o["origin"], "gap_id"))
        .collect();
    open_gaps(view.state)
        .into_iter()
        .filter(|concept| {
            entries(view.state, "gaps")
                .any(|(id, g)| active.contains(id.as_str()) && s(g, "concept_id") == Some(concept))
        })
        .collect()
}

/// The concept of the check behind a stored result key (`quiz` or `op[:quiz][:gN]`).
pub(crate) fn check_concept<'a>(view: &'a LectureData, key: &'a str) -> Option<&'a str> {
    let mut parts = key.split(':');
    let head = parts.next()?;
    let remedial = |id: &str| view.course.graph.remedial(id);
    if let Some(quiz) = view.lecture.quiz(head) {
        return quiz.concept_ids.first().map(String::as_str);
    }
    if let Some((concept, _)) = remedial(head).or_else(|| parts.next().and_then(remedial)) {
        return Some(&concept.concept_id);
    }
    let op = list(view.overlay(), "ops")
        .iter()
        .find(|o| s(o, "op_id") == Some(head))?;
    s(&op["origin"], "concept_id").or_else(|| s(&op["payload"], "concept_id"))
}

/// The concept a learner picked under "That lost me", who typed no question.
pub(crate) fn lost_concept<'a>(course: &'a Course, question: &Value) -> Option<&'a str> {
    (s(question, "origin") == Some("lost_me"))
        .then(|| s(&question["local"]["record"], "concept_id"))
        .flatten()
        .and_then(|id| title_of(course, id))
}

/// "Last time you ...": the newest check, question or prediction in this lesson.
fn last_activity(view: &LectureData, series: &str, predictions: &Value) -> Option<String> {
    let lecture = &view.lecture.lecture_id;
    let mut found: Vec<(&str, String)> = Vec::new();
    for (key, record) in entries(view.progress(), "quizzes") {
        let concept = check_concept(view, key).and_then(|c| title_of(view.course, c));
        if let (Some(at), Some(concept)) = (s(record, "answered_at"), concept) {
            let line = if flag(record, "last_correct") {
                format!("Last time you got the check on {concept} right.")
            } else {
                format!("Last time you missed the check on {concept}.")
            };
            found.push((at, line));
        }
    }
    for (_, q) in entries(view.state, "questions") {
        if s(q, "kind") == Some("question") && s(q, "lecture_id") == Some(lecture) {
            if let (Some(at), Some(text)) = (s(q, "asked_at"), s(q, "question_text")) {
                let line = match lost_concept(view.course, q) {
                    Some(concept) => format!("Last time you said {concept} lost you."),
                    None => format!("Last time you asked \"{}\".", quoted(text)),
                };
                found.push((at, line));
            }
        }
    }
    let prefix = format!("{series}:{lecture}:");
    for (key, record) in predictions.as_object().into_iter().flatten() {
        if key.starts_with(&prefix) && s(record, "status") == Some("committed") {
            if let Some(at) = s(record, "at") {
                found.push((at, "Last time you made a prediction here.".to_string()));
            }
        }
    }
    found.into_iter().max_by_key(|(at, _)| *at).map(|(_, l)| l)
}

/// The rule for the page's own kind: its text, sentence count and whether it is the body.
fn base_line(view: &LectureData, index: usize, step: &StepView) -> Option<(String, usize, bool)> {
    let course = view.course;
    let lecture = view.lecture;
    let seg = &lecture.segments[index];
    let authored = |key: &str| {
        let text = s(&seg.content, key)?.trim();
        (!text.is_empty()).then(|| (text.to_string(), sentences(text), true))
    };
    match seg.kind {
        StepKind::Video | StepKind::Manim | StepKind::Diagram => {
            authored("notes_md").or_else(|| authored("body_md"))
        }
        StepKind::Break => authored("body_md"),
        // The recap's facts come from `recap_facts`, shown on the page itself.
        StepKind::Recap => None,
        StepKind::Quiz => match step.quizzes.len() {
            0 => None,
            1 => Some((
                "One quick check on what you just covered.".to_string(),
                1,
                false,
            )),
            n => Some((
                format!("{n} quick checks on what you just covered."),
                1,
                false,
            )),
        },
        StepKind::Exercise => step.exercise.as_ref().and_then(|e| {
            let raw = lecture
                .exercises
                .iter()
                .find(|x| x.exercise_id == e.exercise_id)?;
            let title = s(&raw.raw, "title").unwrap_or(&seg.title);
            let line = format!(
                "Lab: {} About {} minutes in class.",
                closed(title),
                minutes(e.est_min)
            );
            Some((line, 2, false))
        }),
        StepKind::Paper => {
            let resource = s(&seg.content, "resource_id").and_then(|id| lecture.resource(id))?;
            let line = format!(
                "A short excerpt from {} Read it for the claim; the details can wait.",
                closed(&resource.title)
            );
            Some((line, 2, false))
        }
        StepKind::Reading => reading_line(course, lecture, index, seg).map(|l| (l, 1, false)),
    }
}

fn reading_line(course: &Course, lecture: &Lecture, index: usize, seg: &Segment) -> Option<String> {
    let earlier: HashSet<&String> = lecture.segments[..index]
        .iter()
        .flat_map(|s| &s.concept_ids)
        .collect();
    let titles = |keep: &dyn Fn(&String) -> bool| -> Vec<&str> {
        seg.concept_ids
            .iter()
            .filter(|c| keep(c))
            .filter_map(|c| title_of(course, c))
            .collect()
    };
    let new = titles(&|c| lecture.teaches.contains(c) && !earlier.contains(c));
    if !new.is_empty() {
        let shown = joined(&new[..new.len().min(3)]);
        let more = match new.len().saturating_sub(3) {
            0 => String::new(),
            n => format!(" and {n} more"),
        };
        return Some(format!("New here: {shown}{more}."));
    }
    let revisited = titles(&|c| lecture.reviews.contains(c));
    (!revisited.is_empty()).then(|| {
        format!(
            "This revisits {}.",
            joined(&revisited[..revisited.len().min(2)])
        )
    })
}

/// The objective's text when this step is the first of its group (UX 5.3).
fn new_goal(lecture: &Lecture, index: usize) -> Option<String> {
    let seg = &lecture.segments[index];
    if seg.kind == StepKind::Recap {
        return None;
    }
    let objective = seg.objective_ids.first()?;
    // Going back to an earlier goal is not a next one.
    if lecture.segments[..index]
        .iter()
        .any(|s| s.objective_ids.first() == Some(objective))
    {
        return None;
    }
    let (_, text) = lecture.objectives.iter().find(|(id, _)| id == objective)?;
    Some(format!("Next goal: {}", closed(text)))
}

/// R22.1 for one step. `reentry` holds "Picking up" and the last activity.
fn step_line(
    view: &LectureData,
    index: usize,
    step: &StepView,
    reentry: &[String],
    gaps: &[&str],
) -> Option<TeacherLine> {
    if let Some(p) = &step.prediction {
        if p.status == PredictionStatus::Open {
            let mut parts = reentry.to_vec();
            parts.push(p.prompt_md.clone());
            return Some(TeacherLine {
                text_md: parts.join(" "),
                includes_body: false,
            });
        }
    }
    let seg = &view.lecture.segments[index];
    let base = base_line(view, index, step);
    let mut used = base.as_ref().map_or(0, |b| b.1);
    let gap = gaps
        .iter()
        .find(|g| seg.concept_ids.iter().any(|c| c == *g))
        .and_then(|g| title_of(view.course, g))
        .map(|c| format!("This step leans on {c}, and your review of it is still open."));
    // R22.1a-c, in that order, while the limit allows.
    let mut parts: Vec<String> = Vec::new();
    for line in reentry
        .iter()
        .cloned()
        .chain(gap)
        .chain(new_goal(view.lecture, index))
    {
        if used < MAX_SENTENCES {
            used += 1;
            parts.push(line);
        }
    }
    let includes_body = base.as_ref().is_some_and(|b| b.2);
    parts.extend(base.map(|b| b.0));
    (!parts.is_empty()).then(|| TeacherLine {
        text_md: parts.join(" "),
        includes_body,
    })
}

fn stop_line(view: &LectureData, stop: &ReviewStop) -> Option<TeacherLine> {
    let course = view.course;
    let find = |kind: OpKind| stop.items.iter().find(|i| i.kind == kind);
    let concept = |item: &OpView| item.concept.as_ref().map(|c| c.title.clone());
    // The question behind an item, and what the learner picked if it was "That lost me".
    let question = |item: &OpView| {
        let op = list(view.overlay(), "ops")
            .iter()
            .find(|o| s(o, "op_id") == Some(&item.op_id))?;
        let id = s(&op["origin"], "question_id")?;
        view.state["questions"].get(id)
    };
    let lost = stop
        .items
        .iter()
        .find_map(|i| lost_concept(course, question(i)?));
    let from = |item: &OpView| {
        item.question_lecture_id
            .clone()
            .filter(|l| course.index_of(l).is_some())
    };
    let line = if let Some(gate) = find(OpKind::Gate) {
        format!("Before we start: a quick check on {}.", concept(gate)?)
    } else if let Some(warmup) = find(OpKind::Warmup) {
        let on = concept(warmup)?;
        match (from(warmup), lost) {
            (Some(l), Some(_)) => {
                format!("Before we start: a warm-up on {on}, since it lost you in {l}.")
            }
            (Some(l), None) => {
                format!("Before we start: a warm-up on {on}, from your question in {l}.")
            }
            (None, _) => format!("Before we start: a warm-up on {on}."),
        }
    } else if let Some(picked) = lost {
        format!("You said {picked} lost you. Here is the short way back.")
    } else {
        let item = stop
            .items
            .iter()
            .find(|i| i.question_text.is_some() && i.concept.is_some())?;
        format!(
            "You asked \"{}\". Here is the short way back to {}.",
            quoted(item.question_text.as_deref()?),
            stop.concept.as_ref()?.title
        )
    };
    Some(TeacherLine {
        text_md: line,
        includes_body: false,
    })
}

/// When the first review is due, in whole UTC days from now.
fn when(due: i64, now: i64) -> String {
    if due <= now {
        return "now".to_string();
    }
    match due.div_euclid(DAY_MS) - now.div_euclid(DAY_MS) {
        0 => "today".to_string(),
        1 => "tomorrow".to_string(),
        n => format!("in {n} days"),
    }
}

fn visited(progress: &Value) -> bool {
    !progress["last_visited_at"].is_null() || !list(progress, "segments_visited").is_empty()
}

impl Core {
    pub(crate) fn visited(
        &self,
        series: &str,
        installed: &Installed,
        lecture: &str,
    ) -> Result<bool> {
        let data = self.snapshot(series, installed)?;
        let state = data.state.as_ref().unwrap_or(&Value::Null);
        Ok(visited(reducer::progress(state, lecture)))
    }

    /// The learner did something in this lecture.
    pub(crate) fn touch_presence(&self, series: &str, lecture: &str) {
        let now = self.now_ms();
        if let Some(p) = lock(&self.presence).get_mut(&(series.to_string(), lecture.to_string())) {
            p.last_ms = now;
        }
    }

    /// Updates presence as a page is shown (`moved`: the learner went to it) and returns the
    /// step that opens with a re-entry line: the first one shown since launch, or after 30
    /// quiet minutes (R22.1a).
    pub(crate) fn present(
        &self,
        series: &str,
        lecture: &str,
        segment: &str,
        visited: bool,
        moved: bool,
    ) -> Option<String> {
        let now = self.now_ms();
        let mut all = lock(&self.presence);
        let key = (series.to_string(), lecture.to_string());
        let fresh = all.get(&key).is_none_or(|p| now - p.last_ms >= REENTRY_MS);
        let entry = all.entry(key).or_default();
        if fresh {
            entry.reentry = visited.then(|| segment.to_string());
        } else if moved && entry.reentry.as_deref() != Some(segment) {
            entry.reentry = None;
        }
        entry.last_ms = now;
        entry.reentry.clone()
    }

    /// Fills the opening lines and thread counts of a composed lecture.
    pub(crate) fn add_teacher(
        &self,
        series: &str,
        view: &LectureData,
        items: &mut [TimelineItem],
        predictions: &Value,
    ) -> Result<()> {
        let lecture = &view.lecture.lecture_id;
        let resume = view.resume().map(|s| s.segment_id.clone());
        let reentry = resume.and_then(|segment| {
            self.present(series, lecture, &segment, visited(view.progress()), false)
        });
        let gaps = reviewable_gaps(view);
        let counts = crate::conversations::counts(&self.conversation(series, lecture)?);
        for item in items {
            match item {
                TimelineItem::Step(step) => {
                    let index = step.number as usize - 1;
                    let mut prefix = Vec::new();
                    if reentry.as_deref() == Some(&step.segment_id) {
                        prefix.push(format!(
                            "Picking up at step {} of {}: {}",
                            step.number,
                            view.lecture.segments.len(),
                            closed(&step.title)
                        ));
                        prefix.extend(last_activity(view, series, predictions));
                    }
                    step.opening = step_line(view, index, step, &prefix, &gaps);
                    step.reply_count = counts.get(&step.segment_id).copied().unwrap_or(0);
                }
                TimelineItem::Stop(stop) => {
                    stop.opening = stop_line(view, stop);
                    stop.reply_count = counts.get(&stop.stop_id).copied().unwrap_or(0);
                }
            }
        }
        Ok(())
    }

    /// R22.3: what the step leans on, shakiest first.
    pub fn lost_candidates(
        &self,
        series: &str,
        lecture_id: &str,
        segment_id: &str,
    ) -> Result<Vec<ConceptRow>> {
        let installed = self.installed(series)?;
        let course = &installed.course;
        let lecture = lecture_of(course, lecture_id)?;
        let segment = segment_of(lecture, segment_id)?;
        let data = self.snapshot(series, &installed)?;
        let state = data.state.as_ref().unwrap_or(&Value::Null);

        let mut found: BTreeSet<&str> = BTreeSet::new();
        for id in &segment.concept_ids {
            let Some(concept) = course.graph.get(id) else {
                continue;
            };
            found.extend(concept.prerequisites.iter().map(String::as_str));
            if let Some(ancestors) = course.graph.ancestors(id) {
                found.extend(
                    lecture
                        .assumes
                        .iter()
                        .chain(&lecture.reviews)
                        .filter(|c| ancestors.contains(*c))
                        .map(String::as_str),
                );
            }
        }
        let gaps = open_gaps(state);
        let mastery =
            |id: &str| reducer::evidence_mastery(state, id).unwrap_or(course.policy.mastery_prior);
        let mut rows: Vec<ConceptRow> = found
            .into_iter()
            .filter(|id| course.graph.has(id))
            .map(|id| concept_row(course, state, id))
            .filter(|r| r.status != ConceptStatus::Mastered)
            .collect();
        rows.sort_by(|a, b| {
            let open = |r: &ConceptRow| !gaps.contains(&r.concept_id.as_str());
            open(a)
                .cmp(&open(b))
                .then_with(|| mastery(&a.concept_id).total_cmp(&mastery(&b.concept_id)))
                .then(a.tier.cmp(&b.tier))
                .then_with(|| a.concept_id.cmp(&b.concept_id))
        });
        rows.truncate(4);
        Ok(rows)
    }

    /// R22.6: what this lesson's records say.
    pub fn recap_facts(&self, series: &str, lecture_id: &str) -> Result<RecapFacts> {
        let installed = self.installed(series)?;
        let course = &installed.course;
        let lecture = lecture_of(course, lecture_id)?;
        let data = self.snapshot(series, &installed)?;
        let view = LectureData::new(course, lecture, &data);
        let records = &view.progress()["quizzes"];

        let done = lecture
            .segments
            .iter()
            .filter(|s| view.done.contains(&s.segment_id))
            .count();
        // The authored checks of the lesson that are visible, or were answered.
        let checks: Vec<&str> = lecture
            .segments
            .iter()
            .flat_map(|seg| strs(&seg.content, "quiz_ids"))
            .filter_map(|id| lecture.quiz(&id))
            .filter(|q| {
                !q.key.numeric
                    && (!records[&q.quiz_id].is_null()
                        || reducer::show_when(course, view.state, lecture_id, q.show_when.as_ref()))
            })
            .map(|q| q.quiz_id.as_str())
            .collect();
        let right = checks
            .iter()
            .filter(|id| flag(&records[**id], "first_try"))
            .count();
        let mut out = vec![format!(
            "You worked through {done} of {} steps and got {right} of {} checks right on the first try.",
            lecture.segments.len(),
            checks.len()
        )];

        let opened = entries(view.state, "gaps")
            .filter(|(_, g)| {
                s(g, "first_lecture_id") == Some(lecture_id) && s(g, "status") != Some("dismissed")
            })
            .count();
        let journal = std::fs::read_to_string(self.layout.journal(series)).unwrap_or_default();
        let closed_here: BTreeSet<String> = journal
            .lines()
            .filter_map(|l| serde_json::from_str::<Value>(l).ok())
            .filter(|e| {
                s(e, "type") == Some("gap_resolved") && s(e, "lecture_id") == Some(lecture_id)
            })
            .map(|e| string(&e, "gap_id"))
            .collect();
        if opened + closed_here.len() > 0 {
            out.push(format!(
                "{} opened, {} closed.",
                count(opened, "gap", "gaps"),
                closed_here.len()
            ));
        }

        // Review cards made by this lesson's checks.
        let now = self.now_ms();
        let due: Vec<i64> = entries(view.state, "fsrs_cards")
            .map(|(_, c)| c)
            .filter(|c| {
                s(c, "lecture_id") == Some(lecture_id) && card_question(course, c).is_some()
            })
            .filter_map(|c| s(c, "due_at").and_then(parse_iso))
            .collect();
        if let Some(first) = due.iter().min() {
            let noun = if due.len() == 1 {
                "review is"
            } else {
                "reviews are"
            };
            out.push(format!(
                "{} {noun} scheduled; the first is due {}.",
                due.len(),
                when(*first, now)
            ));
        }
        Ok(RecapFacts {
            sentences: out,
            handoff_md: lecture.handoff_md.clone(),
        })
    }

    /// R25: the screen the app opens on.
    pub fn today(&self, series: &str) -> Result<TodayView> {
        let installed = self.installed(series)?;
        let course = &installed.course;
        let data = self.snapshot(series, &installed)?;
        let state = data.state.as_ref().unwrap_or(&Value::Null);

        // Outline-only lectures have nothing to play.
        let playable: Vec<LectureData> = course
            .lectures()
            .filter(|l| !l.segments.is_empty())
            .map(|l| LectureData::new(course, l, &data))
            .collect();
        let open = |l: &&LectureData| l.status() != LectureStatus::Completed;
        let current = s(&state["current"], "lecture_id");
        let at = playable
            .iter()
            .position(|l| Some(l.lecture.lecture_id.as_str()) == current);
        let target = at
            .and_then(|i| playable[i..].iter().find(open))
            .or_else(|| playable.iter().find(open));
        // The finished lesson before the target, else the last finished one.
        let finished = {
            let done = |l: &&LectureData| l.status() == LectureStatus::Completed;
            let before = target.map_or(playable.len(), |t| {
                playable
                    .iter()
                    .position(|l| l.lecture.lecture_id == t.lecture.lecture_id)
                    .unwrap_or(0)
            });
            playable[..before]
                .iter()
                .rev()
                .find(done)
                .or_else(|| playable.iter().rev().find(done))
        };
        let stage = match target {
            None if finished.is_some() => TodayStage::Complete,
            None => TodayStage::FirstRun,
            Some(t) if t.status() == LectureStatus::InProgress => TodayStage::MidLesson,
            Some(_) if finished.is_some() => TodayStage::BetweenLessons,
            Some(_) => TodayStage::FirstRun,
        };

        let due_count = self
            .due(state)
            .iter()
            .filter(|c| card_question(course, c).is_some())
            .count();
        let due_min = due_count as f64;
        let mut gaps: Vec<&Value> = entries(state, "gaps")
            .map(|(_, g)| g)
            .filter(|g| matches!(s(g, "status"), Some("open" | "remediating")))
            .collect();
        let rank = |g: &Value| engine::severity_rank(s(g, "severity").unwrap_or_default());
        gaps.sort_by(|a, b| {
            rank(b)
                .cmp(&rank(a))
                .then_with(|| s(a, "opened_at").cmp(&s(b, "opened_at")))
        });
        let top_gap = gaps
            .into_iter()
            .filter_map(|g| self.gap_view(course, &data, g))
            .find(|g| g.minutes_left > 0.0);

        // On the last step with others still open: offer the next lesson, never trap.
        let left_open = target.and_then(|t| {
            let (last, earlier) = t.lecture.segments.split_last()?;
            let here = s(&state["current"], "lecture_id") == Some(&t.lecture.lecture_id)
                && s(&state["current"], "segment_id") == Some(&last.segment_id);
            let open: Vec<&Segment> = earlier
                .iter()
                .filter(|s| !t.done.contains(&s.segment_id))
                .collect();
            (here && !open.is_empty()).then_some(open)
        });
        let following = left_open.as_ref().and(target).and_then(|t| {
            let at = playable
                .iter()
                .position(|l| l.lecture.lecture_id == t.lecture.lecture_id)?;
            playable.get(at + 1)
        });

        let mut greeting = Vec::new();
        match (stage, target) {
            (TodayStage::FirstRun, Some(t)) => {
                greeting.push(format!(
                    "This course is {} lessons of about two hours each.",
                    course.lecture_ids.len()
                ));
                greeting.push("I lead; you predict, read, check and build.".to_string());
                greeting.push(format!(
                    "We start with {}: {}",
                    t.lecture.lecture_id,
                    closed(&t.lecture.short_title)
                ));
            }
            (_, Some(t)) if left_open.is_some() => {
                let open = left_open.as_deref().unwrap_or_default();
                let titles: Vec<&str> = open.iter().take(3).map(|s| s.title.as_str()).collect();
                let named = match open.len() - titles.len() {
                    0 => joined(&titles),
                    n => format!("{} and {n} more", titles.join(", ")),
                };
                greeting.push(format!("You reached the end of {}.", t.lecture.lecture_id));
                let many = if open.len() == 1 {
                    "step is"
                } else {
                    "steps are"
                };
                greeting.push(format!(
                    "{} {many} still open: {}",
                    open.len(),
                    closed(&named)
                ));
            }
            (TodayStage::MidLesson, Some(t)) => {
                greeting.push("Welcome back.".to_string());
                let title = t.resume().map(|s| s.title.as_str()).unwrap_or_default();
                greeting.push(format!(
                    "You stopped at step {} of {} in {}, on \"{title}\".",
                    t.resume_number(),
                    t.lecture.segments.len(),
                    t.lecture.lecture_id
                ));
            }
            (TodayStage::BetweenLessons, Some(t)) => {
                if let Some(done) = finished {
                    greeting.push(format!("You finished {}.", done.lecture.lecture_id));
                    greeting.push(format!(
                        "Next is {}: {}",
                        t.lecture.lecture_id,
                        closed(&t.lecture.short_title)
                    ));
                    greeting.extend(done.lecture.handoff_md.clone());
                }
            }
            (TodayStage::Complete, _) => {
                greeting.push("You have finished the course.".to_string());
                greeting.push("Reviews will keep what you learned.".to_string());
            }
            _ => {}
        }

        let questions = (due_count > 0).then(|| {
            format!(
                "{} due (about {} min)",
                count(due_count, "question is", "questions are"),
                minutes(due_min)
            )
        });
        let review = top_gap
            .as_ref()
            .map(|g| (&g.classification.concept.title, minutes(g.minutes_left)));
        let waiting = questions.is_some() || review.is_some();
        match (
            questions.filter(|_| left_open.is_none()),
            review.filter(|_| left_open.is_none()),
        ) {
            (Some(q), Some((concept, m))) => greeting.push(format!(
                "Two things are waiting: {q}, and your review of {concept} is still open ({m} min)."
            )),
            (Some(q), None) => greeting.push(format!("{q}.")),
            (None, Some((concept, m))) => {
                greeting.push(format!("Your review of {concept} is still open ({m} min)."))
            }
            (None, None) => {}
        }
        if let (TodayStage::MidLesson, Some(t), None) = (stage, target, &left_open) {
            let left = minutes(t.minutes_left());
            greeting.push(if waiting {
                format!("After that, {left} minutes of this lesson remain.")
            } else {
                format!("{left} minutes of this lesson remain.")
            });
        }
        if s(&state["pace"], "mode") == Some("remedial") {
            greeting.push("We're taking it slower while a deep gap is open.".to_string());
        }

        Ok(TodayView {
            series_id: series.to_string(),
            course_title: course.title.clone(),
            stage,
            greeting,
            lesson: target.map(|t| t.row(self.media_cached(series, &installed, t.lecture))),
            resume: target.map(|t| {
                let open = left_open.as_ref().and_then(|o| o.first().copied());
                let step = open.or_else(|| t.resume());
                ResumePoint {
                    lecture_id: t.lecture.lecture_id.clone(),
                    lecture_short_title: t.lecture.short_title.clone(),
                    segment_id: step.map(|s| s.segment_id.clone()),
                    step_number: step
                        .and_then(|s| t.lecture.segment_number(&s.segment_id))
                        .unwrap_or(1),
                    step_count: t.lecture.segments.len() as u32,
                    minutes_left: t.minutes_left(),
                    started: t.status() != LectureStatus::NotStarted,
                }
            }),
            next: following.map(|l| l.row(self.media_cached(series, &installed, l.lecture))),
            due_count: due_count as u32,
            due_min,
            top_gap,
        })
    }
}
