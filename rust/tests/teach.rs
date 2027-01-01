//! Learners 1 to 4 of PLAN increment 9, through the calls the Studio API makes, with a
//! moved clock: which lines are said, and that the course's own records are what the same
//! answers give without the knowledge layer.

mod common;

use common::*;
use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::app::Core;
use rust_lib_learning_studio::course::Course;

const DAY: i64 = 86_400_000;
const MINUTE: i64 = 60_000;

/// A learner with the teacher, and the same taps on the course alone.
struct Learner {
    env: Env,
    core: Core,
    plain_env: Env,
    plain: Core,
    course: Course,
}

impl Learner {
    fn new() -> Learner {
        let (env, core) = Env::installed();
        let (plain_env, plain) = Env::installed();
        core.set_utc_offset(0);
        plain.set_utc_offset(0);
        // The app reads the lesson first, which is when the course state begins.
        for core in [&core, &plain] {
            core.lecture_view(SERIES, "L01").unwrap();
        }
        Learner {
            env,
            core,
            plain_env,
            plain,
            course: course(),
        }
    }

    fn advance(&self, ms: i64) {
        self.env.advance(ms);
        self.plain_env.advance(ms);
    }

    /// The right choice of a check, or a wrong one.
    fn choice(&self, quiz: &str, right: bool) -> u32 {
        let check = self.course.lectures().find_map(|l| l.quiz(quiz));
        let key = check.map_or_else(
            || self.course.graph.remedial(quiz).expect("a check").1,
            |q| &q.key,
        );
        let answer = if right {
            key.answer_index
        } else {
            (key.answer_index + 1) % key.choices.len()
        };
        answer as u32
    }

    /// A course check, answered in both.
    fn answer(&self, quiz: &str, right: bool, confidence: Confidence) {
        self.advance(MINUTE);
        let lecture = &quiz[..3];
        let choice = self.choice(quiz, right);
        for core in [&self.core, &self.plain] {
            let result = core
                .answer_quiz(SERIES, lecture, quiz, None, choice, Some(confidence), None)
                .expect("answer");
            assert_eq!(result.verdict.correct, right, "{quiz}");
        }
    }

    /// What the app does around a course check: ask first, grade, then the note.
    fn check(
        &self,
        step: &str,
        quiz: &str,
        right: bool,
        confidence: Confidence,
    ) -> (Option<BeliefLine>, AnswerNote) {
        let lecture = &quiz[..3];
        let before = self
            .core
            .before_reveal(SERIES, lecture, step, quiz, Some(confidence))
            .unwrap();
        if before.is_some() {
            self.core
                .answer_nudge(
                    SERIES,
                    Some(lecture),
                    NudgeKind::CheckCertainty,
                    NudgeReply::Declined,
                )
                .unwrap();
        }
        self.answer(quiz, right, confidence);
        let note = self
            .core
            .answer_note(SERIES, lecture, step, quiz, false)
            .unwrap();
        (before, note)
    }

    /// One of the core's own questions on a concept.
    fn concept(
        &self,
        concept: &str,
        pop: usize,
        right: bool,
        lecture: &str,
        refresher: Option<&str>,
    ) -> ConceptCheckResult {
        let medium = Confidence::Medium;
        self.concept_marked(concept, pop, right, lecture, refresher, medium)
    }

    fn concept_marked(
        &self,
        concept: &str,
        pop: usize,
        right: bool,
        lecture: &str,
        refresher: Option<&str>,
        confidence: Confidence,
    ) -> ConceptCheckResult {
        self.advance(MINUTE);
        let pops = &self.course.graph.get(concept).expect(concept).pops;
        let quiz = pops[pop].quiz_id.clone();
        self.core
            .answer_concept_check(&ConceptCheckAnswer {
                series_id: SERIES.into(),
                lecture_id: Some(lecture.into()),
                step_id: None,
                refresher_id: refresher.map(str::to_string),
                concept_id: concept.into(),
                answer_index: self.choice(&quiz, right),
                quiz_id: quiz,
                confidence: Some(confidence),
            })
            .expect("concept check")
    }

