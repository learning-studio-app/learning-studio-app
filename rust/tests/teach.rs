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

    /// The course has no subject titles: the core names it after a topic.
    fn jax(&self) -> String {
        let title = self.subject("jax").title;
        assert!(title.ends_with(" and related topics"), "{title}");
        title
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
        text(&before).contains(&format!("3 of 5 sure answers in {}", learner.jax())),
        "{before:?}"
    );
    assert_eq!(id(&note.line), Some(LineId::M1));
    assert!(
        text(&note.line).starts_with(&format!(
            "You told me you could teach {}. So far 2 of 6",
            learner.jax()
        )),
        "{note:?}"
    );
    learner
        .core
        .answer_mismatch(SERIES, "jax", None, MismatchReply::KeepWhatISaid)
        .unwrap();

    let next = learner.step("L01.S09");
    assert_ne!(id(&next.line), Some(LineId::S1));
    assert!(!next.check_first);
    assert!(next.before_this.is_some());
    // "Before this:" is on record with its topic, subject and step, and showing it
    // again does not record it again.
    let shown = || -> Vec<Event> {
        let all = learner.events().into_iter();
        all.filter(|e| matches!(&e.what, Some(What::Told(t)) if t.line_id == teach::BEFORE_THIS))
            .collect()
    };
    let first = shown();
    assert_eq!(first.len(), 1, "{first:?}");
    assert_eq!(first[0].context.as_ref().unwrap().step_id, "L01.S09");
    let Some(What::Told(told)) = &first[0].what else {
        unreachable!()
    };
    assert!(first[0].topic_ids[0].starts_with(&format!("{}.", told.area_id)));
    learner.step("L01.S09");
    learner.step("L01.S09");
    let topics: Vec<String> = shown()
        .into_iter()
        .map(|e| e.topic_ids[0].clone())
        .collect();
    let once: std::collections::HashSet<&String> = topics.iter().collect();
    assert_eq!(once.len(), topics.len(), "{topics:?}");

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
        text(&sixth.line).contains(&format!("5 of 6 unsure answers in {}", learner.jax())),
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
        text(&tenth.line).starts_with(&format!(
            "You told me you'd only met {}. 9 of 10",
            learner.jax()
        )),
        "{tenth:?}"
    );
    learner
        .core
        .answer_mismatch(SERIES, "jax", None, MismatchReply::SoundsRight)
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
        // The run's verdict is said once, as it closes.
        assert_eq!(id(&result.line), None, "{result:?}");
        assert!(result.next.is_none(), "{result:?}");
        if i == 0 {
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
    // Another check, never the same one under its own answer.
    let other = wrong.next.unwrap().quiz_id;
    assert_ne!(other, check.quiz_id);
    let pop = pops.iter().position(|p| p.quiz_id == other).expect("a pop");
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

// ---------------------------------------------------------------- Your topics and pages (9d)

use learning_studio_core::files::MemoryFiles;
use learning_studio_core::proto::{event::What, Context, Event};
use learning_studio_core::rules::teach::{self, Moment};
use learning_studio_core::rules::{History, Params};
use learning_studio_core::{events, pages, time, topics, Files};

const FADED: &str = "math.probability_basics";

fn teacher_sentences(page: &TopicPage) -> Vec<&PageSentence> {
    page.blocks
        .iter()
        .filter_map(|b| b.sentence.as_ref())
        .collect()
}

impl Learner {
    fn page(&self, topic: &str) -> TopicPage {
        self.core.topic_page(SERIES, topic).unwrap()
    }

    fn pop(&self, concept: &str, quiz: &str) -> usize {
        let pops = &self.course.graph.get(concept).unwrap().pops;
        pops.iter().position(|p| p.quiz_id == quiz).unwrap()
    }

    /// Every event on disk.
    fn events(&self) -> Vec<Event> {
        events::read(&self.files(), None, None).unwrap().items
    }

    /// The learner repo's knowledge, as the core reads it.
    fn files(&self) -> MemoryFiles {
        let mut files = MemoryFiles::default();
        let mut folders = vec![self.env.path("learner_repo/knowledge")];
        while let Some(folder) = folders.pop() {
            for entry in std::fs::read_dir(folder).into_iter().flatten().flatten() {
                if entry.path().is_dir() {
                    folders.push(entry.path());
                } else {
                    let path = entry.path();
                    let rel = path.strip_prefix(self.env.dir.path()).unwrap();
                    let text = std::fs::read_to_string(&path).unwrap();
                    files.write(rel.to_str().unwrap(), &text).unwrap();
                }
            }
        }
        files
    }

    fn put(&self, files: &MemoryFiles) {
        for (path, text) in &files.0 {
            let full = self.env.path(path);
            std::fs::create_dir_all(full.parent().unwrap()).unwrap();
            std::fs::write(full, text).unwrap();
        }
    }

    fn told(&self) -> usize {
        let teacher = |e: &Event| {
            matches!(
                e.what,
                Some(What::Told(_) | What::PageEdit(_) | What::Refresher(_) | What::Nudge(_))
            )
        };
        self.events().iter().filter(|e| teacher(e)).count()
    }
}

/// Learner 3's path two: the check in the lesson, wrong and then right after the bridge.
fn returned() -> Learner {
    let learner = six_weeks_away();
    learner.opening("L03");
    let check = learner.step("L03.S03").return_check.unwrap();
    assert_eq!(check.concept_id, FADED);
    let pop = learner.pop(FADED, &check.quiz_id);
    let wrong = learner.concept(FADED, pop, false, "L03", None);
    let pop = learner.pop(FADED, &wrong.next.unwrap().quiz_id);
    let right = learner.concept(FADED, pop, true, "L03", None);
    assert_eq!(id(&right.line), Some(LineId::V2));
    learner
}

#[test]
fn a_return_writes_one_sentence_with_its_two_answers() {
    let learner = returned();
    let page = learner.page(FADED);
    let said = teacher_sentences(&page);
    assert_eq!(said.len(), 1, "{:?}", page.text);
    let text = &said[0].text;
    assert!(text.starts_with("Came back after 6 weeks on "), "{text}");
    assert!(
        text.ends_with(": wrong first, right after the bridge. Faded, not lost."),
        "{text}"
    );
    assert_eq!(said[0].section, "What I've seen");
    let marks: Vec<Option<bool>> = said[0].evidence.iter().map(|e| e.correct).collect();
    assert_eq!(marks, vec![Some(false), Some(true)]);
    assert!(!page.why.is_empty());
    let recap = learner.core.recap_sentences(SERIES, "L03").unwrap();
    assert_eq!(recap.len(), 1);
    assert_eq!(recap[0].topic_id, FADED);
}

#[test]
fn a_reworded_sentence_is_the_learners_and_a_later_return_leaves_it() {
    let learner = returned();
    let page = learner.page(FADED);
    let mine = "Came back after a while and it was fine.";
    let old = teacher_sentences(&page)[0].text.clone();
    let edited = page.text.replace(&old, mine);
    let saved = learner
        .core
        .save_topic_page(SERIES, FADED, &page.text, &edited)
        .unwrap();
    assert!(teacher_sentences(&saved).is_empty(), "{:?}", saved.text);

    // Right on two more days, then a long break.
    for _ in 0..2 {
        learner.advance(DAY);
        learner.concept(FADED, 0, true, "L03", None);
        learner.concept(FADED, 1, true, "L03", None);
    }
    learner.advance(90 * DAY);
    let right = learner.concept(FADED, 0, true, "L04", None);
    assert_eq!(id(&right.line), Some(LineId::V1), "{right:?}");
    let page = learner.page(FADED);
    let said = teacher_sentences(&page);
    assert_eq!(said.len(), 1, "{:?}", page.text);
    assert!(said[0].text.ends_with("Still there."), "{}", said[0].text);
    assert!(page.text.contains(mine));

    let section = said[0].section.clone();
    let text = said[0].text.clone();
    let after = learner
        .core
        .remove_page_sentence(SERIES, FADED, &section, &text)
        .unwrap();
    assert!(teacher_sentences(&after).is_empty() && !after.text.contains(&text));
    assert!(after.text.contains(mine));
}

#[test]
fn a_save_from_an_older_text_merges_and_keeps_unknown_labels() {
    let learner = returned();
    let opened = learner.page(FADED).text;
    let labelled = opened.replacen("---\n", "---\nmood: curious\n", 1);
    learner
        .core
        .save_topic_page(
            SERIES,
            FADED,
            &opened,
            &format!("{labelled}\nFrom the laptop.\n"),
        )
        .unwrap();
    // The phone opened before that and saves its own line.
    let merged = learner
        .core
        .save_topic_page(
            SERIES,
            FADED,
            &opened,
            &format!("{opened}\nFrom the phone.\n"),
        )
        .unwrap();
    for part in ["mood: curious", "From the laptop.", "From the phone."] {
        assert!(merged.text.contains(part), "{part} in {}", merged.text);
    }
    assert!(merged.labels.iter().any(|l| l.key == "mood"));
    let other = learner
        .core
        .save_topic_page(SERIES, FADED, &merged.text, "no header\n");
    assert!(other.is_err());
    assert_eq!(learner.page(FADED).text, merged.text);
}

#[test]
fn a_thirteenth_sentence_replaces_the_oldest() {
    let learner = Learner::new();
    learner.concept("math.gradient", 0, true, "L01", None);
    let mut files = learner.files();
    let answer = learner.events().pop().unwrap();
    let mut known = learner.events();
    let mut page = pages::create(&mut files, "math.mle", "MLE", "math").unwrap();
    for n in 0..12 {
        let text = format!("Fixture sentence number {n}.");
        let edit = page
            .edit(
                "What I've seen",
                "",
                &text,
                std::slice::from_ref(&answer.event_id),
                &known,
            )
            .unwrap();
        let event = Event {
            event_id: format!("{}z{n:02}", &answer.event_id[..12]),
            what: Some(What::PageEdit(edit)),
            topic_ids: vec!["math.mle".into()],
            ..answer.clone()
        };
        events::append(&mut files, &event).unwrap();
        known.push(event);
    }
    pages::save(&mut files, "math.mle", &page).unwrap();
    learner.put(&files);
    assert_eq!(teacher_sentences(&learner.page("math.mle")).len(), 12);

    // Sure and wrong on two days: a mix-up, which the teacher writes down.
    for _ in 0..2 {
        learner.advance(DAY);
        learner.concept_marked("math.mle", 0, false, "L01", None, Confidence::High);
    }
    let page = learner.page("math.mle");
    let said = teacher_sentences(&page);
    assert_eq!(said.len(), 12, "{}", page.text);
    assert!(said
        .iter()
        .any(|s| s.text.starts_with("Wrong when sure on ")));
    assert!(!page.text.contains("Fixture sentence number 0."));
    assert!(page.text.contains("Fixture sentence number 1."));
}

fn row<'a>(overview: &'a KnowledgeOverview, topic: &str) -> Option<&'a OverviewTopic> {
    let mut all = overview.subjects.iter().flat_map(|s| &s.topics);
    all.find(|t| t.topic_id == topic)
}

