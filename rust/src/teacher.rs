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
use crate::util::{entries, flag, int, list, parse_iso, s, string, strs};
use crate::views::{card_question, concept_row, follow_up, owed, up_to_two, LectureData};

const REENTRY_MS: i64 = 30 * 60_000;
const DAY_MS: i64 = 86_400_000;
const MAX_SENTENCES: usize = 3;
const MAX_QUOTE_CHARS: usize = 80;
const LONG_GOAL_WORDS: usize = 20;
/// The instructions the course's objectives are written with.
const VERBS: &[&str] = &[
    "add",
    "apply",
    "assemble",
    "audit",
    "benchmark",
    "build",
    "calculate",
    "check",
    "choose",
    "classify",
    "compare",
    "compute",
    "confirm",
    "count",
    "create",
    "decompose",
    "derive",
    "describe",
    "design",
    "diagnose",
    "distinguish",
    "estimate",
    "evaluate",
    "explain",
    "fine-tune",
    "generate",
    "identify",
    "implement",
    "inspect",
    "justify",
    "map",
    "measure",
    "model",
    "place",
    "plan",
    "predict",
    "profile",
    "project",
    "reason",
    "reconcile",
    "record",
    "relate",
    "replace",
    "report",
    "restore",
    "run",
    "sample",
    "save",
    "select",
    "show",
    "size",
    "state",
    "test",
    "track",
    "train",
    "verify",
    "write",
];

/// `text` with a full stop, unless it already ends a sentence.
fn closed(text: &str) -> String {
    let text = text.trim();
    if text.ends_with(['.', '?', '!']) {
        text.to_string()
    } else {
        format!("{text}.")
    }
}

/// The sentences of authored prose, for the three-sentence limit.
fn split_sentences(text: &str) -> Vec<String> {
    let text = text.trim();
    let mut out = Vec::new();
    let mut start = 0;
    let mut chars = text.char_indices().peekable();
    while let Some((i, c)) = chars.next() {
        let ends =
            matches!(c, '.' | '?' | '!') && chars.peek().is_none_or(|(_, n)| n.is_whitespace());
        if ends {
            out.push(text[start..=i].trim().to_string());
            start = i + 1;
        }
    }
    let rest = text[start..].trim();
    if !rest.is_empty() {
        out.push(rest.to_string());
    }
    out
}

/// Authored text as the teacher says it: they do not call themselves "the tutor".
/// Any case, and never inside code.
pub(crate) fn spoken(text: &str) -> String {
    const FROM: &str = "ask the tutor";
    let mut out = String::with_capacity(text.len());
    // Every other piece between backticks is code; a fence's three keep the count.
    for (i, piece) in text.split('`').enumerate() {
        if i > 0 {
            out.push('`');
        }
        if i % 2 == 1 {
            out.push_str(piece);
            continue;
        }
        let lower = piece.to_ascii_lowercase();
        let mut done = 0;
        for (at, _) in lower.match_indices(FROM) {
            out.push_str(&piece[done..at]);
            let capital = piece[at..].starts_with('A');
            out.push_str(if capital { "Ask me" } else { "ask me" });
            done = at + FROM.len();
        }
        out.push_str(&piece[done..]);
    }
    out
}