    fn opening(&self, lecture: &str) -> LessonOpening {
        let step = format!("{lecture}.S01");
        self.core.lesson_opening(SERIES, lecture, &step).unwrap()
    }

    fn step(&self, step: &str) -> StepPlan {
        self.core.step_plan(SERIES, &step[..3], step).unwrap()
    }

    fn declare(&self, area: &str, level: FluencyLevel) -> Option<BeliefLine> {
        self.core
            .declare_fluency(SERIES, area, level, None, None)
            .unwrap()
    }

    fn subject(&self, area: &str) -> SubjectFluency {
        let all = self.core.fluency_subjects(SERIES).unwrap();
        all.into_iter().find(|s| s.area_id == area).expect(area)
    }

    fn assert_course_records_unchanged(&self) {
        assert_eq!(self.env.state(), self.plain_env.state());
    }
}

fn id(line: &Option<BeliefLine>) -> Option<LineId> {
    line.as_ref().map(|l| l.id)
}

fn text(line: &Option<BeliefLine>) -> &str {
    line.as_ref().map_or("", |l| l.text.as_str())
}

const Q1: (&str, &str) = ("L01.S05", "L01.Q01");
const Q2: (&str, &str) = ("L01.S05", "L01.Q02");
const Q5: (&str, &str) = ("L02.S16", "L02.Q05");
const Q6: (&str, &str) = ("L02.S16", "L02.Q06");
const P6: (&str, &str) = ("L03.S17", "L03.Q06");

#[test]
fn learner_1_says_expert_and_answers_as_a_beginner() {
    use Confidence::High;
    let learner = Learner::new();
    let opening = learner.opening("L01");
    assert_eq!(id(&opening.fluency), Some(LineId::F1));
    assert_eq!(opening.fluency.unwrap().area_id.as_deref(), Some("jax"));
    let reply = learner.declare("jax", FluencyLevel::Teaches);
    assert_eq!(id(&reply), Some(LineId::F3));

    let first = learner.step("L01.S03");
    assert_eq!(id(&first.line), Some(LineId::S1));
    assert!(first.check_first);
    assert_eq!(first.check_quiz_id.as_deref(), Some("L01.Q01"));

    let script = [
        (Q1, false),
        (Q2, false),
        (Q5, true),
        (Q6, false),
        (P6, true),
    ];
    for ((step, quiz), right) in script {
        let (before, note) = learner.check(step, quiz, right, High);
        assert_eq!(id(&before), None, "{quiz}");
        assert_eq!(id(&note.line), None, "{quiz}");
    }

    learner.advance(DAY);
    let (before, note) = learner.check(Q1.0, Q1.1, false, High);
    assert_eq!(id(&before), Some(LineId::C1));
    assert!(
        text(&before).contains("3 of 5 sure answers in jax"),
        "{before:?}"
    );
    assert_eq!(id(&note.line), Some(LineId::M1));
    assert!(
        text(&note.line).starts_with("You told me you could teach jax. So far 2 of 6"),
        "{note:?}"
    );
    learner
        .core
        .answer_mismatch(SERIES, "jax", MismatchReply::KeepWhatISaid)
        .unwrap();

    let next = learner.step("L01.S09");
    assert_ne!(id(&next.line), Some(LineId::S1));
    assert!(!next.check_first);
    assert!(next.before_this.is_some());

    // C1 not again in this lesson; the next sure and wrong answer gets the count.
    let (before, note) = learner.check(Q2.0, Q2.1, false, High);
    assert_eq!(id(&before), None);
    assert_eq!(id(&note.line), Some(LineId::C2));
    assert!(text(&note.line).contains("5 of 7 sure answers"), "{note:?}");

    let jax = learner.subject("jax");
    assert_eq!(jax.declared, FluencyLevel::Teaches);
    assert_eq!(jax.shown, FluencyLevel::Met);
    learner.assert_course_records_unchanged();
}

