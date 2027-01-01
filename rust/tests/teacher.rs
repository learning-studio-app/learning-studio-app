//! R22, R24 and R25 through the core, on the real course.

mod common;

use common::*;
use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::app::Core;
use serde_json::{json, Value};

const MIN: i64 = 60_000;
const DAY: i64 = 86_400_000;
const UNREADABLE: &str = "I can't read free text without a model. \
    I looked for course concepts in your question and found none.";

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

fn step(core: &Core, n: usize) -> StepView {
    steps(&core.lecture_view(SERIES, "L01").unwrap())[n - 1].clone()
}

fn line(core: &Core, n: usize) -> String {
    step(core, n).opening.map(|o| o.text_md).unwrap_or_default()
}

fn go(core: &Core, n: u32) {
    let segment = format!("L01.S{n:02}");
    core.set_position(SERIES, "L01", &segment, None, None)
        .unwrap();
}

fn lost(core: &Core, n: u32, concept: &str) -> AskResult {
    let request = format!("22222222-2222-4222-8222-{n:012}");
    core.lost_on(&request, SERIES, "L01", "L01.S09", concept, None)
        .unwrap()
}

fn finish(core: &Core, lecture: &str) {
    for s in steps(&core.lecture_view(SERIES, lecture).unwrap()) {
        core.set_step_done(SERIES, lecture, &s.segment_id, true)
            .unwrap();
    }
}

#[test]
fn every_l01_step_opens_with_the_fixture_line() {
    let (_env, core) = Env::installed();
    let fixture: Vec<Value> =
        serde_json::from_str(include_str!("fixtures/l01_opening.json")).unwrap();
    let found = steps(&core.lecture_view(SERIES, "L01").unwrap());
    assert_eq!(found.len(), 27);
    assert_eq!(fixture.len(), 27);
    for (step, want) in found.iter().zip(&fixture) {
        assert_eq!(want["segment_id"], json!(step.segment_id));
        let source = want["source"].as_str().unwrap();
        assert_eq!(
            step.opening.as_ref().map(|o| o.text_md.as_str()),
            want["text"].as_str(),
            "{} ({source})",
            step.segment_id
        );
        let includes = step.opening.as_ref().is_some_and(|o| o.includes_body);
        assert_eq!(json!(includes), want["includes_body"]);
        // A line that carries the body carries all of it; "A short …" becomes "… is a short …".
        if includes {
            let body = step.body_md.trim().replace("ask the tutor", "ask me");
            let body = body.strip_prefix("A short ").unwrap_or(&body);
            assert!(step.opening.as_ref().unwrap().text_md.contains(body));
        }
        if source == "prediction" {
            let p = step.prediction.as_ref().unwrap();
            assert_eq!(want["text"], json!(p.prompt_md));
        }
        assert_eq!(step.reply_count, 0);
    }
}

#[test]
fn a_resolved_prediction_gives_way_to_the_notes_and_keeps_its_rating() {
    let (env, core) = Env::installed();
    let unrated = core.rate_prediction(SERIES, "L01", "L01.S08", SelfRating::HadIt);
    assert_eq!(unrated.unwrap_err().kind, ErrorKind::Invalid);

    core.resolve_prediction(SERIES, "L01", "L01.S08", Some("one pass"), None)
        .unwrap();
    assert!(line(&core, 8).starts_with("Watch once"));
    let rated = core
        .rate_prediction(SERIES, "L01", "L01.S08", SelfRating::Partly)
        .unwrap();
    assert_eq!(rated.self_rating, Some(SelfRating::Partly));
    core.rate_prediction(SERIES, "L01", "L01.S08", SelfRating::MissedIt)
        .unwrap();
    drop(core);
    let core = env.core();
    let again = step(&core, 8).prediction.unwrap();
    assert_eq!(again.self_rating, Some(SelfRating::MissedIt));
    assert_eq!(again.text.as_deref(), Some("one pass"));
}

