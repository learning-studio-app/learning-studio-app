//! The calls the Flutter shell can make.
//!
//! Every call except `open` runs on a worker thread. Mutations are serialised inside the core
//! and are on disk when the call returns; the shell re-reads the views it shows afterwards.

use super::types::*;
use crate::frb_generated::StreamSink;
use flutter_rust_bridge::frb;

#[frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

type Result<T> = std::result::Result<T, StudioError>;

#[frb(opaque)]
pub struct Studio {}

#[allow(unused_variables)]
impl Studio {
    /// Opens the data directory, finishing or rolling back any interrupted write. A learner
    /// file that cannot be read does not fail here: `CorruptState` comes from the course calls.
    pub fn open(config: CoreConfig) -> Result<Studio> {
        todo!()
    }

    // ------------------------------------------------------------ library

    pub fn library(&self) -> Result<Vec<LibraryCourse>> {
        todo!()
    }
    /// Downloads the course text at its pinned commit. Nothing is visible until it is complete.
    pub fn install_course(&self, series_id: String, sink: StreamSink<DownloadProgress>) -> Result<()> {
        todo!()
    }
    /// Downloads one lecture's media, or the whole course's when `lecture_id` is `None`.
    /// Files already cached and verified are skipped.
    pub fn download_media(
        &self,
        series_id: String,
        lecture_id: Option<String>,
        sink: StreamSink<DownloadProgress>,
    ) -> Result<()> {
        todo!()
    }
    /// Downloads a single media file for the step on screen.
    pub fn download_step_media(
        &self,
        series_id: String,
        lecture_id: String,
        media_id: String,
        sink: StreamSink<DownloadProgress>,
    ) -> Result<()> {
        todo!()
    }
    /// Stops every running download of the course; each ends with `Cancelled`.
    pub fn cancel_downloads(&self, series_id: String) {
        todo!()
    }
    pub fn remove_media(&self, series_id: String) -> Result<()> {
        todo!()
    }
    /// Deletes the course's content and media. Learner data stays.
    pub fn remove_course(&self, series_id: String) -> Result<()> {
        todo!()
    }
    pub fn storage(&self) -> Result<Vec<CourseStorage>> {
        todo!()
    }

    // ------------------------------------------------------------ course and lecture

    pub fn course_overview(&self, series_id: String) -> Result<CourseOverview> {
        todo!()
    }
    pub fn lecture_detail(&self, series_id: String, lecture_id: String) -> Result<LectureDetail> {
        todo!()
    }
    pub fn lecture_view(&self, series_id: String, lecture_id: String) -> Result<LectureView> {
        todo!()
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
        todo!()
    }
    pub fn scroll_offset(&self, series_id: String, item_id: String) -> f64 {
        todo!()
    }
    /// `item_id` is a segment id or `<lecture_id>/<stop_id>`.
    pub fn set_scroll_offset(&self, series_id: String, item_id: String, offset: f64) -> Result<()> {
        todo!()
    }
    pub fn set_step_done(
        &self,
        series_id: String,
        lecture_id: String,
        segment_id: String,
        done: bool,
    ) -> Result<()> {
        todo!()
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
        todo!()
    }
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
        todo!()
    }
    pub fn set_exercise_status(
        &self,
        series_id: String,
        lecture_id: String,
        exercise_id: String,
        status: ExerciseStatus,
    ) -> Result<()> {
        todo!()
    }

    // ------------------------------------------------------------ asking and overlays

    /// Classifies the question on this device and schedules any review it calls for.
    pub fn ask(&self, request: AskRequest) -> Result<AskResult> {
        todo!()
    }
    /// Re-runs a question's classification with the concept the learner picked.
    pub fn choose_concept(
        &self,
        series_id: String,
        question_id: String,
        concept_id: String,
    ) -> Result<AskResult> {
        todo!()
    }
    /// Marks a bridge, warm-up, stretch card, annotation or resource as read.
    pub fn complete_op(&self, series_id: String, lecture_id: String, op_id: String) -> Result<()> {
        todo!()
    }
    pub fn dismiss_ops(&self, series_id: String, lecture_id: String, op_ids: Vec<String>) -> Result<()> {
        todo!()
    }
    pub fn restore_op(&self, series_id: String, lecture_id: String, op_id: String) -> Result<()> {
        todo!()
    }

    // ------------------------------------------------------------ review

    pub fn review_overview(&self, series_id: String) -> Result<ReviewOverview> {
        todo!()
    }
    /// Dismisses the gap and every active op it owns.
    pub fn dismiss_gap(&self, series_id: String, gap_id: String) -> Result<()> {
        todo!()
    }
    pub fn due_cards(&self, series_id: String) -> Result<Vec<DueCard>> {
        todo!()
    }
    pub fn answer_due_card(
        &self,
        series_id: String,
        card_id: String,
        answer_index: u32,
        confidence: Option<Confidence>,
    ) -> Result<QuizResult> {
        todo!()
    }

    // ------------------------------------------------------------ concepts

    pub fn concepts(&self, series_id: String) -> Result<Vec<ConceptRow>> {
        todo!()
    }
    pub fn concept_detail(&self, series_id: String, concept_id: String) -> Result<ConceptDetail> {
        todo!()
    }

    // ------------------------------------------------------------ notes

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
        todo!()
    }
    pub fn notes(&self, series_id: String, lecture_id: String) -> Result<Vec<NoteView>> {
        todo!()
    }
    pub fn delete_note(&self, series_id: String, note_id: String) -> Result<()> {
        todo!()
    }

    // ------------------------------------------------------------ settings and data

    pub fn settings(&self) -> AppSettings {
        todo!()
    }
    pub fn save_settings(&self, settings: AppSettings) -> Result<()> {
        todo!()
    }
    /// Writes a zip of the learner's data to `path`. Works on corrupt data too.
    pub fn export_data(&self, path: String) -> Result<()> {
        todo!()
    }
    /// Replaces the learner's data with a zip made by `export_data`; the old tree is kept aside.
    pub fn import_data(&self, path: String) -> Result<()> {
        todo!()
    }
    pub fn reset_progress(&self, series_id: String) -> Result<()> {
        todo!()
    }
    /// Recovery from `CorruptState`: moves the unreadable tree aside.
    pub fn start_fresh(&self) -> Result<()> {
        todo!()
    }

    // ------------------------------------------------------------ tutor

    /// Checks a Claude API key with one minimal request.
    pub fn test_tutor_key(&self, api_key: String) -> Result<()> {
        todo!()
    }
    /// Sends a saved question to Claude. The local plan stands whatever happens here.
    pub fn ask_tutor(
        &self,
        series_id: String,
        question_id: String,
        api_key: String,
        sink: StreamSink<TutorEvent>,
    ) -> Result<()> {
        todo!()
    }
}
