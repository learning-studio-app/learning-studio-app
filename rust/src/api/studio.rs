//! The calls the Flutter shell can make.
//!
//! Every call except `open` runs on a worker thread. Mutations are serialised inside the core
//! and are on disk when the call returns; the shell re-reads the views it shows afterwards.

use super::types::*;
use crate::app::Core;
use crate::frb_generated::StreamSink;
use flutter_rust_bridge::frb;
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, Weak};

#[frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

type Result<T> = std::result::Result<T, StudioError>;

#[frb(opaque)]
pub struct Studio {
    core: Arc<Core>,
}

/// The cores open in this process, by data directory. A hot restart, or Android recreating the
/// activity, opens again while the last `Studio` is still alive: it gets the same core, so the
/// directory lock refuses only another process.
static OPEN: Mutex<BTreeMap<PathBuf, Weak<Core>>> = Mutex::new(BTreeMap::new());

impl Studio {
    /// Opens the data directory, finishing or rolling back any interrupted write. A learner
    /// file that cannot be read does not fail here: `CorruptState` comes from the course calls.
    /// `AlreadyOpen` when another running copy of the app has the directory. Opening it again in
    /// this process shares the first core and its configuration.
    pub fn open(config: CoreConfig) -> Result<Studio> {
        let dir = PathBuf::from(&config.data_dir);
        let key = || std::fs::canonicalize(&dir).unwrap_or_else(|_| dir.clone());
        let mut open = OPEN
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if let Some(core) = open.get(&key()).and_then(Weak::upgrade) {
            return Ok(Studio { core });
        }
        let core = Arc::new(Core::open(config)?);
        open.insert(key(), Arc::downgrade(&core));
        Ok(Studio { core })
    }

    // ------------------------------------------------------------ library

    pub fn library(&self) -> Result<Vec<LibraryCourse>> {
        self.core.library()
    }
    /// Downloads the course text at its pinned commit. Nothing is visible until it is complete.
    pub fn install_course(
        &self,
        series_id: String,
        sink: StreamSink<DownloadProgress>,
    ) -> Result<()> {
        self.core.install_course(&series_id, &mut |p| {
            let _ = sink.add(p);
        })
    }
    /// Downloads one lecture's media, or the whole course's when `lecture_id` is `None`.
    /// Files already cached and verified are skipped.
    pub fn download_media(
        &self,
        series_id: String,
        lecture_id: Option<String>,
        sink: StreamSink<DownloadProgress>,
    ) -> Result<()> {
        self.core
            .download_media(&series_id, lecture_id.as_deref(), &mut |p| {
                let _ = sink.add(p);
            })
    }
    /// Downloads a single media file for the step on screen.
    pub fn download_step_media(
        &self,
        series_id: String,
        lecture_id: String,
        media_id: String,
        sink: StreamSink<DownloadProgress>,
    ) -> Result<()> {
        self.core
            .download_step_media(&series_id, &lecture_id, &media_id, &mut |p| {
                let _ = sink.add(p);
            })
    }
    /// Stops every running download of the course; each ends with `Cancelled`.
    pub fn cancel_downloads(&self, series_id: String) {
        self.core.cancel_downloads(&series_id)
    }
    pub fn remove_media(&self, series_id: String) -> Result<()> {
        self.core.remove_media(&series_id)
    }
    /// Deletes the course's content and media. Learner data stays.
    pub fn remove_course(&self, series_id: String) -> Result<()> {
        self.core.remove_course(&series_id)
    }
    pub fn storage(&self) -> Result<Vec<CourseStorage>> {
        self.core.storage()
    }

    // ------------------------------------------------------------ course and lecture

