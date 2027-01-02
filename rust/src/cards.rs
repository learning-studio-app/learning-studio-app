//! The cards under a teacher message (R22.8, R23.11, UX 6.3).
//!
//! A card is kept on its record as a reference: its name and the ids it points at, or the
//! text a model wrote for a `Steps`, `Compare` or `Code` card. Every fact it shows is filled
//! from course and learner records when it is read, so a reference never holds an answer.

use std::collections::HashSet;
use std::path::PathBuf;

use serde_json::{json, Value};

use crate::api::types::*;
use crate::course::{MediaKind, Segment};
use crate::demos;
use crate::engine;
use crate::figures;
use crate::util::{list, s, strs};
use crate::views::{concept_ref, concept_row, media_view, quiz_view, relation, LectureData};

/// A reply carries at most this many cards besides `Suggestions`.
const MAX_CARDS: usize = 3;
const MAX_FIGURES: usize = 8;
const MAX_ITEM_CHARS: usize = 140;
const MAX_POINT_CHARS: usize = 100;
const MAX_CODE_CHARS: usize = 2_000;
const MAX_CODE_LINES: usize = 40;
const MAX_SUGGESTION_CHARS: usize = 60;

/// The ids the context pack listed.
#[derive(Debug, Default)]
pub struct Offered<'a> {
    pub concepts: &'a [String],
    pub checks: &'a [String],
    pub steps: &'a [String],
    pub figures: &'a [String],
    /// The built-in demos that fit the topics of this turn.
    pub demos: &'a [String],
}

/// The ids a paper's context pack listed (R29.16).
#[derive(Debug, Default)]
pub struct PaperOffered<'a> {
    pub demos: &'a [String],
    pub pages: &'a [u32],
    pub pins: &'a [String],
    pub sections: &'a [String],
    pub concepts: &'a [String],
}

/// What a reply's block amounts to once checked.
#[derive(Debug, Default, PartialEq)]
pub struct Checked {
    /// References, ready to be stored.
    pub cards: Vec<Value>,
    pub suggestions: Vec<String>,
    /// The text of cards that failed but have text, to follow the reply.
    pub fallback: String,
}

/// A non-empty string of at most `max` characters.
fn line(v: &Value, max: usize) -> Option<&str> {
    v.as_str()
        .map(str::trim)
        .filter(|t| !t.is_empty() && t.chars().count() <= max)
}

fn lines(v: &Value, count: std::ops::RangeInclusive<usize>, max: usize) -> Option<Vec<&str>> {
    let items = v.as_array()?;
    let out: Vec<&str> = items.iter().filter_map(|i| line(i, max)).collect();
    (count.contains(&items.len()) && out.len() == items.len()).then_some(out)
}

/// An optional string: absent is fine, present must be within the limit.
fn optional(v: &Value, max: usize) -> Result<Option<&str>, ()> {
    if v.is_null() || v.as_str() == Some("") {
        Ok(None)
    } else {
        line(v, max).map(Some).ok_or(())
    }
}

/// The card as a reference, when it is whole and points only at what was offered.
fn checked(card: &Value, offered: &Offered) -> Option<Value> {
    let name = s(card, "card")?;
    let id = |key: &str, among: &[String]| {
        let id = s(card, key)?;
        among.iter().any(|a| a == id).then_some(id)
    };
    match name {
        "Check" => Some(json!({ "card": name, "quiz_id": id("quiz_id", offered.checks)? })),
        "StepLink" => Some(json!({ "card": name, "segment_id": id("segment_id", offered.steps)? })),
        "Concept" => {
            Some(json!({ "card": name, "concept_id": id("concept_id", offered.concepts)? }))
        }
        "Figure" => Some(json!({ "card": name, "media_id": id("media_id", offered.figures)? })),
        "Steps" => {
            let title = optional(&card["title"], MAX_ITEM_CHARS).ok()?;
            let items = lines(&card["items"], 2..=6, MAX_ITEM_CHARS)?;
            Some(json!({ "card": name, "title": title, "items": items }))
        }
        "Compare" => {
            let side = |key: &str| {
                let side = &card[key];
                Some(json!({
                    "title": line(&side["title"], MAX_ITEM_CHARS)?,
                    "points": lines(&side["points"], 1..=4, MAX_POINT_CHARS)?,
                }))
            };
            Some(json!({ "card": name, "left": side("left")?, "right": side("right")? }))
        }
        "Code" => {
            let code = card["text"].as_str().filter(|c| {
                !c.trim().is_empty()
                    && c.chars().count() <= MAX_CODE_CHARS
                    && c.trim_end().lines().count() <= MAX_CODE_LINES
            })?;
            let language = optional(&card["language"], 30).ok()?;
            let caption = optional(&card["caption"], MAX_ITEM_CHARS).ok()?;
            Some(json!({
                "card": name, "language": language, "text": code.trim_end(), "caption": caption,
            }))
        }
        "Plot" | "Diagram" | "Grid" => figures::checked(card),
        "Demo" => demos::checked(card, offered.demos),
        _ => None,
    }
}