#[test]
fn lost_on_the_jacobian_adds_a_six_minute_review_after_step_nine() {
    let (env, core) = Env::installed();
    go(&core, 9);
    let candidates = core.lost_candidates(SERIES, "L01", "L01.S09").unwrap();
    let ids: Vec<&str> = candidates.iter().map(|c| c.concept_id.as_str()).collect();
    // No evidence yet: equal mastery, so lower tier and then id.
    assert_eq!(
        ids,
        [
            "math.chain_rule",
            "math.gradient",
            "math.jacobian",
            "math.partial_derivatives"
        ]
    );
    assert!(core
        .lost_candidates(SERIES, "L01", "L01.S01")
        .unwrap()
        .is_empty());

    let result = lost(&core, 1, "math.jacobian");
    let c = result.classification.clone().unwrap();
    assert_eq!(c.concept.title, "Jacobian matrix");
    assert_eq!(c.probe, Probe::Definitional);
    assert_eq!(result.stop_id.as_deref(), Some("after:L01.S09"));
    let here: f64 = result
        .added
        .iter()
        .filter(|a| a.lecture_id == "L01")
        .map(|a| a.est_min)
        .sum();
    assert_eq!(here, 6.0);
    let state = env.state();
    let question = &state["questions"][&result.question_id];
    assert_eq!(question["origin"], "lost_me");
    assert_eq!(question["question_text"], "What is Jacobian matrix?");
    env.assert_schema_valid();

    let view = core.lecture_view(SERIES, "L01").unwrap();
    let stop = &stops(&view)[0];
    assert_eq!(stop.stop_id, "after:L01.S09");
    assert_eq!(stop.est_min, 6.0);
    assert_eq!(
        stop.opening.as_ref().unwrap().text_md,
        "You said **Jacobian matrix** lost you. Here is the short way back."
    );
    // The step it was opened on does not say it; the next one that leans on it does, once.
    assert!(!line(&core, 9).contains("still open"), "{}", line(&core, 9));
    let told: Vec<usize> = (10..=27)
        .filter(|n| line(&core, *n).contains("your review of it is still open"))
        .collect();
    assert_eq!(told.len(), 1, "{told:?}");
    let first = core.lost_candidates(SERIES, "L01", "L01.S09").unwrap();
    assert_eq!(first[0].concept_id, "math.jacobian");
    assert_eq!(first[0].open_gap_severity, Some(c.severity));

    let thread = core.thread(SERIES, "L01", "L01.S09").unwrap();
    assert_eq!(thread.len(), 2);
    assert_eq!(thread[0].role, MessageRole::Learner);
    assert_eq!(thread[0].source, MessageSource::Learner);
    assert_eq!(thread[0].text_md, "Jacobian matrix");
    assert_eq!(thread[1].source, MessageSource::OnDeviceCheck);
    let stored = thread[1].ask_result.as_ref().unwrap();
    assert_eq!(format!("{stored:?}"), format!("{result:?}"));
    assert_eq!(step(&core, 9).reply_count, 1);
    assert_eq!(step(&core, 10).reply_count, 0);
    assert!(core.thread(SERIES, "L01", "L01.S10").unwrap().is_empty());

    // The same request adds neither a question nor a message.
    let repeat = lost(&core, 1, "math.jacobian");
    assert_eq!(repeat.question_id, result.question_id);
    assert_eq!(core.lesson_transcript(SERIES, "L01").unwrap().len(), 2);
}

#[test]
fn typed_questions_are_matched_or_plainly_not_read_and_the_thread_survives() {
    let (env, core) = Env::installed();
    go(&core, 9);
    let matched = ask(&core, 1, "L01", "L01.S09", "what is a Jacobian?");
    let unread = ask(&core, 2, "L01", "L01.S09", "asdf qwer");
    assert!(unread.classification.is_none());
    ask(&core, 2, "L01", "L01.S09", "asdf qwer");
    let chosen = core
        .choose_concept(SERIES, &unread.question_id, "math.gradient", None)
        .unwrap();
    core.choose_concept(SERIES, &unread.question_id, "math.gradient", None)
        .unwrap();
    drop(core);

    let core = env.core();
    let thread = core.thread(SERIES, "L01", "L01.S09").unwrap();
    let texts: Vec<&str> = thread.iter().map(|m| m.text_md.as_str()).collect();
    assert_eq!(
        texts,
        [
            "what is a Jacobian?",
            "I matched your question to **Jacobian matrix**.",
            "asdf qwer",
            UNREADABLE,
            "Gradient of a scalar function",
            &format!(
                "I matched your question to **{}**.",
                chosen.classification.unwrap().concept.title
            ),
        ]
    );
    assert_eq!(
        thread[1].ask_result.as_ref().unwrap().question_id,
        matched.question_id
    );
    assert!(thread[3]
        .ask_result
        .as_ref()
        .unwrap()
        .classification
        .is_none());
}

#[test]
fn clearing_exporting_and_resetting_conversations() {
    let (env, core) = Env::installed();
    go(&core, 9);
    ask(&core, 1, "L01", "L01.S09", "what is a Jacobian?");
    let file = env.path(&format!("learner_repo/conversations/{SERIES}/L01.jsonl"));
    let whole = std::fs::read(&file).unwrap();
    assert!(whole.ends_with(b"\n"));

    // A line cut short by a crash is ignored, and the next message starts a fresh line.
    let mut cut = whole.clone();
    cut.extend_from_slice(b"{\"msg_id\":\"half");
    std::fs::write(&file, &cut).unwrap();
    assert_eq!(core.lesson_transcript(SERIES, "L01").unwrap().len(), 2);
    ask(&core, 2, "L01", "L01.S10", "asdf qwer");
    assert_eq!(core.lesson_transcript(SERIES, "L01").unwrap().len(), 4);
    assert!(std::fs::read(&file).unwrap().starts_with(&cut));

    let zip = env.path("export.zip");
    let zip = zip.to_str().unwrap();
    core.export_data(zip).unwrap();
    let exported = std::fs::read(&file).unwrap();

    let state = std::fs::read(env.state_path()).unwrap();
    core.clear_conversation(SERIES, "L01").unwrap();
    core.clear_conversation(SERIES, "L01").unwrap();
    assert!(core.lesson_transcript(SERIES, "L01").unwrap().is_empty());
    assert_eq!(std::fs::read(env.state_path()).unwrap(), state);

    core.import_data(zip).unwrap();
    assert_eq!(std::fs::read(&file).unwrap(), exported);
    core.reset_progress(SERIES).unwrap();
    assert!(!file.exists());
    assert!(core.clear_conversation(SERIES, "../x").is_err());
}