#[test]
fn start_fresh_makes_a_topic_new_and_leaves_the_course() {
    let learner = returned();
    let before = learner.env.state();
    let had = learner.core.knowledge_overview(SERIES).unwrap();
    assert_eq!(row(&had, FADED).unwrap().courses, Vec::<String>::new());
    assert!(!had.paused);
    let checks = learner.core.topic_checks(SERIES, FADED).unwrap();
    assert!((1..=3).contains(&checks.len()));

    learner.core.start_fresh_on(SERIES, FADED).unwrap();
    let after = learner.core.knowledge_overview(SERIES).unwrap();
    let row = row(&after, FADED).unwrap();
    assert_eq!(row.state_words, "new here");
    assert!(row.corrected_today && row.last_used.is_none());
    assert_eq!(learner.env.state(), before);
}

#[test]
fn erasing_a_topic_and_everything_survives_an_older_import() {
    let learner = returned();
    learner
        .core
        .save_note(SERIES, "L01", "L01.S03", None, "Mine", "probability notes")
        .unwrap();
    let old = learner.env.path("old.zip");
    learner.core.export_data(old.to_str().unwrap()).unwrap();
    let state = learner.env.state();

    learner.core.erase_topic(FADED).unwrap();
    let overview = learner.core.knowledge_overview(SERIES).unwrap();
    assert!(row(&overview, FADED).is_none());
    assert!(overview.not_started.iter().all(|t| t.topic_id != FADED));
    assert!(learner.core.topic_page(SERIES, FADED).is_err());
    // Asking again writes the course's topics no further line.
    let topics = learner.env.path("learner_repo/knowledge/topics.jsonl");
    let lines = std::fs::read_to_string(&topics).unwrap();
    learner.core.knowledge_overview(SERIES).unwrap();
    assert_eq!(std::fs::read_to_string(&topics).unwrap(), lines);
    let record =
        std::fs::read_to_string(learner.env.path("learner_repo/knowledge/erased.jsonl")).unwrap();
    assert!(record.contains(FADED));

    learner.core.import_data(old.to_str().unwrap()).unwrap();
    let overview = learner.core.knowledge_overview(SERIES).unwrap();
    assert!(
        row(&overview, FADED).is_none(),
        "the import brought it back"
    );
    assert!(row(&overview, "math.gradient").is_some());
    // The older copy's page file is swept, and search has none of it.
    let page = format!("learner_repo/knowledge/wiki/topics/{FADED}.md");
    assert!(!learner.env.path(&page).exists());
    let hits = learner.core.search_knowledge(SERIES, "came back").unwrap();
    assert!(
        hits.iter().all(|h| h.topic_id.as_deref() != Some(FADED)),
        "{hits:?}"
    );

    learner.core.erase_knowledge().unwrap();
    let overview = learner.core.knowledge_overview(SERIES).unwrap();
    assert!(overview.subjects.is_empty(), "{:?}", overview.subjects);
    assert_eq!(overview.refreshers, 0);
    assert_eq!(learner.env.state(), state);
    assert_eq!(learner.core.notes(SERIES, "L01").unwrap().len(), 1);
    learner.core.import_data(old.to_str().unwrap()).unwrap();
    let overview = learner.core.knowledge_overview(SERIES).unwrap();
    assert!(overview.subjects.is_empty(), "{:?}", overview.subjects);
}

