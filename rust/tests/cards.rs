//! Teacher panel core (R22.8, R23.11, R24.2, R28.8): cards, the `a2ui` block, the lesson
//! thread and the event names.

mod common;

use common::*;
use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::app::Core;
use rust_lib_learning_studio::cards::{self, Checked, Offered};
use rust_lib_learning_studio::directives::{self, DisplayFilter};
use serde_json::{json, Value};

fn block(cards: Value) -> Checked {
    let concepts = ["math.jacobian".to_string()];
    let checks = ["L01.Q03".to_string()];
    let steps = ["L01.S07".to_string()];
    let figures = ["m1".to_string()];
    let offered = Offered {
        concepts: &concepts,
        checks: &checks,
        steps: &steps,
        figures: &figures,
        demos: &[],
    };
    cards::check(&json!({ "cards": cards }).to_string(), &offered)
}

#[test]
fn each_card_of_the_catalog_passes_when_valid() {
    let side = json!({ "title": "JVP", "points": ["a column"] });
    for card in [
        json!({ "card": "Check", "quiz_id": "L01.Q03" }),
        json!({ "card": "StepLink", "segment_id": "L01.S07" }),
        json!({ "card": "Concept", "concept_id": "math.jacobian" }),
        json!({ "card": "Figure", "media_id": "m1" }),
        json!({ "card": "Steps", "items": ["one", "two"] }),
        json!({ "card": "Compare", "left": side, "right": side }),
        json!({ "card": "Code", "language": "python", "text": "x = 1" }),
    ] {
        let out = block(json!([card]));
        assert_eq!((out.cards.len(), out.fallback.as_str()), (1, ""), "{card}");
    }
    let out = block(json!([{ "card": "Suggestions", "items": ["Why?", "Show me"] }]));
    assert!(out.cards.is_empty());
    assert_eq!(out.suggestions, ["Why?", "Show me"]);
}

#[test]
fn what_fails_is_dropped_or_said_in_words() {
    for card in [
        json!({ "card": "Grade", "score": 1 }),
        json!({ "card": "Check", "quiz_id": "L99.Q99" }),
        json!({ "card": "StepLink", "segment_id": "L02.S01" }),
        json!({ "card": "Concept", "concept_id": "math.nothing" }),
        json!({ "card": "Figure", "media_id": "../x" }),
        json!({ "card": "LostMe", "concept_ids": ["math.jacobian"] }),
        json!({ "card": "Suggestions", "items": ["x".repeat(61)] }),
        json!({ "card": "Steps", "items": [] }),
    ] {
        assert_eq!(block(json!([card])), Checked::default(), "{card}");
    }
    let long = "x".repeat(141);
    let out = block(json!([{ "card": "Steps", "title": "Order", "items": [long, "two"] }]));
    assert!(out.cards.is_empty());
    assert_eq!(out.fallback, format!("**Order**\n\n1. {long}\n2. two"));
    let points = json!({ "title": "A", "points": ["y".repeat(101)] });
    let out = block(json!([{ "card": "Compare", "left": points, "right": points }]));
    assert!(out.cards.is_empty() && out.fallback.starts_with("**A**\n- yyy"));
    let code = "a\n".repeat(41);
    let out = block(json!([{ "card": "Code", "language": "py", "text": code }]));
    assert!(out.cards.is_empty() && out.fallback.starts_with("```py\na\n"));
    // Three cards and one set of suggestions; the rest is words or nothing.
    let steps = |n: u32| json!({ "card": "Steps", "items": [format!("{n}"), "b"] });
    let out = block(json!([steps(1), steps(2), steps(3), steps(4)]));
    assert_eq!(out.cards.len(), 3);
    assert_eq!(out.fallback, "1. 4\n2. b");
    let offered = Offered::default();
    for bad in ["", "{\"cards\": [", "[1, 2]", "{\"cards\": 3}"] {
        assert_eq!(cards::check(bad, &offered), Checked::default(), "{bad}");
    }
}

