//! Events, topics and beliefs beside the course's records (PLAN 9a).

mod common;

use std::fs;

use common::*;
use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::app::Core;
use serde_json::Value;

const DAY: i64 = 86_400_000;

/// The checks of the first quiz step, with their correct choice.
fn checks() -> Vec<(String, u32, String)> {
    let lecture = json_of(course_dir().join("lectures/L01.json"));
    let mut out = Vec::new();
    for segment in lecture["segments"].as_array().unwrap() {
        for id in segment["content"]["quiz_ids"]
            .as_array()
            .into_iter()
            .flatten()
        {
            let quiz = lecture["quizzes"]
                .as_array()
                .unwrap()
                .iter()
                .find(|q| q["quiz_id"] == *id)
                .unwrap();
            out.push((
                id.as_str().unwrap().to_string(),
                quiz["answer_index"].as_u64().unwrap() as u32,
                quiz["concept_ids"][0].as_str().unwrap().to_string(),
            ));
        }
    }
    out
}

/// Three checks: right, wrong and right.
fn answer_three(env: &Env, core: &Core) {
    for (n, (id, right, _)) in checks().into_iter().take(3).enumerate() {
        env.advance(60_000);
        let choice = if n == 1 { u32::from(right == 0) } else { right };
        core.answer_quiz(
            SERIES,
            "L01",
            &id,
            None,
            choice,
            Some(Confidence::High),
            None,
        )
        .unwrap();
    }
}

fn event_files(env: &Env) -> Vec<String> {
    let dir = env.path("learner_repo/knowledge/events");
    let mut names: Vec<_> = fs::read_dir(dir)
        .map(|d| d.map(|e| e.unwrap().path()).collect())
        .unwrap_or_default();
    names.sort();
    names
        .iter()
        .map(|p| fs::read_to_string(p).unwrap())
        .collect()
}

fn events(env: &Env) -> Vec<Value> {
    event_files(env)
        .iter()
        .flat_map(|text| text.lines())
        .map(|line| serde_json::from_str(line).unwrap())
        .collect()
}

fn answers(env: &Env) -> Vec<Value> {
    let mut found = events(env);
    found.retain(|e| e["answer"].is_object());
    found
}

#[test]
fn three_answers_make_three_events_with_their_topics() {
    let (env, core) = Env::installed();
    core.set_utc_offset(-480);
    answer_three(&env, &core);

    let path = env.path("learner_repo/knowledge/events/2027-01.jsonl");
    assert!(path.is_file());
    let found = answers(&env);
    assert_eq!(found.len(), 3);
    for (event, (quiz, _, concept)) in found.iter().zip(checks()) {
        assert_eq!(event["answer"]["checkId"], quiz);
        assert_eq!(event["topicIds"][0], concept.as_str());
        assert_eq!(event["context"]["courseId"], SERIES);
        assert_eq!(event["context"]["lectureId"], "L01");
        assert!(!event["context"]["stepId"].as_str().unwrap().is_empty());
        assert_eq!(event["utcOffsetMinutes"], -480);
        assert_eq!(event["source"]["client"], "app");
        let device = fs::read_to_string(env.path("local/device_id")).unwrap();
        assert_eq!(event["source"]["deviceId"], device.as_str());
        assert_eq!(event["answer"]["attempt"], 1);
        assert_eq!(event["answer"]["confidence"], "CONFIDENCE_HIGH");
        assert_eq!(event["answer"].get("cued"), None);
    }
    assert_eq!(found[1]["answer"].get("correct"), None);
    // A guess is made only for a topic answered on before, from what came before.
    let mut seen = std::collections::HashSet::new();
    for event in &found {
        let before = !seen.insert(event["topicIds"][0].as_str().unwrap().to_string());
        assert_eq!(event["answer"]["expectedRecall"].is_number(), before);
    }

    // A second answer to a check the same day is not a first try.
    let (quiz, right, _) = checks().remove(1);
    core.answer_quiz(SERIES, "L01", &quiz, None, right, None, None)
        .unwrap();
    let found = answers(&env);
    assert_eq!(found[3]["answer"]["attempt"], 2);
    assert!(found[3]["answer"]["expectedRecall"].is_number());
}

