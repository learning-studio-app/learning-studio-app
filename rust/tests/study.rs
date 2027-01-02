//! R4–R16 through the core, on the real course.

mod common;

use common::*;
use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::app::Core;
use rust_lib_learning_studio::views::{is_test_command, powershell};
use serde_json::{json, Value};

const DAY: i64 = 86_400_000;

fn steps(view: &LectureView) -> Vec<StepView> {
    view.items
        .iter()
        .filter_map(|i| match i {
            TimelineItem::Step(s) => Some(s.clone()),
            _ => None,
        })
        .collect()
}

fn stops(view: &LectureView) -> Vec<ReviewStop> {
    view.items
        .iter()
        .filter_map(|i| match i {
            TimelineItem::Stop(s) => Some(s.clone()),
            _ => None,
        })
        .collect()
}

/// The correct (or a wrong) choice of an op's check, from the stored files.
fn choice(env: &Env, lecture: &str, op: &OpView, quiz: &QuizView, right: bool) -> u32 {
    let course = course();
    let correct = match course.graph.remedial(&quiz.quiz_id) {
        Some((_, q)) => q.answer_index,
        None => env.overlay(lecture)["ops"]
            .as_array()
            .unwrap()
            .iter()
            .find(|o| o["op_id"] == json!(op.op_id))
            .unwrap()["payload"]["answer_index"]
            .as_u64()
            .unwrap() as usize,
    };
    let pick = if right {
        correct
    } else {
        (correct + 1) % quiz.choices.len()
    };
    pick as u32
}

fn answer(
    core: &Core,
    lecture: &str,
    quiz: &QuizView,
    index: u32,
    confidence: Option<Confidence>,
) -> QuizResult {
    core.answer_quiz(
        SERIES,
        lecture,
        &quiz.quiz_id,
        quiz.op_id.as_deref(),
        index,
        confidence,
        None,
    )
    .unwrap()
}

#[test]
fn every_lecture_renders_and_every_command_is_copyable() {
    let (_env, core) = Env::installed();
    let mut commands = 0;
    for n in 1..=24 {
        let id = format!("L{n:02}");
        let view = core.lecture_view(SERIES, &id).unwrap();
        assert_eq!(view.items.len(), steps(&view).len());
        assert_eq!(view.resume_index, 0);
        for step in steps(&view) {
            if let Some(exercise) = step.exercise {
                if let Some(last) = exercise.commands_posix.last() {
                    commands += 1;
                    assert!(is_test_command(last), "{last}");
                    assert_eq!(exercise.commands_posix.len(), 4);
                    assert!(exercise.commands_posix[2]
                        .starts_with("cd course-llm-research-engineer/labs/"));
                    let windows = exercise.commands_powershell.last().unwrap();
                    assert!(!windows.starts_with("LAB_STARTER="), "{windows}");
                }
            }
            assert!(step
                .quizzes
                .iter()
                .all(|q| q.choices.len() >= 2 && q.last.is_none()));
        }
        core.lecture_detail(SERIES, &id).unwrap();
    }
    assert_eq!(commands, 96);
    assert_eq!(
        powershell("LAB_STARTER=1 python -m pytest lab_test.py::A"),
        "$env:LAB_STARTER=\"1\"; python -m pytest lab_test.py::A"
    );
    assert_eq!(powershell("python -m pytest a.py"), "python -m pytest a.py");
    for bad in [
        "rm -rf /",
        "python -m pytest a; rm x",
        "python -m pytest $(x)",
        "pytest a",
    ] {
        assert!(!is_test_command(bad), "{bad}");
    }
}

#[test]
fn concepts_cover_the_five_tiers() {
    let (_env, core) = Env::installed();
    let rows = core.concepts(SERIES).unwrap();
    let counts: Vec<usize> = (1..=5)
        .map(|t| rows.iter().filter(|c| c.tier == t).count())
        .collect();
    assert_eq!(counts, [14, 11, 16, 14, 16]);
    assert!(rows
        .iter()
        .all(|c| c.status == ConceptStatus::Unknown && !c.tier_name.is_empty()));
    let detail = core.concept_detail(SERIES, "math.jacobian").unwrap();
    assert!(!detail.prerequisites.is_empty() && !detail.dependents.is_empty());
    assert!(!detail.summary_md.is_empty() && detail.open_gap_id.is_none());
}