    pub fn course_overview(&self, series_id: String) -> Result<CourseOverview> {
        self.core.course_overview(&series_id)
    }
    pub fn lecture_detail(&self, series_id: String, lecture_id: String) -> Result<LectureDetail> {
        self.core.lecture_detail(&series_id, &lecture_id)
    }
    pub fn lecture_view(&self, series_id: String, lecture_id: String) -> Result<LectureView> {
        self.core.lecture_view(&series_id, &lecture_id)
    }
    /// Saves where the learner is. Opening a lecture's first step starts the lecture.
    pub fn set_position(
        &self,
        series_id: String,
        lecture_id: String,
        segment_id: String,
        media_id: Option<String>,
        media_time_s: Option<f64>,
    ) -> Result<()> {
        self.core.set_position(
            &series_id,
            &lecture_id,
            &segment_id,
            media_id.as_deref(),
            media_time_s,
        )
    }
    pub fn scroll_offset(&self, series_id: String, item_id: String) -> f64 {
        self.core.scroll_offset(&series_id, &item_id)
    }
    /// `item_id` is a segment id or `<lecture_id>/<stop_id>`.
    pub fn set_scroll_offset(&self, series_id: String, item_id: String, offset: f64) -> Result<()> {
        self.core.set_scroll_offset(&series_id, &item_id, offset)
    }
    pub fn set_step_done(
        &self,
        series_id: String,
        lecture_id: String,
        segment_id: String,
        done: bool,
    ) -> Result<()> {
        self.core
            .set_step_done(&series_id, &lecture_id, &segment_id, done)
    }
    /// Commits a prediction, or skips the gate when `text` is `None`.
    pub fn resolve_prediction(
        &self,
        series_id: String,
        lecture_id: String,
        segment_id: String,
        text: Option<String>,
        confidence: Option<Confidence>,
    ) -> Result<PredictionView> {
        self.core.resolve_prediction(
            &series_id,
            &lecture_id,
            &segment_id,
            text.as_deref(),
            confidence,
        )
    }
    #[allow(clippy::too_many_arguments)]
    pub fn answer_quiz(
        &self,
        series_id: String,
        lecture_id: String,
        quiz_id: String,
        op_id: Option<String>,
        answer_index: u32,
        confidence: Option<Confidence>,
        reasoning: Option<String>,
    ) -> Result<QuizResult> {
        self.core.answer_quiz(
            &series_id,
            &lecture_id,
            &quiz_id,
            op_id.as_deref(),
            answer_index,
            confidence,
            reasoning.as_deref(),
        )
    }
    pub fn set_exercise_status(
        &self,
        series_id: String,
        lecture_id: String,
        exercise_id: String,
        status: ExerciseStatus,
    ) -> Result<()> {
        self.core
            .set_exercise_status(&series_id, &lecture_id, &exercise_id, status)
    }

    // ------------------------------------------------------------ asking and overlays

    /// Classifies the question on this device and schedules any review it calls for.
    pub fn ask(&self, request: AskRequest) -> Result<AskResult> {
        self.core.ask(&request)
    }
    /// Re-runs a question's classification with the concept the learner picked.
    pub fn choose_concept(
        &self,
        series_id: String,
        question_id: String,
        concept_id: String,
        page_id: Option<String>,
    ) -> Result<AskResult> {
        self.core
            .choose_concept(&series_id, &question_id, &concept_id, page_id.as_deref())
    }
    /// Marks a bridge, warm-up, stretch card, annotation or resource as read.
    pub fn complete_op(&self, series_id: String, lecture_id: String, op_id: String) -> Result<()> {
        self.core.complete_op(&series_id, &lecture_id, &op_id)
    }
    pub fn dismiss_ops(
        &self,
        series_id: String,
        lecture_id: String,
        op_ids: Vec<String>,
    ) -> Result<()> {
        self.core.dismiss_ops(&series_id, &lecture_id, &op_ids)
    }
    pub fn restore_op(&self, series_id: String, lecture_id: String, op_id: String) -> Result<()> {
        self.core.restore_op(&series_id, &lecture_id, &op_id)
    }

    // ------------------------------------------------------------ review

    pub fn review_overview(&self, series_id: String) -> Result<ReviewOverview> {
        self.core.review_overview(&series_id)
    }
    /// Dismisses the gap and every active op it owns.
    pub fn dismiss_gap(&self, series_id: String, gap_id: String) -> Result<()> {
        self.core.dismiss_gap(&series_id, &gap_id)
    }
    pub fn due_cards(&self, series_id: String) -> Result<Vec<DueCard>> {
        self.core.due_cards(&series_id)
    }
    pub fn answer_due_card(
        &self,
        series_id: String,
        card_id: String,
        answer_index: u32,
        confidence: Option<Confidence>,
    ) -> Result<QuizResult> {
        self.core
            .answer_due_card(&series_id, &card_id, answer_index, confidence)
    }

    // ------------------------------------------------------------ concepts

    pub fn concepts(&self, series_id: String) -> Result<Vec<ConceptRow>> {
        self.core.concepts(&series_id)
    }
    pub fn concept_detail(&self, series_id: String, concept_id: String) -> Result<ConceptDetail> {
        self.core.concept_detail(&series_id, &concept_id)
    }

    // ------------------------------------------------------------ notes

    /// Where the learner is, in minutes ahead of UTC. Call after `open`, and before
    /// anything that records what the learner did.
    #[frb(sync)]
    pub fn set_utc_offset(&self, utc_offset_minutes: i32) {
        self.core.set_utc_offset(utc_offset_minutes);
    }

    /// The learner opened a step's hint.
    pub fn hint_shown(&self, series_id: String, lecture_id: String, segment_id: String) {
        self.core.hint_shown(&series_id, &lecture_id, &segment_id);
    }

    /// What is believed about every topic with evidence, computed now.
    pub fn topic_beliefs(&self) -> Result<Vec<TopicBelief>> {
        self.core.topic_beliefs()
    }

    /// "Why this?" for a course concept. `None` when it has no topic.
    pub fn why_this(&self, series_id: String, concept_id: String) -> Result<Option<TopicBelief>> {
        self.core.why_this(&series_id, &concept_id)
    }

    /// Today's refresher and its line (U1).
    pub fn today_knowledge(&self, series_id: String) -> Result<TodayKnowledge> {
        self.core.today_knowledge(&series_id)
    }