/// The state the build before events wrote for `answer_three`.
#[test]
fn the_learner_state_is_byte_identical_to_the_build_before_events() {
    let (env, core) = Env::installed();
    core.set_utc_offset(330);
    answer_three(&env, &core);
    let before = include_str!("fixtures/state_before_events.json");
    assert_eq!(fs::read_to_string(env.state_path()).unwrap(), before);
}

#[test]
fn questions_predictions_help_and_exercises_are_events_too() {
    let (env, core) = Env::installed();
    let lecture = json_of(course_dir().join("lectures/L01.json"));
    let step = lecture["segments"]
        .as_array()
        .unwrap()
        .iter()
        .find(|s| !s["content"]["prediction"].is_null() || !s["prediction"].is_null())
        .map(|s| s["segment_id"].as_str().unwrap().to_string())
        .unwrap();
    core.resolve_prediction(
        SERIES,
        "L01",
        &step,
        Some("it doubles"),
        Some(Confidence::Low),
    )
    .unwrap();
    let exercise = lecture["exercises"][0]["exercise_id"].as_str().unwrap();
    core.set_exercise_status(SERIES, "L01", exercise, ExerciseStatus::InProgress)
        .unwrap();
    core.lost_on(
        "11111111-1111-4111-8111-111111111111",
        SERIES,
        "L01",
        "L01.S01",
        &checks()[0].2,
        None,
    )
    .unwrap();

    let found = events(&env);
    let of = |kind: &str| {
        let mut all = found.iter().filter(|e| e[kind].is_object());
        let first = all.next().unwrap_or_else(|| panic!("no {kind}: {found:?}"));
        assert!(all.next().is_none(), "two of {kind}");
        first.clone()
    };
    assert_eq!(of("prediction")["prediction"]["text"], "it doubles");
    assert_eq!(of("prediction")["context"]["stepId"], step.as_str());
    assert_eq!(of("exercise")["exercise"]["status"], "in_progress");
    assert_eq!(of("help")["help"]["kind"], "stepping_back");
    assert_eq!(of("help")["topicIds"][0], checks()[0].2.as_str());
    assert!(of("question")["question"]["text"]
        .as_str()
        .unwrap()
        .starts_with("What is "));
}

#[test]
fn an_old_journal_is_converted_once() {
    let (env, core) = Env::installed();
    core.set_utc_offset(60);
    answer_three(&env, &core);
    drop(core);
    let written = answers(&env);
    // As a repo from the build before: records, and nothing of what this one adds.
    fs::remove_dir_all(env.path("learner_repo/knowledge")).unwrap();
    fs::remove_file(env.path("local/converted.json")).unwrap();

    env.advance(DAY);
    let core = env.core();
    core.lecture_view(SERIES, "L01").unwrap();
    let once = event_files(&env);
    let converted = answers(&env);
    assert_eq!(converted.len(), 3);
    for (old, new) in written.iter().zip(&converted) {
        // Same ids and times; the guess before an old answer was never made.
        assert_eq!(new["eventId"], old["eventId"]);
        assert_eq!(new["at"], old["at"]);
        assert_eq!(new["topicIds"], old["topicIds"]);
        assert_eq!(new["answer"].get("expectedRecall"), None);
        // The journal's times are UTC, which says nothing of where the learner was.
        assert_eq!(old["utcOffsetMinutes"], 60);
        assert_eq!(new.get("utcOffsetMinutes"), None);
    }
    drop(core);
    env.core().lecture_view(SERIES, "L01").unwrap();
    assert_eq!(event_files(&env), once);
    // Nor does converting everything again add anything.
    fs::remove_file(env.path("local/converted.json")).unwrap();
    env.core().lecture_view(SERIES, "L01").unwrap();
    assert_eq!(event_files(&env), once);
}