#[test]
fn learner_2_is_a_modest_expert() {
    use Confidence::Low;
    let learner = Learner::new();
    assert_eq!(id(&learner.opening("L01").fluency), Some(LineId::F1));
    assert_eq!(
        id(&learner.declare("jax", FluencyLevel::Met)),
        Some(LineId::F2)
    );

    // Ten unsure answers on the subject, the fifth wrong. L01.Q01 is left for later.
    let (tracing, pure) = ("jax.tracing_jit", "jax.pure_functions");
    let unsure = |concept: &str, pop, lecture: &str| {
        learner.concept_marked(concept, pop, true, lecture, None, Low)
    };
    for (concept, pop) in [(tracing, 0), (pure, 0), (tracing, 1), (pure, 1)] {
        assert_eq!(id(&unsure(concept, pop, "L01").line), None, "{concept}");
    }
    let (_, fifth) = learner.check(P6.0, P6.1, false, Low);
    assert_eq!(id(&fifth.line), None);

    learner.advance(DAY);
    let (_, sixth) = learner.check(Q6.0, Q6.1, true, Low);
    assert_eq!(id(&sixth.line), Some(LineId::C3));
    assert!(
        text(&sixth.line).contains("5 of 6 unsure answers in jax"),
        "{sixth:?}"
    );
    assert!(sixth.drop_one_more_check);
    // Not again in this lesson.
    assert_eq!(id(&unsure(pure, 0, "L02").line), None);
    let eighth = unsure(tracing, 0, "L01");
    assert_ne!(id(&eighth.line), Some(LineId::M2));
    assert_eq!(learner.subject("jax").shown, FluencyLevel::Met);

    learner.advance(DAY);
    unsure(tracing, 1, "L01");
    let tenth = unsure(pure, 0, "L01");
    assert_eq!(id(&tenth.line), Some(LineId::M2), "{tenth:?}");
    assert!(
        text(&tenth.line).starts_with("You told me you'd only met jax. 9 of 10"),
        "{tenth:?}"
    );
    learner
        .core
        .answer_mismatch(SERIES, "jax", MismatchReply::SoundsRight)
        .unwrap();
    assert_eq!(learner.subject("jax").shown, FluencyLevel::Uses);

    let next = learner.step("L01.S03");
    assert_eq!(id(&next.line), Some(LineId::S1));
    assert!(next.one_more_check.is_none());
    learner.assert_course_records_unchanged();
}

/// Steps of L01 and L02 done, five topics solid six weeks ago (two of them needed by L03)
/// and three that still hold.
fn six_weeks_away() -> Learner {
    let learner = Learner::new();
    for core in [&learner.core, &learner.plain] {
        for lecture in ["L01", "L02"] {
            for segment in &learner.course.lecture(lecture).unwrap().segments {
                core.set_step_done(SERIES, lecture, &segment.segment_id, true)
                    .unwrap();
            }
        }
    }
    let faded = [
        "math.probability_basics",
        "tfm.transformer_block",
        "math.svd_low_rank",
        "math.matrix_norms",
        "math.taylor_hessian",
    ];
    let held = ["math.chain_rule", "math.gradient", "math.vectors_matrices"];
    // The held ones are spread over a month, the faded ones over its last two days.
    for day in 0..32 {
        let mut today: Vec<(&str, usize)> = Vec::new();
        if [0, 3, 10, 31].contains(&day) {
            today.extend(held.map(|c| (c, usize::from(day == 3 || day == 31))));
        }
        if day >= 30 {
            today.extend(faded.map(|c| (c, 0)));
            today.extend(faded.map(|c| (c, 1)));
        }
        for (concept, pop) in today {
            learner.concept(concept, pop, true, "L02", None);
        }
        learner.advance(DAY);
    }
    // The loop ended a day after the last answer.
    learner.advance(41 * DAY);
    learner
}