    /// What the opening adds (U2), and F1 when due. `step_id` is the page it is said on.
    pub fn lesson_opening(
        &self,
        series_id: String,
        lecture_id: String,
        step_id: String,
    ) -> Result<LessonOpening> {
        self.core.lesson_opening(&series_id, &lecture_id, &step_id)
    }

    /// The waiting refreshers (UX §7.10.5).
    pub fn refresher_backlog(&self, series_id: String) -> Result<RefresherBacklog> {
        self.core.refresher_backlog(&series_id)
    }

    /// Starts a refresher, or goes on with it.
    pub fn refresher_run(&self, series_id: String, refresher_id: String) -> Result<RefresherRun> {
        self.core.refresher_run(&series_id, &refresher_id)
    }

    /// The closing line of a run (V1–V4 or W1), and marks it done.
    pub fn finish_refresher(
        &self,
        series_id: String,
        refresher_id: String,
    ) -> Result<Option<BeliefLine>> {
        self.core.finish_refresher(&series_id, &refresher_id)
    }

    /// **Later** or **Don't suggest this**. The lecture is the one it was offered in.
    pub fn respond_refresher(
        &self,
        series_id: String,
        refresher_id: String,
        lecture_id: Option<String>,
        choice: RefresherChoice,
    ) -> Result<()> {
        self.core
            .respond_refresher(&series_id, &refresher_id, lecture_id.as_deref(), choice)
    }

    /// Answers a return check, one more check or a refresher's check. Course records don't change.
    pub fn answer_concept_check(&self, answer: ConceptCheckAnswer) -> Result<ConceptCheckResult> {
        self.core.answer_concept_check(&answer)
    }

    /// What the step does differently (U3–U5, U9).
    pub fn step_plan(
        &self,
        series_id: String,
        lecture_id: String,
        step_id: String,
    ) -> Result<StepPlan> {
        self.core.step_plan(&series_id, &lecture_id, &step_id)
    }

    /// C1, before the result of a sure answer is shown (U6).
    pub fn before_reveal(
        &self,
        series_id: String,
        lecture_id: String,
        step_id: String,
        quiz_id: String,
        confidence: Option<Confidence>,
    ) -> Result<Option<BeliefLine>> {
        self.core
            .before_reveal(&series_id, &lecture_id, &step_id, &quiz_id, confidence)
    }

    /// The line and fold after `answer_quiz` (U3, U7). `tried_first`: taken before the explanation.
    pub fn answer_note(
        &self,
        series_id: String,
        lecture_id: String,
        step_id: String,
        quiz_id: String,
        tried_first: bool,
    ) -> Result<AnswerNote> {
        self.core
            .answer_note(&series_id, &lecture_id, &step_id, &quiz_id, tried_first)
    }

    /// What the learner did with a nudge.
    pub fn answer_nudge(
        &self,
        series_id: String,
        lecture_id: Option<String>,
        kind: NudgeKind,
        reply: NudgeReply,
    ) -> Result<()> {
        self.core
            .answer_nudge(&series_id, lecture_id.as_deref(), kind, reply)
    }

    /// The subjects for the first-run sheet.
    pub fn fluency_subjects(&self, series_id: String) -> Result<Vec<SubjectFluency>> {
        self.core.fluency_subjects(&series_id)
    }

    /// What the learner says about a subject. Returns F2 or F3; `None` for `Unsaid`.
    pub fn declare_fluency(
        &self,
        series_id: String,
        area_id: String,
        level: FluencyLevel,
        lecture_id: Option<String>,
        step_id: Option<String>,
    ) -> Result<Option<BeliefLine>> {
        self.core.declare_fluency(
            &series_id,
            &area_id,
            level,
            lecture_id.as_deref(),
            step_id.as_deref(),
        )
    }

    /// **Skip** on F1, or Continue without answering: not asked again for the subject.
    pub fn skip_fluency(&self, series_id: String, area_id: String) -> Result<()> {
        self.core.skip_fluency(&series_id, &area_id)
    }

    /// The reply to M1 or M2.
    pub fn answer_mismatch(
        &self,
        series_id: String,
        area_id: String,
        lecture_id: Option<String>,
        reply: MismatchReply,
    ) -> Result<()> {
        self.core
            .answer_mismatch(&series_id, &area_id, lecture_id.as_deref(), reply)
    }

    /// H1, and the kind of help to list first (U8).
    pub fn lost_me_note(
        &self,
        series_id: String,
        lecture_id: String,
        step_id: String,
    ) -> Result<Option<HelpNote>> {
        self.core.lost_me_note(&series_id, &lecture_id, &step_id)
    }

    /// N-plan at the recap, when a nudge is allowed.
    pub fn recap_nudge(&self, series_id: String, lecture_id: String) -> Result<Option<BeliefLine>> {
        self.core.recap_nudge(&series_id, &lecture_id)
    }

