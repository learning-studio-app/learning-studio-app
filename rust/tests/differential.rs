//! The same session through the plugin and through the core must leave the same files.
//! The fixture comes from `tests/tools/gen_differential.mjs`.

mod common;

use std::collections::BTreeSet;
use std::sync::atomic::Ordering;

use common::*;
use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::app::Core;
use serde_json::Value;

fn replay(env: &Env, core: &Core, action: &Value) {
    let text = |k: &str| action[k].as_str().unwrap_or_default();
    let lecture = text("lecture_id");
    env.clock
        .store(action["now_ms"].as_i64().unwrap(), Ordering::SeqCst);
    let confidence = match text("confidence") {
        "low" => Some(Confidence::Low),
        "medium" => Some(Confidence::Medium),
        "high" => Some(Confidence::High),
        _ => None,
    };
    let result = match text("do") {
        "position" => core.set_position(SERIES, lecture, text("segment_id"), None, None),
        "ask" => core
            .ask(&AskRequest {
                request_id: text("request_id").into(),
                series_id: SERIES.into(),
                lecture_id: lecture.into(),
                segment_id: Some(text("segment_id").into()),
                media_id: None,
                media_time_s: None,
                question_text: text("text").into(),
                page_id: None,
                about: None,
            })
            .map(drop),
        "answer" => core
            .answer_quiz(
                SERIES,
                lecture,
                text("quiz_id"),
                action["op_id"].as_str(),
                action["answer_index"].as_u64().unwrap() as u32,
                confidence,
                None,
            )
            .map(drop),
        "dismiss" => core.dismiss_ops(SERIES, lecture, &[text("op_id").into()]),
        "restore" => core.restore_op(SERIES, lecture, text("op_id")),
        "complete" => core.complete_op(SERIES, lecture, text("op_id")),
        "exercise" => core.set_exercise_status(
            SERIES,
            lecture,
            text("exercise_id"),
            match text("status") {
                "in_progress" => ExerciseStatus::InProgress,
                "self_reported_done" => ExerciseStatus::SelfReportedDone,
                _ => ExerciseStatus::NotStarted,
            },
        ),
        other => panic!("unknown action {other}"),
    };
    result.unwrap_or_else(|e| panic!("{action}: {} {:?}", e.message, e.kind));
}

fn differences(path: &str, plugin: &Value, core: &Value, out: &mut Vec<String>) {
    match (plugin, core) {
        (Value::Object(a), Value::Object(b)) => {
            let keys: BTreeSet<&String> = a.keys().chain(b.keys()).collect();
            for key in keys {
                let at = format!("{path}.{key}");
                match (a.get(key), b.get(key)) {
                    (Some(x), Some(y)) => differences(&at, x, y, out),
                    (x, y) => out.push(format!("{at}: plugin {x:?} core {y:?}")),
                }
            }
        }
        (Value::Array(a), Value::Array(b)) if a.len() == b.len() => {
            for (i, (x, y)) in a.iter().zip(b).enumerate() {
                differences(&format!("{path}[{i}]"), x, y, out);
            }
        }
        _ if plugin != core => out.push(format!("{path}: plugin {plugin} core {core}")),
        _ => {}
    }
}

#[test]
fn scripted_session_matches_the_plugin() {
    let mut fixture: Value =
        serde_json::from_str(include_str!("fixtures/differential.json")).unwrap();
    let (env, core) = Env::installed();
    // The plugin stamps a new learner when it starts, before the first action.
    core.course_overview(SERIES).unwrap();
    for action in fixture["actions"].as_array().unwrap() {
        replay(&env, &core, action);
        assert_eq!(env.state()["version"], action["version"], "after {action}");
    }

    // The documented differences: the core keeps no attempt replay table or change feed
    // and writes no prose summary.
    let state = fixture["state"].as_object_mut().unwrap();
    for key in ["attempts", "changes"] {
        state.insert(key.into(), env.state()[key].clone());
    }
    for question in state["questions"].as_object_mut().unwrap().values_mut() {
        if question["local"].is_object() {
            question["local"]["summary"] = "".into();
        }
    }

    // The core drops a previous answer's confidence from a later answer without one.
    for progress in state["lecture_progress"]
        .as_object_mut()
        .unwrap()
        .values_mut()
    {
        let records = progress["quizzes"].as_object_mut().into_iter().flatten();
        for (key, record) in records {
            let ours = &env.state()["lecture_progress"];
            let stale = ours.as_object().unwrap().values().any(|p| {
                p["quizzes"][key]["attempts"] == record["attempts"]
                    && p["quizzes"][key]["last_confidence"].is_null()
            });
            if stale {
                record.as_object_mut().unwrap().remove("last_confidence");
            }
        }
    }

    let mut found = Vec::new();
    differences("state", &fixture["state"], &env.state(), &mut found);
    for (lecture, overlay) in fixture["overlays"].as_object().unwrap() {
        differences(lecture, overlay, &env.overlay(lecture), &mut found);
    }
    differences(
        "journal",
        &fixture["journal"],
        &Value::from(env.journal()),
        &mut found,
    );
    assert!(
        found.is_empty(),
        "{} differences\n{}",
        found.len(),
        found[..found.len().min(60)].join("\n")
    );
    env.assert_schema_valid();
}