#[test]
fn learner_3_back_after_six_weeks_does_the_refresher() {
    let learner = six_weeks_away();
    let today = learner.core.today_knowledge(SERIES).unwrap();
    assert_eq!(id(&today.line), Some(LineId::A1), "{today:?}");
    assert!(text(&today.line).contains("It's been 6 weeks. L03 builds on"));
    assert!(today.refresher_filled);
    assert_eq!(today.nudge, Some(NudgeKind::Default));
    assert_eq!(today.waiting, 5);
    let first = today.refresher.unwrap();
    assert_eq!(first.concept_id.as_deref(), Some("math.probability_basics"));

    let backlog = learner.core.refresher_backlog(SERIES).unwrap();
    let of = |group| backlog.waiting.iter().filter(|c| c.group == group).count();
    assert_eq!(backlog.next_lecture_id.as_deref(), Some("L03"));
    assert_eq!(of(RefresherGroup::BeforeNext), 2);
    assert_eq!(of(RefresherGroup::NotUsedLately), 3);

    learner
        .core
        .answer_nudge(SERIES, None, NudgeKind::Default, NudgeReply::Taken)
        .unwrap();
    let run = learner
        .core
        .refresher_run(SERIES, &first.refresher_id)
        .unwrap();
    assert_eq!(run.next_check, 0);
    assert!(!run.bridge_md.is_empty());
    assert!((1..=3).contains(&run.checks.len()));
    for (i, check) in run.checks.iter().enumerate() {
        let pops = &learner.course.graph.get(&check.concept_id).unwrap().pops;
        let pop = pops.iter().position(|p| p.quiz_id == check.quiz_id);
        let result = match pop {
            Some(pop) => learner.concept(
                &check.concept_id,
                pop,
                true,
                "L03",
                Some(&first.refresher_id),
            ),
            None => panic!("a course check in the run: {}", check.quiz_id),
        };
        if i == 0 {
            assert_eq!(id(&result.line), Some(LineId::V1), "{result:?}");
            // Left half way, it goes on where it was.
            let again = learner
                .core
                .refresher_run(SERIES, &first.refresher_id)
                .unwrap();
            assert_eq!(again.next_check, 1);
            assert_eq!(again.checks[0].quiz_id, check.quiz_id);
        }
    }
    let closing = learner
        .core
        .finish_refresher(SERIES, &first.refresher_id)
        .unwrap();
    assert_eq!(id(&closing), Some(LineId::V1));
    let backlog = learner.core.refresher_backlog(SERIES).unwrap();
    assert_eq!(backlog.waiting.len(), 4);
    assert_eq!(backlog.done_lately.len(), 1);
    assert!(backlog.done_lately[0].done_at.is_some());

    let today = learner.core.today_knowledge(SERIES).unwrap();
    assert!(today.refresher.is_none() && !today.refresher_filled);
    let opening = learner.opening("L03");
    assert!(opening.refresher.is_none());
    assert!(opening.lines.iter().all(|l| l.id != LineId::O1));

    let building = learner.step("L03.S02");
    assert_eq!(id(&building.line), Some(LineId::S4), "{building:?}");
    assert_eq!(
        building.return_check.unwrap().concept_id,
        "tfm.transformer_block"
    );
    learner.assert_course_records_unchanged();
}