#[test]
fn deleting_local_loses_nothing_the_teacher_knows() {
    let (env, core) = Env::installed();
    answer_three(&env, &core);
    let concept = checks()[0].2.clone();
    let before = core.why_this(SERIES, &concept).unwrap().unwrap();
    assert!(env.path("local/beliefs.json").is_file());
    drop(core);
    let events_before = event_files(&env);

    fs::remove_dir_all(env.path("local")).unwrap();
    let core = env.core();
    // The course has to be installed again: its record lived in local/.
    let known = core.topic_beliefs().unwrap();
    assert!(!known.is_empty());
    core.install_course(SERIES, &mut |_| {}).unwrap();
    let after = core.why_this(SERIES, &concept).unwrap().unwrap();
    assert_eq!(after.state, before.state);
    assert_eq!(after.reasons.len(), before.reasons.len());
    assert_eq!(event_files(&env), events_before);
    assert!(env.path("local/beliefs.json").is_file());
}

#[test]
fn why_this_shows_the_reasons_and_the_answers_behind_them() {
    let (env, core) = Env::installed();
    let concept = checks()[0].2.clone();
    let unseen = core.why_this(SERIES, &concept).unwrap().unwrap();
    assert_eq!(unseen.state, TopicStanding::NotSeen);
    assert!(unseen.reasons.is_empty());

    answer_three(&env, &core);
    let belief = core.why_this(SERIES, &concept).unwrap().unwrap();
    assert_eq!(belief.state, TopicStanding::Developing);
    let reason = &belief.reasons[0];
    assert!(reason.text.ends_with("answers right"), "{}", reason.text);
    let answer = &reason.evidence[0];
    assert_eq!(answer.kind, EvidenceKind::Answer);
    assert_eq!(answer.correct, Some(true));
    assert_eq!(answer.lecture_id, "L01");
    assert!(!answer.text.is_empty() && !answer.lecture_title.is_empty());
    assert!(core.why_this(SERIES, "no.such").unwrap().is_none());

    // The clock is passed in: a year on, less of it is likely remembered.
    let now = belief.recall_now.unwrap();
    env.advance(365 * DAY);
    let later = core.why_this(SERIES, &concept).unwrap().unwrap();
    assert!(later.recall_now.unwrap() < now);
}

#[test]
fn events_that_cannot_be_written_do_not_lose_the_answer() {
    let (env, core) = Env::installed();
    // A file where the events folder belongs.
    let folder = env.path("learner_repo/knowledge/events");
    fs::create_dir_all(folder.parent().unwrap()).unwrap();
    fs::write(&folder, "in the way").unwrap();
    answer_three(&env, &core);
    let quizzes = &env.state()["lecture_progress"]["L01"]["quizzes"];
    assert_eq!(quizzes.as_object().unwrap().len(), 3);

    // The next record brings the missed ones with it.
    fs::remove_file(&folder).unwrap();
    let (quiz, right, _) = checks().remove(1);
    core.answer_quiz(SERIES, "L01", &quiz, None, right, None, None)
        .unwrap();
    assert_eq!(answers(&env).len(), 4);
}

#[test]
fn topics_come_from_the_course_once_and_outlive_it() {
    let (env, core) = Env::installed();
    let path = env.path("learner_repo/knowledge/topics.jsonl");
    let first = fs::read_to_string(&path).unwrap();
    let graph = json_of(course_dir().join("concept_graph.json"));
    assert_eq!(
        first.lines().count(),
        graph["concepts"].as_array().unwrap().len()
    );
    let line: Value = serde_json::from_str(first.lines().next().unwrap()).unwrap();
    assert_eq!(line["topicId"], "math.vectors_matrices");
    assert_eq!(line["areaId"], "math");
    assert_eq!(line["concepts"][0]["confirmed"], true);

    core.remove_course(SERIES).unwrap();
    core.install_course(SERIES, &mut |_| {}).unwrap();
    assert_eq!(fs::read_to_string(&path).unwrap(), first);
}