#[test]
fn a_return_to_the_lesson_picks_up_where_it_was_left() {
    let (env, core) = Env::installed();
    // A first visit has nothing to pick up.
    assert!(line(&core, 1).starts_with("Lesson 1: "));
    go(&core, 1);
    go(&core, 9);
    assert!(!line(&core, 9).contains("Picking up"));
    ask(&core, 1, "L01", "L01.S09", "asdf qwer");
    drop(core);

    let core = env.core();
    let picked =
        "Picking up at step 9 of 27: From the Jacobian to JVP, VJP and grad: one worked example. \
        Last time you asked \"asdf qwer\".";
    assert!(line(&core, 9).starts_with(picked), "{}", line(&core, 9));
    // It stays while the page does.
    go(&core, 9);
    env.advance(MIN);
    assert!(line(&core, 9).starts_with(picked));
    go(&core, 10);
    go(&core, 9);
    assert!(!line(&core, 9).contains("Picking up"));

    env.advance(29 * MIN);
    assert!(!line(&core, 9).contains("Picking up"));
    env.advance(30 * MIN);
    assert!(line(&core, 9).starts_with("Picking up at step 9 of 27"));

    let quiz = step(&core, 5).quizzes[0].clone();
    env.advance(MIN);
    let result = core
        .answer_quiz(SERIES, "L01", &quiz.quiz_id, None, 0, None, None)
        .unwrap();
    assert!(!result.verdict.correct);
    go(&core, 5);
    env.advance(31 * MIN);
    assert!(line(&core, 5).contains("Last time you missed the check on "));
}

#[test]
fn recap_facts_count_the_lessons_records() {
    let (env, core) = Env::installed();
    let none = core.recap_facts(SERIES, "L01").unwrap();
    assert_eq!(none.sentences.len(), 2);
    assert_eq!(none.sentences[0], "You worked through 0 of 27 steps.");
    assert_eq!(none.sentences[1], "You did not try any of the 6 checks.");
    assert!(!none.sentences.iter().any(|s| s.contains("0 of 6")));
    assert!(none.handoff_md.unwrap().starts_with("L02 builds"));

    let course = course();
    let quizzes = step(&core, 5).quizzes;
    let keys = course.lecture("L01").unwrap();
    for (i, quiz) in quizzes.iter().enumerate() {
        let right = keys.quiz(&quiz.quiz_id).unwrap().key.answer_index as u32;
        // The first is right at once; the second only on the second try.
        if i == 1 {
            let wrong = (right + 1) % quiz.choices.len() as u32;
            core.answer_quiz(SERIES, "L01", &quiz.quiz_id, None, wrong, None, None)
                .unwrap();
        }
        core.answer_quiz(SERIES, "L01", &quiz.quiz_id, None, right, None, None)
            .unwrap();
    }
    for n in 1..=5 {
        core.set_step_done(SERIES, "L01", &format!("L01.S{n:02}"), true)
            .unwrap();
    }
    ask(&core, 1, "L01", "L01.S09", "what is a Jacobian?");
    let facts = core.recap_facts(SERIES, "L01").unwrap().sentences;
    let cards = env.state()["fsrs_cards"].as_object().unwrap().len();
    // Only the checks that were tried are scored.
    assert_eq!(facts[0], "You worked through 5 of 27 steps.");
    assert_eq!(
        facts[1],
        "You tried 2 of 7 checks and got 1 right on the first try."
    );
    assert_eq!(facts[2], "1 gap opened, 0 closed.");
    assert_eq!(cards, 2);
    assert!(
        facts[3].starts_with("2 reviews are scheduled; the first is due "),
        "{facts:?}"
    );
}

#[test]
fn today_greets_each_stage() {
    let (env, core) = Env::installed();
    let first = core.today(SERIES).unwrap();
    assert_eq!(first.stage, TodayStage::FirstRun);
    assert_eq!(
        first.greeting,
        [
            "This course is 24 lessons of about two hours each.",
            "I lead; you predict, read, check and build.",
            "We start with L01: JAX, autodiff, tokens and napkin math.",
        ]
    );
    assert_eq!(first.lesson.unwrap().lecture_id, "L01");
    assert_eq!((first.due_count, first.top_gap.is_none()), (0, true));

    go(&core, 9);
    let mid = core.today(SERIES).unwrap();
    assert_eq!(mid.stage, TodayStage::MidLesson);
    let left = mid.resume.as_ref().unwrap().minutes_left;
    assert_eq!(
        mid.greeting,
        [
            "Welcome back.".to_string(),
            "You stopped at step 9 of 27 in L01, on \"From the Jacobian to JVP, VJP and grad: one worked example\"."
                .to_string(),
            format!("{left} minutes of this lesson remain."),
        ]
    );

    // A card falls due and a review is open.
    let quiz = step(&core, 5).quizzes[0].clone();
    core.answer_quiz(SERIES, "L01", &quiz.quiz_id, None, 0, None, None)
        .unwrap();
    ask(&core, 1, "L01", "L01.S09", "what is a Jacobian?");
    env.advance(3 * DAY);
    let waiting = core.today(SERIES).unwrap();
    assert_eq!(waiting.due_count, 1);
    assert_eq!(waiting.due_min, 1.0);
    let gap = waiting.top_gap.unwrap();
    assert_eq!(gap.classification.concept.title, "Jacobian matrix");
    let expected = format!(
        "Two things are waiting: 1 question is due (about 1 min), and your review of **Jacobian matrix** is still open ({} min).",
        gap.minutes_left
    );
    assert!(
        waiting.greeting.contains(&expected),
        "{:?}",
        waiting.greeting
    );
    assert!(waiting.greeting.contains(&format!(
        "After that, {left} minutes of this lesson remain."
    )));

    finish(&core, "L01");
    let between = core.today(SERIES).unwrap();
    assert_eq!(between.stage, TodayStage::BetweenLessons);
    assert_eq!(between.greeting[0], "You finished L01.");
    assert!(between.greeting[1].starts_with("Next is L02: "));
    assert!(between.greeting[2].starts_with("L02 builds"));
    assert_eq!(between.lesson.unwrap().lecture_id, "L02");
}