    /// The answer to N-plan, recorded as its nudge.
    pub fn plan_return(&self, series_id: String, lecture_id: String, when: PlanWhen) -> Result<()> {
        self.core.plan_return(&series_id, &lecture_id, when)
    }

    /// **Settings → Teacher → Suggestions**.
    pub fn suggestions(&self) -> Result<bool> {
        Ok(self.core.suggestions())
    }

    /// Turns all nudges on or off.
    pub fn set_suggestions(&self, enabled: bool) -> Result<()> {
        self.core.set_suggestions(enabled)
    }

    /// Creates a note, or updates it when `note_id` is set.
    pub fn save_note(
        &self,
        series_id: String,
        lecture_id: String,
        segment_id: String,
        note_id: Option<String>,
        title: String,
        body_md: String,
    ) -> Result<NoteView> {
        self.core.save_note(
            &series_id,
            &lecture_id,
            &segment_id,
            note_id.as_deref(),
            &title,
            &body_md,
        )
    }
    pub fn notes(&self, series_id: String, lecture_id: String) -> Result<Vec<NoteView>> {
        self.core.notes(&series_id, &lecture_id)
    }
    pub fn delete_note(&self, series_id: String, note_id: String) -> Result<()> {
        self.core.delete_note(&series_id, &note_id)
    }

    // ------------------------------------------------------------ your material (R32)

    /// Adds a PDF or a picture, and attaches it to `step`. Ends in `Done` or `Failed`. A
    /// file already kept is attached, not added twice. `title` is the PDF's own title;
    /// `crop` (fractions, after the turns) and `quarter_turns` are for pictures. The turns are
    /// kept as the picture's number, not applied to the file.
    pub fn add_material(
        &self,
        source: MaterialSource,
        step: Option<MaterialStep>,
        title: Option<String>,
        crop: Option<PageRect>,
        quarter_turns: u32,
    ) -> Result<PaperAddEvent> {
        self.core
            .add_material(source, step, title.as_deref(), crop, quarter_turns)
    }
    /// Turns a picture, crops it, or both. `turns` is the number wanted, 0 to 3 quarter turns
    /// clockwise, not a step to add, so a call made twice does no more than once; `None`
    /// leaves it. A turn writes only the record. `crop` (fractions of the picture as seen at
    /// those turns) writes a new file, and is refused for a picture with marks.
    pub fn edit_picture(
        &self,
        paper_id: String,
        crop: Option<PageRect>,
        turns: Option<u32>,
    ) -> Result<PaperView> {
        self.core.edit_picture(&paper_id, crop, turns)
    }
    pub fn link_material(&self, paper_id: String, step: MaterialStep) -> Result<()> {
        self.core.link_material(&paper_id, &step)
    }
    /// **Remove from this step**: the material and its marks stay.
    pub fn unlink_material(&self, paper_id: String, step: MaterialStep) -> Result<()> {
        self.core.unlink_material(&paper_id, &step)
    }
    pub fn step_material(
        &self,
        series_id: String,
        lecture_id: String,
        step_id: String,
    ) -> Result<Vec<MaterialItem>> {
        self.core.material(&series_id, &lecture_id, Some(&step_id))
    }
    pub fn lecture_material(
        &self,
        series_id: String,
        lecture_id: String,
    ) -> Result<Vec<MaterialItem>> {
        self.core.material(&series_id, &lecture_id, None)
    }
    /// **Delete the material**: its file, marks, notes and conversation.
    pub fn delete_material(&self, paper_id: String) -> Result<()> {
        self.core.delete_material(&paper_id)
    }
    pub fn rename_paper(&self, paper_id: String, title: String) -> Result<()> {
        self.core.rename_paper(&paper_id, &title)
    }
    /// The title in a PDF's own metadata: taken when it is sensible and the paper is still
    /// named after its file. Says whether it was.
    pub fn offer_paper_title(&self, paper_id: String, title: String) -> Result<bool> {
        self.core.offer_paper_title(&paper_id, &title)
    }
    // ------------------------------------------------------------ figures (R33.2)

    /// `count` values of `expr` from `x_min` to `x_max`, evenly spaced, with the named
    /// numbers at these values. `None` when it is not in the language, or any value is not
    /// finite or has a pole between. Quick enough to call on every frame of a slider.
    #[frb(sync)]
    pub fn sample_formula(
        &self,
        expr: String,
        x_min: f64,
        x_max: f64,
        count: u32,
        params: Vec<FormulaParam>,
    ) -> Option<Vec<f64>> {
        let names: Vec<&str> = params.iter().map(|p| p.name.as_str()).collect();
        let values: Vec<f64> = params.iter().map(|p| p.value).collect();
        crate::formula::Formula::parse(&expr, &names)?.sample(x_min, x_max, count as usize, &values)
    }

    /// R33.3: a demo at these slider values; a value left out is its starting one. `source`
    /// is `DemoFigure.source`. Quick enough to call on every frame of a slider.
    #[frb(sync)]
    pub fn sample_demo(&self, source: String, values: Vec<FormulaParam>) -> Option<DemoSetting> {
        crate::demos::at(&source, &values)
    }