/// The words of a card that cannot be shown as one; empty when it has none.
fn as_text(card: &Value) -> String {
    let word = |v: &Value| v.as_str().map(str::trim).unwrap_or_default().to_string();
    let mut out = Vec::new();
    match s(card, "card") {
        Some("Steps") => {
            let items: Vec<String> = list(card, "items")
                .iter()
                .map(word)
                .filter(|i| !i.is_empty())
                .enumerate()
                .map(|(n, item)| format!("{}. {item}", n + 1))
                .collect();
            if !items.is_empty() {
                let title = word(&card["title"]);
                if !title.is_empty() {
                    out.push(format!("**{title}**"));
                }
                out.push(items.join("\n"));
            }
        }
        Some("Compare") => {
            for key in ["left", "right"] {
                let side = &card[key];
                let points: Vec<String> = list(side, "points")
                    .iter()
                    .map(word)
                    .filter(|p| !p.is_empty())
                    .map(|p| format!("- {p}"))
                    .collect();
                if !points.is_empty() {
                    out.push(format!(
                        "**{}**\n{}",
                        word(&side["title"]),
                        points.join("\n")
                    ));
                }
            }
        }
        Some("Code") => {
            let code = card["text"].as_str().unwrap_or_default().trim_end();
            if !code.trim().is_empty() {
                let mut mark = "```".to_string();
                while code.contains(&mark) {
                    mark.push('`');
                }
                let language = word(&card["language"]);
                out.push(format!("{mark}{language}\n{code}\n{mark}"));
                let caption = word(&card["caption"]);
                if !caption.is_empty() {
                    out.push(caption);
                }
            }
        }
        _ => {}
    }
    out.join("\n\n")
}

/// A card of a paper's reply. The lesson-only cards name nothing there, so they are none.
fn paper_checked(card: &Value, offered: &PaperOffered) -> Option<Value> {
    let name = s(card, "card")?;
    let id = |key: &str, among: &[String]| {
        let id = s(card, key)?;
        among.iter().any(|a| a == id).then_some(id)
    };
    match name {
        "PageLink" => {
            let page = card["page"].as_u64()?;
            let offered = offered.pages.iter().any(|p| u64::from(*p) == page);
            offered.then(|| json!({ "card": name, "page": page }))
        }
        "Passage" => Some(json!({ "card": name, "pin_id": id("pin_id", offered.pins)? })),
        "Section" => {
            Some(json!({ "card": name, "section_id": id("section_id", offered.sections)? }))
        }
        "Concept" | "Steps" | "Compare" | "Code" | "Plot" | "Diagram" | "Grid" | "Demo" => checked(
            card,
            &Offered {
                concepts: offered.concepts,
                demos: offered.demos,
                ..Offered::default()
            },
        ),
        _ => None,
    }
}

/// R23.11: an unreadable block is dropped whole; a card that fails becomes its text or goes.
pub fn check(block: &str, offered: &Offered) -> Checked {
    check_with(block, &|card| checked(card, offered))
}

/// A figure or a demo, as against a card that asks for an answer or a tap.
pub(crate) fn is_picture(card: &Value) -> bool {
    matches!(
        s(card, "card"),
        Some("Figure" | "Plot" | "Diagram" | "Grid" | "Demo")
    )
}

/// A picture the learner can try values on, or read them off.
pub(crate) fn is_played(card: &Value) -> bool {
    matches!(s(card, "card"), Some("Demo" | "Plot"))
}

/// `check` for a reply beside a paper.
pub fn check_paper(block: &str, offered: &PaperOffered) -> Checked {
    check_with(block, &|card| paper_checked(card, offered))
}

fn check_with(block: &str, checked: &dyn Fn(&Value) -> Option<Value>) -> Checked {
    let mut out = Checked::default();
    let Ok(value) = serde_json::from_str::<Value>(block.trim()) else {
        return out;
    };
    // Some models send the list itself, or a single card.
    let cards = match &value {
        Value::Array(cards) => cards.as_slice(),
        one if one.get("card").is_some() => std::slice::from_ref(one),
        _ => list(&value, "cards"),
    };
    let mut text = Vec::new();
    for card in cards {
        if s(card, "card") == Some("Suggestions") {
            if out.suggestions.is_empty() {
                if let Some(items) = lines(&card["items"], 1..=3, MAX_SUGGESTION_CHARS) {
                    out.suggestions = items.into_iter().map(str::to_string).collect();
                }
            }
            continue;
        }
        match checked(card) {
            Some(card) if out.cards.contains(&card) => {}
            Some(card) if out.cards.len() < MAX_CARDS => out.cards.push(card),
            _ => text.push(as_text(card)),
        }
    }
    text.retain(|t| !t.is_empty());
    out.fallback = text.join("\n\n");
    out
}