#[test]
fn position_done_predictions_and_resume() {
    let (env, core) = Env::installed();
    core.set_position(SERIES, "L01", "L01.S01", None, None)
        .unwrap();
    let version = env.state()["version"].clone();
    core.set_position(SERIES, "L01", "L01.S01", None, None)
        .unwrap();
    assert_eq!(env.state()["version"], version, "nothing changed");
    core.set_step_done(SERIES, "L01", "L01.S01", true).unwrap();
    core.set_position(SERIES, "L01", "L01.S02", None, None)
        .unwrap();

    let overview = core.course_overview(SERIES).unwrap();
    let resume = overview.resume.unwrap();
    assert_eq!((resume.step_number, resume.step_count), (2, 27));
    assert!(resume.started && resume.minutes_left < 120.0 && overview.hours_done > 0.0);
    let view = core.lecture_view(SERIES, "L01").unwrap();
    assert_eq!(view.resume_index, 1);
    assert_eq!(view.status, LectureStatus::InProgress);
    core.set_step_done(SERIES, "L01", "L01.S01", false).unwrap();
    assert!(!steps(&core.lecture_view(SERIES, "L01").unwrap())[0].done);

    for step in steps(&view) {
        core.set_step_done(SERIES, "L01", &step.segment_id, true)
            .unwrap();
    }
    let overview = core.course_overview(SERIES).unwrap();
    assert_eq!(overview.lectures_completed, 1);
    assert_eq!(overview.resume.unwrap().lecture_id, "L02");

    let gate = steps(&view)
        .into_iter()
        .find(|s| s.prediction.is_some())
        .unwrap();
    assert!(gate.prediction.unwrap().key_idea_md.is_none());
    let blank = core.resolve_prediction(SERIES, "L01", &gate.segment_id, Some("  "), None);
    assert_eq!(blank.unwrap_err().kind, ErrorKind::Invalid);
    let resolved = core
        .resolve_prediction(
            SERIES,
            "L01",
            &gate.segment_id,
            Some("one pass"),
            Some(Confidence::Low),
        )
        .unwrap();
    assert_eq!(resolved.status, PredictionStatus::Committed);
    assert!(resolved.key_idea_md.is_some());
    let again = core
        .resolve_prediction(SERIES, "L01", &gate.segment_id, None, None)
        .unwrap();
    assert_eq!(again.status, PredictionStatus::Committed);

    core.set_scroll_offset(SERIES, "L01.S04", 120.5).unwrap();
    assert_eq!(core.scroll_offset(SERIES, "L01.S04"), 120.5);
    assert_eq!(core.scroll_offset(SERIES, "L01.S05"), 0.0);
    let mut settings = core.settings();
    assert_eq!(settings.reading_size, 2);
    settings.theme = ThemeChoice::Dark;
    settings.last_series_id = Some(SERIES.into());
    core.save_settings(&settings).unwrap();
    drop(core);
    assert_eq!(env.core().settings().theme, ThemeChoice::Dark);
    env.assert_schema_valid();
}

