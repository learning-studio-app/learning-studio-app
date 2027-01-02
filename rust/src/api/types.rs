//! Data passed between the core and the Flutter shell.
//!
//! Text fields ending in `_md` hold the course's markdown-lite. Timestamps are ISO-8601 UTC
//! strings. Enumerations mirror the strings in the course JSON Schemas.

use flutter_rust_bridge::frb;

/// Where the core keeps its files and which courses it may install.
pub struct CoreConfig {
    /// Application data directory; created when missing.
    pub data_dir: String,
    /// Contents of the bundled `assets/catalog.json`.
    pub catalog_json: String,
    /// Contents of the bundled `assets/course_pins.json`.
    pub pins_json: String,
    /// Overrides where course text and media are fetched from, in tests.
    pub raw_base_url: Option<String>,
    /// Where the learner's own files are kept; `data_dir` when `None`, as for the local
    /// profile.
    pub profile_root: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ErrorKind {
    /// Another running copy of the app holds the data directory.
    AlreadyOpen,
    Offline,
    Server,
    NotFound,
    Integrity,
    NeedsNewerApp,
    Cancelled,
    CorruptState,
    Invalid,
    /// An overlay restore would exceed the lecture's extra-minutes cap.
    CapReached,
    KeyRejected,
    RateLimited,
    Io,
}

#[derive(Debug, Clone)]
pub struct StudioError {
    pub kind: ErrorKind,
    /// Diagnostic text for logs; the shell shows its own copy, chosen from `kind`.
    pub message: String,
}

// ---------------------------------------------------------------- library and install

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Availability {
    Installed,
    Available,
    InDevelopment,
}

#[derive(Debug, Clone)]
pub struct LibraryCourse {
    pub series_id: String,
    pub title: String,
    pub subtitle: String,
    pub excerpt: String,
    pub level: String,
    pub lecture_count: u32,
    pub estimated_hours: f64,
    pub highlights: Vec<String>,
    pub availability: Availability,
    pub lectures_completed: u32,
    pub update_available: bool,
}

/// Progress of an install or media download. The stream closes after `done` is true, or
/// with an error.
#[derive(Debug, Clone)]
pub struct DownloadProgress {
    pub files_done: u32,
    pub files_total: u32,
    pub bytes_done: u64,
    pub bytes_total: u64,
    pub done: bool,
}

// ---------------------------------------------------------------- course

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LectureStatus {
    NotStarted,
    InProgress,
    Completed,
    /// Listed by the course but its file cannot be read.
    Unreadable,
}

#[derive(Debug, Clone)]
pub struct ResumePoint {
    pub lecture_id: String,
    pub lecture_short_title: String,
    /// `None` when the lecture has not been opened yet.
    pub segment_id: Option<String>,
    pub step_number: u32,
    pub step_count: u32,
    pub minutes_left: f64,
    pub started: bool,
}

#[derive(Debug, Clone)]
pub struct CourseOverview {
    pub series_id: String,
    pub title: String,
    pub subtitle: String,
    pub git_url: String,
    pub commit: String,
    pub lectures_completed: u32,
    pub lectures_total: u32,
    pub hours_done: f64,
    pub core_hours: f64,
    /// `None` when every lecture is complete.
    pub resume: Option<ResumePoint>,
    pub remedial_pace: bool,
    /// Due cards plus open gaps, for the Review badge.
    pub review_badge: u32,
    pub phases: Vec<PhaseView>,
}

#[derive(Debug, Clone)]
pub struct PhaseView {
    pub phase_id: String,
    pub title: String,
    pub summary: String,
    pub lectures: Vec<LectureRow>,
}

#[derive(Debug, Clone)]
pub struct LectureRow {
    pub lecture_id: String,
    pub number: u32,
    pub short_title: String,
    pub duration_min: f64,
    pub status: LectureStatus,
    /// Review minutes left in this lesson: its active items, none that are done.
    pub added_min: f64,
    pub media_cached: bool,
    pub spine: Vec<SpineStep>,
}

/// One base step as drawn on the spine.
#[derive(Debug, Clone)]
pub struct SpineStep {
    pub segment_id: String,
    pub kind: StepKind,
    pub duration_min: f64,
    pub done: bool,
}

#[derive(Debug, Clone)]
pub struct LectureDetail {
    pub row: LectureRow,
    pub title: String,
    pub summary: String,
    pub objectives: Vec<Objective>,
    pub builds_on_math: Option<String>,
    pub builds_on_mental_model: Option<String>,
    pub teaches: Vec<ConceptRef>,
    pub resources: Vec<ResourceView>,
    pub media_bytes: u64,
    pub media_bytes_cached: u64,
    pub resume_segment_id: Option<String>,
    pub resume_step_number: u32,
    pub questions: Vec<QuestionView>,
    pub notes: Vec<NoteView>,
}

#[derive(Debug, Clone)]
pub struct Objective {
    pub objective_id: String,
    pub text: String,
}

#[derive(Debug, Clone)]
pub struct ConceptRef {
    pub concept_id: String,
    pub title: String,
}

#[derive(Debug, Clone)]
pub struct ResourceView {
    pub title: String,
    pub kind: String,
    pub authors: Option<String>,
    pub year: Option<i32>,
    /// Present only when the URL is listed by the course, so the shell may open it.
    pub url: Option<String>,
    /// Set when the resource passes the paper test (R29.4): offer **Read**.
    pub paper: Option<PaperRef>,
}

// ---------------------------------------------------------------- lecture player

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StepKind {
    Reading,
    Video,
    Manim,
    Diagram,
    Paper,
    Exercise,
    Quiz,
    Break,
    Recap,
}

/// A lecture with its overlay composed in, ready to play.
#[derive(Debug, Clone)]
pub struct LectureView {
    pub series_id: String,
    pub lecture_id: String,
    pub number: u32,
    pub title: String,
    pub short_title: String,
    pub duration_min: f64,
    pub status: LectureStatus,
    /// All review minutes added to this lesson, done or not.
    pub added_min: f64,
    /// Review minutes left in this lesson: its active items. Equals `LectureRow.added_min`.
    pub pending_review_min: f64,
    pub objectives: Vec<Objective>,
    /// Base steps and review stops in play order.
    pub items: Vec<TimelineItem>,
    /// Index into `items` to open at.
    pub resume_index: u32,
    pub next_lecture_id: Option<String>,
}

#[derive(Debug, Clone)]
#[allow(clippy::large_enum_variant)]
pub enum TimelineItem {
    Step(StepView),
    Stop(ReviewStop),
}

#[frb]
#[derive(Debug, Clone)]
pub struct StepView {
    pub segment_id: String,
    /// 1-based among base steps.
    pub number: u32,
    pub kind: StepKind,
    pub title: String,
    pub start_min: f64,
    pub duration_min: f64,
    pub objective_id: Option<String>,
    pub done: bool,
    /// Main prose: `body_md`, `notes_md` or `excerpt_md` depending on the kind.
    pub body_md: String,
    pub attribution: Option<String>,
    pub paper_section: Option<String>,
    /// On a `paper` step whose resource is a paper: offer **Read the paper**.
    pub paper: Option<PaperRef>,
    pub sources: Vec<ResourceView>,
    pub media: Option<MediaView>,
    pub prediction: Option<PredictionView>,
    /// Visible questions only.
    pub quizzes: Vec<QuizView>,
    pub exercise: Option<ExerciseView>,
    pub concepts: Vec<ConceptRef>,
    pub note_count: u32,
    /// What the teacher says as the page opens (R22.1); `None` when no rule applies.
    pub opening: Option<TeacherLine>,
    /// Teacher messages in this page's conversation; the learner's own are not replies.
    pub reply_count: u32,
    /// The figures the course put on this step (R33.2): `Plot`, `Diagram` and `Grid` cards.
    #[frb(default = "const []")]
    pub figures: Vec<Card>,
}

#[derive(Debug, Clone)]
pub struct MediaView {
    pub media_id: String,
    pub title: String,
    pub alt: String,
    pub transcript_md: Option<String>,
    pub duration_s: Option<f64>,
    pub chapters: Vec<Chapter>,
    /// 0 for YouTube clips.
    pub bytes: u64,
    /// Absolute path when the file is cached and verified.
    pub local_path: Option<String>,
    pub clip: Option<ClipView>,
}

#[derive(Debug, Clone)]
pub struct Chapter {
    pub t_s: f64,
    pub title: String,
}

#[derive(Debug, Clone)]
pub struct ClipView {
    pub url: String,
    pub credit: String,
    pub start_s: f64,
    pub end_s: Option<f64>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Confidence {
    Low,
    Medium,
    High,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PredictionStatus {
    Open,
    Committed,
    Skipped,
}

#[derive(Debug, Clone)]
pub struct PredictionView {
    pub prompt_md: String,
    pub hint_md: Option<String>,
    pub status: PredictionStatus,
    pub text: Option<String>,
    pub confidence: Option<Confidence>,
    /// Withheld until the gate is committed or skipped.
    pub key_idea_md: Option<String>,
    /// The learner's own comparison with the key idea. Never touches mastery.
    pub self_rating: Option<SelfRating>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SelfRating {
    HadIt,
    Partly,
    MissedIt,
}

/// A question without its answer key.
#[frb]
#[derive(Debug, Clone)]
pub struct QuizView {
    pub quiz_id: String,
    /// Set for checks that belong to an overlay op; pass it back when answering.
    pub op_id: Option<String>,
    pub prompt: String,
    pub choices: Vec<String>,
    pub attempts: u32,
    /// The last graded answer, so a revisited question shows its verdict.
    pub last: Option<QuizVerdict>,
    /// A conditional check that an earlier answer brought in. Announce it; left unanswered
    /// it is not counted as skipped.
    #[frb(default = false)]
    pub follow_up: bool,
}

#[derive(Debug, Clone)]
pub struct QuizVerdict {
    pub correct: bool,
    pub answer_index: u32,
    pub correct_index: u32,
    pub explanation: String,
    pub high_confidence_miss: bool,
}

#[derive(Debug, Clone)]
pub struct QuizResult {
    pub verdict: QuizVerdict,
    /// Ids of concepts whose gap this answer closed.
    pub closed_gaps: Vec<String>,
    /// Ids of concepts whose gap this answer opened.
    pub opened_gaps: Vec<String>,
    pub next_due_at: Option<String>,
    /// Shown in a review session after grading.
    pub concept: Option<ConceptRef>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ExerciseStatus {
    NotStarted,
    InProgress,
    SelfReportedDone,
    /// Only ever read from files the plugin wrote.
    TestsPassed,
}

#[derive(Debug, Clone)]
pub struct ExerciseView {
    pub exercise_id: String,
    pub difficulty: String,
    pub est_min: f64,
    pub homework_min: f64,
    pub brief_md: String,
    pub done_when_md: String,
    pub hints_md: Option<String>,
    pub functions: Vec<String>,
    pub starter_file: Option<String>,
    pub test_file: Option<String>,
    /// Copyable lines in order: clone, checkout, cd, test. Empty for guided specs.
    pub commands_posix: Vec<String>,
    pub commands_powershell: Vec<String>,
    pub status: ExerciseStatus,
}

// ---------------------------------------------------------------- overlays

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StopPlace {
    Start,
    AfterStep,
    End,
}

/// All overlay ops that share one anchor, shown as one page.
#[derive(Debug, Clone)]
pub struct ReviewStop {
    /// Stable while the anchor stands: `start`, `end`, `before:<segment>` or `after:<segment>`.
    pub stop_id: String,
    pub place: StopPlace,
    pub after_step_number: u32,
    /// Minutes left on this page: its active items. Zero once all are done.
    pub est_min: f64,
    /// The concept the review is for, as the learner asked or picked it. Name the stop
    /// after this, not after its first item, which may check a prerequisite.
    pub concept: Option<ConceptRef>,
    /// The stop's title: every concept it reviews, as "A", "A and B" or "A, B and 1 more".
    pub concept_title: Option<String>,
    /// Nothing here is owed any more: each item is done, or belongs to a gap that other
    /// checks have since closed. Show "done", not "0 min".
    pub complete: bool,
    pub items: Vec<OpView>,
    pub opening: Option<TeacherLine>,
    /// Teacher messages in this page's conversation; the learner's own are not replies.
    pub reply_count: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OpKind {
    Bridge,
    Check,
    Warmup,
    Gate,
    Stretch,
    Annotation,
    Resource,
    SuggestSkip,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OpStatus {
    Active,
    Completed,
    Dismissed,
    Orphaned,
    Overflow,
}

#[derive(Debug, Clone)]
pub struct OpView {
    pub op_id: String,
    pub kind: OpKind,
    pub status: OpStatus,
    pub title: String,
    pub body_md: String,
    pub est_min: f64,
    pub concept: Option<ConceptRef>,
    pub resources: Vec<ResourceView>,
    /// One for a check; one or more for a warm-up or gate.
    pub quizzes: Vec<QuizView>,
    pub min_correct: Option<u32>,
    /// `None` until every gate check has an answer.
    pub gate_passed: Option<bool>,
    pub diagnostic: bool,
    pub gap_id: Option<String>,
    /// The question the learner typed that led here; `None` after "That lost me".
    pub question_text: Option<String>,
    pub question_lecture_id: Option<String>,
    /// Lecture that teaches the concept, for stretch cards.
    pub taught_in: Option<String>,
}

// ---------------------------------------------------------------- asking

#[derive(Debug, Clone)]
pub struct AskRequest {
    /// UUID v4 made when the composer opens; repeating it never adds a second question.
    pub request_id: String,
    pub series_id: String,
    pub lecture_id: String,
    /// `None` pins the question to the whole lecture.
    pub segment_id: Option<String>,
    pub media_id: Option<String>,
    pub media_time_s: Option<f64>,
    pub question_text: String,
    /// The page whose conversation records the exchange: a segment id or stop id.
    /// `None` is the segment.
    pub page_id: Option<String>,
    /// **Ask about this**: the `about` of the figure or demo setting asked about.
    pub about: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Severity {
    Tangent,
    Stretch,
    OnLevel,
    Minor,
    Moderate,
    Severe,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Relation {
    Taught,
    Reviewed,
    Assumed,
    Ancestor,
    Future,
    Unrelated,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Probe {
    Definitional,
    Procedural,
    Conceptual,
    Analytical,
}

/// The facts behind a verdict, for "Why suggested?".
#[derive(Debug, Clone)]
pub struct Classification {
    pub concept: ConceptRef,
    pub probe: Probe,
    pub relation: Relation,
    pub severity: Severity,
    pub depth: f64,
    pub probe_weight: f64,
    pub mastery_before: f64,
    pub gap_score: f64,
    pub taught_in: Option<String>,
}

#[derive(Debug, Clone)]
pub struct AddedOp {
    pub op_id: String,
    pub kind: OpKind,
    pub lecture_id: String,
    pub est_min: f64,
    pub overflow: bool,
    pub diagnostic: bool,
}

#[frb]
#[derive(Debug, Clone)]
pub struct AskResult {
    pub question_id: String,
    /// `None` when no concept was recognised.
    pub classification: Option<Classification>,
    /// Other concepts the question names, besides the classified one. Offer them too
    /// (`choose_concept`).
    #[frb(default = "const []")]
    pub also_named: Vec<ConceptRef>,
    /// A concept was found but the match was too weak to act on.
    pub low_confidence: bool,
    pub short_explanation_md: Option<String>,
    pub added: Vec<AddedOp>,
    /// The concept's review was already scheduled.
    pub already_in_place: bool,
    /// Review stop to open for "Go to review", when it is in this lecture.
    pub stop_id: Option<String>,
    /// Minutes left on that stop, the same number as its `est_min`. It counts warm-up
    /// checks and anything already waiting there, so it can exceed what `added` sums to.
    pub stop_min: Option<f64>,
    /// Minutes this question or concept choice newly scheduled in its own lesson, 0 when
    /// nothing is new (later lessons' warm-ups and gates are listed in `added` only). Show
    /// this beside `added`, not `stop_min`, which is the whole stop. `None` only on results
    /// stored before this was recorded.
    pub added_min: Option<f64>,
}

#[derive(Debug, Clone)]
pub struct QuestionView {
    pub question_id: String,
    pub asked_at: String,
    pub lecture_id: String,
    pub segment_id: Option<String>,
    pub step_number: Option<u32>,
    pub question_text: String,
    pub classification: Option<Classification>,
    pub answer_md: Option<String>,
}

// ---------------------------------------------------------------- review

#[derive(Debug, Clone)]
pub struct ReviewOverview {
    pub suggested: Vec<GapView>,
    pub due_count: u32,
    /// Total scheduled cards; zero means the learner has answered nothing yet.
    pub card_count: u32,
    /// Upcoming due days after now, soonest first.
    pub upcoming: Vec<UpcomingDue>,
    pub closed: Vec<GapView>,
}

#[derive(Debug, Clone)]
pub struct UpcomingDue {
    pub due_at: String,
    pub count: u32,
}

#[derive(Debug, Clone)]
pub struct GapView {
    pub gap_id: String,
    pub classification: Classification,
    /// Active items' minutes in the lesson `target` names; other lessons are not counted.
    pub minutes_left: f64,
    /// Where **Start** goes; `None` when nothing is scheduled.
    pub target: Option<StopTarget>,
    pub question: Option<QuestionView>,
    /// Every op of the gap, including overflow, orphaned and dismissed ones.
    pub ops: Vec<GapOp>,
    pub opened_at: String,
    pub resolved_at: Option<String>,
}

#[derive(Debug, Clone)]
pub struct GapOp {
    pub op_id: String,
    pub lecture_id: String,
    pub kind: OpKind,
    pub status: OpStatus,
    pub title: String,
    pub est_min: f64,
}

#[derive(Debug, Clone)]
pub struct StopTarget {
    pub lecture_id: String,
    pub stop_id: String,
    pub after_step_number: u32,
}

/// An un-cued due card: nothing here names the concept or lecture.
#[derive(Debug, Clone)]
pub struct DueCard {
    pub card_id: String,
    pub quiz: QuizView,
}

// ---------------------------------------------------------------- concepts

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ConceptStatus {
    Unknown,
    Developing,
    Proficient,
    Mastered,
    GapOpen,
    Remediating,
}

#[derive(Debug, Clone)]
pub struct ConceptRow {
    pub concept_id: String,
    pub title: String,
    pub tier: u32,
    pub tier_name: String,
    pub status: ConceptStatus,
    pub open_gap_severity: Option<Severity>,
    pub evidence_count: u32,
    pub taught_in: Option<String>,
    pub keywords: Vec<String>,
}

#[derive(Debug, Clone)]
pub struct ConceptDetail {
    pub row: ConceptRow,
    pub summary_md: String,
    pub prerequisites: Vec<ConceptRow>,
    pub dependents: Vec<ConceptRow>,
    pub resources: Vec<ResourceView>,
    pub open_gap_id: Option<String>,
}

// ---------------------------------------------------------------- paper reader (R29)

/// A course resource that is a paper. Pass it back in `PaperInput::Course`.
#[derive(Debug, Clone)]
pub struct PaperRef {
    pub resource_id: Option<String>,
    pub title: String,
    pub url: Option<String>,
    /// The course's section hint (`§3.2 …`).
    pub section: Option<String>,
    /// Set when the paper is already in the library.
    pub saved_paper_id: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ReadingStatus {
    Queued,
    Reading,
    Studied,
    Implemented,
}

#[frb]
#[derive(Debug, Clone)]
pub struct PaperSummary {
    pub paper_id: String,
    pub title: String,
    pub authors: Vec<String>,
    pub year: Option<i32>,
    pub status: ReadingStatus,
    pub current_page: u32,
    pub total_pages: Option<u32>,
    pub has_pdf: bool,
    pub pdf_bytes: u32,
    /// ISO time of the last change, reading included.
    pub updated_at: String,
    /// Its `paper.json` cannot be read: only removing it is possible.
    pub unreadable: bool,
    #[frb(default = "MaterialKind.pdf")]
    pub kind: MaterialKind,
    /// The learner's own material: a file they added, or one attached to a lesson's step.
    #[frb(default = false)]
    pub yours: bool,
    /// Its PDF or picture is on this device.
    #[frb(default = false)]
    pub has_file: bool,
    /// Quarter turns clockwise, 0 to 3, by which a picture is shown. The file, and every
    /// rectangle on it (marks, pins, notes), stay as stored: the shell turns both alike.
    #[frb(default = 0)]
    pub turns: u32,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum MaterialKind {
    #[default]
    Pdf,
    Image,
}

/// A lesson's step that material is attached to.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MaterialStep {
    pub series_id: String,
    pub lecture_id: String,
    pub step_id: String,
    /// 1-based, when that course is installed; ignored when given.
    pub step_number: Option<u32>,
}

/// One entry of a step's or a lesson's **Your material**.
#[derive(Debug, Clone)]
pub struct MaterialItem {
    pub paper: PaperSummary,
    /// Pins and marked notes, a region that has both counted once, and notes on a page.
    pub marks: u32,
    pub added_at: String,
    pub steps: Vec<MaterialStep>,
}

/// A file the learner brings. Bytes are for the camera and the photo library.
#[derive(Debug, Clone)]
pub enum MaterialSource {
    /// `name` is the file's name, or empty.
    Bytes {
        bytes: Vec<u8>,
        name: String,
    },
    Path {
        path: String,
    },
}

#[derive(Debug, Clone)]
pub struct PaperSection {
    pub section_id: String,
    pub title: String,
    pub page: Option<u32>,
    pub summary_md: Option<String>,
    pub done: bool,
}

/// Fractions (0..1) of the page's width and height, from its top left corner.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PageRect {
    pub left: f64,
    pub top: f64,
    pub width: f64,
    pub height: f64,
}

/// A numbered mark on a picture (R32.3): show `number` wherever the mark is named.
#[derive(Debug, Clone)]
pub struct PaperMark {
    pub number: u32,
    pub rect: PageRect,
    pub pin_id: Option<String>,
    pub note_id: Option<String>,
}

#[derive(Debug, Clone)]
pub struct PaperPin {
    pub pin_id: String,
    pub page: u32,
    /// Empty when the whole page was pinned.
    pub quote: String,
    pub section: Option<String>,
    pub rects: Vec<PageRect>,
    pub created_at: String,
}

/// A place in a course that opened this paper.
#[derive(Debug, Clone)]
pub struct PaperUse {
    pub series_id: String,
    pub lecture_id: Option<String>,
    pub segment_id: Option<String>,
    /// 1-based, when that course is installed.
    pub step_number: Option<u32>,
    pub recommended_section: Option<String>,
}

#[frb]
#[derive(Debug, Clone)]
pub struct PaperView {
    pub summary: PaperSummary,
    pub venue: Option<String>,
    pub arxiv_id: Option<String>,
    pub abstract_md: String,
    /// The paper's web page, for **Open in browser**.
    pub source_url: Option<String>,
    /// Where the PDF can be fetched again.
    pub pdf_url: Option<String>,
    /// The saved PDF on this device; `None` when there is none.
    pub pdf_path: Option<String>,
    /// Zoom last saved on this device.
    pub zoom: Option<f64>,
    pub sections: Vec<PaperSection>,
    /// Newest first.
    pub pins: Vec<PaperPin>,
    pub used_in: Vec<PaperUse>,
    /// Questions asked in the plugin, read-only.
    pub asked_in_plugin: Vec<String>,
    /// The saved picture on this device, for material that is one.
    pub image_path: Option<String>,
    /// The steps it is attached to, oldest first.
    #[frb(default = "const []")]
    pub steps: Vec<MaterialStep>,
}

#[derive(Debug, Clone)]
pub enum PaperInput {
    /// An arXiv id or link, or an `https` link to a PDF.
    Link { text: String },
    /// A PDF the learner chose.
    File { path: String },
    /// From a course resource (R29.4).
    Course {
        series_id: String,
        lecture_id: Option<String>,
        segment_id: Option<String>,
        paper: PaperRef,
    },
    /// **Choose a PDF file** for a paper already saved.
    Attach { paper_id: String, path: String },
    /// **Download PDF** for a paper already saved.
    Download { paper_id: String },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PaperProblemKind {
    /// Neither an arXiv id nor an `https` link.
    NotAnAddress,
    /// `http`, a port or credentials, or a private or local address.
    NotPublic,
    Offline,
    NoSuchArxivId,
    WebPage,
    /// `status` says how the server answered.
    Refused,
    TooManyRedirects,
    TimedOut,
    /// `bytes` is the size, when known.
    TooLarge,
    NotPdf,
    NoSpace,
    Cancelled,
    /// A saved file could not be read or written.
    Storage,
    /// PowerPoint or Keynote: export it as a PDF first.
    Slides,
    /// Neither a PDF nor a PNG, JPEG or WebP picture.
    NotMaterial,
    /// The picture cannot be read.
    BadPicture,
    /// **Add it again** was given another file.
    DifferentFile,
}

#[derive(Debug, Clone)]
pub struct PaperProblem {
    pub kind: PaperProblemKind,
    pub host: Option<String>,
    pub status: Option<u16>,
    pub bytes: Option<u32>,
}

/// Events of `add_paper`: progress, then exactly one of `Done` and `Failed`.
#[derive(Debug, Clone)]
pub enum PaperAddEvent {
    /// Asking arXiv for the details.
    Details,
    Downloading {
        received: u32,
        total: Option<u32>,
    },
    /// The record is saved. `pdf_problem` says why it has no PDF.
    Done {
        paper_id: String,
        already_saved: bool,
        pdf_problem: Option<PaperProblem>,
    },
    /// Nothing was saved.
    Failed {
        problem: PaperProblem,
    },
}

/// One entry of the PDF's own outline.
#[derive(Debug, Clone)]
pub struct OutlineEntry {
    pub title: String,
    pub page: u32,
}

// ---------------------------------------------------------------- maths (R33.1)

/// One formula of a markdown-lite text.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MathSpan {
    /// As typed, delimiters and all.
    pub source: String,
    /// What to draw: no delimiters, and `equation`, `align` and `gather` rewritten.
    pub latex: String,
    /// On its own row.
    pub display: bool,
    /// False past a limit or with a refused command: show `source` as code.
    pub typeset: bool,
    /// For **Copy as LaTeX** and selection: `latex` between `$` or `$$`.
    pub copy: String,
    /// For screen readers and read aloud.
    pub spoken: String,
}

/// A markdown-lite text with its maths taken out.
#[derive(Debug, Clone)]
pub struct MathText {
    /// The text to parse as markdown-lite. The character U+E000 + n stands for `spans[n]`,
    /// and `\$` is a plain `$`.
    pub text: String,
    pub spans: Vec<MathSpan>,
}

// ---------------------------------------------------------------- notes, settings

#[frb]
#[derive(Debug, Clone)]
pub struct NoteView {
    pub note_id: String,
    pub lecture_id: Option<String>,
    pub segment_id: Option<String>,
    pub title: String,
    pub body_md: String,
    pub updated_at: String,
    /// On a lecture whose course no longer holds the place: **Place not found**.
    #[frb(default = false)]
    pub place_lost: bool,
    /// On a passage of a paper: the paper and page to open, and the words quoted.
    pub paper_id: Option<String>,
    pub page: Option<u32>,
    pub quote: Option<String>,
    /// The part of the page or picture the note is on, as fractions.
    pub area: Option<PageRect>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ThemeChoice {
    System,
    Light,
    Dark,
}

#[frb]
#[derive(Debug, Clone)]
pub struct AppSettings {
    pub theme: ThemeChoice,
    /// Index into the five reading sizes; 2 is the default.
    pub reading_size: u32,
    pub pace: Pace,
    /// Saved model providers, at most one per kind. Keys are never here.
    pub providers: Vec<ProviderProfile>,
    /// The provider the teacher uses; `None` teaches from the course only.
    pub active_provider: Option<ProviderKind>,
    /// Ask before more model replies than this in one lesson; `None` never asks.
    pub reply_limit: Option<u32>,
    /// Course opened last, so a cold start returns to it.
    pub last_series_id: Option<String>,
    /// The device voice the teacher speaks with; `None` uses the default.
    pub voice_id: Option<String>,
    /// Speaking speed, 1.0 being the device's normal.
    #[frb(default = 1.0)]
    pub speed: f64,
    /// Speak the teacher's lines when a page opens, without a session.
    #[frb(default = false)]
    pub read_aloud: bool,
    /// Listen again after the learner has spoken.
    #[frb(default = true)]
    pub keep_listening: bool,
    /// Talking over the teacher stops it, where the device allows.
    #[frb(default = true)]
    pub interrupt: bool,
    /// The sheet before the first use of the microphone was accepted.
    #[frb(default = false)]
    pub intro_seen: bool,
    /// The teacher panel is open beside the page (wide windows).
    #[frb(default = true)]
    pub panel_open: bool,
    /// Its width in logical pixels; `None` uses the default for the window.
    pub panel_width: Option<f64>,
}

#[derive(Debug, Clone)]
pub struct CourseStorage {
    pub series_id: String,
    pub title: String,
    pub text_bytes: u64,
    pub media_bytes_cached: u64,
    pub media_bytes_total: u64,
}

// ---------------------------------------------------------------- the teacher

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Pace {
    WithTeacher,
    OnMyOwn,
}

/// A scripted line, assembled from authored course text and engine state.
#[derive(Debug, Clone)]
pub struct TeacherLine {
    pub text_md: String,
    /// The line already contains the step's `body_md`, so the page must not repeat it.
    pub includes_body: bool,
}

/// The screen the app opens on.
#[derive(Debug, Clone)]
pub struct TodayView {
    pub series_id: String,
    pub course_title: String,
    pub stage: TodayStage,
    /// Greeting sentences in order. Markdown: the hand-off sentence has inline code.
    pub greeting: Vec<String>,
    /// The lesson to start or continue; `None` when the course is complete.
    pub lesson: Option<LectureRow>,
    pub resume: Option<ResumePoint>,
    /// Set when the learner reached the end of `lesson` and left steps open: the lesson to
    /// offer first. `resume` then points at the first open step.
    pub next: Option<LectureRow>,
    pub due_count: u32,
    pub due_min: f64,
    /// The most severe open gap with something left to do.
    /// The most severe open gap with something left to do. Its `minutes_left` is what the
    /// stop it opens still holds, which other gaps may share.
    pub top_gap: Option<GapView>,
    /// What to call that review: the stop's `concept_title`. Use it in place of
    /// `top_gap.classification.concept.title`.
    pub review_title: Option<String>,
    /// Set with `next`: what `lesson` still has open (R25.5).
    pub left_open: Option<OpenSteps>,
}

/// The steps of a lesson still to do, by kind (R25.5).
#[derive(Debug, Clone)]
pub struct OpenSteps {
    /// Visible check questions never attempted, and the planned minutes of the pages that
    /// hold them. Unanswered follow-ups (`QuizView.follow_up`) are not included.
    pub checks: u32,
    pub check_min: f64,
    /// Where "Do the checks" goes.
    pub first_check_segment_id: Option<String>,
    pub labs: u32,
    /// Other steps not done. Breaks and the recap do not count.
    pub other_steps: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TodayStage {
    FirstRun,
    MidLesson,
    BetweenLessons,
    Complete,
}

/// What the lesson's records say, for the recap page.
#[derive(Debug, Clone)]
pub struct RecapFacts {
    /// Ready-to-show sentences (UX 8.8).
    pub sentences: Vec<String>,
    pub handoff_md: Option<String>,
    /// For the closing prompt (R22.2, R25.5); `None` when nothing is left open.
    pub left_open: Option<OpenSteps>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MessageRole {
    Teacher,
    Learner,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MessageSource {
    Course,
    OnDeviceCheck,
    Model,
    /// The learner's own words or choice.
    Learner,
}

/// One message of a page's conversation.
#[frb]
#[derive(Debug, Clone)]
pub struct ThreadMessage {
    pub msg_id: String,
    pub at: String,
    /// Segment id or stop id.
    pub page_id: String,
    pub role: MessageRole,
    pub source: MessageSource,
    pub text_md: String,
    /// Set on on-device results, so a reopened conversation shows them in full.
    pub ask_result: Option<AskResult>,
    /// This result followed a model's suggestion: `true` when it changed the plan.
    pub plan_updated: Option<bool>,
    /// An authored check the model asked for, with its current state.
    pub check: Option<QuizView>,
    /// An authored step the model pointed to.
    pub step_link: Option<StepLink>,
    pub model: Option<ModelTag>,
    pub stopped: bool,
    /// Set on a learner's question that no model reply has answered: the `question_id` of the
    /// `Answer` turn to send for "Try again". It is also set while that turn is running.
    pub retry_question_id: Option<String>,
    /// Validated cards shown under the text, with their current state (R24.2).
    #[frb(default = "const []")]
    pub cards: Vec<Card>,
    /// **Why this?** for a teacher line about one topic (R30): pass it to `why_this`.
    pub why_concept_id: Option<String>,
    /// What the learner might say next, as a model offered it; at most 3.
    #[frb(default = "const []")]
    pub suggestions: Vec<String>,
    /// In a paper's thread: the page the message was said on, where `page_id` is empty.
    pub page: Option<u32>,
    /// The pin of the passage the message is about.
    pub pin_id: Option<String>,
    /// The passage the message is about.
    pub quote: Option<String>,
    /// A reply to **Quiz me**: practice, not graded.
    #[frb(default = false)]
    pub practice: bool,
    /// The figure or demo the learner asked about, for the "About:" chip.
    pub about: Option<String>,
}

/// A page of a lesson's whole conversation, read from the newest backwards (R24.2).
#[derive(Debug, Clone)]
pub struct ThreadPage {
    /// Oldest first.
    pub messages: Vec<ThreadMessage>,
    /// Earlier messages exist: pass the first `msg_id` here as `before`.
    pub has_more: bool,
}

/// A card under a teacher message (UX 6.3). The core validates it and fills every fact from
/// course and learner records; none holds the answer of a check the learner has not answered.
#[derive(Debug, Clone)]
// Handed straight to Dart, a few at a time: boxing would only complicate the binding.
#[allow(clippy::large_enum_variant)]
pub enum Card {
    /// A course check; answer it with `answer_quiz` (`quiz.op_id` for a review's check).
    Check {
        quiz: QuizView,
        segment_id: Option<String>,
        step_number: Option<u32>,
    },
    StepLink {
        segment_id: String,
        number: u32,
        title: String,
        kind: StepKind,
        minutes: f64,
        done: bool,
    },
    /// Display only.
    Concept {
        concept: ConceptRow,
        /// How this lesson relates to it.
        relation: Relation,
        summary_md: String,
        /// On a paper's card, how the learner stands on it now; `None` while paused.
        state_words: Option<String>,
    },
    /// A figure or animation of this lesson.
    Figure {
        media: MediaView,
        /// `Diagram`, `Manim` or `Video`: what its step shows it as.
        step_kind: StepKind,
        caption: String,
        /// The step it is on.
        segment_id: String,
        step_number: u32,
    },
    Steps {
        title: Option<String>,
        items: Vec<String>,
    },
    Compare {
        left_title: String,
        left: Vec<String>,
        right_title: String,
        right: Vec<String>,
    },
    Code {
        language: Option<String>,
        code: String,
        caption: Option<String>,
    },
    /// A line chart (R33.2).
    Plot {
        figure: PlotFigure,
    },
    Diagram {
        figure: DiagramFigure,
    },
    Grid {
        figure: GridFigure,
    },
    /// A figure with sliders (R33.3). `sample_demo` works out each setting.
    Demo {
        figure: DemoFigure,
    },
    /// The on-device result; `plan_updated` when it follows a model's suggestion.
    Result {
        result: AskResult,
        plan_updated: Option<bool>,
    },
    /// "Which one feels shaky?"; choose with `lost_on`.
    LostMe {
        concepts: Vec<ConceptRow>,
        /// Set once the learner picked.
        chosen_concept_id: Option<String>,
    },
    ReviewOffer {
        lecture_id: String,
        stop_id: String,
        concept_title: String,
        /// Minutes left on the stop.
        minutes: f64,
        /// Nothing is left to do there.
        done: bool,
    },
    /// In a paper: a page to go to.
    PageLink {
        page: u32,
        label: String,
    },
    /// A pinned passage of the paper.
    Passage {
        pin_id: String,
        page: u32,
        quote: String,
    },
    /// A section of the paper.
    Section {
        section_id: String,
        title: String,
        page: Option<u32>,
    },
}

#[derive(Debug, Clone)]
pub struct StepLink {
    pub segment_id: String,
    pub number: u32,
    pub title: String,
}

/// Who wrote a model reply, where it ran and what it used.
#[frb]
#[derive(Debug, Clone)]
pub struct ModelTag {
    pub provider: ProviderKind,
    pub model: String,
    pub host: HostClass,
    pub input_tokens: Option<u64>,
    pub output_tokens: Option<u64>,
    /// Only when the server itself reported a cost.
    pub cost_usd: Option<f64>,
    /// The request held text of the learner's pages or notes (UX 7.10.7).
    #[frb(default = false)]
    pub read_pages: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TurnKind {
    /// Answers the learner's message. Call `ask` first and pass its `question_id`.
    Answer,
    PredictionFeedback,
    ReasoningFollowup,
    Reexplain,
    LessonOpen,
    LessonClose,
}

#[derive(Debug, Clone)]
pub struct TurnRequest {
    /// Chosen by the shell; `stop_turn` takes the same id.
    pub turn_id: String,
    pub series_id: String,
    pub lecture_id: String,
    pub page_id: String,
    pub kind: TurnKind,
    /// For `Answer`.
    pub question_id: Option<String>,
    /// For `ReasoningFollowup`.
    pub quiz_id: Option<String>,
    pub op_id: Option<String>,
    pub reasoning: Option<String>,
    /// The learner agreed to go past the lesson's reply limit.
    pub past_limit: bool,
}

/// Events of one model turn: `Started` when a model is called, any number of `Text`, then
/// `Cards` and `Plan` when there are any, then exactly one of `Done`, `Failed` and
/// `LimitReached`.
#[derive(Debug, Clone)]
// One value per step of a reply, handed straight to Dart: boxing would only complicate the binding.
#[allow(clippy::large_enum_variant)]
pub enum TurnEvent {
    /// The reply has begun; `msg_id` is the one it will be stored under.
    Started {
        msg_id: String,
    },
    /// Text to append. Directive lines are already removed.
    Text(String),
    /// The reply's validated cards.
    Cards {
        cards: Vec<Card>,
    },
    /// The on-device result after the reply changed, or confirmed, the plan.
    Plan {
        result: AskResult,
    },
    /// Finished or stopped; `messages` are the stored messages to show in place of the stream.
    Done {
        messages: Vec<ThreadMessage>,
    },
    Failed(TurnFailure),
    /// Nothing was sent: the lesson has used this many replies.
    LimitReached {
        replies: u32,
    },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FailureKind {
    Offline,
    KeyRejected,
    RateLimited,
    Timeout,
    Unreachable,
    ModelNotFound,
    /// The model declined to answer.
    Refused,
    Server,
}

#[derive(Debug, Clone)]
pub struct TurnFailure {
    pub kind: FailureKind,
    pub status: Option<u16>,
    /// `host:port`, for "Can't reach ...".
    pub host: String,
    /// Third error in a row: the teacher carries on from the course until asked to try again.
    pub fell_back: bool,
}

// ---------------------------------------------------------------- the teacher beside a paper

/// What a model turn in a paper is asked to do (R29.14).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PaperFocus {
    /// A typed or spoken message.
    General,
    ExplainAtLevel,
    CheckPrereqs,
    HiddenAssumptions,
    DeriveMath,
    /// **Quiz me**: practice, never graded.
    QuizSection,
    CompareRelated,
}

/// The passage attached to a message. With none attached the message is about the paper.
#[frb]
#[derive(Debug, Clone)]
pub struct PaperPassage {
    pub page: u32,
    /// The selected words; the page's words when `whole_page`; empty for a page picture.
    pub text: String,
    /// Set when the passage is pinned.
    pub pin_id: Option<String>,
    pub whole_page: bool,
    /// `looks_like_formula` said so: the words may be wrong.
    pub maybe_formula: bool,
    /// The learner typed these words from the part of a picture they marked.
    #[frb(default = false)]
    pub typed_from_picture: bool,
}

#[frb]
#[derive(Debug, Clone)]
pub struct PaperTurnRequest {
    /// Chosen by the shell; `stop_turn` takes the same id.
    pub turn_id: String,
    pub paper_id: String,
    pub focus: PaperFocus,
    pub message: String,
    pub passage: Option<PaperPassage>,
    /// The page on screen.
    pub page: u32,
    pub section_id: Option<String>,
    /// Said aloud, and to be answered for listening.
    pub spoken: bool,
    /// The learner agreed to go past the reply limit of this paper's conversation.
    #[frb(default = false)]
    pub past_limit: bool,
    /// The words of the passage's page in reading order, if the shell has them. Not sent:
    /// it says which side of a heading the passage is on.
    pub page_text: Option<String>,
    /// The step the reader was opened from.
    pub step: Option<MaterialStep>,
    /// **Ask about this**: the `about` of the figure or demo setting asked about.
    pub about: Option<String>,
}

/// A course idea the paper leans on, with what is known of the learner on it (R29.19).
#[derive(Debug, Clone)]
pub struct PaperNeed {
    pub concept_id: String,
    pub topic_id: String,
    pub title: String,
    /// "has gone wrong lately", "not used for a while · 6 weeks", "nothing yet", ...
    pub state_words: String,
    pub last_used: Option<String>,
    pub why: Vec<BeliefReason>,
}

/// The teacher's first words on a paper, written on the device.
#[derive(Debug, Clone)]
pub struct PaperBrief {
    pub text_md: String,
    pub needs: Vec<PaperNeed>,
    /// The sentence shaped by a belief, for **Why this?**.
    pub belief_line: Option<BeliefLine>,
    pub has_model: bool,
}

/// **What do I need first?**, answered on the device.
#[derive(Debug, Clone)]
pub struct PaperNeeds {
    /// In the order of need.
    pub found: Vec<PaperNeed>,
    pub course_installed: bool,
}

/// What a paper turn would send, for the privacy sheet and **What is sent?**.
#[frb]
#[derive(Debug, Clone)]
pub struct PaperSent {
    /// Where it goes, in the words of UX 8.7.
    pub provider_line: String,
    pub about_you: Option<String>,
    pub pages_and_notes: Option<String>,
    pub passage: String,
    /// The learner has not yet said whether pages and notes may go to this provider.
    pub needs_consent: bool,
    /// What else goes about the paper, in lines: title, authors, outline, the pages and
    /// ideas the reply may point to. Empty when nothing is sent.
    #[frb(default = "")]
    pub about_paper: String,
    /// The conversation before this message that goes with it.
    #[frb(default = "")]
    pub conversation: String,
    /// Whether topic pages and notes go.
    #[frb(default = "")]
    pub notes_line: String,
}

/// A run of a page's words and where it is, for the reading order.
#[derive(Debug, Clone)]
pub struct TextBlock {
    pub text: String,
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

// ---------------------------------------------------------------- model providers

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ProviderKind {
    Claude,
    OpenAi,
    Gemini,
    OpenRouter,
    /// Any OpenAI-compatible server, such as Ollama or MLX.
    Local,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HostClass {
    ThisDevice,
    YourNetwork,
    Internet,
}

#[derive(Debug, Clone)]
pub struct ProviderProfile {
    pub kind: ProviderKind,
    pub base_url: String,
    pub model: String,
}

#[derive(Debug, Clone)]
pub struct ModelInfo {
    pub id: String,
    pub name: Option<String>,
}

#[derive(Debug, Clone)]
pub struct ProviderTest {
    /// `None` when the model answered.
    pub failure: Option<TurnFailure>,
    pub latency_ms: u32,
    pub model: String,
}

#[derive(Debug, Clone)]
pub struct LessonUsage {
    pub replies: u32,
    pub input_tokens: u64,
    pub output_tokens: u64,
}

// ---------------------------------------------------------------- what the learner knows

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TopicStanding {
    NotSeen,
    Developing,
    Strong,
    Shaky,
    Fading,
}

/// What the learner said, or has shown, about a subject.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FluencyLevel {
    Unsaid,
    New,
    Met,
    Uses,
    Teaches,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EvidenceKind {
    Answer,
    Question,
    Prediction,
    Help,
    Exercise,
    Declared,
    Correction,
    Other,
}

/// One thing that happened, behind a reason.
#[derive(Debug, Clone)]
pub struct Evidence {
    pub event_id: String,
    /// UTC, ISO 8601.
    pub at: String,
    pub kind: EvidenceKind,
    /// Empty when it was not in a course or lesson.
    pub course_id: String,
    pub lecture_id: String,
    pub lecture_title: String,
    /// The check's prompt, the question or prediction asked, the kind of help, the
    /// exercise's status or the subject declared.
    pub text: String,
    pub reasoning: Option<String>,
    /// For an answer.
    pub correct: Option<bool>,
    pub confidence: Option<Confidence>,
}

#[derive(Debug, Clone)]
pub struct BeliefReason {
    pub text: String,
    pub evidence: Vec<Evidence>,
}

/// What "Why this?" shows for a topic.
#[frb]
#[derive(Debug, Clone)]
pub struct TopicBelief {
    pub topic_id: String,
    pub name: String,
    pub area_id: String,
    /// From the course's `areas.json`, or the area id.
    pub area_title: String,
    pub state: TopicStanding,
    /// Wrong on several days, and lately.
    #[frb(default = false)]
    pub weak: bool,
    /// Wrong when sure more than once.
    #[frb(default = false)]
    pub mix_up: bool,
    pub declared: FluencyLevel,
    pub shown: FluencyLevel,
    /// The chance of remembering it today.
    pub recall_now: Option<f64>,
    /// When a refresher is likely to be needed, ISO 8601.
    pub expected_by: Option<String>,
    pub reasons: Vec<BeliefReason>,
}

// ---------------------------------------------------------------- 9b and 9c (R30)

/// A line of UX §8.9.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LineId {
    F1,
    F2,
    F3,
    A1,
    A2,
    O1,
    O2,
    O3,
    S1,
    S2,
    S3,
    S4,
    V1,
    V2,
    V3,
    V4,
    W1,
    C1,
    C2,
    C3,
    M1,
    M2,
    H1,
    NPlan,
    NOne,
}

/// A teacher line shaped by a belief, already filled in.
#[derive(Debug, Clone)]
pub struct BeliefLine {
    pub id: LineId,
    pub text: String,
    /// For **Why this?** (`why_this`); `None` when the line is about no one topic.
    pub concept_id: Option<String>,
    /// For F1–F3, C1–C3, M1 and M2.
    pub area_id: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RefresherGroup {
    BeforeNext,
    WorthAnotherLook,
    NotUsedLately,
}

#[derive(Debug, Clone)]
pub struct RefresherCard {
    /// Give it back to start, snooze or dismiss it.
    pub refresher_id: String,
    pub topic_id: String,
    pub concept_id: Option<String>,
    pub title: String,
    pub minutes: u32,
    /// The backlog row's sentence.
    pub note: String,
    pub group: RefresherGroup,
    /// ISO 8601, on a done one.
    pub done_at: Option<String>,
}

#[derive(Debug, Clone)]
pub struct RefresherBacklog {
    /// The lecture under "Before `<Lxx>`".
    pub next_lecture_id: Option<String>,
    /// Waiting, in the order shown.
    pub waiting: Vec<RefresherCard>,
    pub done_lately: Vec<RefresherCard>,
}

#[derive(Debug, Clone)]
pub struct TodayKnowledge {
    /// A1, A2 or N-one.
    pub line: Option<BeliefLine>,
    pub refresher: Option<RefresherCard>,
    /// The refresher is the filled button, and Continue is not.
    pub refresher_filled: bool,
    /// For "Refreshers · N".
    pub waiting: u32,
    /// The line is a nudge: report what the learner did with `answer_nudge`.
    pub nudge: Option<NudgeKind>,
}

#[derive(Debug, Clone)]
pub struct LessonOpening {
    /// At most two of O2, O1 and O3, in this order.
    pub lines: Vec<BeliefLine>,
    /// What O1 offers.
    pub refresher: Option<RefresherCard>,
    /// F1, asked after the lines.
    pub fluency: Option<BeliefLine>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RefresherChoice {
    Later,
    DontSuggest,
}

/// A multiple-choice check that is not one of the course's progress checks.
#[derive(Debug, Clone)]
pub struct ConceptQuestion {
    pub concept_id: String,
    pub quiz_id: String,
    pub prompt_md: String,
    pub choices: Vec<String>,
}

#[frb]
#[derive(Debug, Clone)]
pub struct RefresherRun {
    pub refresher: RefresherCard,
    pub bridge_md: String,
    /// One to three, in order.
    pub checks: Vec<ConceptQuestion>,
    /// Where to go on in `checks`; their length when only the closing line is left.
    #[frb(default = 0)]
    pub next_check: u32,
    /// For **Back to `<Lxx>`**.
    pub lecture_id: Option<String>,
}

#[derive(Debug, Clone)]
pub struct ConceptCheckAnswer {
    pub series_id: String,
    pub lecture_id: Option<String>,
    pub step_id: Option<String>,
    /// Set inside a refresher run.
    pub refresher_id: Option<String>,
    pub concept_id: String,
    pub quiz_id: String,
    pub answer_index: u32,
    pub confidence: Option<Confidence>,
}

#[derive(Debug, Clone)]
pub struct ConceptCheckResult {
    pub correct: bool,
    pub correct_index: u32,
    pub explanation_md: String,
    /// V1–V4, when this answer settles a returned topic.
    pub line: Option<BeliefLine>,
    /// The short version to show before going on or trying again.
    pub bridge_md: Option<String>,
    /// The next try after the bridge.
    pub next: Option<ConceptQuestion>,
}

#[derive(Debug, Clone)]
pub struct Bridge {
    pub concept_id: String,
    pub title: String,
    pub body_md: String,
}

/// What a step does differently for this learner. Ask when the step opens.
#[derive(Debug, Clone)]
pub struct StepPlan {
    /// S1, S3, S4, W1, M1 or M2: the one line of the step's opening.
    pub line: Option<BeliefLine>,
    /// S4's quick check, skippable.
    pub return_check: Option<ConceptQuestion>,
    /// Offer **Try the check** before the explanation.
    pub check_first: bool,
    /// The course check **Try the check** puts first; set with `check_first`.
    pub check_quiz_id: Option<String>,
    /// S3: **One more check** is filled, Continue is text.
    pub one_more_check: Option<ConceptQuestion>,
    /// "Before this:".
    pub before_this: Option<Bridge>,
}

/// What to add to a course check's result.
#[frb]
#[derive(Debug, Clone)]
pub struct AnswerNote {
    /// S2, C2, C3, M1 or M2.
    pub line: Option<BeliefLine>,
    /// Fold the step's explanation under **Show the explanation**.
    pub fold_explanation: bool,
    /// U7: leave out the step's **One more check**.
    #[frb(default = false)]
    pub drop_one_more_check: bool,
    /// The short version to show under the result, after a return.
    pub bridge_md: Option<String>,
}

#[frb]
#[derive(Debug, Clone)]
pub struct SubjectFluency {
    pub area_id: String,
    pub title: String,
    /// `Unsaid` is **Not sure** or not asked.
    pub declared: FluencyLevel,
    /// `Unsaid` until six answers without help.
    #[frb(default = "FluencyLevel.unsaid")]
    pub shown: FluencyLevel,
}

/// The kinds of help the teacher keeps count of.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HelpKind {
    SteppingBack,
    ShortBridge,
    WarmUp,
    Detour,
    AnotherWay,
    Hint,
}

/// H1, and the help to list first.
#[derive(Debug, Clone)]
pub struct HelpNote {
    pub line: BeliefLine,
    pub kind: HelpKind,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MismatchReply {
    KeepWhatISaid,
    /// Then ask again with the four choices and `declare_fluency`.
    ChangeIt,
    SoundsRight,
    KeepExplaining,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NudgeKind {
    /// C1.
    CheckCertainty,
    /// A filled refresher, or N-one.
    Default,
    /// N-plan.
    Plan,
    /// N-one.
    FewerChoices,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NudgeReply {
    Taken,
    Declined,
    Ignored,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PlanWhen {
    Tomorrow,
    InThreeDays,
    NotSure,
}

// ------------------------------------------------- Your topics and topic pages (R30, 9d)

/// A topic's row under its subject.
#[derive(Debug, Clone)]
pub struct OverviewTopic {
    pub topic_id: String,
    pub name: String,
    /// The course's concept, when this course teaches the topic.
    pub concept_id: Option<String>,
    /// The course's mastery, for the ladder left of the title.
    pub status: Option<ConceptStatus>,
    /// "solid", "still settling", "has gone wrong lately", "new here", ...
    pub state_words: String,
    /// "has caught you more than once".
    pub mix_up: bool,
    pub corrected_today: bool,
    /// The core's words, such as "3 days ago".
    pub last_used: Option<String>,
    /// "refresher around now", "refresher around 14 Feb".
    pub expected_text: Option<String>,
    /// Names of the courses, when more than one teaches it.
    pub courses: Vec<String>,
}

#[derive(Debug, Clone)]
pub struct OverviewSubject {
    pub area_id: String,
    pub title: String,
    pub declared: FluencyLevel,
    /// `Unsaid` is "Not enough answers yet".
    pub shown: FluencyLevel,
    /// What "Shown so far" rests on, for the tap on it.
    pub shown_reason: Option<String>,
    /// "In this subject, what you learn has been lasting about five weeks".
    pub pace_text: Option<String>,
    pub topics: Vec<OverviewTopic>,
}

#[derive(Debug, Clone)]
pub struct NotStartedTopic {
    pub topic_id: String,
    pub name: String,
}

#[derive(Debug, Clone)]
pub struct KnowledgeOverview {
    pub paused: bool,
    /// The first words of `about-me.md`.
    pub about_me: Option<String>,
    pub refreshers: u32,
    pub next_refresher: Option<String>,
    /// Topics with evidence. Empty, with no `about_me`, is the empty state.
    pub subjects: Vec<OverviewSubject>,
    pub not_started: Vec<NotStartedTopic>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SearchKind {
    Topic,
    Note,
    Highlight,
    Question,
}

#[derive(Debug, Clone)]
pub struct SearchHit {
    pub kind: SearchKind,
    pub title: String,
    pub snippet: String,
    pub topic_id: Option<String>,
    /// The lesson step of a note or question.
    pub lecture_id: Option<String>,
    pub step_id: Option<String>,
    /// The paper and page of a highlight.
    pub paper_id: Option<String>,
    pub page: Option<u32>,
}

/// A header line of a page, shown as written.
#[derive(Debug, Clone)]
pub struct PageLabel {
    pub key: String,
    pub values: Vec<String>,
}

/// A sentence the teacher wrote, with what it came from.
#[derive(Debug, Clone)]
pub struct PageSentence {
    pub section: String,
    pub text: String,
    /// The superscript, from 1 down the page.
    pub number: u32,
    pub evidence: Vec<Evidence>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PageBlockKind {
    /// The learner's Markdown: render `markdown`.
    Markdown,
    /// One of the teacher's sentences: `sentence`, with the rule at the left.
    Teacher,
    /// Two devices changed one place: "Both kept. Delete the one you don't want."
    BothKept,
}

#[derive(Debug, Clone)]
pub struct PageBlock {
    pub kind: PageBlockKind,
    pub markdown: String,
    pub sentence: Option<PageSentence>,
}

/// A topic's page, or `about-me`.
#[frb]
#[derive(Debug, Clone)]
pub struct TopicPage {
    pub topic_id: String,
    pub title: String,
    pub area_title: String,
    pub courses: Vec<String>,
    pub labels: Vec<PageLabel>,
    pub concept_id: Option<String>,
    pub status: Option<ConceptStatus>,
    /// Empty on `about-me`.
    pub state_words: String,
    pub mix_up: bool,
    pub last_used: Option<String>,
    pub expected_text: Option<String>,
    /// "4 answers · 3 right without help · wrong once when sure".
    pub why_summary: String,
    pub why: Vec<BeliefReason>,
    pub refresher: Option<RefresherCard>,
    pub blocks: Vec<PageBlock>,
    pub my_notes: Vec<NoteView>,
    /// Passages highlighted in papers about this topic.
    #[frb(default = "const []")]
    pub highlights: Vec<TopicHighlight>,
    /// The whole file for the editor, and the `base` to save against. A page not yet
    /// written has its header here.
    pub text: String,
}

#[derive(Debug, Clone)]
pub struct EraseOutcome {
    /// Notes that stay and no longer belong to a topic.
    pub notes_left: u32,
}

/// A sentence added to a topic page in this lesson, for the recap.
#[derive(Debug, Clone)]
pub struct RecapSentence {
    pub topic_id: String,
    pub topic_name: String,
    pub section: String,
    pub text: String,
}

// ------------------------------------------------- what a model sees (R30.14)

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ShareChoice {
    /// Nothing from a page or note is sent until the learner answers.
    NotAsked,
    Yes,
    No,
}

/// Whether the model in use may read the pages and notes of the lesson.
#[derive(Debug, Clone)]
pub struct TeacherSharing {
    /// `None` when no model is set up.
    pub provider: Option<ProviderKind>,
    pub host: Option<HostClass>,
    /// A provider over a network, which needs the learner's yes. A model on this device does not.
    pub needs_choice: bool,
    pub choice: ShareChoice,
}

/// The About you part of **What is sent?**: the exact text for one step.
#[derive(Debug, Clone)]
pub struct LearnerPreview {
    /// Then nothing about the learner is sent, and both texts are empty.
    pub paused: bool,
    /// What the app has worked out: sent with every model request.
    pub worked_out: String,
    /// The pages and notes for this step; empty when there are none.
    pub pages_and_notes: String,
    /// Whether `pages_and_notes` goes to the model in use now.
    pub pages_sent: bool,
}

#[derive(Debug, Clone)]
pub struct TopicHighlight {
    pub paper_id: String,
    pub paper_title: String,
    pub page: u32,
    pub quote: String,
}

// ---------------------------------------------------------------- sync (R31)

/// The four things that stop syncing until the learner does something (UX 7.11).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SyncProblem {
    SignInEnded,
    RepositoryPublic,
    RepositoryMissing,
    PlaceFull,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SyncStatus {
    /// `owner/name`; none when nothing is set up.
    pub repository: Option<String>,
    pub include_conversations: bool,
    pub syncing: bool,
    /// When the device and the place last agreed, in milliseconds since 1970 UTC.
    pub last_success_ms: Option<i64>,
    pub problem: Option<SyncProblem>,
}

/// Fixed things the setup screens need.
#[derive(Debug, Clone)]
pub struct SyncInfo {
    /// False until the app's GitHub client id exists: then only a token signs in.
    pub device_sign_in: bool,
    /// GitHub's page for a new repository, name and Private filled in.
    pub new_repository_url: String,
    pub token_url: String,
    /// Where the learner removes the app's access.
    pub access_url: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SyncRepository {
    /// `owner/name`.
    pub name: String,
    /// A public one is shown struck through.
    pub private: bool,
}

/// What one side holds, for the question of the first connection (R31.9).
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct SyncSide {
    pub lessons: u32,
    pub topics: u32,
    pub notes: u32,
    pub last_used_ms: Option<i64>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FirstSync {
    Join,
    /// This device's data is first written to the export path.
    UsePlace,
    UseDevice,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SyncOutcome {
    InStep,
    /// Not a problem: it is tried again later.
    Offline,
    /// See `status.problem`.
    Problem,
    /// Whether the repository is private could not be checked; nothing was sent.
    CheckFailed,
    /// Setup only: the repository holds other things.
    NotForLearning,
    /// Setup only: both sides have data; ask, then set up again with the answer.
    NeedsChoice,
    AlreadyRunning,
    NotSetUp,
    /// Something else went wrong; it is tried again later.
    Failed,
}

#[derive(Debug, Clone)]
pub struct SyncResult {
    pub outcome: SyncOutcome,
    pub status: SyncStatus,
    /// The device's data changed: read the views again.
    pub changed: bool,
    /// With `NeedsChoice`.
    pub device: Option<SyncSide>,
    pub place: Option<SyncSide>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SyncNoticeKind {
    Page,
    Note,
}

/// "Your devices both changed …; I kept both", shown on Today until seen.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SyncNotice {
    pub id: String,
    pub kind: SyncNoticeKind,
    /// The topic's or note's name.
    pub title: String,
    /// For a page: where Look goes.
    pub topic_id: Option<String>,
}

#[derive(Debug, Clone)]
pub struct DeviceCode {
    pub user_code: String,
    pub verification_url: String,
    pub device_code: String,
    pub interval_seconds: u32,
}

// ------------------------------------------------------------ files in step (R32.10)

/// Where one paper's or picture's file stands on this device.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FileState {
    /// Here, and the repository holds it.
    InStep,
    /// Here, not sent yet.
    ToUpload,
    /// "Not on this device yet. 12 MB." with **Get it now**.
    ToDownload,
    /// "This file isn't on this device. Add it again."
    NotHere,
    /// Here, over the limit: "84 MB. Too large to keep in step, so it stays on this device."
    TooLarge,
    /// Here; the repository has reached its limit, so it stays on this device.
    NoRoom,
    /// What came from the repository does not match the record's checksum. It was thrown away.
    Damaged,
    /// Here; files are not kept in step, or the question has not been answered.
    DeviceOnly,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PaperFileState {
    pub paper_id: String,
    pub title: String,
    pub state: FileState,
    pub bytes: i64,
}

/// The once-only sheet "Keep your PDFs and pictures in step?".
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FilesQuestion {
    /// What **Upload** would send.
    pub files: u32,
    pub bytes: i64,
    /// Over the limit: they stay on this device.
    pub too_large: u32,
    /// `owner/name`.
    pub repository: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FilesChoice {
    /// Also over mobile data.
    Upload,
    UploadOnWifiOnly,
    /// Turns **Keep PDFs and pictures in step** off.
    KeepOnDevice,
}

/// "Getting 3 files · 18 of 34 MB".
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FilesProgress {
    pub upload: bool,
    pub files: u32,
    pub done_bytes: i64,
    pub total_bytes: i64,
}

/// What is left before this device and the repository agree. "In step" is true only when
/// `text` is false, `files` is 0 and `question` is false.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct SyncPending {
    /// Notes, progress or a removal the repository does not have yet.
    pub text: bool,
    /// Files to send, fetch or take off the repository.
    pub files: u32,
    /// The once-only sheet has not been answered.
    pub question: bool,
    /// Papers whose file is on this device alone: too large, no room, or not kept in step.
    pub only_here: u32,
    /// Papers whose file is on neither side: "Add it again".
    pub not_here: u32,
}

/// What Settings → Sync and the reader show about files. Read from this device alone.
#[derive(Debug, Clone)]
pub struct SyncFiles {
    /// **Keep PDFs and pictures in step**.
    pub keep_files: bool,
    /// **Use mobile data for files**.
    pub use_mobile_data: bool,
    /// What the shell last said of the connection.
    pub on_mobile_data: bool,
    /// Set while the once-only sheet has to be shown.
    pub question: Option<FilesQuestion>,
    /// Every record with a file, here or elsewhere.
    pub papers: Vec<PaperFileState>,
    /// **Get it now** fetches these; each file counted once.
    pub to_download_files: u32,
    pub to_download_bytes: i64,
    /// Waiting to be sent: "2 files waiting for Wi-Fi".
    pub to_upload_files: u32,
    pub to_upload_bytes: i64,
    /// "Files kept in step: 310 MB of 4 GB": all the repository held when last seen.
    pub stored_bytes: i64,
    pub limit_bytes: i64,
    /// "On this device: 640 MB": the files and Git's own copy of them.
    pub device_bytes: i64,
    /// New files no longer go: the limit is reached.
    pub full: bool,
    /// Show "Your repository is getting large. GitHub suggests staying under 1 GB." once,
    /// then call `sync_files_notice_seen`.
    pub large_notice: bool,
}

// ---------------------------------------------------------------- figures (R33.2)

/// What **Show the numbers** shows.
#[derive(Debug, Clone, PartialEq)]
pub struct FigureTable {
    pub columns: Vec<String>,
    /// A cell is empty where a line has no value.
    pub rows: Vec<Vec<String>>,
}

#[frb]
#[derive(Debug, Clone, PartialEq)]
pub struct PlotFigure {
    pub title: String,
    /// Empty when the figure names none.
    pub x_label: String,
    pub y_label: String,
    pub x_min: f64,
    pub x_max: f64,
    pub y_min: f64,
    pub y_max: f64,
    /// At most five each, inside the ranges.
    pub x_ticks: Vec<f64>,
    pub y_ticks: Vec<f64>,
    pub series: Vec<PlotSeries>,
    pub marks: Vec<PlotMark>,
    pub alt: String,
    /// "Line chart, 2 lines, x from −3 to 3", for a screen reader after `alt`.
    pub summary: String,
    pub table: FigureTable,
    /// What **Ask about this** names: pass it as `about` with the message.
    #[frb(default = "")]
    pub about: String,
}

#[derive(Debug, Clone, PartialEq)]
pub struct PlotSeries {
    pub label: String,
    /// The formula, when the line is one.
    pub expr: Option<String>,
    /// By rising x: 200 for a formula, else the data's own.
    pub points: Vec<PlotPoint>,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PlotPoint {
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct PlotMark {
    pub x: f64,
    /// On the first line, where it has a value there.
    pub y: Option<f64>,
    pub label: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DiagramLayout {
    /// Left to right, or top to bottom when narrow.
    Flow,
    Tree,
    Layers,
}

#[frb]
#[derive(Debug, Clone, PartialEq)]
pub struct DiagramFigure {
    pub title: String,
    pub layout: DiagramLayout,
    pub nodes: Vec<DiagramNode>,
    pub edges: Vec<DiagramEdge>,
    pub alt: String,
    /// "5 parts".
    pub summary: String,
    /// "Tokens goes to Embedding", in the order of the edges.
    pub sentences: Vec<String>,
    /// What **Ask about this** names: pass it as `about` with the message.
    #[frb(default = "")]
    pub about: String,
}

#[derive(Debug, Clone, PartialEq)]
pub struct DiagramNode {
    pub id: String,
    pub label: String,
    /// 0-based, along the direction of the arrows.
    pub layer: u32,
    /// 0-based, across it.
    pub order: u32,
}

#[derive(Debug, Clone, PartialEq)]
pub struct DiagramEdge {
    pub from: String,
    pub to: String,
    pub label: Option<String>,
    /// It closes a loop: it runs against the layers.
    pub back: bool,
}

#[frb]
#[derive(Debug, Clone, PartialEq)]
pub struct GridFigure {
    pub title: String,
    pub columns: Vec<String>,
    pub rows: Vec<Vec<String>>,
    pub highlight: Vec<GridCell>,
    pub alt: String,
    /// "Table, 3 rows, 4 columns".
    pub summary: String,
    /// What **Ask about this** names: pass it as `about` with the message.
    #[frb(default = "")]
    pub about: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct GridCell {
    pub row: u32,
    pub col: u32,
}

/// A named number of a formula, as a slider sets it.
#[derive(Debug, Clone, PartialEq)]
pub struct FormulaParam {
    pub name: String,
    pub value: f64,
}

// ---------------------------------------------------------------- demos (R33.3)

#[derive(Debug, Clone, PartialEq)]
pub struct DemoFigure {
    /// What `sample_demo` reads: pass it back unchanged.
    pub source: String,
    /// Set for a built-in demo.
    pub demo_id: Option<String>,
    pub title: String,
    pub alt: String,
    pub params: Vec<DemoParam>,
    /// The setting it opens with, and that **Reset** restores.
    pub setting: DemoSetting,
}

/// One slider.
#[derive(Debug, Clone, PartialEq)]
pub struct DemoParam {
    pub name: String,
    pub label: String,
    pub min: f64,
    pub max: f64,
    pub step: f64,
    /// Where it starts.
    pub value: f64,
    /// For a slider over things rather than numbers: one word for each step from `min`.
    pub choices: Vec<String>,
}

/// A demo at one setting of its sliders.
#[derive(Debug, Clone, PartialEq)]
pub struct DemoSetting {
    /// The values used, in the sliders' order, kept to their ranges and steps.
    pub values: Vec<FormulaParam>,
    /// Each value as it is written beside its slider.
    pub words: Vec<String>,
    /// "At temperature 0.5 the largest weight is 0.84, on “mat”." Announce it when it changes.
    pub sentence: String,
    /// What **Ask about this** names: pass it as `about` with the message.
    pub about: String,
    pub view: DemoView,
}

#[derive(Debug, Clone, PartialEq)]
#[allow(clippy::large_enum_variant)]
pub enum DemoView {
    Plot {
        figure: PlotFigure,
    },
    Bars {
        figure: BarsFigure,
    },
    /// `shades` is how strongly to tint each cell, 0 to 1.
    Grid {
        figure: GridFigure,
        shades: Vec<Vec<f64>>,
    },
}

#[derive(Debug, Clone, PartialEq)]
pub struct BarsFigure {
    pub labels: Vec<String>,
    pub values: Vec<f64>,
    /// Each value as it is written at its bar.
    pub value_words: Vec<String>,
    /// The top of the axis; the bottom is 0.
    pub y_max: f64,
    /// "Bar chart, 5 bars".
    pub summary: String,
    pub table: FigureTable,
}