#[test]
fn paused_says_nothing_and_adds_nothing_while_the_course_goes_on() {
    let learner = six_weeks_away();
    learner.core.set_paused(true).unwrap();
    assert!(learner.core.paused());
    let told = learner.told();
    let answers = learner.events().len();
    let written = learner.page(FADED).text;

    let today = learner.core.today_knowledge(SERIES).unwrap();
    assert!(today.line.is_none() && today.refresher.is_none() && today.waiting == 0);
    let opening = learner.opening("L03");
    assert!(opening.lines.is_empty() && opening.fluency.is_none());
    assert!(opening.refresher.is_none());
    let step = learner.step("L03.S03");
    assert!(step.line.is_none() && step.return_check.is_none() && !step.check_first);
    assert!(step.before_this.is_none());
    let backlog = learner.core.refresher_backlog(SERIES).unwrap();
    assert!(backlog.waiting.is_empty());
    assert!(learner.core.why_this(SERIES, FADED).unwrap().is_none());

    let (before, note) = learner.check(Q5.0, Q5.1, false, Confidence::High);
    assert!(before.is_none() && note.line.is_none());
    let right = learner.concept(FADED, 0, true, "L03", None);
    assert!(right.line.is_none());
    learner
        .core
        .plan_return(SERIES, "L03", PlanWhen::Tomorrow)
        .unwrap();
    assert_eq!(learner.told(), told);
    assert!(learner.events().len() > answers);
    assert_eq!(learner.page(FADED).text, written);

    learner.core.set_paused(false).unwrap();
    assert!(learner.core.today_knowledge(SERIES).unwrap().line.is_some() || learner.told() > told);
}