#[test]
fn quizzes_exercises_and_review_cards() {
    let (env, core) = Env::installed();
    let view = core.lecture_view(SERIES, "L01").unwrap();
    let quiz_step = steps(&view)
        .into_iter()
        .find(|s| s.kind == StepKind::Quiz)
        .unwrap();
    let quiz = quiz_step.quizzes[0].clone();
    let key = course()
        .lecture("L01")
        .unwrap()
        .quiz(&quiz.quiz_id)
        .unwrap()
        .key
        .answer_index as u32;
    let wrong = (key + 1) % quiz.choices.len() as u32;
    let missed = answer(&core, "L01", &quiz, wrong, Some(Confidence::High));
    assert!(!missed.verdict.correct && missed.verdict.high_confidence_miss);
    assert_eq!(missed.verdict.correct_index, key);
    let solved = answer(&core, "L01", &quiz, key, None);
    assert!(solved.verdict.correct && solved.next_due_at.is_some());
    let mastery = env.state()["concept_mastery"].clone();
    // After a correct answer nothing counts until the card is due.
    answer(&core, "L01", &quiz, wrong, None);
    assert_eq!(env.state()["concept_mastery"], mastery);
    let seen = steps(&core.lecture_view(SERIES, "L01").unwrap())
        .into_iter()
        .flat_map(|s| s.quizzes)
        .find(|q| q.quiz_id == quiz.quiz_id)
        .unwrap();
    assert_eq!(seen.attempts, 3);
    assert!(!seen.last.unwrap().high_confidence_miss);

    assert!(core.due_cards(SERIES).unwrap().is_empty());
    let later = core.review_overview(SERIES).unwrap();
    assert_eq!((later.due_count, later.card_count), (0, 1));
    assert_eq!(later.upcoming.len(), 1);
    env.advance(400 * DAY);
    let due = core.due_cards(SERIES).unwrap();
    assert_eq!(due.len(), 1);
    assert_eq!(core.course_overview(SERIES).unwrap().review_badge, 1);
    let reviewed = core
        .answer_due_card(SERIES, &due[0].card_id, key, Some(Confidence::Medium))
        .unwrap();
    assert!(reviewed.verdict.correct);
    assert!(core.due_cards(SERIES).unwrap().is_empty());

    let status = ExerciseStatus::SelfReportedDone;
    core.set_exercise_status(SERIES, "L01", "L01.EX1", status)
        .unwrap();
    let exercise = steps(&core.lecture_view(SERIES, "L01").unwrap())
        .into_iter()
        .filter_map(|s| s.exercise)
        .find(|e| e.exercise_id == "L01.EX1")
        .unwrap();
    assert_eq!(exercise.status, status);
    let observed = core.set_exercise_status(SERIES, "L01", "L01.EX1", ExerciseStatus::TestsPassed);
    assert_eq!(observed.unwrap_err().kind, ErrorKind::Invalid);
    env.assert_schema_valid();
}

#[test]
fn stops_can_be_completed_dismissed_and_restored() {
    let (env, core) = Env::installed();
    ask(&core, 1, "L01", "L01.S09", "Wait, what is a Jacobian?");
    let stop = stops(&core.lecture_view(SERIES, "L01").unwrap()).remove(0);
    assert_eq!(
        (stop.place, stop.after_step_number),
        (StopPlace::AfterStep, 9)
    );
    let bridge = &stop.items[0];
    assert_eq!(
        bridge.question_text.as_deref(),
        Some("Wait, what is a Jacobian?")
    );
    assert_eq!(bridge.resources.len(), 3);
    let check = &stop.items[1];
    assert_eq!(
        core.complete_op(SERIES, "L01", &check.op_id)
            .unwrap_err()
            .kind,
        ErrorKind::Invalid
    );
    core.complete_op(SERIES, "L01", &bridge.op_id).unwrap();
    let all: Vec<String> = stop.items.iter().map(|o| o.op_id.clone()).collect();
    core.dismiss_ops(SERIES, "L01", &all).unwrap();
    let view = core.lecture_view(SERIES, "L01").unwrap();
    assert_eq!((view.added_min, view.pending_review_min), (4.0, 0.0));
    core.restore_op(SERIES, "L01", &check.op_id).unwrap();
    assert_eq!(core.lecture_view(SERIES, "L01").unwrap().added_min, 5.0);

    // Asking again does not bring back what the learner dismissed.
    let again = ask(&core, 2, "L01", "L01.S09", "What is a Jacobian again?");
    assert!(again.added.is_empty() && again.already_in_place);

    let review = core.review_overview(SERIES).unwrap();
    assert_eq!(review.suggested.len(), 1);
    let gap = &review.suggested[0];
    assert!(gap.minutes_left > 0.0 && gap.target.is_some() && gap.question.is_some());
    core.dismiss_gap(SERIES, &gap.gap_id).unwrap();
    let review = core.review_overview(SERIES).unwrap();
    assert!(review.suggested.is_empty() && review.closed.is_empty());
    assert_eq!(
        core.lecture_view(SERIES, "L01").unwrap().pending_review_min,
        0.0
    );
    env.assert_schema_valid();
}