#[test]
fn learner_3_puts_the_refresher_off_and_meets_the_check_in_the_lesson() {
    let learner = six_weeks_away();
    let today = learner.core.today_knowledge(SERIES).unwrap();
    assert_eq!(id(&today.line), Some(LineId::A1));
    learner
        .core
        .answer_nudge(SERIES, None, NudgeKind::Default, NudgeReply::Ignored)
        .unwrap();

    let opening = learner.opening("L03");
    let ids: Vec<LineId> = opening.lines.iter().map(|l| l.id).collect();
    assert_eq!(ids.first(), Some(&LineId::O1), "{ids:?}");
    let offered = opening.refresher.unwrap();
    learner
        .core
        .respond_refresher(
            SERIES,
            &offered.refresher_id,
            Some("L03"),
            RefresherChoice::Later,
        )
        .unwrap();
    assert!(learner.opening("L03").refresher.is_none());

    let step = learner.step("L03.S03");
    assert_eq!(id(&step.line), Some(LineId::S4), "{step:?}");
    let check = step.return_check.unwrap();
    assert_eq!(check.concept_id, "math.probability_basics");
    let pops = &learner.course.graph.get(&check.concept_id).unwrap().pops;
    let pop = pops
        .iter()
        .position(|p| p.quiz_id == check.quiz_id)
        .unwrap();
    let wrong = learner.concept(&check.concept_id, pop, false, "L03", None);
    assert_eq!(id(&wrong.line), None);
    assert!(wrong.bridge_md.is_some());
    assert_eq!(wrong.next.unwrap().quiz_id, check.quiz_id);
    let right = learner.concept(&check.concept_id, pop, true, "L03", None);
    assert_eq!(id(&right.line), Some(LineId::V2), "{right:?}");
    assert!(right.next.is_none());

    // The line is kept in the lesson's conversation.
    let thread = learner.core.lesson_transcript(SERIES, "L03").unwrap();
    let kept = thread
        .iter()
        .find(|m| m.text_md.starts_with("Quick one first"))
        .expect("S4 in the thread");
    assert_eq!(
        kept.why_concept_id.as_deref(),
        Some("math.probability_basics")
    );
    learner.assert_course_records_unchanged();
}

#[test]
fn learner_4_is_steady_and_hears_almost_nothing() {
    let learner = Learner::new();
    let opening = learner.opening("L01");
    assert!(opening.lines.is_empty());
    let asked = opening.fluency.unwrap();
    assert_eq!(asked.id, LineId::F1);
    let skipped = asked.area_id.unwrap();
    learner.core.skip_fluency(SERIES, &skipped).unwrap();

    // Twelve first answers over three days, nine right.
    let days: [&[(&str, usize, bool)]; 3] = [
        &[
            ("tfm.self_attention", 0, true),
            ("tfm.self_attention", 1, true),
            ("math.gradient", 0, true),
            ("jax.vmap", 0, true),
        ],
        &[
            ("tfm.self_attention", 0, true),
            ("math.chain_rule", 0, true),
            ("math.jacobian", 0, true),
            ("jax.pytrees", 0, true),
        ],
        &[
            ("tfm.self_attention", 1, true),
            ("math.mle", 0, false),
            ("jax.grad", 0, false),
            ("jax.prng_keys", 0, false),
        ],
    ];
    for day in days {
        for &(concept, pop, right) in day {
            let result = learner.concept(concept, pop, right, "L01", None);
            assert_eq!(id(&result.line), None, "{concept}: {result:?}");
        }
        learner.advance(DAY);
    }

    let today = learner.core.today_knowledge(SERIES).unwrap();
    assert!(today.line.is_none() && today.refresher.is_none());
    assert_eq!(today.waiting, 0);
    let opening = learner.opening("L02");
    assert!(opening.lines.is_empty(), "{:?}", opening.lines);
    let next = opening.fluency.unwrap().area_id.unwrap();
    assert_ne!(next, skipped);

    let solid = learner.step("L02.S08");
    assert_eq!(id(&solid.line), Some(LineId::S1), "{solid:?}");
    for lecture in ["L01", "L02"] {
        for segment in &learner.course.lecture(lecture).unwrap().segments {
            if segment.segment_id == "L02.S08" {
                continue;
            }
            let plan = learner.step(&segment.segment_id);
            // Only a topic that went wrong is "still settling" (U4); no M, C, V, W, O or A.
            let settling = plan.one_more_check.map(|q| q.concept_id);
            let wrong = ["math.mle", "jax.grad", "jax.prng_keys"];
            assert!(
                settling.as_deref().is_none_or(|c| wrong.contains(&c)),
                "{}: {settling:?}",
                segment.segment_id
            );
            assert!(
                matches!(id(&plan.line), None | Some(LineId::S3)),
                "{}: {:?}",
                segment.segment_id,
                plan.line
            );
        }
    }
    // Nothing was answered on the course itself.
    assert_eq!(
        learner.env.state_path().exists(),
        learner.plain_env.state_path().exists()
    );
}