/// The media a model may show: this lesson's figures and animations, the step's first. A
/// step whose prediction is not committed yet keeps its own to itself.
pub(crate) fn figures(
    view: &LectureData,
    here: &Segment,
    predicted: &dyn Fn(&Segment) -> bool,
) -> Vec<(String, String)> {
    let mut out: Vec<(String, String)> = Vec::new();
    let all = std::iter::once(here).chain(&view.lecture.segments);
    for segment in all {
        if segment.prediction.is_some() && !predicted(segment) {
            continue;
        }
        let media = s(&segment.content, "media_id").and_then(|id| view.lecture.media(id));
        if let Some(media) = media.filter(|m| m.kind != MediaKind::Youtube) {
            if out.len() < MAX_FIGURES && !out.iter().any(|(id, _)| id == &media.media_id) {
                out.push((media.media_id.clone(), media.title.clone()));
            }
        }
    }
    out
}

/// A card whose words the model wrote.
pub(crate) fn written_card(card: &Value) -> Option<Card> {
    let text = |key: &str| s(card, key).map(str::to_string);
    Some(match s(card, "card")? {
        "Steps" => Card::Steps {
            title: text("title"),
            items: strs(card, "items"),
        },
        "Compare" => Card::Compare {
            left_title: s(&card["left"], "title")?.to_string(),
            left: strs(&card["left"], "points"),
            right_title: s(&card["right"], "title")?.to_string(),
            right: strs(&card["right"], "points"),
        },
        "Code" => Card::Code {
            language: text("language"),
            code: text("text")?,
            caption: text("caption"),
        },
        "Plot" | "Diagram" | "Grid" | "Demo" => return figures::drawn(card),
        _ => return None,
    })
}

/// Fills references from the lesson's records as they are now.
pub(crate) struct Resolver<'a> {
    pub(crate) view: LectureData<'a>,
    pub(crate) media_dir: PathBuf,
}

impl Resolver<'_> {
    /// `None` when what the reference points at is no longer there. `record` is the message.
    pub(crate) fn card(
        &self,
        card: &Value,
        result: Option<&AskResult>,
        record: &Value,
        chosen: Option<&str>,
    ) -> Option<Card> {
        let view = &self.view;
        let (course, lecture) = (view.course, view.lecture);
        let text = |key: &str| s(card, key).map(str::to_string);
        let segment_with = |matches: &dyn Fn(&Segment) -> bool| {
            let index = lecture.segments.iter().position(matches)?;
            Some((&lecture.segments[index], index as u32 + 1))
        };
        Some(match s(card, "card")? {
            "Check" => {
                let id = s(card, "quiz_id")?;
                let quiz = lecture.quiz(id).filter(|q| !q.key.numeric)?;
                let at =
                    segment_with(&|seg| strs(&seg.content, "quiz_ids").iter().any(|q| q == id));
                Card::Check {
                    quiz: quiz_view(id, None, &quiz.key, &view.progress()["quizzes"][id]),
                    segment_id: at.map(|(seg, _)| seg.segment_id.clone()),
                    step_number: at.map(|(_, n)| n),
                }
            }
            "StepLink" => {
                let id = s(card, "segment_id")?;
                let (segment, number) = segment_with(&|seg| seg.segment_id == id)?;
                Card::StepLink {
                    segment_id: id.to_string(),
                    number,
                    title: segment.title.clone(),
                    kind: segment.kind,
                    minutes: segment.duration_min,
                    done: view.done.contains(id),
                }
            }
            "Concept" => {
                let id = s(card, "concept_id")?;
                let concept = course.graph.get(id)?;
                Card::Concept {
                    concept: concept_row(course, view.state, id),
                    relation: relation(engine::relation_of(course, Some(lecture), id)),
                    summary_md: concept.summary.clone(),
                    state_words: None,
                }
            }
            "Figure" => {
                let id = s(card, "media_id")?;
                let media = lecture.media(id)?;
                let (segment, step_number) =
                    segment_with(&|seg| s(&seg.content, "media_id") == Some(id))?;
                Card::Figure {
                    media: media_view(media, &segment.content, &self.media_dir),
                    step_kind: segment.kind,
                    caption: media.title.clone(),
                    segment_id: segment.segment_id.clone(),
                    step_number,
                }
            }
            "Steps" | "Compare" | "Code" | "Plot" | "Diagram" | "Grid" | "Demo" => {
                written_card(card)?
            }
            "Result" => Card::Result {
                result: result?.clone(),
                plan_updated: record["plan_updated"].as_bool(),
            },
            "LostMe" => {
                let ids: HashSet<String> = strs(card, "concept_ids").into_iter().collect();
                Card::LostMe {
                    concepts: strs(card, "concept_ids")
                        .iter()
                        .filter(|id| course.graph.has(id))
                        .map(|id| concept_row(course, view.state, id))
                        .collect(),
                    chosen_concept_id: chosen.filter(|c| ids.contains(*c)).map(str::to_string),
                }
            }
            "ReviewOffer" => {
                let stop_id = text("stop_id")?;
                let concept = concept_ref(course, s(card, "concept_id")?)?;
                let stop = view.review_stop(&stop_id);
                let done = stop.as_ref().is_none_or(|s| s.complete);
                Card::ReviewOffer {
                    lecture_id: lecture.lecture_id.clone(),
                    concept_title: concept.title,
                    minutes: stop.filter(|_| !done).map_or(0.0, |s| s.est_min),
                    stop_id,
                    done,
                }
            }
            _ => return None,
        })
    }
}