#[test]
fn outline_only_lectures_are_never_offered() {
    let (env, core) = Env::installed();
    drop(core);
    let series = env.path(&format!("courses/{SERIES}"));
    let dir = std::fs::read_dir(series)
        .unwrap()
        .next()
        .unwrap()
        .unwrap()
        .path();
    let index = dir.join("course.json");
    let mut course = json_of(&index);
    for (i, entry) in course["lectures"]
        .as_array_mut()
        .unwrap()
        .iter_mut()
        .enumerate()
    {
        if i != 1 {
            entry["status"] = json!("roadmap");
        }
    }
    std::fs::write(&index, course.to_string()).unwrap();

    // Only L02 can be played.
    let core = env.core();
    let first = core.today(SERIES).unwrap();
    assert_eq!(first.stage, TodayStage::FirstRun);
    assert_eq!(first.lesson.unwrap().lecture_id, "L02");
    core.lecture_view(SERIES, "L01").unwrap();
    finish(&core, "L02");
    let done = core.today(SERIES).unwrap();
    assert_eq!(done.stage, TodayStage::Complete);
    assert!(done.lesson.is_none() && done.resume.is_none());
    assert_eq!(done.greeting[0], "You have finished the course.");
}

#[test]
fn pace_and_provider_settings_persist() {
    let (env, core) = Env::installed();
    let mut settings = core.settings();
    assert_eq!(settings.pace, Pace::WithTeacher);
    assert_eq!(settings.reply_limit, Some(40));
    let local = |model: &str| ProviderProfile {
        kind: ProviderKind::Local,
        base_url: "http://localhost:11434/v1".into(),
        model: model.into(),
    };
    settings.pace = Pace::OnMyOwn;
    settings.providers = vec![local("old"), local("llama3.2")];
    settings.active_provider = Some(ProviderKind::Local);
    settings.reply_limit = None;
    core.save_settings(&settings).unwrap();
    drop(core);
    let saved = env.core().settings();
    assert_eq!(saved.pace, Pace::OnMyOwn);
    assert_eq!(saved.providers.len(), 1);
    assert_eq!(saved.providers[0].model, "llama3.2");
    assert_eq!(saved.active_provider, Some(ProviderKind::Local));
    assert_eq!(saved.reply_limit, None);
}

/// The right (or a wrong) choice of a lesson's check, answered.
fn answer(core: &Core, quiz_id: &str, right: bool) -> QuizResult {
    let course = course();
    let key = &course.lecture("L01").unwrap().quiz(quiz_id).unwrap().key;
    let pick = if right {
        key.answer_index
    } else {
        (key.answer_index + 1) % key.choices.len()
    };
    core.answer_quiz(SERIES, "L01", quiz_id, None, pick as u32, None, None)
        .unwrap()
}

fn shown(core: &Core, n: usize) -> Vec<String> {
    step(core, n)
        .quizzes
        .into_iter()
        .map(|q| q.quiz_id)
        .collect()
}

/// Reads the bridge and passes both checks of the review after step 9.
fn pass_review(core: &Core, confidence: Option<Confidence>) {
    let view = core.lecture_view(SERIES, "L01").unwrap();
    let course = course();
    for op in &stops(&view)[0].items {
        if op.kind == OpKind::Bridge {
            core.complete_op(SERIES, "L01", &op.op_id).unwrap();
        }
        for quiz in &op.quizzes {
            let key = course.graph.remedial(&quiz.quiz_id).unwrap().1;
            let right = key.answer_index as u32;
            core.answer_quiz(
                SERIES,
                "L01",
                &quiz.quiz_id,
                Some(&op.op_id),
                right,
                confidence,
                None,
            )
            .unwrap();
        }
    }
}

#[test]
fn an_answered_check_stays_and_a_finished_review_is_not_called_open() {
    let (env, core) = Env::installed();
    go(&core, 9);
    lost(&core, 1, "math.jacobian");
    assert!(line(&core, 10).contains("your review of it is still open"));
    pass_review(&core, Some(Confidence::Low));
    // The gap is still open by its rule (mastery below 0.6), but nothing is left to do.
    assert!(env.state()["concept_mastery"]["math.jacobian"]["mastery"].as_f64() < Some(0.6));
    // Only the warm-up in L04 is left, and it is counted there.
    let gap = core.today(SERIES).unwrap().top_gap.unwrap();
    assert_eq!(
        (gap.target.unwrap().lecture_id.as_str(), gap.minutes_left),
        ("L04", 3.0)
    );
    assert!(
        !line(&core, 10).contains("still open"),
        "{}",
        line(&core, 10)
    );
    assert_eq!(shown(&core, 10), ["L01.Q03", "L01.Q04"]);

    let result = answer(&core, "L01.Q04", true);
    assert_eq!(result.closed_gaps, ["math.jacobian"]);
    assert_eq!(shown(&core, 10), ["L01.Q03", "L01.Q04"]);
    assert!(step(&core, 10).quizzes[1].last.as_ref().unwrap().correct);
    assert!(!step(&core, 10).done);
    answer(&core, "L01.Q03", true);
    assert!(step(&core, 10).done);
}