#[test]
fn a_topic_the_learner_has_under_the_same_id_is_linked() {
    let env = Env::new();
    let path = env.path("learner_repo/knowledge/topics.jsonl");
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    let theirs = r#"{"topicId":"math.vectors_matrices","name":"Vectors","concepts":[{"courseId":"algebra","conceptId":"math.vectors_matrices","confirmed":true}]}"#;
    fs::write(&path, format!("{theirs}\n")).unwrap();
    let core = env.core();
    core.install_course(SERIES, &mut |_| {}).unwrap();
    let mine = core
        .why_this(SERIES, "math.vectors_matrices")
        .unwrap()
        .unwrap();
    assert_eq!(mine.topic_id, "math.vectors_matrices");
    // Their topic keeps its name and its link, and gains this course's.
    assert_eq!(mine.name, "Vectors");
    let text = fs::read_to_string(&path).unwrap();
    assert!(text.starts_with(theirs));
    let lines: Vec<Value> = text
        .lines()
        .map(|l| serde_json::from_str(l).unwrap())
        .filter(|l: &Value| l["topicId"] == "math.vectors_matrices")
        .collect();
    assert_eq!(lines.len(), 2);
    assert_eq!(lines[1]["concepts"].as_array().unwrap().len(), 2);
}

#[test]
fn a_stored_offset_is_kept_when_converting() {
    let (env, core) = Env::installed();
    answer_three(&env, &core);
    drop(core);
    let journal = env.path(&format!("learner_repo/state/{SERIES}/gap_journal.jsonl"));
    let text = fs::read_to_string(&journal)
        .unwrap()
        .replacen(".000Z\"", ".000+05:30\"", 1);
    fs::write(&journal, text).unwrap();
    fs::remove_dir_all(env.path("learner_repo/knowledge")).unwrap();
    fs::remove_file(env.path("local/converted.json")).unwrap();
    env.core().lecture_view(SERIES, "L01").unwrap();
    let offsets: Vec<Value> = answers(&env)
        .iter()
        .map(|e| e["utcOffsetMinutes"].clone())
        .collect();
    assert_eq!(offsets.iter().filter(|o| **o == 330).count(), 1);
    assert_eq!(offsets.iter().filter(|o| o.is_null()).count(), 2);
}

/// The plan's ops of a lecture.
fn ops(env: &Env) -> Vec<Value> {
    let path = format!("learner_repo/overlays/{SERIES}/L01.overlay.json");
    json_of(env.path(&path))["ops"].as_array().unwrap().clone()
}

#[test]
fn a_check_right_after_its_bridge_is_cued() {
    let (env, core) = Env::installed();
    core.lost_on(
        "11111111-1111-4111-8111-111111111111",
        SERIES,
        "L01",
        "L01.S10",
        "math.jacobian",
        None,
    )
    .unwrap();
    let all = ops(&env);
    assert!(all.iter().any(|o| o["type"] == "insert_bridge_card"));
    let check = all
        .iter()
        .find(|o| o["type"] == "insert_pop_question" && o["payload"]["diagnostic"].is_null())
        .unwrap_or_else(|| panic!("no check in {all:?}"));
    env.advance(60_000);
    core.answer_quiz(
        SERIES,
        "L01",
        check["payload"]["quiz_id"].as_str().unwrap(),
        check["op_id"].as_str(),
        check["payload"]["answer_index"].as_u64().unwrap() as u32,
        None,
        None,
    )
    .unwrap();
    assert_eq!(answers(&env)[0]["answer"]["cued"], true);
}

