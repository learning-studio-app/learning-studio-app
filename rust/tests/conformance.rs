//! C1, C3, C7, C8, C9 and the real course's shape (R2).

mod common;

use std::collections::HashMap;

use common::*;
use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::engine;
use serde_json::{json, Value};

#[test]
fn course_has_the_expected_shape() {
    let course = course();
    assert_eq!(course.lecture_ids.len(), 24);
    assert_eq!(course.lectures().count(), 24);
    assert_eq!(course.graph.list.len(), 71);
    let edges: usize = course
        .graph
        .list
        .iter()
        .map(|c| c.prerequisites.len())
        .sum();
    assert_eq!(edges, 133);
    let mut kinds: HashMap<String, usize> = HashMap::new();
    let (mut quizzes, mut gates) = (0, 0);
    for lecture in course.lectures() {
        quizzes += lecture.quizzes.len();
        for seg in &lecture.segments {
            *kinds.entry(format!("{:?}", seg.kind)).or_default() += 1;
            gates += usize::from(seg.prediction.is_some());
        }
    }
    let expected = [
        ("Reading", 137),
        ("Exercise", 96),
        ("Video", 77),
        ("Quiz", 74),
        ("Paper", 64),
        ("Diagram", 26),
        ("Manim", 25),
        ("Break", 24),
        ("Recap", 24),
    ];
    for (kind, count) in expected {
        assert_eq!(kinds.get(kind), Some(&count), "{kind}");
    }
    assert_eq!(kinds.values().sum::<usize>(), 547);
    assert_eq!((quizzes, gates), (240, 64));
}

#[test]
fn classification_vectors() {
    let course = course();
    let vectors = json_of(course_dir().join("examples/gap_engine_test_vectors.json"));
    let cases = vectors["classification"].as_array().unwrap();
    assert_eq!(cases.len(), 27);
    for case in cases {
        let input = &case["input"];
        let text = |k: &str| input[k].as_str();
        let lecture = text("lecture_id").unwrap();
        let concept = text("primary_concept_id");
        let mastery = input["mastery"].as_f64();
        let record = engine::classify(
            &course,
            lecture,
            text("segment_id"),
            concept,
            text("probe").unwrap(),
            mastery,
        );
        let got = record.to_json();
        for (key, value) in case["expected"].as_object().unwrap() {
            let same = match value.as_f64() {
                Some(n) => got[key].as_f64() == Some(n),
                None => got[key] == *value,
            };
            assert!(same, "{} {key}: {} != {value}", case["name"], got[key]);
        }
        let plan = engine::plan_ops(&course, lecture, text("segment_id"), &record, &|c| {
            mastery.filter(|_| Some(c) == concept)
        });
        let ops: Vec<Value> = plan
            .ops
            .iter()
            .map(|o| {
                json!({
                    "lecture_id": o.lecture_id, "type": o.op_type, "position": o.position,
                    "concept_id": o.payload["concept_id"],
                })
            })
            .collect();
        assert_eq!(Value::from(ops), case["expected_ops"], "{}", case["name"]);
        assert_eq!(
            json!(plan.frontier),
            case["expected_frontier"],
            "{}",
            case["name"]
        );
    }
}

#[test]
fn text_detection_vectors() {
    let course = course();
    let vectors = json_of(course_dir().join("examples/gap_engine_test_vectors.json"));
    let cases = vectors["text_detection"].as_array().unwrap();
    assert_eq!(cases.len(), 20);
    for case in cases {
        let question = case["question"].as_str().unwrap();
        assert_eq!(
            engine::detect_probe(&course.policy, question),
            case["expected_probe"].as_str().unwrap(),
            "{question}"
        );
        let hits: Vec<String> = engine::detect_concepts(&course, question)
            .into_iter()
            .map(|h| h.concept_id)
            .collect();
        assert_eq!(json!(hits), case["expected_concepts"], "{question}");
        assert_eq!(
            json!(hits.first()),
            case["expected_primary_concept_id"],
            "{question}"
        );
    }
}

#[test]
fn example_overlay_composes() {
    let course = course();
    let overlay = json_of(course_dir().join("examples/overlays/L01.overlay.example.json"));
    let lecture = course.lecture("L01").unwrap();
    let timeline = engine::compose(lecture, &overlay);
    let at = lecture
        .segments
        .iter()
        .position(|s| s.segment_id == "L01.S09")
        .unwrap();
    let types: Vec<&str> = timeline.segments[at]
        .1
        .iter()
        .filter_map(|o| o["type"].as_str())
        .collect();
    // The example adds the tutor's annotation after the three local ops.
    assert_eq!(
        types,
        [
            "insert_bridge_card",
            "insert_pop_question",
            "insert_pop_question",
            "annotate_segment"
        ]
    );
}