#[test]
fn a_quiz_step_is_done_by_the_checks_it_shows() {
    let (env, core) = Env::installed();
    // A miss brings in a second check, which then counts.
    answer(&core, "L01.Q07", false);
    assert_eq!(shown(&core, 24), ["L01.Q07", "L01.Q08"]);
    assert!(!step(&core, 24).done);
    answer(&core, "L01.Q08", true);
    assert!(step(&core, 24).done);

    // A conditional check that is no longer offered does not hold the step open: here the
    // gap is closed elsewhere, by due cards, before the learner reaches the step.
    go(&core, 9);
    lost(&core, 1, "math.jacobian");
    pass_review(&core, Some(Confidence::Low));
    assert_eq!(shown(&core, 10), ["L01.Q03", "L01.Q04"]);
    env.advance(30 * DAY);
    let course = course();
    for card in core.due_cards(SERIES).unwrap() {
        if let Some((_, key)) = course.graph.remedial(&card.quiz.quiz_id) {
            core.answer_due_card(SERIES, &card.card_id, key.answer_index as u32, None)
                .unwrap();
        }
    }
    assert_eq!(shown(&core, 10), ["L01.Q03"]);
    answer(&core, "L01.Q03", true);
    assert!(step(&core, 10).done);
}

#[test]
fn a_question_naming_a_concept_by_its_title_matches_it() {
    let (_env, core) = Env::installed();
    for (n, text) in [
        "operation counting for matmuls",
        "How does operation counting for matmuls work?",
    ]
    .iter()
    .enumerate()
    {
        let result = ask(&core, n as u32 + 1, "L01", "L01.S24", text);
        let found = result.classification.unwrap().concept.concept_id;
        assert_eq!(found, "math.flop_counting", "{text}");
        assert!(!result.low_confidence);
    }
}

#[test]
fn review_minutes_are_one_number_everywhere() {
    let (_env, core) = Env::installed();
    go(&core, 9);
    let result = lost(&core, 1, "math.jacobian");
    let check = |want: f64| {
        let view = core.lecture_view(SERIES, "L01").unwrap();
        assert_eq!(stops(&view)[0].est_min, want);
        assert_eq!(view.pending_review_min, want);
        let today = core.today(SERIES).unwrap();
        assert_eq!(today.lesson.unwrap().added_min, want);
        let gap = today.top_gap.unwrap();
        assert_eq!(gap.minutes_left, want);
        let said = format!("still open ({want} min)");
        assert!(today.greeting.iter().any(|g| g.contains(&said)), "{said}");
        let row = core.course_overview(SERIES).unwrap().phases[0].lectures[0].clone();
        assert_eq!(row.added_min, want);
    };
    assert_eq!(result.stop_min, Some(6.0));
    check(6.0);
    let view = core.lecture_view(SERIES, "L01").unwrap();
    core.complete_op(SERIES, "L01", &stops(&view)[0].items[0].op_id)
        .unwrap();
    check(2.0);
}

#[test]
fn a_lost_me_review_is_named_for_the_picked_concept_and_quotes_nothing() {
    let (_env, core) = Env::installed();
    go(&core, 23);
    let request = "33333333-3333-4333-8333-000000000001";
    let result = core
        .lost_on(
            request,
            SERIES,
            "L01",
            "L01.S23",
            "math.flop_counting",
            None,
        )
        .unwrap();
    let view = core.lecture_view(SERIES, "L01").unwrap();
    let stop = &stops(&view)[0];
    // Its first item checks a prerequisite.
    assert_ne!(
        stop.items[0].concept.as_ref().unwrap().concept_id,
        "math.flop_counting"
    );
    assert_eq!(
        stop.concept.as_ref().unwrap().concept_id,
        "math.flop_counting"
    );
    assert!(stop.items.iter().all(|i| i.question_text.is_none()));
    assert!(stop
        .opening
        .as_ref()
        .unwrap()
        .text_md
        .starts_with("You said **Operation counting"));
    assert_eq!(result.stop_min, Some(stop.est_min));

    let later = core.lecture_view(SERIES, "L09").unwrap();
    assert!(stops(&later).iter().all(|s| !s
        .opening
        .as_ref()
        .unwrap()
        .text_md
        .contains("your question")));
}