    /// R33.1: the maths of a markdown-lite text, found before the text is parsed.
    #[frb(sync)]
    pub fn math_parse(&self, source: String) -> MathText {
        crate::math::parse(&source)
    }
    /// A single-line label: each formula without its delimiters.
    #[frb(sync)]
    pub fn math_plain(&self, source: String) -> String {
        crate::math::plain(&source)
    }
    /// A markdown-lite text with each formula in words, for reading aloud.
    #[frb(sync)]
    pub fn math_speakable(&self, source: String) -> String {
        crate::math::speakable(&source)
    }

    /// Writes a note on a passage of a paper, or changes it when `note_id` is set; a change
    /// keeps its page, quote and section.
    #[allow(clippy::too_many_arguments)]
    pub fn save_paper_note(
        &self,
        paper_id: String,
        note_id: Option<String>,
        title: String,
        body_md: String,
        page: u32,
        quote: Option<String>,
        section: Option<String>,
        area: Option<PageRect>,
    ) -> Result<NoteView> {
        self.core.save_paper_note(
            &paper_id,
            note_id.as_deref(),
            &title,
            &body_md,
            page,
            quote.as_deref(),
            section.as_deref(),
            area,
        )
    }
    /// A picture's marks by number; empty for a PDF. Ask again after a pin or note is made
    /// or removed.
    pub fn paper_marks(&self, paper_id: String) -> Result<Vec<PaperMark>> {
        self.core.paper_marks(&paper_id)
    }
    pub fn paper_notes(&self, paper_id: String) -> Result<Vec<NoteView>> {
        self.core.paper_notes(&paper_id)
    }
    pub fn delete_paper_note(&self, paper_id: String, note_id: String) -> Result<()> {
        self.core.delete_paper_note(&paper_id, &note_id)
    }

    // ------------------------------------------------------------ settings and data

    // ------------------------------------------------------------ paper reader

    /// Saved papers, most recently changed first.
    pub fn papers(&self) -> Result<Vec<PaperSummary>> {
        self.core.papers()
    }
    pub fn paper(&self, paper_id: String) -> Result<PaperView> {
        self.core.paper(&paper_id)
    }
    /// `paper`, for the reader: a queued paper becomes `Reading`.
    pub fn open_paper(&self, paper_id: String) -> Result<PaperView> {
        self.core.open_paper(&paper_id)
    }
    /// Adds a paper, or a PDF to one. `add_id` names this run for `cancel_paper_add`.
    pub fn add_paper(
        &self,
        add_id: String,
        input: PaperInput,
        sink: StreamSink<PaperAddEvent>,
    ) -> Result<()> {
        self.core.add_paper(&add_id, input, &mut |e| {
            let _ = sink.add(e);
        })
    }
    pub fn cancel_paper_add(&self, add_id: String) {
        self.core.cancel_paper_add(&add_id)
    }
    /// Saves where the learner is; the zoom stays on this device.
    pub fn save_paper_position(
        &self,
        paper_id: String,
        page: u32,
        total_pages: u32,
        zoom: Option<f64>,
    ) -> Result<()> {
        self.core
            .save_paper_position(&paper_id, page, total_pages, zoom)
    }
    pub fn set_paper_status(&self, paper_id: String, status: ReadingStatus) -> Result<()> {
        self.core.set_paper_status(&paper_id, status)
    }
    /// Fills the sections from the PDF's outline, only while the paper has none.
    pub fn save_paper_outline(&self, paper_id: String, entries: Vec<OutlineEntry>) -> Result<()> {
        self.core.save_paper_outline(&paper_id, &entries)
    }
    /// `quote` is empty to pin the page.
    pub fn pin_passage(
        &self,
        paper_id: String,
        page: u32,
        quote: String,
        rects: Vec<PageRect>,
    ) -> Result<PaperPin> {
        self.core.pin_passage(&paper_id, page, &quote, &rects)
    }
    pub fn remove_pin(&self, paper_id: String, pin_id: String) -> Result<()> {
        self.core.remove_pin(&paper_id, &pin_id)
    }
    /// Deletes the saved PDF; the record, pins and notes stay.
    pub fn remove_paper_pdf(&self, paper_id: String) -> Result<()> {
        self.core.remove_paper_pdf(&paper_id)
    }
    /// Deletes the paper's folder and its PDF.
    pub fn delete_paper(&self, paper_id: String) -> Result<()> {
        self.core.delete_paper(&paper_id)
    }

    // ------------------------------------------------------------ the teacher beside a paper