/// J2, then C3: the journal example's mastery trajectory through the real core.
#[test]
fn canonical_question_to_resolved_gap() {
    let (env, core) = Env::installed();
    let result = ask(&core, 1, "L01", "L01.S09", "Wait, what is a Jacobian?");
    let class = result.classification.clone().unwrap();
    assert_eq!(class.concept.concept_id, "math.jacobian");
    assert_eq!(class.severity, Severity::Moderate);
    assert!(!result.low_confidence && !result.already_in_place);
    assert_eq!(result.stop_id.as_deref(), Some("after:L01.S09"));
    let added: Vec<(OpKind, &str)> = result
        .added
        .iter()
        .map(|o| (o.kind, o.lecture_id.as_str()))
        .collect();
    assert_eq!(
        added,
        [
            (OpKind::Bridge, "L01"),
            (OpKind::Check, "L01"),
            (OpKind::Check, "L01"),
            (OpKind::Warmup, "L04")
        ]
    );
    let view = core.lecture_view(SERIES, "L01").unwrap();
    assert_eq!(view.added_min, 6.0);
    assert_eq!(view.pending_review_min, 6.0);
    let mastery = || env.state()["concept_mastery"]["math.jacobian"].clone();
    assert_eq!(mastery()["mastery"], json!(0.21));

    // The same request id again: one question, one set of ops.
    let version = env.state()["version"].clone();
    let again = ask(&core, 1, "L01", "L01.S09", "Wait, what is a Jacobian?");
    assert_eq!(again.question_id, result.question_id);
    assert_eq!(again.added.len(), 4);
    assert_eq!(env.state()["version"], version);

    let stop = view
        .items
        .iter()
        .find_map(|i| match i {
            TimelineItem::Stop(s) if s.stop_id == "after:L01.S09" => Some(s.clone()),
            _ => None,
        })
        .unwrap();
    assert_eq!(stop.items.len(), 3);
    assert_eq!(stop.est_min, 6.0);
    for (op, expected) in stop.items[1..].iter().zip([0.447, 0.6129]) {
        let quiz = &op.quizzes[0];
        let right = env.overlay("L01")["ops"]
            .as_array()
            .unwrap()
            .iter()
            .find(|o| o["op_id"] == json!(op.op_id))
            .unwrap()["payload"]["answer_index"]
            .as_u64()
            .unwrap();
        env.advance(1000);
        let answered = core
            .answer_quiz(
                SERIES,
                "L01",
                &quiz.quiz_id,
                quiz.op_id.as_deref(),
                right as u32,
                None,
                None,
            )
            .unwrap();
        assert!(answered.verdict.correct);
        assert_eq!(mastery()["mastery"], json!(expected));
    }
    assert_eq!(mastery()["consecutive_correct"], json!(2));
    assert_eq!(mastery()["status"], json!("proficient"));
    let state = env.state();
    let gap = state["gaps"].as_object().unwrap().values().next().unwrap();
    assert_eq!(gap["status"], json!("resolved"));
    let review = core.review_overview(SERIES).unwrap();
    assert!(review.suggested.is_empty());
    assert_eq!(review.closed.len(), 1);
    let types: Vec<Value> = env.journal().iter().map(|e| e["type"].clone()).collect();
    assert_eq!(types.last(), Some(&json!("gap_resolved")));
    env.assert_schema_valid();
}

#[test]
fn show_when_hides_remedial_quizzes_until_evidence() {
    use rust_lib_learning_studio::reducer::show_when;
    let course = course();
    let rule = json!({ "mode": "if_any", "conditions": [
        { "type": "mastery_below", "concept_id": "math.jacobian", "threshold": 0.6 },
        { "type": "missed", "quiz_id": "L01.Q01" },
    ]});
    let mut state = json!({ "concept_mastery": {}, "lecture_progress": {} });
    assert!(!show_when(&course, &state, "L01", Some(&rule)));
    state["concept_mastery"]["math.jacobian"] = json!({ "evidence_count": 1, "mastery": 0.2 });
    assert!(show_when(&course, &state, "L01", Some(&rule)));
    state["concept_mastery"] = json!({});
    state["lecture_progress"]["L01"] =
        json!({ "quizzes": { "L01.Q01": { "attempts": 1, "correct": false } } });
    assert!(show_when(&course, &state, "L01", Some(&rule)));
    assert!(show_when(&course, &state, "L01", None));
}