#[test]
fn the_end_of_a_lesson_with_open_steps_offers_the_next_one() {
    let (_env, core) = Env::installed();
    go(&core, 9);
    assert!(core.today(SERIES).unwrap().next.is_none());
    let titles: Vec<String> = steps(&core.lecture_view(SERIES, "L01").unwrap())
        .into_iter()
        .map(|s| s.title)
        .collect();
    let leave_open = |open: &[usize]| {
        for n in 1..=27 {
            core.set_step_done(
                SERIES,
                "L01",
                &format!("L01.S{n:02}"),
                !open.contains(&n) && n != 27,
            )
            .unwrap();
        }
    };
    // Two check pages and four labs: the UX 8.8 example, with no step titles.
    leave_open(&[5, 6, 10, 11, 16, 17, 24, 25]);
    go(&core, 27);
    let today = core.today(SERIES).unwrap();
    assert_eq!(
        today.greeting,
        [
            "You reached the end of L01.",
            "Next is L02: Transformer forward pass in pure JAX.",
            "You skipped 6 checks (about 10 min); doing them tells me what to bring back later.",
            "4 labs are still open; do them at a computer when you can.",
        ]
    );
    assert!(today
        .greeting
        .iter()
        .all(|g| titles.iter().all(|t| !g.contains(t.as_str()))));
    assert_eq!(today.next.unwrap().lecture_id, "L02");
    assert_eq!(today.lesson.unwrap().lecture_id, "L01");
    let resume = today.resume.unwrap();
    assert_eq!(resume.segment_id.as_deref(), Some("L01.S05"));
    let left = today.left_open.unwrap();
    assert_eq!((left.checks, left.check_min, left.labs), (6, 10.0, 4));
    assert_eq!(left.first_check_segment_id.as_deref(), Some("L01.S05"));
    let recap = core.recap_facts(SERIES, "L01").unwrap().left_open.unwrap();
    assert_eq!((recap.checks, recap.labs), (6, 4));

    // Having been to the recap is enough, wherever the learner is now in the lesson.
    go(&core, 9);
    assert!(core.today(SERIES).unwrap().next.is_some());
}

#[test]
fn the_course_card_moves_on_from_a_lesson_left_at_its_end() {
    let (_env, core) = Env::installed();
    let card = || core.course_overview(SERIES).unwrap().resume.unwrap();
    go(&core, 26);
    assert_eq!(
        (card().lecture_id.as_str(), card().step_number),
        ("L01", 26)
    );
    go(&core, 27);
    assert_eq!((card().lecture_id.as_str(), card().started), ("L02", false));
    go(&core, 9);
    assert_eq!((card().lecture_id.as_str(), card().step_number), ("L01", 9));
}

#[test]
fn today_stays_with_the_lesson_the_learner_went_back_into() {
    let (_env, core) = Env::installed();
    go(&core, 27);
    core.set_position(SERIES, "L02", "L02.S02", None, None)
        .unwrap();
    go(&core, 9);
    let today = core.today(SERIES).unwrap();
    assert_eq!(today.lesson.unwrap().lecture_id, "L01");
    assert_eq!(today.resume.unwrap().segment_id.as_deref(), Some("L01.S09"));
}

#[test]
fn the_reentry_line_comes_before_an_open_prediction() {
    let (env, core) = Env::installed();
    go(&core, 8);
    drop(core);
    let core = env.core();
    let prompt = step(&core, 8).prediction.unwrap().prompt_md;
    let text = line(&core, 8);
    assert!(text.starts_with("Picking up at step 8 of 27: "), "{text}");
    assert!(text.ends_with(&prompt));
}

#[test]
fn no_line_is_a_label_or_speaks_of_the_tutor() {
    let (_env, core) = Env::installed();
    let mut seen = 0;
    for lecture in ["L01", "L02", "L03", "L05", "L17"] {
        for s in steps(&core.lecture_view(SERIES, lecture).unwrap()) {
            let text = s.opening.map(|o| o.text_md).unwrap_or_default();
            assert!(!text.to_lowercase().contains("the tutor"), "{text}");
            assert!(!text.starts_with("New here"), "{text}");
            seen += usize::from(text.contains("ask me"));
        }
    }
    assert!(seen >= 5, "{seen}");
}

#[test]
fn the_page_after_a_check_says_how_it_went() {
    let (_env, core) = Env::installed();
    go(&core, 5);
    core.lecture_view(SERIES, "L01").unwrap();
    answer(&core, "L01.Q01", true);
    assert!(line(&core, 6).starts_with("Now you build it."));
    answer(&core, "L01.Q02", true);
    assert!(
        line(&core, 6).starts_with("Both right. Now you build it."),
        "{}",
        line(&core, 6)
    );
}

#[test]
fn reviews_sharing_one_stop_are_counted_once_and_named_together() {
    let (_env, core) = Env::installed();
    go(&core, 9);
    let mut added = Vec::new();
    for (n, concept) in ["math.jacobian", "math.flop_counting", "math.floating_point"]
        .iter()
        .enumerate()
    {
        added.push(lost(&core, n as u32 + 1, concept).added_min.unwrap());
    }
    let view = core.lecture_view(SERIES, "L01").unwrap();
    let stop = stops(&view).remove(0);
    assert_eq!(stop.est_min, added.iter().sum::<f64>(), "{added:?}");
    let title = stop.concept_title.clone().unwrap();
    assert!(title.ends_with(" and 1 more"), "{title}");
    assert!(title.contains("Jacobian matrix, "), "{title}");
    let today = core.today(SERIES).unwrap();
    assert_eq!(today.review_title, stop.concept_title);
    assert_eq!(today.top_gap.unwrap().minutes_left, view.pending_review_min);
    let said = format!("review of **{title}** is still open ({} min)", stop.est_min);
    assert!(today.greeting.iter().any(|g| g.contains(&said)), "{said}");
}