    /// One model turn on a paper, with the events and `stop_turn` of `teacher_turn`.
    pub fn paper_turn(
        &self,
        request: PaperTurnRequest,
        api_key: Option<String>,
        sink: StreamSink<TurnEvent>,
    ) -> Result<()> {
        self.core.paper_turn(&request, api_key, &mut |event| {
            let _ = sink.add(event);
        })
    }
    /// The teacher's first words on a paper.
    pub fn paper_brief(&self, paper_id: String, has_text: Option<bool>) -> Result<PaperBrief> {
        self.core.paper_brief(&paper_id, has_text)
    }
    /// The course ideas a passage or a message leans on, without a model. The answer is also
    /// kept in the paper's thread.
    pub fn paper_needs(
        &self,
        paper_id: String,
        passage: Option<PaperPassage>,
        message: Option<String>,
    ) -> Result<PaperNeeds> {
        self.core
            .paper_needs(&paper_id, passage.as_ref(), message.as_deref())
    }
    /// The paper's conversation, read from the newest backwards as `lesson_thread` is.
    pub fn paper_thread(&self, paper_id: String, before: Option<String>) -> Result<ThreadPage> {
        self.core.paper_thread(&paper_id, before.as_deref())
    }
    pub fn paper_what_is_sent(&self, request: PaperTurnRequest) -> Result<PaperSent> {
        self.core.paper_what_is_sent(&request)
    }
    pub fn clear_paper_thread(&self, paper_id: String) -> Result<()> {
        self.core.clear_paper_thread(&paper_id)
    }
    /// A page's words in the order they are read, columns included.
    pub fn page_reading_order(&self, blocks: Vec<TextBlock>) -> String {
        crate::paper_turns::reading_order(&blocks)
    }
    /// Whether the words of a passage are likely a formula read wrongly.
    pub fn looks_like_formula(&self, text: String) -> bool {
        crate::paper_turns::looks_like_formula(&text)
    }

    // ------------------------------------------------------------ settings and data

    pub fn settings(&self) -> AppSettings {
        self.core.settings()
    }
    pub fn save_settings(&self, settings: AppSettings) -> Result<()> {
        self.core.save_settings(&settings)
    }
    /// Writes a zip of the learner's data to `path`. Works on corrupt data too.
    pub fn export_data(&self, path: String) -> Result<()> {
        self.core.export_data(&path)
    }
    /// Replaces the learner's data with a zip made by `export_data`; the old tree is kept aside.
    pub fn import_data(&self, path: String) -> Result<()> {
        self.core.import_data(&path)
    }
    pub fn reset_progress(&self, series_id: String) -> Result<()> {
        self.core.reset_progress(&series_id)
    }
    /// Recovery from `CorruptState`: moves the unreadable tree aside.
    pub fn start_fresh(&self) -> Result<()> {
        self.core.start_fresh()
    }

    // ------------------------------------------------------------ the teacher

    pub fn today(&self, series_id: String) -> Result<TodayView> {
        self.core.today(&series_id)
    }
    pub fn recap_facts(&self, series_id: String, lecture_id: String) -> Result<RecapFacts> {
        self.core.recap_facts(&series_id, &lecture_id)
    }
    pub fn rate_prediction(
        &self,
        series_id: String,
        lecture_id: String,
        segment_id: String,
        rating: SelfRating,
    ) -> Result<PredictionView> {
        self.core
            .rate_prediction(&series_id, &lecture_id, &segment_id, rating)
    }
    /// Concepts "That lost me" offers on this step, shakiest first; at most four (R22.3).
    pub fn lost_candidates(
        &self,
        series_id: String,
        lecture_id: String,
        segment_id: String,
    ) -> Result<Vec<ConceptRow>> {
        self.core
            .lost_candidates(&series_id, &lecture_id, &segment_id)
    }
    /// The learner said this concept is the shaky one. Records and plans like a question.
    pub fn lost_on(
        &self,
        request_id: String,
        series_id: String,
        lecture_id: String,
        segment_id: String,
        concept_id: String,
        page_id: Option<String>,
    ) -> Result<AskResult> {
        self.core.lost_on(
            &request_id,
            &series_id,
            &lecture_id,
            &segment_id,
            &concept_id,
            page_id.as_deref(),
        )
    }
    /// A page's conversation, oldest first. `ask`, `lost_on`, `choose_concept` and model turns
    /// append to it themselves. `page_id` is a segment id or stop id.
    pub fn thread(
        &self,
        series_id: String,
        lecture_id: String,
        page_id: String,
    ) -> Result<Vec<ThreadMessage>> {
        self.core.thread(&series_id, &lecture_id, &page_id)
    }
    /// The lesson's whole conversation, newest `limit` messages before `before` (a `msg_id`;
    /// `None` starts at the end).
    pub fn lesson_thread(
        &self,
        series_id: String,
        lecture_id: String,
        before: Option<String>,
        limit: u32,
    ) -> Result<ThreadPage> {
        self.core
            .lesson_thread(&series_id, &lecture_id, before.as_deref(), limit)
    }

    /// "That lost me": adds (or returns the still open) teacher message with the `LostMe` card.
    pub fn lost_me(
        &self,
        series_id: String,
        lecture_id: String,
        segment_id: String,
        page_id: Option<String>,
    ) -> Result<ThreadMessage> {
        self.core
            .lost_me(&series_id, &lecture_id, &segment_id, page_id.as_deref())
    }