#[test]
fn search_finds_topics_notes_and_questions() {
    let learner = returned();
    learner
        .core
        .save_note(SERIES, "L01", "L01.S03", None, "Shapes", "rows are outputs")
        .unwrap();
    let page = learner.page(FADED);
    learner
        .core
        .save_topic_page(
            SERIES,
            FADED,
            &page.text,
            &format!("{}\nThink of a hyperplane.\n", page.text),
        )
        .unwrap();
    ask(&learner.core, 1, "L01", "L01.S03", "why a zebra jacobian?");
    let find = |q: &str| learner.core.search_knowledge(SERIES, q).unwrap();
    let topic = find("hyperpl");
    assert_eq!(topic[0].kind, SearchKind::Topic);
    assert_eq!(topic[0].topic_id.as_deref(), Some(FADED));
    let note = find("outputs");
    assert_eq!(note[0].kind, SearchKind::Note);
    assert_eq!(note[0].step_id.as_deref(), Some("L01.S03"));
    assert!(find("zebra").iter().any(|h| h.kind == SearchKind::Question));
    assert!(find("  ").is_empty());
    assert!(learner
        .page("about-me")
        .text
        .starts_with("---\nid: about-me"));
}

#[test]
fn keep_explaining_is_recorded_for_the_lesson_it_was_said_in() {
    let learner = Learner::new();
    learner
        .core
        .answer_mismatch(SERIES, "jax", Some("L01"), MismatchReply::KeepExplaining)
        .unwrap();
    let told = learner.events().into_iter().find_map(|e| match e.what {
        Some(What::Told(t)) => Some((t.choice, e.context?.lecture_id)),
        _ => None,
    });
    assert_eq!(told, Some(("keep_explaining".into(), "L01".into())));
}