#[test]
fn a_gap_closed_elsewhere_leaves_nothing_owed() {
    let (env, core) = Env::installed();
    go(&core, 9);
    lost(&core, 1, "math.jacobian");
    let owed = core.lecture_view(SERIES, "L01").unwrap().pending_review_min;
    assert_eq!(owed, 6.0);
    // The checks are answered and the bridge is never opened.
    let view = core.lecture_view(SERIES, "L01").unwrap();
    let course = course();
    let mut closed = Vec::new();
    for op in &stops(&view)[0].items {
        for quiz in &op.quizzes {
            let key = course.graph.remedial(&quiz.quiz_id).unwrap().1;
            let result = core
                .answer_quiz(
                    SERIES,
                    "L01",
                    &quiz.quiz_id,
                    Some(&op.op_id),
                    key.answer_index as u32,
                    Some(Confidence::High),
                    None,
                )
                .unwrap();
            closed.extend(result.closed_gaps);
        }
    }
    go(&core, 10);
    for quiz in shown(&core, 10) {
        let key = &course.lecture("L01").unwrap().quiz(&quiz).unwrap().key;
        let right = key.answer_index as u32;
        let result = core
            .answer_quiz(
                SERIES,
                "L01",
                &quiz,
                None,
                right,
                Some(Confidence::High),
                None,
            )
            .unwrap();
        closed.extend(result.closed_gaps);
    }
    assert_eq!(closed, ["math.jacobian"]);
    let view = core.lecture_view(SERIES, "L01").unwrap();
    assert_eq!(view.pending_review_min, 0.0);
    let stop = stops(&view).remove(0);
    assert!(stop.complete && stop.est_min == 0.0, "{stop:?}");
    // The files still hold the ops, as the plugin would leave them.
    assert!(env.overlay("L01").to_string().contains("\"active\""));
    let row = core.course_overview(SERIES).unwrap().phases[0].lectures[0].clone();
    assert_eq!(row.added_min, 0.0);
}

#[test]
fn a_paper_page_claims_no_excerpt() {
    let (_env, core) = Env::installed();
    assert_eq!(
        line(&core, 15),
        "This one is a paper: Neural Machine Translation of Rare Words with Subword Units (BPE). \
         Read for the claim; the details can wait."
    );
    assert!(line(&core, 21).starts_with("Another paper, on the same question: "));
    let book = steps(&core.lecture_view(SERIES, "L02").unwrap()).remove(19);
    let text = book.opening.unwrap().text_md;
    assert!(text.starts_with("This one is from a book: "), "{text}");
}

#[test]
fn a_long_goal_stops_at_a_clause_and_never_inside_a_list() {
    let (_env, core) = Env::installed();
    let goal = |lecture: &str| -> Vec<String> {
        steps(&core.lecture_view(SERIES, lecture).unwrap())
            .into_iter()
            .filter_map(|s| s.opening)
            .filter_map(|o| o.text_md.split_once("one goal: ").map(|g| g.1.to_string()))
            .collect()
    };
    assert!(goal("L01")[0].starts_with("Predict JAX's execution model. "));
    assert!(goal("L01")[1].starts_with(
        "Define the Jacobian of a vector function, compute J·v with `jax.jvp` \
         and uᵀ·J with `jax.vjp`. "
    ));
    // ", and a GQA attention layer" is the end of a list, not a clause.
    let text = goal("L14").join(" ");
    assert!(text.contains(", and a GQA attention layer"), "{text}");
}

#[test]
fn check_questions_are_counted_alike_and_follow_ups_are_not_skipped() {
    let (_env, core) = Env::installed();
    let counts = || {
        let recap = core.recap_facts(SERIES, "L01").unwrap();
        (
            recap.sentences[1].clone(),
            recap.left_open.map_or(0, |l| l.checks),
        )
    };
    let none = ("You did not try any of the 6 checks.".to_string(), 6);
    assert_eq!(counts(), none);
    // A miss brings a follow-up in.
    answer(&core, "L01.Q03", false);
    let quizzes = step(&core, 10).quizzes;
    let follow: Vec<bool> = quizzes.iter().map(|q| q.follow_up).collect();
    assert_eq!(follow, [false, true]);
    assert!(line(&core, 10).ends_with("Your answers added one follow-up."));
    assert_eq!(
        counts(),
        (
            "You tried 1 of 6 checks and got 0 right on the first try.".to_string(),
            5
        )
    );
    // Once tried it counts like any other.
    answer(&core, "L01.Q04", true);
    assert!(counts().0.starts_with("You tried 2 of 7 checks"));
    assert!(step(&core, 10).quizzes[1].follow_up);
    assert!(!line(&core, 10).contains("follow-up"));
}

#[test]
fn a_review_is_named_for_what_is_left_and_says_when_it_is_done() {
    let (_env, core) = Env::installed();
    go(&core, 9);
    let finish_all = || {
        pass_review_ops(&core);
    };
    lost(&core, 1, "math.jacobian");
    finish_all();
    let stop = || stops(&core.lecture_view(SERIES, "L01").unwrap()).remove(0);
    assert_eq!(
        stop().opening.unwrap().text_md,
        "You finished this review of **Jacobian matrix**. On we go."
    );
    lost(&core, 2, "math.flop_counting");
    let title = stop().concept_title.unwrap();
    assert!(title.starts_with("Operation counting"), "{title}");
    assert!(!title.contains("Jacobian"), "{title}");
    assert!(stop()
        .opening
        .unwrap()
        .text_md
        .contains("**Operation counting"));
    finish_all();
    let title = stop().concept_title.unwrap();
    assert!(title.contains("Jacobian matrix and Operation"), "{title}");
    assert!(stop().complete);
}