#[test]
fn the_block_is_hidden_however_the_stream_is_cut() {
    let json = "{\"cards\": [{\"card\": \"Check\", \"quiz_id\": \"L01.Q03\"}]}";
    let cases = [
        // (reply, shown, has a block)
        (
            format!("Try this.\n\n```a2ui\n{json}\n```"),
            "Try this.",
            true,
        ),
        (
            format!("Try this.\n  ``` a2ui\n{json}\n  ```\nAfter."),
            "Try this.\nAfter.",
            true,
        ),
        (
            format!("A\n```a2ui\n{json}\n```\n@@step L01.S07"),
            "A",
            true,
        ),
        // Unfinished, and cut inside the opening line.
        ("A\n```a2ui\n{\"cards\"".to_string(), "A", true),
        ("A\n```a2u".to_string(), "A", false),
        // Ordinary code is shown, also when it talks about the block.
        (
            "```python\nx = 1\n```\ndone".to_string(),
            "```python\nx = 1\n```\ndone",
            false,
        ),
        (format!("````md\n```a2ui\n{json}\n```\n````"), "", false),
        (
            "~~ no fence ~~ and `code`".to_string(),
            "~~ no fence ~~ and `code`",
            false,
        ),
        ("A\n```".to_string(), "A\n```", false),
        ("```a2uix\ny\n```".to_string(), "```a2uix\ny\n```", false),
    ];
    for (reply, shown, has_block) in cases {
        let shown = if shown.is_empty() && !has_block {
            reply.as_str()
        } else {
            shown
        };
        for size in [1, 2, 3, 7, 1000] {
            let mut filter = DisplayFilter::default();
            let chars: Vec<char> = reply.chars().collect();
            let mut out = String::new();
            for chunk in chars.chunks(size) {
                out += &filter.push(&chunk.iter().collect::<String>());
                assert!(!out.contains("```a2ui\n{") || !has_block, "{out}");
            }
            out += &filter.finish();
            assert_eq!(out, shown, "{reply:?} in {size}s");
            assert_eq!(filter.block().is_some(), has_block, "{reply:?}");
        }
    }
    let (_, asked, found) = directives::parse_full(&format!("A\n@@check q\n```a2ui\n{json}\n```"));
    assert_eq!(asked.check.as_deref(), Some("q"));
    assert_eq!(found.unwrap().trim(), json);
}

fn go(core: &Core, n: u32) {
    let segment = format!("L01.S{n:02}");
    core.set_position(SERIES, "L01", &segment, None, None)
        .unwrap();
}

fn thread(core: &Core, page: &str) -> Vec<ThreadMessage> {
    core.thread(SERIES, "L01", page).unwrap()
}

#[test]
fn that_lost_me_is_a_card_that_remembers_the_pick() {
    let (_env, core) = Env::installed();
    go(&core, 9);
    let first = core.lost_me(SERIES, "L01", "L01.S09", None).unwrap();
    assert_eq!(first.source, MessageSource::Course);
    let Card::LostMe {
        concepts,
        chosen_concept_id: None,
    } = &first.cards[0]
    else {
        panic!("{first:?}")
    };
    assert!(!concepts.is_empty() && concepts.len() <= 4);
    // Asking again before picking adds nothing.
    let again = core.lost_me(SERIES, "L01", "L01.S09", None).unwrap();
    assert_eq!(again.msg_id, first.msg_id);
    let pick = concepts[0].concept_id.clone();
    let request = "22222222-2222-4222-8222-000000000001";
    core.lost_on(request, SERIES, "L01", "L01.S09", &pick, None)
        .unwrap();
    let all = thread(&core, "L01.S09");
    assert_eq!(all.len(), 3);
    assert!(matches!(
        &all[0].cards[0],
        Card::LostMe { chosen_concept_id: Some(id), .. } if *id == pick
    ));
    assert!(matches!(
        &all[2].cards[0],
        Card::Result {
            plan_updated: None,
            ..
        }
    ));
}