    pub fn lesson_transcript(
        &self,
        series_id: String,
        lecture_id: String,
    ) -> Result<Vec<ThreadMessage>> {
        self.core.lesson_transcript(&series_id, &lecture_id)
    }
    pub fn clear_conversation(&self, series_id: String, lecture_id: String) -> Result<()> {
        self.core.clear_conversation(&series_id, &lecture_id)
    }

    // ------------------------------------------------- Your topics (UX 7.10.3 to 7.10.5)

    pub fn knowledge_overview(&self, series_id: String) -> Result<KnowledgeOverview> {
        self.core.knowledge_overview(&series_id)
    }
    /// Topic pages, notes, highlights and questions. The screen groups by `kind`.
    pub fn search_knowledge(&self, series_id: String, query: String) -> Result<Vec<SearchHit>> {
        self.core.search_knowledge(&series_id, &query)
    }
    /// `topic_id` is a topic's, or `about-me`.
    pub fn topic_page(&self, series_id: String, topic_id: String) -> Result<TopicPage> {
        self.core.topic_page(&series_id, &topic_id)
    }
    /// **Done** in the editor. `base` is the `text` the editor opened with; a page changed
    /// since is merged with it, never overwritten.
    pub fn save_topic_page(
        &self,
        series_id: String,
        topic_id: String,
        base: String,
        text: String,
    ) -> Result<TopicPage> {
        self.core
            .save_topic_page(&series_id, &topic_id, &base, &text)
    }
    /// **Remove** on a teacher sentence. For Undo, call it when the five seconds are over.
    pub fn remove_page_sentence(
        &self,
        series_id: String,
        topic_id: String,
        section: String,
        text: String,
    ) -> Result<TopicPage> {
        self.core
            .remove_page_sentence(&series_id, &topic_id, &section, &text)
    }
    pub fn delete_topic_page(&self, topic_id: String) -> Result<()> {
        self.core.delete_topic_page(&topic_id)
    }
    pub fn erase_topic(&self, topic_id: String) -> Result<EraseOutcome> {
        self.core.erase_topic(&topic_id)
    }
    /// **Erase everything my teacher knows.**
    pub fn erase_knowledge(&self) -> Result<EraseOutcome> {
        self.core.erase_knowledge()
    }
    /// **Start fresh on this.**
    pub fn start_fresh_on(&self, series_id: String, topic_id: String) -> Result<()> {
        self.core.start_fresh_on(&series_id, &topic_id)
    }
    /// **Check me now**: two or three checks, answered with `answer_concept_check` and no
    /// `lecture_id`. Empty when the course has none.
    pub fn topic_checks(
        &self,
        series_id: String,
        topic_id: String,
    ) -> Result<Vec<ConceptQuestion>> {
        self.core.topic_checks(&series_id, &topic_id)
    }
    /// Whether the model in use needs the learner's yes before it may read pages and notes,
    /// and what they chose (R30.14).
    pub fn teacher_sharing(&self) -> Result<TeacherSharing> {
        self.core.teacher_sharing()
    }

    /// The learner's answer for the model in use; kept on this device only.
    pub fn set_teacher_sharing(&self, share: bool) -> Result<()> {
        self.core.set_teacher_sharing(share)
    }

    /// The About you part of **What is sent?** for one step (UX 7.10.7).
    pub fn learner_preview(
        &self,
        series_id: String,
        lecture_id: String,
        page_id: String,
    ) -> Result<LearnerPreview> {
        self.core.learner_preview(&series_id, &lecture_id, &page_id)
    }

    pub fn recap_sentences(
        &self,
        series_id: String,
        lecture_id: String,
    ) -> Result<Vec<RecapSentence>> {
        self.core.recap_sentences(&series_id, &lecture_id)
    }
    // ------------------------------------------------------------ sync (R31)
    // The token comes from the secure store with each call and is never kept or logged.

    #[frb(sync)]
    pub fn sync_info(&self) -> SyncInfo {
        self.core.sync_info()
    }
    /// No network.
    pub fn sync_status(&self) -> Result<SyncStatus> {
        self.core.sync_status()
    }
    /// The repositories the token can see, for "Use one I have".
    pub fn sync_repositories(&self, token: String) -> Result<Vec<SyncRepository>> {
        self.core.sync_repositories(&token)
    }
    /// Checks the repository and syncs for the first time. With `NeedsChoice`, nothing was
    /// kept or sent: call again with `first`; `UsePlace` needs `export_path`.
    pub fn sync_setup(
        &self,
        repository: String,
        token: String,
        first: Option<FirstSync>,
        export_path: Option<String>,
    ) -> Result<SyncResult> {
        self.core
            .sync_setup(&repository, &token, first, export_path.as_deref())
    }
    /// On opening, after a lesson, going to the background, and "Sync now".
    pub fn sync_now(&self, token: String) -> Result<SyncResult> {
        self.core.sync_now(&token)
    }
    /// Keeps everything on the device and in the place. The shell removes the token.
    pub fn sync_stop(&self) -> Result<()> {
        self.core.sync_stop()
    }
    pub fn sync_set_include_conversations(&self, include: bool) -> Result<()> {
        self.core.sync_set_include_conversations(include)
    }
    pub fn sync_notices(&self) -> Result<Vec<SyncNotice>> {
        self.core.sync_notices()
    }
    pub fn sync_notice_seen(&self, id: String) -> Result<()> {
        self.core.sync_notice_seen(&id)
    }
    /// GitHub's device sign-in, when `sync_info().device_sign_in`.
    pub fn sync_device_code(&self) -> Result<DeviceCode> {
        self.core.sync_device_code()
    }
    /// The token once the learner has entered the code; none while waiting.
    pub fn sync_device_token(&self, device_code: String) -> Result<Option<String>> {
        self.core.sync_device_token(&device_code)
    }