fn bold(title: &str) -> String {
    format!("**{title}**")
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

/// The number of the step after which the review of `concept` first stands.
fn opened_after(view: &LectureData, concept: &str) -> usize {
    list(view.overlay(), "ops")
        .iter()
        .filter(|o| s(o, "status") == Some("active"))
        .filter(|o| {
            s(&o["origin"], "gap_id").is_some_and(|id| {
                entries(view.state, "gaps")
                    .any(|(gap, g)| gap == id && s(g, "concept_id") == Some(concept))
            })
        })
        .map(|o| {
            let stop = crate::views::stop_id(view.lecture, &o["anchor"]);
            crate::views::after_step_number(view.lecture, &stop) as usize
        })
        .min()
        .unwrap_or(0)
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
fn last_activity(
    view: &LectureData,
    series: &str,
    segment: &str,
    predictions: &Value,
) -> Option<String> {
    let lecture = &view.lecture.lecture_id;
    let mut found: Vec<(&str, String)> = Vec::new();
    for (key, record) in entries(view.progress(), "quizzes") {
        let concept = check_concept(view, key).and_then(|c| title_of(view.course, c));
        if let (Some(at), Some(concept)) = (s(record, "answered_at"), concept) {
            let line = if flag(record, "last_correct") {
                format!("Last time you got the check on **{concept}** right.")
            } else {
                format!("Last time you missed the check on **{concept}**.")
            };
            found.push((at, line));
        }
    }
    for (_, q) in entries(view.state, "questions") {
        if s(q, "kind") == Some("question") && s(q, "lecture_id") == Some(lecture) {
            if let (Some(at), Some(text)) = (s(q, "asked_at"), s(q, "question_text")) {
                let line = match lost_concept(view.course, q) {
                    Some(concept) => format!("Last time you said **{concept}** lost you."),
                    None => format!("Last time you asked \"{}\".", quoted(text)),
                };
                found.push((at, line));
            }
        }
    }
    // "Here" is this page: a prediction made on another step is not mentioned.
    let record = &predictions[format!("{series}:{lecture}:{segment}")];
    if s(record, "status") == Some("committed") {
        if let Some(at) = s(record, "at") {
            found.push((at, "Last time you made a prediction here.".to_string()));
        }
    }
    found.into_iter().max_by_key(|(at, _)| *at).map(|(_, l)| l)
}

/// What a page's own kind says (R22.1), sentence by sentence.
struct Base {
    sentences: Vec<String>,
    /// The sentences are the step's authored text.
    authored: bool,
}

/// `named` is a concept the opening has already spoken of, as it is written there.
fn base_line(
    view: &LectureData,
    index: usize,
    step: &StepView,
    named: Option<&str>,
) -> Option<Base> {
    let course = view.course;
    let lecture = view.lecture;
    let seg = &lecture.segments[index];
    let said = |sentences: Vec<String>| {
        Some(Base {
            sentences,
            authored: false,
        })
    };
    let authored = |key: &str| {
        let text = s(&seg.content, key)?.trim();
        (!text.is_empty()).then(|| Base {
            sentences: split_sentences(&spoken(text)),
            authored: true,
        })
    };
    match seg.kind {
        StepKind::Video | StepKind::Manim | StepKind::Diagram => {
            let noun = match seg.kind {
                StepKind::Video => "video",
                StepKind::Manim => "animation",
                _ => "diagram",
            };
            let mut base = authored("notes_md").or_else(|| authored("body_md"))?;
            // A note written as a title ("A short review of …") is made a sentence.
            if let Some(first) = base.sentences.first_mut() {
                if let Some(rest) = first.strip_prefix("A short ") {
                    *first = format!("This {noun} is a short {rest}");
                }
            }
            Some(base)
        }
        StepKind::Break => authored("body_md"),
        // The recap's facts come from `recap_facts`, shown on the page itself.
        StepKind::Recap => None,
        StepKind::Quiz => quiz_line(view, &step.quizzes, named).and_then(said),
        StepKind::Exercise => step.exercise.as_ref().and_then(|e| {
            let raw = lecture
                .exercises
                .iter()
                .find(|x| x.exercise_id == e.exercise_id)?;
            let title = s(&raw.raw, "title").unwrap_or(&seg.title);
            let labs = |s: &&Segment| s.kind == StepKind::Exercise;
            let nth = lecture.segments[..index].iter().filter(labs).count() + 1;
            let about = format!(
                "{}, about {} minutes in class.",
                title.trim_end_matches('.'),
                minutes(e.est_min)
            );
            said(if nth == 1 {
                vec!["Now you build it.".to_string(), format!("Lab: {about}")]
            } else {
                let all = lecture.segments.iter().filter(labs).count();
                vec![format!("Lab {nth} of {all}: {about}")]
            })
        }),
        StepKind::Paper => paper_line(lecture, index).and_then(said),
        StepKind::Reading => reading_line(course, lecture, index, seg, named).and_then(said),
    }
}

/// The page is a paraphrase, so the line names the source and claims no quotation.
fn paper_line(lecture: &Lecture, index: usize) -> Option<Vec<String>> {
    let seg = &lecture.segments[index];
    let resource = s(&seg.content, "resource_id").and_then(|id| lecture.resource(id))?;
    let paper = resource.kind == "paper";
    let title = closed(&resource.title);
    let before = index
        .checked_sub(1)
        .map(|i| &lecture.segments[i])
        .filter(|s| s.kind == StepKind::Paper);
    Some(match before {
        Some(b) if paper && b.objective_ids == seg.objective_ids => {
            vec![format!("Another paper, on the same question: {title}")]
        }
        Some(_) if paper => vec![format!("One more paper: {title}")],
        Some(_) => vec![format!("One more reading: {title}")],
        None => {
            let what = if paper {
                "is a paper"
            } else {
                "is from a book"
            };
            vec![
                format!("This one {what}: {title}"),
                "Read for the claim; the details can wait.".to_string(),
            ]
        }
    })
}

/// Names what the checks are on, and says when an earlier answer added one.
fn quiz_line(view: &LectureData, quizzes: &[QuizView], named: Option<&str>) -> Option<Vec<String>> {
    let mut on: Vec<String> = Vec::new();
    for quiz in quizzes {
        let concept = view
            .lecture
            .quiz(&quiz.quiz_id)
            .and_then(|q| q.concept_ids.first())
            .and_then(|c| title_of(view.course, c))
            .map(bold);
        on.extend(concept.filter(|c| !on.contains(c)));
    }
    let on: Vec<&str> = on.iter().map(String::as_str).collect();
    let on = match on.is_empty() || on.iter().any(|c| Some(*c) == named) {
        true => String::new(),
        false => format!(" on {}", up_to_two(&on)),
    };
    let mut out = vec![match quizzes.len() {
        0 => return None,
        1 => format!("Let's see what stuck{on}: one quick check."),
        n => format!("Let's see what stuck{on}: {n} quick checks."),
    }];
    match quizzes
        .iter()
        .filter(|q| q.follow_up && q.attempts == 0)
        .count()
    {
        0 => {}
        1 => out.push("Your answers added one follow-up.".to_string()),
        n => out.push(format!("Your answers added {n} follow-ups.")),
    }
    Some(out)
}

fn reading_line(
    course: &Course,
    lecture: &Lecture,
    index: usize,
    seg: &Segment,
    named: Option<&str>,
) -> Option<Vec<String>> {
    let earlier: HashSet<&String> = lecture.segments[..index]
        .iter()
        .flat_map(|s| &s.concept_ids)
        .collect();
    let titled = |keep: &dyn Fn(&String) -> bool| -> Vec<(&String, String)> {
        seg.concept_ids
            .iter()
            .filter(|c| keep(c))
            .filter_map(|c| title_of(course, c).map(|t| (c, bold(t))))
            .collect()
    };
    let new = titled(&|c| lecture.teaches.contains(c) && !earlier.contains(c));
    if new.is_empty() {
        let mut revisited = titled(&|c| lecture.reviews.contains(c));
        revisited.retain(|r| Some(r.1.as_str()) != named);
        let titles: Vec<&str> = revisited.iter().take(2).map(|r| r.1.as_str()).collect();
        return (!titles.is_empty()).then(|| {
            vec![format!(
                "This comes back to {}, which you have met before.",
                joined(&titles)
            )]
        });
    }
    let titles: Vec<&str> = new.iter().map(|n| n.1.as_str()).collect();
    let named = match titles.len().saturating_sub(3) {
        0 => joined(&titles),
        n => format!("{} and {n} more", titles[..3].join(", ")),
    };
    let mut out = vec![format!("This is where you meet {named}.")];
    // Where what is new here gets checked.
    let checks_here = |segment: &Segment| {
        strs(&segment.content, "quiz_ids")
            .iter()
            .filter_map(|id| lecture.quiz(id))
            .any(|q| q.concept_ids.iter().any(|c| new.iter().any(|n| n.0 == c)))
    };
    let later = &lecture.segments[index + 1..];
    if later.first().is_some_and(|s| s.kind == StepKind::Quiz) {
        out.push("The check right after this covers what is new here.".to_string());
    } else if let Some(at) = later
        .iter()
        .position(|s| s.kind == StepKind::Quiz && checks_here(s))
    {
        out.push(format!("I'll check you on it at step {}.", index + 2 + at));
    }
    Some(out)
}

/// An objective short enough to say: a long one stops at its first clause boundary outside
/// brackets and code, never inside a clause.
fn first_clause(text: &str) -> &str {
    if text.split_whitespace().count() <= LONG_GOAL_WORDS {
        return text;
    }
    let (mut depth, mut code) = (0u32, false);
    for (at, c) in text.char_indices() {
        match c {
            '`' => code = !code,
            '(' if !code => depth += 1,
            ')' if !code => depth = depth.saturating_sub(1),
            ';' | ':' | ',' if !code && depth == 0 => {
                let rest = &text[at + 1..];
                let ends = match c {
                    // ", and" also closes a list of things; only before a further
                    // instruction does it end a clause.
                    ',' => rest.strip_prefix(" and ").is_some_and(|next| {
                        next.split_whitespace()
                            .next()
                            .is_some_and(|word| VERBS.contains(&word))
                    }),
                    _ => rest.starts_with(char::is_whitespace),
                };
                if ends {
                    return &text[..at];
                }
            }
            _ => {}
        }
    }
    text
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
    Some(format!(
        "The next part has one goal: {}",
        closed(first_clause(text))
    ))
}

/// What the teacher says on a lesson's first page the first time it is seen.
fn first_page(lecture: &Lecture) -> Vec<String> {
    let parts: BTreeSet<&String> = lecture
        .segments
        .iter()
        .filter_map(|s| s.objective_ids.first())
        .collect();
    let halved = lecture.segments.iter().any(|s| s.kind == StepKind::Break);
    vec![
        format!(
            "Lesson {}: {}",
            lecture.number,
            closed(&lecture.short_title)
        ),
        format!(
            "About {} minutes in {}{}.",
            minutes(lecture.duration_min),
            count(parts.len(), "part", "parts"),
            if halved {
                ", with a break in the middle"
            } else {
                ""
            }
        ),
        "Stop whenever you like; I'll keep your place.".to_string(),
    ]
}

/// The score on a check page whose visible checks were all answered since `opened`.
fn score(view: &LectureData, quizzes: &[QuizView], opened: &str) -> Option<String> {
    let records = &view.progress()["quizzes"];
    let answered = !quizzes.is_empty()
        && quizzes
            .iter()
            .all(|q| s(&records[&q.quiz_id], "answered_at").is_some_and(|at| at >= opened));
    if !answered {
        return None;
    }
    let total = quizzes.len();
    let right = quizzes
        .iter()
        .filter(|q| flag(&records[&q.quiz_id], "last_correct"))
        .count();
    Some(match (right, total) {
        (1, 1) => "Right.".to_string(),
        (_, 1) => "That one got away.".to_string(),
        (2, 2) => "Both right.".to_string(),
        (r, t) if r == t => format!("All {t} right."),
        (r, t) => format!("{r} of {t} on that check."),
    })
}

/// R22.1 for one step. `before` holds the lines of rules a to e that apply, as groups of
/// sentences, in that order.
fn step_line(
    view: &LectureData,
    index: usize,
    step: &StepView,
    reentry: &[String],
    before: Vec<Vec<String>>,
    named: Option<&str>,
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
    let mut parts: Vec<String> = Vec::new();
    for group in before {
        if parts.len() + group.len() <= MAX_SENTENCES {
            parts.extend(group);
        }
    }
    // The page's own line gives way, from its end.
    let room = MAX_SENTENCES - parts.len();
    let mut includes_body = false;
    if let Some(base) = base_line(view, index, step, named) {
        includes_body = base.authored && base.sentences.len() <= room;
        parts.extend(base.sentences.into_iter().take(room));
    }
    (!parts.is_empty()).then(|| TeacherLine {
        text_md: parts.join(" "),
        includes_body,
    })
}

fn stop_line(view: &LectureData, stop: &ReviewStop) -> Option<TeacherLine> {
    let course = view.course;
    if stop.complete {
        let on = stop
            .concept_title
            .as_ref()
            .map_or_else(String::new, |c| format!(" of {}", bold(c)));
        let by_hand = stop.items.iter().all(|i| i.status == OpStatus::Completed);
        return Some(TeacherLine {
            text_md: if by_hand {
                format!("You finished this review{on}. On we go.")
            } else {
                format!("Your later checks covered this review{on}. On we go.")
            },
            includes_body: false,
        });
    }
    // Speak of what is left, not of what is already done.
    let left: Vec<&OpView> = stop
        .items
        .iter()
        .filter(|i| i.status != OpStatus::Completed)
        .filter(|i| {
            list(view.overlay(), "ops")
                .iter()
                .any(|o| s(o, "op_id") == Some(&i.op_id) && owed(view.state, o))
        })
        .collect();
    let find = |kind: OpKind| left.iter().copied().find(|i| i.kind == kind);
    let concept = |item: &OpView| item.concept.as_ref().map(|c| bold(&c.title));
    // The question behind an item, and what the learner picked if it was "That lost me".
    let question = |item: &OpView| {
        let op = list(view.overlay(), "ops")
            .iter()
            .find(|o| s(o, "op_id") == Some(&item.op_id))?;
        let id = s(&op["origin"], "question_id")?;
        view.state["questions"].get(id)
    };
    let lost = left.iter().find_map(|i| lost_concept(course, question(i)?));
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
        format!("You said **{picked}** lost you. Here is the short way back.")
    } else {
        let item = left
            .iter()
            .find(|i| i.question_text.is_some() && i.concept.is_some())?;
        format!(
            "You asked \"{}\". Here is the short way back to {}.",
            quoted(item.question_text.as_deref()?),
            bold(stop.concept_title.as_ref()?)
        )
    };
    Some(TeacherLine {
        text_md: line,
        includes_body: false,
    })
}

/// The authored checks of a step that are visible, or were answered.
fn visible_checks<'a>(view: &LectureData<'a>, segment: &'a Segment) -> Vec<&'a str> {
    let records = &view.progress()["quizzes"];
    strs(&segment.content, "quiz_ids")
        .iter()
        .filter_map(|id| view.lecture.quiz(id))
        .filter(|q| {
            !q.key.numeric
                && (!records[&q.quiz_id].is_null()
                    || reducer::show_when(
                        view.course,
                        view.state,
                        &view.lecture.lecture_id,
                        q.show_when.as_ref(),
                    ))
        })
        // A follow-up that was never tried is an offer, not something skipped.
        .filter(|q| {
            int(&records[&q.quiz_id], "attempts") > 0
                || !follow_up(view.course, view.state, view.lecture, q)
        })
        .map(|q| q.quiz_id.as_str())
        .collect()
}

/// R25.5: what a lesson still has open, by kind; `None` when nothing.
fn open_steps(view: &LectureData) -> Option<OpenSteps> {
    let records = &view.progress()["quizzes"];
    let mut out = OpenSteps {
        checks: 0,
        check_min: 0.0,
        first_check_segment_id: None,
        labs: 0,
        other_steps: 0,
    };
    for segment in &view.lecture.segments {
        let done = view.done.contains(&segment.segment_id);
        match segment.kind {
            StepKind::Quiz => {
                let untried = visible_checks(view, segment)
                    .iter()
                    .filter(|id| int(&records[**id], "attempts") == 0)
                    .count();
                if untried > 0 {
                    out.checks += untried as u32;
                    out.check_min += segment.duration_min;
                    out.first_check_segment_id
                        .get_or_insert_with(|| segment.segment_id.clone());
                }
            }
            StepKind::Exercise => out.labs += u32::from(!done),
            StepKind::Break | StepKind::Recap => {}
            _ => out.other_steps += u32::from(!done),
        }
    }
    (out.checks + out.labs + out.other_steps > 0).then_some(out)
}

/// The R25.5 sentences about what was left.
fn left_lines(left: &OpenSteps) -> Vec<String> {
    let mut out = Vec::new();
    if left.checks > 0 {
        out.push(format!(
            "You skipped {} (about {} min); doing {} tells me what to bring back later.",
            count(left.checks as usize, "check", "checks"),
            minutes(left.check_min),
            if left.checks == 1 { "it" } else { "them" }
        ));
    }
    match left.labs {
        0 => {}
        1 => out.push("1 lab is still open; do it at a computer when you can.".to_string()),
        n => out.push(format!(
            "{n} labs are still open; do them at a computer when you can."
        )),
    }
    match left.other_steps {
        0 => {}
        1 => out.push("1 other step is unread.".to_string()),
        n => out.push(format!("{n} other steps are unread.")),
    }
    out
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
            entry.opened_ms = now;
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
        // Each open review is spoken of once: on the first step after it opened
        // that leans on its concept.
        let told: Vec<(&str, usize)> = reviewable_gaps(view)
            .into_iter()
            .filter_map(|concept| {
                let after = opened_after(view, concept);
                let leans = view.lecture.segments.iter().enumerate().skip(after);
                leans
                    .into_iter()
                    .find(|(_, seg)| seg.concept_ids.iter().any(|c| c == concept))
                    .map(|(at, _)| (concept, at))
            })
            .collect();
        let counts = crate::conversations::counts(&self.conversation(series, lecture)?);
        let opened = crate::util::iso(
            lock(&self.presence)
                .get(&(series.to_string(), lecture.to_string()))
                .map_or_else(|| self.now_ms(), |p| p.opened_ms),
        );
        let first = view.lecture.segments.first().map(|s| s.segment_id.as_str());
        let first_visit = view.done.is_empty()
            && list(view.progress(), "segments_visited")
                .iter()
                .all(|v| v.as_str() == first);
        // The checks of the page just before, when it was a check page.
        let mut previous: Vec<QuizView> = Vec::new();
        for item in items {
            match item {
                TimelineItem::Step(step) => {
                    let index = step.number as usize - 1;
                    let mut prefix = Vec::new();
                    let back = reentry.as_deref() == Some(&step.segment_id);
                    if back {
                        prefix.push(format!(
                            "Picking up at step {} of {}: {}",
                            step.number,
                            view.lecture.segments.len(),
                            closed(&step.title)
                        ));
                        prefix.extend(last_activity(view, series, &step.segment_id, predictions));
                    }
                    let segment = &view.lecture.segments[index];
                    let mut before: Vec<Vec<String>> =
                        prefix.iter().map(|line| vec![line.clone()]).collect();
                    let gap = told
                        .iter()
                        .find(|(_, at)| *at == index)
                        .and_then(|(g, _)| title_of(view.course, g));
                    let gap = gap.map(bold);
                    before.extend(gap.as_ref().map(|c| {
                        vec![if prefix.iter().any(|line| line.contains(c.as_str())) {
                            "This step leans on it, and that review is still open.".to_string()
                        } else {
                            format!("This step leans on {c}, and your review of it is still open.")
                        }]
                    }));
                    before.extend(new_goal(view.lecture, index).map(|g| vec![g]));
                    if index == 0 && first_visit {
                        before.push(first_page(view.lecture));
                    }
                    if !back {
                        before.extend(score(view, &previous, &opened).map(|l| vec![l]));
                    }
                    step.opening = step_line(view, index, step, &prefix, before, gap.as_deref());
                    step.reply_count = counts.get(&step.segment_id).copied().unwrap_or(0);
                    previous = if segment.kind == StepKind::Quiz {
                        step.quizzes.clone()
                    } else {
                        Vec::new()
                    };
                }
                TimelineItem::Stop(stop) => {
                    stop.opening = stop_line(view, stop);
                    stop.reply_count = counts.get(&stop.stop_id).copied().unwrap_or(0);
                    previous = Vec::new();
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
        let checks: Vec<&str> = lecture
            .segments
            .iter()
            .flat_map(|seg| visible_checks(&view, seg))
            .collect();
        let tried: Vec<&&str> = checks
            .iter()
            .filter(|id| int(&records[**id], "attempts") > 0)
            .collect();
        let right = tried
            .iter()
            .filter(|id| flag(&records[***id], "first_try"))
            .count();
        let mut out = vec![format!(
            "You worked through {done} of {} steps.",
            lecture.segments.len()
        )];
        let total = count(checks.len(), "check", "checks");
        if !tried.is_empty() {
            out.push(format!(
                "You tried {} of {total} and got {right} right on the first try.",
                tried.len()
            ));
        } else if checks.len() == 1 {
            out.push("You did not try the check.".to_string());
        } else if !checks.is_empty() {
            out.push(format!("You did not try any of the {total}."));
        }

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
            left_open: open_steps(&view),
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
        let mut target = at
            .and_then(|i| playable[i..].iter().find(open))
            .or_else(|| playable.iter().find(open));
        let here = s(&state["current"], "segment_id");
        fn last<'a>(t: &LectureData<'a>) -> Option<&'a str> {
            t.lecture.segments.last().map(|s| s.segment_id.as_str())
        }
        let reached_end = |t: &LectureData| {
            current == Some(&t.lecture.lecture_id)
                && (here == last(t)
                    || list(t.progress(), "segments_visited")
                        .iter()
                        .any(|v| v.as_str() == last(t)))
        };
        let opened = target.filter(|t| reached_end(t)).and_then(|t| {
            playable
                .iter()
                .skip_while(|l| l.lecture.lecture_id != t.lecture.lecture_id)
                .nth(1)
                .filter(|l| l.status() == LectureStatus::InProgress)
        });
        // Left at its end, a lesson gives way to the next one once that was opened. Someone
        // who came back into it from the next one is working in it again.
        let went_back = opened.is_some() && target.is_some_and(|t| here != last(t));
        if !went_back {
            target = opened.or(target);
        }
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
        let mut top_gap = gaps
            .into_iter()
            .filter_map(|g| self.gap_view(course, &data, g))
            .find(|g| g.minutes_left > 0.0);
        // The button opens a whole stop, so its minutes and name are the stop's.
        let mut review_title = None;
        if let Some(gap) = top_gap.as_mut() {
            let stop = gap.target.as_ref().and_then(|target| {
                let lecture = playable
                    .iter()
                    .find(|l| l.lecture.lecture_id == target.lecture_id)?;
                lecture.review_stop(&target.stop_id)
            });
            if let Some(stop) = stop {
                gap.minutes_left = stop.est_min;
                review_title = stop.concept_title;
            }
        }

        // Reaching the recap ends the lesson for Today, whatever is still open.
        let ended = target.filter(|t| reached_end(t) && !went_back);
        let following = ended.and_then(|t| {
            let at = playable
                .iter()
                .position(|l| l.lecture.lecture_id == t.lecture.lecture_id)?;
            playable.get(at + 1)
        });
        let left_open = ended.and_then(open_steps);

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
            (_, Some(t)) if ended.is_some() => {
                greeting.push(format!("You reached the end of {}.", t.lecture.lecture_id));
                if let Some(next) = following {
                    greeting.push(format!(
                        "Next is {}: {}",
                        next.lecture.lecture_id,
                        closed(&next.lecture.short_title)
                    ));
                }
                greeting.extend(left_open.iter().flat_map(left_lines));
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
        let review = top_gap.as_ref().map(|g| {
            let title = review_title.as_deref();
            let title = title.unwrap_or(&g.classification.concept.title);
            (bold(title), minutes(g.minutes_left))
        });
        let waiting = questions.is_some() || review.is_some();
        match (
            questions.filter(|_| ended.is_none()),
            review.filter(|_| ended.is_none()),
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
        if let (TodayStage::MidLesson, Some(t), None) = (stage, target, ended) {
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
                // After the end, the first step still open.
                let open = ended.and_then(|t| {
                    t.lecture.segments.iter().find(|s| {
                        !t.done.contains(&s.segment_id)
                            && !matches!(s.kind, StepKind::Break | StepKind::Recap)
                    })
                });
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
            review_title,
            left_open,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_tutor_is_me_in_any_case_but_not_in_code() {
        assert_eq!(
            spoken("Ask the Tutor, or ASK THE TUTOR: `ask the tutor` é ask the tutor."),
            "Ask me, or Ask me: `ask the tutor` é ask me."
        );
        assert_eq!(
            spoken("```\nask the tutor\n```\nask the tutor"),
            "```\nask the tutor\n```\nask me"
        );
    }

    #[test]
    fn one_skipped_check_is_it() {
        let one = OpenSteps {
            checks: 1,
            check_min: 2.0,
            first_check_segment_id: None,
            labs: 0,
            other_steps: 0,
        };
        assert!(left_lines(&one)[0].contains("1 check (about 2 min); doing it tells"));
    }
}