#[test]
fn overflow_waits_for_room() {
    let (env, core) = Env::installed();
    let topics = [
        "entropy",
        "gradient",
        "chain rule",
        "softmax",
        "KL divergence",
        "eigenvalue",
        "Jacobian",
    ];
    let results: Vec<AskResult> = topics
        .iter()
        .enumerate()
        .map(|(i, t)| {
            ask(
                &core,
                i as u32,
                "L05",
                "L05.S02",
                &format!("What is a {t}?"),
            )
        })
        .collect();
    let over = results
        .iter()
        .flat_map(|r| &r.added)
        .find(|o| o.overflow && o.lecture_id == "L05")
        .expect("cap reached")
        .clone();
    assert!(core.lecture_view(SERIES, "L05").unwrap().added_min <= 30.0);
    assert_eq!(
        core.restore_op(SERIES, "L05", &over.op_id)
            .unwrap_err()
            .kind,
        ErrorKind::CapReached
    );
    env.assert_schema_valid();
}

#[test]
fn a_gate_passes_or_shows_its_bridge() {
    for pass in [true, false] {
        let (env, core) = Env::installed();
        ask(&core, 1, "L04", "L04.S01", "What is a Jacobian?");
        let find = || {
            stops(&core.lecture_view(SERIES, "L10").unwrap())
                .into_iter()
                .flat_map(|s| s.items)
                .find(|o| o.kind == OpKind::Gate)
                .expect("gate")
        };
        let gate = find();
        assert_eq!((gate.min_correct, gate.gate_passed), (Some(2), None));
        for (i, quiz) in gate.quizzes.iter().take(2).enumerate() {
            let right = pass || i > 0;
            let index = choice(&env, "L10", &gate, quiz, right);
            answer(&core, "L10", quiz, index, None);
        }
        for quiz in find().quizzes.iter().filter(|q| q.attempts == 0) {
            let index = choice(&env, "L10", &gate, quiz, true);
            answer(&core, "L10", quiz, index, None);
        }
        let after = find();
        assert_eq!(after.gate_passed, Some(pass));
        assert_eq!(after.body_md.contains("**Short bridge**"), !pass);
        env.assert_schema_valid();
    }
}

#[test]
fn the_learner_can_correct_the_concept() {
    let (env, core) = Env::installed();
    let first = ask(&core, 1, "L01", "L01.S09", "Wait, what is a Jacobian?");
    let changed = core
        .choose_concept(SERIES, &first.question_id, "math.gradient", None)
        .unwrap();
    let class = changed.classification.unwrap();
    assert_eq!(class.concept.concept_id, "math.gradient");
    assert!(!changed.low_confidence);
    assert!(changed
        .added
        .iter()
        .all(|o| first.added.iter().all(|p| p.op_id != o.op_id)));
    let mastery = env.state()["concept_mastery"]["math.jacobian"].clone();
    assert_eq!(mastery["evidence_count"], json!(0));
    let ops = env.overlay("L01")["ops"].as_array().unwrap().clone();
    let old: Vec<&Value> = ops
        .iter()
        .filter(|o| o["origin"]["concept_id"] == json!("math.jacobian"))
        .collect();
    assert!(old.iter().all(|o| o["status"] == json!("dismissed")));

    // Choosing the first concept again revives what this question had.
    let back = core
        .choose_concept(SERIES, &first.question_id, "math.jacobian", None)
        .unwrap();
    assert!(!back.added.is_empty());
    env.assert_schema_valid();
}