#[test]
fn a_hint_is_help_once_a_day() {
    let (env, core) = Env::installed();
    core.set_utc_offset(0);
    core.hint_shown(SERIES, "L01", "L01.S03");
    env.advance(60_000);
    core.hint_shown(SERIES, "L01", "L01.S03");
    let found = events(&env);
    assert_eq!(found.len(), 1);
    assert_eq!(found[0]["help"]["kind"], "hint");
    assert_eq!(found[0]["utcOffsetMinutes"], 0);
    env.advance(DAY);
    core.hint_shown(SERIES, "L01", "L01.S03");
    assert_eq!(events(&env).len(), 2);
    core.hint_shown(SERIES, "L01", "no.such");
    assert_eq!(events(&env).len(), 2);
}

fn erase_record(topic: &str, at: &str) -> String {
    format!("{{\"topicId\":\"{topic}\",\"at\":\"{at}\"}}\n")
}

#[test]
fn neither_conversion_nor_an_older_export_brings_back_what_was_erased() {
    let (env, core) = Env::installed();
    answer_three(&env, &core);
    let topic = checks()[0].2.clone();
    let named = |env: &Env| {
        events(env)
            .iter()
            .filter(|e| e["topicIds"].to_string().contains(&format!("\"{topic}\"")))
            .count()
    };
    assert!(named(&env) > 0);
    let export = env.path("before.zip");
    core.export_data(export.to_str().unwrap()).unwrap();

    let record = env.path("learner_repo/knowledge/erased.jsonl");
    fs::write(&record, erase_record(&topic, "2027-02-01T00:00:00Z")).unwrap();
    // The export from before still holds the events.
    core.import_data(export.to_str().unwrap()).unwrap();
    core.lecture_view(SERIES, "L01").unwrap();
    assert!(fs::read_to_string(&record).unwrap().contains(&topic));
    assert_eq!(named(&env), 0);
    assert!(core.why_this(SERIES, &topic).unwrap().is_none());

    // The record is part of what is exported.
    let after = env.path("after.zip");
    core.export_data(after.to_str().unwrap()).unwrap();
    let mut zip = zip::ZipArchive::new(fs::File::open(after).unwrap()).unwrap();
    assert!(zip.by_name("learner_repo/knowledge/erased.jsonl").is_ok());

    // Nor does starting fresh forget it.
    core.start_fresh().unwrap();
    assert!(fs::read_to_string(&record).unwrap().contains(&topic));
}

#[test]
fn saved_beliefs_are_read_back_while_current() {
    let (env, core) = Env::installed();
    answer_three(&env, &core);
    let concept = checks()[0].2.clone();
    let first = core.why_this(SERIES, &concept).unwrap().unwrap();
    let path = env.path("local/beliefs.json");
    let mark = |version: Option<u32>| {
        let mut saved = json_of(path.clone());
        for topic in saved["topics"].as_array_mut().unwrap() {
            topic["recallNow"] = 0.125.into();
        }
        if let Some(version) = version {
            saved["version"] = version.into();
        }
        fs::write(&path, saved.to_string()).unwrap();
    };
    let recall = || core.why_this(SERIES, &concept).unwrap().unwrap().recall_now;

    mark(None);
    assert_eq!(recall(), Some(0.125));
    // Beliefs of other rules, and beliefs grown old, are calculated again.
    mark(Some(0));
    assert_eq!(recall(), first.recall_now);
    mark(None);
    env.advance(2 * 3_600_000);
    assert_ne!(recall(), Some(0.125));
    // As are beliefs of other events.
    mark(None);
    let (quiz, right, _) = checks().remove(1);
    core.answer_quiz(SERIES, "L01", &quiz, None, right, None, None)
        .unwrap();
    assert_ne!(recall(), Some(0.125));
}

#[cfg(unix)]
#[test]
fn a_linked_events_folder_is_not_written_through() {
    let (env, core) = Env::installed();
    let outside = tempfile::tempdir().unwrap();
    let folder = env.path("learner_repo/knowledge/events");
    std::os::unix::fs::symlink(outside.path(), &folder).unwrap();
    answer_three(&env, &core);
    assert_eq!(fs::read_dir(outside.path()).unwrap().count(), 0);
}