    // ------------------------------------------------------------ files in step (R32.10)

    /// The shell says what the connection is, at start and when it changes. Until it does,
    /// a phone or tablet is taken to be on mobile data and a desktop on Wi-Fi.
    #[frb(sync)]
    pub fn sync_set_connection(&self, mobile_data: bool) {
        self.core.sync_set_connection(mobile_data)
    }

    pub fn sync_files(&self) -> Result<SyncFiles> {
        self.core.sync_files()
    }

    /// For the status line. Reads this device alone; all false and 0 when nothing is set up.
    pub fn sync_pending(&self) -> Result<SyncPending> {
        self.core.sync_pending()
    }

    /// While `sync_files_now` moves files; none otherwise.
    #[frb(sync)]
    pub fn sync_files_progress(&self) -> Option<FilesProgress> {
        self.core.sync_files_progress()
    }

    pub fn sync_set_keep_files(&self, keep: bool) -> Result<()> {
        self.core.sync_set_keep_files(keep)
    }

    pub fn sync_set_files_on_mobile_data(&self, use_mobile_data: bool) -> Result<()> {
        self.core.sync_set_files_on_mobile_data(use_mobile_data)
    }

    /// The answer to `SyncFiles::question`; then call `sync_files_now`.
    pub fn sync_answer_files(&self, choice: FilesChoice) -> Result<()> {
        self.core.sync_answer_files(choice)
    }

    pub fn sync_files_notice_seen(&self) -> Result<()> {
        self.core.sync_files_notice_seen()
    }

    /// The second step of a sync: call it after `sync_now` or `sync_setup` answers
    /// `InStep`. `get_now` is **Get it now**: the waiting files are fetched whatever the
    /// connection and the switches say.
    pub fn sync_files_now(&self, token: String, get_now: bool) -> Result<SyncResult> {
        self.core.sync_files_now(&token, get_now)
    }

    /// R30.U10: the teacher stops using and adding to what it knows. Courses go on.
    pub fn paused(&self) -> bool {
        self.core.paused()
    }
    pub fn set_paused(&self, paused: bool) -> Result<()> {
        self.core.set_paused(paused)
    }

    // ------------------------------------------------------------ model providers

    /// Where a server address points, or `Invalid` when R17.3 refuses it.
    #[frb(sync)]
    pub fn host_class(&self, base_url: String) -> Result<HostClass> {
        crate::providers::host_class(&base_url)
    }
    pub fn list_models(
        &self,
        kind: ProviderKind,
        base_url: String,
        api_key: Option<String>,
    ) -> Result<Vec<ModelInfo>> {
        crate::providers::list_models(kind, &base_url, api_key)
    }
    pub fn test_provider(
        &self,
        profile: ProviderProfile,
        api_key: Option<String>,
    ) -> Result<ProviderTest> {
        crate::providers::test_provider(&profile, api_key)
    }
    /// Runs one model turn with the active provider. Closes the stream after the final event;
    /// model failures arrive as `TurnEvent::Failed`, never as a stream error. A request that
    /// cannot be made (no active provider, unknown question or check) is an error. The two
    /// lesson turns never fail: they end with `Done` and no messages.
    pub fn teacher_turn(
        &self,
        request: TurnRequest,
        api_key: Option<String>,
        sink: StreamSink<TurnEvent>,
    ) -> Result<()> {
        self.core.teacher_turn(&request, api_key, &mut |event| {
            let _ = sink.add(event);
        })
    }
    /// Ends a running turn, keeping the text so far. A stop that arrives before its turn has
    /// started is remembered: that turn ends with `Done` and no messages, and sends nothing.
    pub fn stop_turn(&self, turn_id: String) {
        self.core.stop_turn(&turn_id)
    }
    /// Forgets earlier failures, after "Try the model again".
    pub fn retry_model(&self) {
        self.core.retry_model()
    }
    /// Model replies and tokens in this lesson's conversation.
    pub fn lesson_usage(&self, series_id: String, lecture_id: String) -> Result<LessonUsage> {
        self.core.lesson_usage(&series_id, &lecture_id)
    }
}