#[test]
fn a_missed_check_that_adds_a_review_offers_it_until_it_is_done() {
    let (_env, core) = Env::installed();
    let course = course();
    // A deep question brings a check on what it builds on; missing that one opens a gap.
    ask(&core, 1, "L10", "L10.S02", "what is the chain rule?");
    let view = core.lecture_view(SERIES, "L10").unwrap();
    let (op, quiz) = view
        .items
        .iter()
        .filter_map(|i| match i {
            TimelineItem::Stop(stop) => Some(&stop.items),
            _ => None,
        })
        .flatten()
        .find_map(|op| op.quizzes.first().map(|q| (&op.op_id, &q.quiz_id)))
        .expect("a check in the review");
    let key = course.graph.remedial(quiz).unwrap().1;
    let wrong = (key.answer_index + 1) % key.choices.len();
    let result = core
        .answer_quiz(SERIES, "L10", quiz, Some(op), wrong as u32, None, None)
        .unwrap();
    assert!(!result.opened_gaps.is_empty());
    let offer = || {
        core.lesson_transcript(SERIES, "L10")
            .unwrap()
            .into_iter()
            .filter(|m| m.source == MessageSource::Course)
            .find_map(|m| m.cards.into_iter().next())
            .expect("an offer")
    };
    let Card::ReviewOffer {
        stop_id,
        minutes,
        done: false,
        concept_title,
        ..
    } = offer()
    else {
        panic!("{:?}", offer())
    };
    assert!(minutes > 0.0 && !concept_title.is_empty());
    let view = core.lecture_view(SERIES, "L10").unwrap();
    let ops: Vec<String> = view
        .items
        .iter()
        .filter_map(|i| match i {
            TimelineItem::Stop(s) if s.stop_id == stop_id => Some(&s.items),
            _ => None,
        })
        .flatten()
        .map(|o| o.op_id.clone())
        .collect();
    core.dismiss_ops(SERIES, "L10", &ops).unwrap();
    assert!(matches!(offer(), Card::ReviewOffer { done: true, .. }));
}

#[test]
fn the_lesson_thread_pages_from_the_newest_backwards() {
    let (_env, core) = Env::installed();
    for n in 1..=3 {
        let segment = format!("L01.S{:02}", n * 3);
        ask(&core, n, "L01", &segment, "what is a Jacobian?");
    }
    let page = |before: Option<&str>| core.lesson_thread(SERIES, "L01", before, 4).unwrap();
    let newest = page(None);
    assert_eq!((newest.messages.len(), newest.has_more), (4, true));
    assert_eq!(newest.messages[3].page_id, "L01.S09");
    let older = page(Some(&newest.messages[0].msg_id));
    assert_eq!((older.messages.len(), older.has_more), (2, false));
    assert_eq!(older.messages[0].page_id, "L01.S03");
    assert!(core.lesson_thread(SERIES, "L01", Some("nope"), 4).is_err());
    // Every engine result is a card, and what is taught elsewhere is linked.
    assert!(matches!(newest.messages[3].cards[0], Card::Result { .. }));
}

#[test]
fn the_panel_is_open_by_default_and_its_width_is_kept_in_range() {
    let (_env, core) = Env::installed();
    let mut settings = core.settings();
    assert!(settings.panel_open && settings.panel_width.is_none());
    settings.panel_open = false;
    settings.panel_width = Some(900.0);
    core.save_settings(&settings).unwrap();
    let saved = core.settings();
    assert!(!saved.panel_open);
    assert_eq!(saved.panel_width, Some(480.0));
}

/// UX 6.7. The match has no wildcard, so a new event does not compile until it has a name.
fn ag_ui(event: &TurnEvent) -> &'static [&'static str] {
    match event {
        TurnEvent::Started { .. } => &["RUN_STARTED", "TEXT_MESSAGE_START"],
        TurnEvent::Text(_) => &["TEXT_MESSAGE_CONTENT"],
        TurnEvent::Cards { .. } => &["CUSTOM:a2ui"],
        TurnEvent::Plan { .. } => &["STATE_DELTA"],
        TurnEvent::Done { .. } => &["TEXT_MESSAGE_END", "RUN_FINISHED"],
        TurnEvent::Failed(_) => &["RUN_ERROR"],
        TurnEvent::LimitReached { .. } => &["CUSTOM:limit_reached"],
    }
}

#[test]
fn every_turn_event_has_an_ag_ui_name() {
    let (_env, core) = Env::installed();
    let events = [
        TurnEvent::Started {
            msg_id: String::new(),
        },
        TurnEvent::Text(String::new()),
        TurnEvent::Cards { cards: Vec::new() },
        TurnEvent::Plan {
            result: ask(&core, 1, "L01", "L01.S09", "what is a Jacobian?"),
        },
        TurnEvent::Done {
            messages: Vec::new(),
        },
        TurnEvent::LimitReached { replies: 0 },
    ];
    assert!(events.iter().all(|e| !ag_ui(e).is_empty()));
}