/// Every item of the first review: read, and each check answered rightly.
fn pass_review_ops(core: &Core) {
    let course = course();
    let view = core.lecture_view(SERIES, "L01").unwrap();
    for op in &stops(&view)[0].items {
        if op.status != OpStatus::Active {
            continue;
        }
        if op.quizzes.is_empty() {
            core.complete_op(SERIES, "L01", &op.op_id).unwrap();
        }
        for quiz in &op.quizzes {
            let key = course.graph.remedial(&quiz.quiz_id).unwrap().1;
            core.answer_quiz(
                SERIES,
                "L01",
                &quiz.quiz_id,
                Some(&op.op_id),
                key.answer_index as u32,
                None,
                None,
            )
            .unwrap();
        }
    }
}

#[test]
fn a_prediction_made_on_another_step_is_not_here() {
    let (env, core) = Env::installed();
    go(&core, 8);
    core.resolve_prediction(SERIES, "L01", "L01.S08", Some("one each"), None)
        .unwrap();
    env.advance(60_000);
    go(&core, 23);
    env.advance(2 * DAY);
    go(&core, 23);
    let text = line(&core, 23);
    assert!(text.contains("Picking up at step 23"), "{text}");
    assert!(!text.contains("prediction"), "{text}");
}

#[test]
fn a_concept_under_review_is_named_once() {
    let (_env, core) = Env::installed();
    go(&core, 22);
    lost(&core, 1, "math.flop_counting");
    go(&core, 23);
    // Step 18 is the first after the review opened to lean on it; 23 does not repeat it.
    let text = line(&core, 18);
    assert!(text.contains("review of it is still open"), "{text}");
    assert_eq!(text.matches("Operation counting").count(), 1, "{text}");
    let text = line(&core, 23);
    assert!(!text.contains("still open"), "{text}");
    assert_eq!(text.matches("Operation counting").count(), 1, "{text}");
}

#[test]
fn a_note_written_as_a_title_is_spoken_as_a_sentence() {
    let (_env, core) = Env::installed();
    let text = line(&core, 7);
    assert!(
        text.contains("This video is a short review of the Jacobian"),
        "{text}"
    );
}

#[test]
fn an_opened_lesson_is_continued_where_it_was_left() {
    let (_env, core) = Env::installed();
    go(&core, 27);
    let next = || core.today(SERIES).unwrap();
    assert_eq!(next().next.unwrap().lecture_id, "L02");
    core.set_position(SERIES, "L02", "L02.S05", None, None)
        .unwrap();
    // Back to the end of the first lesson.
    go(&core, 27);
    let today = next();
    assert_eq!(today.stage, TodayStage::MidLesson);
    assert_eq!(today.lesson.unwrap().lecture_id, "L02");
    assert_eq!(today.resume.unwrap().step_number, 5);
    let view = core.lecture_view(SERIES, "L02").unwrap();
    assert!(matches!(
        &view.items[view.resume_index as usize],
        TimelineItem::Step(s) if s.segment_id == "L02.S05"
    ));
    // The place outlives the process.
    drop(core);
    let core = _env.core();
    assert_eq!(
        core.lecture_detail(SERIES, "L02")
            .unwrap()
            .resume_step_number,
        5
    );
}

#[test]
fn only_reviews_that_can_be_started_are_counted() {
    let (_env, core) = Env::installed();
    go(&core, 9);
    lost(&core, 1, "math.jacobian");
    let overview = || core.review_overview(SERIES).unwrap();
    let badge = || core.course_overview(SERIES).unwrap().review_badge;
    assert_eq!((overview().suggested.len(), badge()), (1, 1));
    // A single missed check leaves a small gap; dismissing its work leaves nothing to start.
    for op in &stops(&core.lecture_view(SERIES, "L01").unwrap())[0].items {
        core.dismiss_ops(SERIES, "L01", std::slice::from_ref(&op.op_id))
            .unwrap();
    }
    let startable = overview()
        .suggested
        .iter()
        .filter(|g| g.target.is_some())
        .count();
    assert_eq!(badge() as usize, startable);
}

#[test]
fn a_question_naming_two_concepts_offers_both() {
    let (_env, core) = Env::installed();
    go(&core, 9);
    let result = ask(
        &core,
        1,
        "L01",
        "L01.S09",
        "what is a Jacobian and the chain rule?",
    );
    let primary = result.classification.unwrap().concept.concept_id;
    let others: Vec<&str> = result
        .also_named
        .iter()
        .map(|c| c.concept_id.as_str())
        .collect();
    assert!(
        primary == "math.jacobian" || others.contains(&"math.jacobian"),
        "{primary} {others:?}"
    );
    assert!(!others.is_empty() && !others.contains(&primary.as_str()));
    let thread = core.thread(SERIES, "L01", "L01.S09").unwrap();
    assert!(thread
        .iter()
        .filter_map(|m| m.ask_result.as_ref())
        .any(|r| r.also_named.len() == others.len()));
}