#[test]
fn questions_are_cleaned_bounded_and_listed() {
    let (env, core) = Env::installed();
    let request = |n: u32, text: String| AskRequest {
        request_id: format!("22222222-2222-4222-8222-{n:012}"),
        series_id: SERIES.into(),
        lecture_id: "L01".into(),
        segment_id: Some("L01.S02".into()),
        media_id: Some("L01.M1".into()),
        media_time_s: Some(12.34),
        question_text: text,
        page_id: None,
        about: None,
    };
    for bad in [" \u{1} ".to_string(), "x".repeat(4001)] {
        assert_eq!(
            core.ask(&request(1, bad)).unwrap_err().kind,
            ErrorKind::Invalid
        );
    }
    let result = core.ask(&request(2, "Huh\u{0}?".into())).unwrap();
    assert!(result.classification.is_none() && result.added.is_empty());
    assert!(core.ask(&request(2, "Different".into())).is_err());
    let detail = core.lecture_detail(SERIES, "L01").unwrap();
    assert_eq!(detail.questions[0].question_text, "Huh ?");
    assert_eq!(detail.questions[0].step_number, Some(2));
    assert_eq!(
        env.state()["questions"][&result.question_id]["context"]["media_time_s"],
        json!(12.3)
    );
    env.advance(15 * DAY);
    assert!(core.ask(&request(2, "Huh\u{0}?".into())).is_err());
    assert_eq!(
        env.state()["questions"][&result.question_id]["status"],
        json!("expired")
    );
    env.assert_schema_valid();
}

#[test]
fn notes_are_kept_per_step() {
    let (env, core) = Env::installed();
    let note = core
        .save_note(
            SERIES,
            "L01",
            "L01.S02",
            None,
            " Title \n here ",
            "Body\r\n",
        )
        .unwrap();
    assert_eq!(
        (note.title.as_str(), note.body_md.as_str()),
        ("Title here", "Body")
    );
    env.advance(1000);
    let edited = core
        .save_note(SERIES, "L01", "L01.S02", Some(&note.note_id), "New", "Text")
        .unwrap();
    assert_eq!(edited.note_id, note.note_id);
    assert_eq!(core.notes(SERIES, "L01").unwrap().len(), 1);
    assert_eq!(
        steps(&core.lecture_view(SERIES, "L01").unwrap())[1].note_count,
        1
    );
    assert!(core
        .save_note(SERIES, "L01", "L01.S02", None, " ", " ")
        .is_err());
    core.delete_note(SERIES, &note.note_id).unwrap();
    assert!(core.notes(SERIES, "L01").unwrap().is_empty());
}

#[test]
fn voice_settings_default_for_an_old_file_and_keep_unknown_fields() {
    let (env, core) = Env::installed();
    core.save_settings(&core.settings()).unwrap();
    drop(core);
    let path = env.path("local/settings.json");
    std::fs::write(&path, r#"{"theme":"dark","from_later":7}"#).unwrap();
    let core = env.core();
    let mut settings = core.settings();
    assert_eq!(settings.voice_id, None);
    assert_eq!(settings.speed, 1.0);
    assert!(!settings.read_aloud);
    assert!(settings.keep_listening);
    assert!(settings.interrupt);
    assert!(!settings.intro_seen);

    settings.voice_id = Some("samantha".into());
    settings.speed = 9.0;
    settings.read_aloud = true;
    settings.keep_listening = false;
    settings.interrupt = false;
    settings.intro_seen = true;
    core.save_settings(&settings).unwrap();
    drop(core);
    let saved = env.core().settings();
    assert_eq!(saved.voice_id.as_deref(), Some("samantha"));
    assert_eq!(saved.speed, 1.5);
    assert!(saved.read_aloud && saved.intro_seen);
    assert!(!saved.keep_listening && !saved.interrupt);
    let text = std::fs::read_to_string(&path).unwrap();
    assert!(text.contains("\"from_later\""));
}