#[test]
fn events_carry_the_device_zone_and_the_offset() {
    let learner = returned();
    learner.core.hint_shown(SERIES, "L01", "L01.S05");
    let zone = iana_time_zone::get_timezone().unwrap_or_default();
    let events = learner.events();
    assert!(!events.is_empty());
    for e in events {
        assert_eq!(e.time_zone, zone, "{e:?}");
        assert_eq!(e.utc_offset_minutes, Some(0), "{e:?}");
    }
}

#[test]
fn keep_explaining_stops_the_check_first_for_that_lesson() {
    let learner = Learner::new();
    learner.declare("jax", FluencyLevel::Teaches);
    assert_eq!(id(&learner.step("L01.S03").line), Some(LineId::S1));
    learner
        .core
        .answer_mismatch(SERIES, "jax", Some("L01"), MismatchReply::KeepExplaining)
        .unwrap();
    let next = learner.step("L01.S03");
    assert_ne!(id(&next.line), Some(LineId::S1));
    assert!(!next.check_first);
}

#[test]
fn nothing_erased_returns_through_the_editor_and_new_words_are_kept() {
    let learner = returned();
    let opened = learner.page(FADED).text;
    learner.advance(MINUTE);
    learner.core.erase_topic(FADED).unwrap();
    // An editor left open from before the erasure.
    assert!(learner
        .core
        .save_topic_page(SERIES, FADED, &opened, &opened)
        .is_err());

    // After erasing everything, what the learner writes anew is theirs and stays.
    learner.core.erase_knowledge().unwrap();
    learner.advance(MINUTE);
    let about = learner.page("about-me");
    assert!(about.labels.iter().all(|l| l.key != "erasedAt"));
    let save = |add: &str| {
        let text = format!("{}\n{add}\n", about.text);
        learner
            .core
            .save_topic_page(SERIES, "about-me", &about.text, &text)
            .unwrap()
    };
    save("I am a physicist.");
    // The second was typed over the same text, and without the header's stamp.
    let both = save("Linear algebra is home.");
    for part in ["I am a physicist.", "Linear algebra is home."] {
        assert!(both.text.contains(part), "{part} in {}", both.text);
    }
    let overview = learner.core.knowledge_overview(SERIES).unwrap();
    assert!(overview.about_me.is_some());
}

#[test]
fn a_subject_says_what_the_next_level_takes() {
    let learner = Learner::new();
    learner.concept("jax.tracing_jit", 0, true, "L01", None);
    let overview = learner.core.knowledge_overview(SERIES).unwrap();
    assert!(overview.subjects.is_empty() || overview.subjects[0].pace_text.is_none());
    let jax = overview
        .subjects
        .iter()
        .find(|s| s.area_id == "jax")
        .unwrap();
    let reason = jax.shown_reason.as_deref().expect("what is missing");
    assert!(reason.starts_with("For a first reading: "), "{reason}");
    assert!(reason.contains("more answer"), "{reason}");
}

// ------------------------------------------------------------------- nudges (PLAN 9e)

#[test]
fn a_lesson_gets_one_nudge_however_many_are_eligible() {
    let learner = six_weeks_away();
    let fresh = six_weeks_away();
    assert!(fresh.core.recap_nudge(SERIES, "L03").unwrap().is_some());
    assert_eq!(
        learner.core.today_knowledge(SERIES).unwrap().nudge,
        Some(NudgeKind::Default)
    );
    learner
        .core
        .answer_nudge(
            SERIES,
            Some("L03"),
            NudgeKind::Default,
            NudgeReply::Declined,
        )
        .unwrap();
    assert!(learner.core.recap_nudge(SERIES, "L03").unwrap().is_none());
    assert_eq!(learner.core.today_knowledge(SERIES).unwrap().nudge, None);
}

#[test]
fn one_thing_first_needs_three_things_waiting() {
    let learner = six_weeks_away();
    learner.core.today_knowledge(SERIES).unwrap();
    // Back today already, so the refresher no longer leads.
    learner.concept("math.chain_rule", 0, true, "L02", None);
    let files = learner.files();
    let topics = topics::read(&files).unwrap().items;
    let params = Params::default();
    let line = |waiting: usize| {
        let mut kept = 0;
        let events: Vec<Event> = learner
            .events()
            .into_iter()
            .filter(|e| match e.what {
                Some(What::Refresher(_)) => {
                    kept += 1;
                    kept <= waiting
                }
                _ => true,
            })
            .collect();
        let history = History::new(&events, &topics, &params);
        let moment = Moment {
            lesson: Context {
                course_id: SERIES.into(),
                lecture_id: "L03".into(),
                ..Context::default()
            },
            lesson_topics: topics.iter().map(|t| t.topic_id.clone()).collect(),
            now: events
                .iter()
                .filter_map(|e| e.at.as_ref().and_then(time::millis))
                .max()
                .unwrap()
                + 1,
            utc_offset_minutes: Some(0),
            nudges: true,
            paused: false,
        };
        teach::today(&history, &moment, 0).line.map(|l| l.id)
    };
    assert_eq!(line(3), Some(teach::LineId::NOne));
    assert_eq!(line(2), Some(teach::LineId::A2));
}

// ------------------------------------------------------------- what may be asked

#[test]
fn an_unanswered_lecture_check_is_not_asked_outside_its_lecture() {
    let learner = Learner::new();
    let concept = "jax.tracing_jit";
    let graph = learner.course.graph.get(concept).unwrap();
    let quiz = learner.course.lecture("L01").unwrap();
    let lecture: Vec<&str> = quiz
        .quizzes
        .iter()
        .filter(|q| q.concept_ids.iter().any(|c| c == concept) && !q.key.numeric)
        .map(|q| q.key.quiz_id.as_str())
        .collect();
    assert!(!lecture.is_empty());
    let asked = || -> Vec<String> {
        // "Check me now" lists the first of the checks that may be asked.
        let checks = learner.core.topic_checks(SERIES, concept).unwrap();
        checks.into_iter().map(|q| q.quiz_id).collect()
    };
    assert!(
        asked()
            .iter()
            .all(|q| graph.pops.iter().any(|p| &p.quiz_id == q)),
        "{:?}",
        asked()
    );
    for (pop, _) in graph.pops.iter().enumerate() {
        learner.concept(concept, pop, true, "L01", None);
    }
    for quiz in &lecture {
        assert!(!asked().iter().any(|q| q == quiz));
    }
    learner.answer(lecture[0], true, Confidence::Medium);
    for _ in 0..graph.pops.len() {
        learner.advance(DAY);
    }
    // Answered in its lecture, it may come back: it is the oldest after the pops again.
    for (pop, _) in graph.pops.iter().enumerate() {
        learner.concept(concept, pop, true, "L01", None);
    }
    assert!(asked().iter().any(|q| q == lecture[0]), "{:?}", asked());
}

#[test]
fn the_check_to_try_first_is_one_not_yet_answered() {
    let learner = Learner::new();
    learner.declare("jax", FluencyLevel::Teaches);
    // Answered, then started fresh: the course's record stands and the topics are open.
    let answer = |quiz: &str| {
        learner.answer(quiz, true, Confidence::Medium);
        learner.advance(MINUTE);
        let course = learner.course.lecture("L01").unwrap();
        for concept in &course.quiz(quiz).unwrap().concept_ids {
            learner.core.start_fresh_on(SERIES, concept).unwrap();
        }
    };
    answer(Q1.1);
    let plan = learner.step(Q1.0);
    assert!(plan.check_first, "{plan:?}");
    assert_eq!(plan.check_quiz_id.as_deref(), Some(Q2.1));
    answer(Q2.1);
    let plan = learner.step(Q1.0);
    assert!(!plan.check_first, "{plan:?}");
    assert_ne!(id(&plan.line), Some(LineId::S1));
}

#[test]
fn erasing_takes_what_the_teacher_said_it_knew_out_of_the_lesson() {
    let learner = six_weeks_away();
    learner.opening("L03");
    learner.step("L03.S03");
    let file = format!("learner_repo/conversations/{SERIES}/L03.jsonl");
    let beliefs = || -> Vec<Option<String>> {
        let text = std::fs::read_to_string(learner.env.path(&file)).unwrap_or_default();
        let lines = text.lines().map(|l| serde_json::from_str(l).unwrap());
        let said = lines.filter(|m: &serde_json::Value| m["kind"] == "belief");
        said.map(|m| m["why_concept_id"].as_str().map(str::to_string))
            .collect()
    };
    let before = beliefs();
    let concept = Some("math.probability_basics".to_string());
    assert!(before.contains(&concept), "{before:?}");
    learner.core.erase_topic("math.probability_basics").unwrap();
    assert!(!beliefs().contains(&concept), "{:?}", beliefs());
    learner.core.erase_knowledge().unwrap();
    assert!(beliefs().is_empty(), "{:?}", beliefs());
}
