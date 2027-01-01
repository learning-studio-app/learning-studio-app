//! The Rust side of the app without Flutter: installs courses, loads learner data and runs
//! every mutation as one durable transaction. Read models are in `views`.

use std::collections::{BTreeSet, HashMap, HashSet};
use std::fs::{self, File, OpenOptions, TryLockError};
use std::path::PathBuf;
use std::sync::atomic::{AtomicI32, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{SystemTime, UNIX_EPOCH};

use serde_json::{json, Value};

use crate::api::types::*;
use crate::course::{self, Course, Lecture};
use crate::download::{self, MediaFile, Pin};
use crate::engine;
use crate::error::{corrupt, err, invalid, io, Result};
use crate::fsrs;
use crate::notes;
use crate::reducer::{self, Answer, AnswerOutcome, Draft, OpAction};
use crate::sources::{CatalogSource, ContentSource, Entitlements, Identity, ProgressSink, Seams};
use crate::storage::{atomic_write, read_object, sweep_temps, Faults, Layout, SeriesData};
use crate::util::{
    at, entries, is_uuid, list, num, obj, pretty, s, set, sha, string, strs, uuid_v4,
};

const DEFAULT_REPLY_LIMIT: u32 = 40;
const MAX_QUESTION_CHARS: usize = 4000;
const MAX_REASONING_CHARS: usize = 600;

pub type Clock = Box<dyn Fn() -> i64 + Send + Sync>;
pub type IdSource = Box<dyn Fn() -> String + Send + Sync>;

#[derive(Debug)]
pub struct Installed {
    pub course: Course,
    pub pin: Pin,
    pub dir: PathBuf,
}

#[derive(Default)]
pub(crate) struct Inner {
    courses: HashMap<String, Arc<Installed>>,
    data: HashMap<String, SeriesData>,
}

#[derive(Default)]
struct Downloads {
    /// Bumped to cancel every running download of a series.
    generation: HashMap<String, Arc<AtomicU64>>,
    installing: BTreeSet<String>,
}

pub struct Core {
    pub(crate) layout: Layout,
    /// Courses, media and install records: this device's, whoever the learner is.
    pub(crate) data_root: PathBuf,
    /// Minutes ahead of UTC, as the shell last said (`set_utc_offset`).
    pub(crate) utc_offset: AtomicI32,
    pub(crate) catalog: Box<dyn CatalogSource>,
    content: Box<dyn ContentSource>,
    identity: Box<dyn Identity>,
    sink: Box<dyn ProgressSink>,
    pub(crate) entitlements: Box<dyn Entitlements>,
    pub faults: Faults,
    pub(crate) paper_source: Arc<dyn crate::paper_source::PaperSource>,
    /// Serialises writes to paper records, and names the adds that are running.
    pub(crate) papers: Mutex<crate::papers::PaperState>,
    /// Since launch: what is on screen in each lecture, for the re-entry line.
    pub(crate) presence: Mutex<HashMap<(String, String), Presence>>,
    clock: Clock,
    ids: IdSource,
    pub(crate) inner: Mutex<Inner>,
    downloads: Mutex<Downloads>,
    /// Model turns running now and the failures seen in a row.
    pub(crate) turns: Mutex<crate::teacher_model::Turns>,
    /// Held as long as the core lives, so that no second one writes the same files.
    _locks: Vec<File>,
}

/// When the learner was last active in a lecture, and which step opens with "Picking up".
#[derive(Debug, Default, Clone)]
pub(crate) struct Presence {
    pub last_ms: i64,
    pub reentry: Option<String>,
    /// When this visit to the lesson began.
    pub opened_ms: i64,
}

pub(crate) fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

fn system_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as i64)
}

fn check_series(series: &str) -> Result<()> {
    if course::is_series_id(series) {
        Ok(())
    } else {
        Err(invalid("invalid series id"))
    }
}

pub(crate) fn lecture_of<'a>(course: &'a Course, lecture: &str) -> Result<&'a Lecture> {
    if course.index_of(lecture).is_none() {
        return Err(err(ErrorKind::NotFound, "unknown lecture"));
    }
    course
        .lecture(lecture)
        .ok_or_else(|| err(ErrorKind::Integrity, "this lecture cannot be read"))
}

pub(crate) fn segment_of<'a>(lecture: &'a Lecture, segment: &str) -> Result<&'a course::Segment> {
    lecture
        .segment(segment)
        .ok_or_else(|| err(ErrorKind::NotFound, "unknown step"))
}

pub fn confidence_name(c: Confidence) -> &'static str {
    match c {
        Confidence::Low => "low",
        Confidence::Medium => "medium",
        Confidence::High => "high",
    }
}

pub fn provider_name(kind: ProviderKind) -> &'static str {
    match kind {
        ProviderKind::Claude => "claude",
        ProviderKind::OpenAi => "openai",
        ProviderKind::Gemini => "gemini",
        ProviderKind::OpenRouter => "openrouter",
        ProviderKind::Local => "local",
    }
}

/// A speed from the file or the shell, kept within what Settings offers.
/// R28.1: 320 to 480 wide.
fn panel_width(w: f64) -> Option<f64> {
    w.is_finite().then(|| w.clamp(320.0, 480.0))
}

fn voice_speed(speed: f64) -> f64 {
    if speed.is_finite() {
        speed.clamp(0.8, 1.5)
    } else {
        1.0
    }
}

pub fn provider_kind(name: &str) -> Option<ProviderKind> {
    [
        ProviderKind::Claude,
        ProviderKind::OpenAi,
        ProviderKind::Gemini,
        ProviderKind::OpenRouter,
        ProviderKind::Local,
    ]
    .into_iter()
    .find(|k| provider_name(*k) == name)
}

fn clean_question(raw: &str) -> Result<String> {
    let text: String = raw
        .chars()
        .map(|c| match c {
            '\u{0}'..='\u{8}' | '\u{b}' | '\u{c}' | '\u{e}'..='\u{1f}' | '\u{7f}' => ' ',
            c => c,
        })
        .collect();
    let text = text.trim();
    let length = text.encode_utf16().count();
    if length == 0 || length > MAX_QUESTION_CHARS {
        return Err(invalid("a question is 1 to 4000 characters"));
    }
    Ok(text.to_string())
}

/// The OS lock on the data directory. The system releases it when the process ends, however it
/// ends. `None` where the platform or file system has no locks.
fn hold(path: &std::path::Path) -> Result<Option<File>> {
    let file = OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(path)
        .map_err(io)?;
    match file.try_lock() {
        Ok(()) => Ok(Some(file)),
        Err(TryLockError::WouldBlock) => Err(err(
            ErrorKind::AlreadyOpen,
            "Learning Studio is already open. Close the other window, then try again.",
        )),
        Err(TryLockError::Error(e)) if e.kind() == std::io::ErrorKind::Unsupported => Ok(None),
        Err(TryLockError::Error(e)) => Err(io(e)),
    }
}

fn clean_text(raw: Option<&str>) -> Result<Option<String>> {
    let Some(text) = raw.map(str::trim).filter(|t| !t.is_empty()) else {
        return Ok(None);
    };
    let control = text
        .chars()
        .any(|c| c.is_control() && !matches!(c, '\t' | '\n' | '\r'));
    if control || text.encode_utf16().count() > MAX_REASONING_CHARS {
        return Err(invalid("at most 600 characters of plain text"));
    }
    Ok(Some(text.to_string()))
}

impl Core {
    pub fn open(config: CoreConfig) -> Result<Core> {
        Core::with(config, Box::new(system_ms), Box::new(uuid_v4))
    }

    /// `open` with the time and attempt ids supplied by the caller.
    pub fn with(config: CoreConfig, clock: Clock, ids: IdSource) -> Result<Core> {
        let seams = Seams::today(&config)?;
        Core::with_seams(config, seams, clock, ids)
    }

    /// `with` on other implementations of the R26 interfaces.
    pub fn with_seams(
        config: CoreConfig,
        seams: Seams,
        clock: Clock,
        ids: IdSource,
    ) -> Result<Core> {
        let data_root = PathBuf::from(&config.data_dir);
        let layout = Layout {
            root: config
                .profile_root
                .filter(|r| !r.is_empty())
                .map_or_else(|| data_root.clone(), PathBuf::from),
        };
        // Before the sweep, which would remove another instance's files in progress.
        let mut held = Vec::new();
        let mut roots = vec![data_root.join("local"), layout.local()];
        roots.dedup();
        for root in roots {
            fs::create_dir_all(&root).map_err(io)?;
            held.extend(hold(&root.join("instance.lock"))?);
        }
        let core = Core {
            data_root,
            utc_offset: AtomicI32::new(crate::learner::NO_OFFSET),
            catalog: seams.catalog,
            content: seams.content,
            identity: seams.identity,
            sink: seams.sink,
            entitlements: seams.entitlements,
            faults: Faults::default(),
            paper_source: seams.papers,
            papers: Mutex::default(),
            presence: Mutex::default(),
            clock,
            ids,
            inner: Mutex::default(),
            downloads: Mutex::default(),
            turns: Mutex::default(),
            layout,
            _locks: held,
        };
        core.sweep();
        Ok(core)
    }

    /// Removes what interrupted writes, installs and imports left behind.
    fn sweep(&self) {
        sweep_temps(&self.layout.repo());
        sweep_temps(&self.layout.local());
        sweep_temps(&self.data_root.join("local"));
        let courses = self.data_root.join("courses");
        for series in fs::read_dir(courses).into_iter().flatten().flatten() {
            for entry in fs::read_dir(series.path()).into_iter().flatten().flatten() {
                if entry.file_name().to_string_lossy().starts_with(".staging-") {
                    let _ = fs::remove_dir_all(entry.path());
                }
            }
        }
        let import = self.layout.root.join(".import");
        // An import that stopped between moving the old tree and publishing the new one.
        if !self.layout.repo().exists() && import.join("complete").is_file() {
            let _ = fs::rename(import.join("learner_repo"), self.layout.repo());
        }
        let _ = fs::remove_dir_all(import);
        // A commit interrupted before this launch is finished now; a damaged record is
        // reported by the series' own calls.
        let pending: Vec<String> = fs::read_dir(self.layout.local())
            .into_iter()
            .flatten()
            .flatten()
            .filter_map(|e| {
                let name = e.file_name().into_string().ok()?;
                let series = name.strip_prefix("txn.")?.strip_suffix(".json")?;
                course::is_series_id(series).then(|| series.to_string())
            })
            .collect();
        for series in pending {
            let _ = crate::storage::recover(&self.layout, &series, &self.faults);
        }
    }

    pub(crate) fn now_ms(&self) -> i64 {
        (self.clock)()
    }

    // ------------------------------------------------------------ installed courses

    fn install_record(&self, series: &str) -> PathBuf {
        self.data_root
            .join("local")
            .join("installs")
            .join(format!("{series}.json"))
    }

    fn course_root(&self, series: &str) -> PathBuf {
        self.data_root.join("courses").join(series)
    }

    pub(crate) fn media_root(&self, series: &str) -> PathBuf {
        self.data_root.join("media").join(series)
    }

    pub(crate) fn media_dir(&self, series: &str, installed: &Installed) -> PathBuf {
        self.media_root(series).join(&installed.pin.commit)
    }

    pub(crate) fn pinned(&self, series: &str) -> Option<Pin> {
        self.catalog.source(series)
    }

    pub(crate) fn installed_pin(&self, series: &str) -> Option<Pin> {
        if !course::is_series_id(series) {
            return None;
        }
        let record = read_object(&self.install_record(series)).ok()??;
        let pin = Pin::parse(s(&record, "git_url")?, s(&record, "commit")?).ok()?;
        self.course_root(series)
            .join(&pin.commit)
            .join("course.json")
            .is_file()
            .then_some(pin)
    }

    pub(crate) fn installed(&self, series: &str) -> Result<Arc<Installed>> {
        check_series(series)?;
        if let Some(hit) = lock(&self.inner).courses.get(series) {
            return Ok(hit.clone());
        }
        let pin = self
            .installed_pin(series)
            .ok_or_else(|| err(ErrorKind::NotFound, "course is not installed"))?;
        let dir = self.course_root(series).join(&pin.commit);
        let course = Course::load(&|p| download::read_dir_file(&dir, p), false)?;
        let installed = Arc::new(Installed { course, pin, dir });
        let mut inner = lock(&self.inner);
        inner.courses.insert(series.to_string(), installed.clone());
        // Records from before this build, or that arrived since, become events once.
        self.record_learning(series, &installed, &HashSet::new());
        drop(inner);
        Ok(installed)
    }

    // ------------------------------------------------------------ learner data

    /// Loads and, after a course update, rebases a series' data. Call with the lock held.
    fn load<'a>(
        &self,
        inner: &'a mut Inner,
        series: &str,
        course: &Course,
    ) -> Result<&'a mut SeriesData> {
        if !inner.data.contains_key(series) {
            let mut data = SeriesData::load(&self.layout, series, &self.faults)?;
            data.positions = self.local_file("positions.json").unwrap_or_default()[series].clone();
            let now = crate::util::iso(self.now_ms());
            let existed = data.state.is_some();
            let mut state = data.state.take().unwrap_or_else(|| {
                let mut state = reducer::new_state(&now, course);
                set(&mut state, "learner_id", self.identity.profile_id());
                state
            });
            reducer::normalize_state(&mut state, course, &now)?;
            let mut rebased = std::collections::BTreeMap::new();
            for (lecture, overlay) in &mut data.overlays {
                if reducer::rebase_overlay(course, overlay) {
                    rebased.insert(lecture.clone(), overlay.clone());
                }
            }
            if existed && !rebased.is_empty() {
                let version = state["version"].as_u64().unwrap_or(0);
                set(&mut state, "version", version + 1);
                set(&mut state, "updated_at", now);
                data.commit(
                    &self.layout,
                    series,
                    state,
                    rebased,
                    Vec::new(),
                    &self.faults,
                )?;
            } else {
                data.state = Some(state);
            }
            inner.data.insert(series.to_string(), data);
        }
        inner
            .data
            .get_mut(series)
            .ok_or_else(|| corrupt("learner data is not loaded"))
    }

    /// The state and overlays as last committed.
    pub(crate) fn snapshot(&self, series: &str, installed: &Installed) -> Result<SeriesData> {
        let mut inner = lock(&self.inner);
        Ok(self.load(&mut inner, series, &installed.course)?.clone())
    }

    /// Runs one mutation and persists it before returning. Nothing is written when the
    /// closure fails or changes nothing.
    fn transact<T>(
        &self,
        series: &str,
        installed: &Installed,
        change: impl FnOnce(&mut Draft) -> Result<T>,
    ) -> Result<T> {
        let mut inner = lock(&self.inner);
        // Expiry is its own transaction, so it stands even when the change fails.
        self.run(&mut inner, series, installed, |draft| {
            draft.expire_questions();
            Ok(())
        })?;
        self.run(&mut inner, series, installed, change)
    }

    fn run<T>(
        &self,
        inner: &mut Inner,
        series: &str,
        installed: &Installed,
        change: impl FnOnce(&mut Draft) -> Result<T>,
    ) -> Result<T> {
        let data = self.load(inner, series, &installed.course)?;
        let state = data.state.clone().ok_or_else(|| corrupt("no state"))?;
        let version = state["version"].as_u64().unwrap_or(0);
        let mut draft = Draft::new(
            &installed.course,
            state,
            data.overlays.clone(),
            self.now_ms(),
        );
        let out = change(&mut draft)?;
        if draft.dirty {
            let (state, overlays, events) = draft.finish(version);
            // R26: nothing leaves the core without a stored consent.
            let offer: Vec<Value> = if self.consented() {
                events
                    .iter()
                    .filter(|e| s(e, "event_id").is_some_and(|id| !data.has_event(id)))
                    .cloned()
                    .collect()
            } else {
                Vec::new()
            };
            let live: HashSet<String> = events
                .iter()
                .filter_map(|e| s(e, "event_id").map(str::to_string))
                .collect();
            if let Err(e) = data.commit(&self.layout, series, state, overlays, events, &self.faults)
            {
                // Disk and memory may now differ; the next call recovers from disk.
                inner.data.remove(series);
                return Err(e);
            }
            if !live.is_empty() {
                self.record_learning(series, installed, &live);
            }
            for event in &offer {
                self.sink
                    .offer(event["seq"].as_u64().unwrap_or_default(), event);
            }
        }
        Ok(out)
    }

    /// The stored consent to offer journal events on. No screen sets it yet.
    fn consented(&self) -> bool {
        self.local_file("consent.json")
            .is_ok_and(|c| c["progress_sync"] == json!(true))
    }

    fn forget(&self, series: &str) {
        let mut inner = lock(&self.inner);
        inner.courses.remove(series);
        inner.data.remove(series);
    }

    // ------------------------------------------------------------ install and media

    fn cancel_flag(&self, series: &str) -> (Arc<AtomicU64>, u64) {
        let flag = lock(&self.downloads)
            .generation
            .entry(series.to_string())
            .or_default()
            .clone();
        let generation = flag.load(Ordering::SeqCst);
        (flag, generation)
    }

    pub fn cancel_downloads(&self, series: &str) {
        if let Some(flag) = lock(&self.downloads).generation.get(series) {
            flag.fetch_add(1, Ordering::SeqCst);
        }
    }

    /// Installs or updates to the pinned commit.
    pub fn install_course(
        &self,
        series: &str,
        progress: &mut dyn FnMut(DownloadProgress),
    ) -> Result<()> {
        check_series(series)?;
        if !self.entitlements.allows(series) {
            return Err(err(ErrorKind::NotFound, "this course is not available"));
        }
        let pin = self
            .pinned(series)
            .ok_or_else(|| err(ErrorKind::NotFound, "this course is not available yet"))?;
        if !lock(&self.downloads).installing.insert(series.to_string()) {
            return Err(invalid("this course is already downloading"));
        }
        let result = self.install_pinned(series, &pin, progress);
        lock(&self.downloads).installing.remove(series);
        if result.is_ok() {
            // Loading it now gives it its topics (R30.1).
            let _ = self.installed(series);
        }
        result
    }

    fn install_pinned(
        &self,
        series: &str,
        pin: &Pin,
        progress: &mut dyn FnMut(DownloadProgress),
    ) -> Result<()> {
        if self
            .installed_pin(series)
            .is_some_and(|p| p.commit == pin.commit)
        {
            progress(DownloadProgress {
                files_done: 0,
                files_total: 0,
                bytes_done: 0,
                bytes_total: 0,
                done: true,
            });
            return Ok(());
        }
        let (flag, generation) = self.cancel_flag(series);
        let cancelled = || flag.load(Ordering::SeqCst) != generation;
        let root = self.course_root(series);
        let staging = root.join(format!(".staging-{}", pin.commit));
        let target = root.join(&pin.commit);
        let _ = fs::remove_dir_all(&staging);
        fs::create_dir_all(&staging).map_err(io)?;
        let mut last = None;
        let result =
            download::fetch_course(self.content.as_ref(), pin, &staging, &cancelled, &mut |p| {
                progress(p)
            })
            .and_then(|done| {
                last = Some(done);
                let _ = fs::remove_dir_all(&target);
                fs::rename(&staging, &target).map_err(io)?;
                let record = json!({ "git_url": pin.git_url, "commit": pin.commit });
                atomic_write(&self.install_record(series), &pretty(&record), &self.faults)
                    .map_err(io)
            });
        if result.is_err() {
            let _ = fs::remove_dir_all(&staging);
            return result;
        }
        self.forget(series);
        for old in [root, self.media_root(series)] {
            for entry in fs::read_dir(old).into_iter().flatten().flatten() {
                if entry.file_name().to_string_lossy() != pin.commit.as_str() {
                    let _ = fs::remove_dir_all(entry.path());
                }
            }
        }
        if let Some(done) = last {
            progress(done);
        }
        Ok(())
    }

    pub(crate) fn media_files(lectures: &[&Lecture]) -> Vec<MediaFile> {
        let mut seen = BTreeSet::new();
        lectures
            .iter()
            .flat_map(|l| &l.media)
            .filter_map(|m| {
                let file = m.file.clone()?;
                seen.insert(file.clone()).then_some(MediaFile {
                    file,
                    bytes: m.bytes,
                })
            })
            .collect()
    }

    fn fetch_files(
        &self,
        series: &str,
        installed: &Installed,
        files: &[MediaFile],
        progress: &mut dyn FnMut(DownloadProgress),
    ) -> Result<()> {
        let (flag, generation) = self.cancel_flag(series);
        download::fetch_media(
            self.content.as_ref(),
            &installed.pin,
            &self.media_dir(series, installed),
            files,
            &|| flag.load(Ordering::SeqCst) != generation,
            progress,
        )
    }

    pub fn download_media(
        &self,
        series: &str,
        lecture: Option<&str>,
        progress: &mut dyn FnMut(DownloadProgress),
    ) -> Result<()> {
        let installed = self.installed(series)?;
        let lectures: Vec<&Lecture> = match lecture {
            Some(id) => vec![lecture_of(&installed.course, id)?],
            None => installed.course.lectures().collect(),
        };
        let files = Self::media_files(&lectures);
        self.fetch_files(series, &installed, &files, progress)
    }

    pub fn download_step_media(
        &self,
        series: &str,
        lecture: &str,
        media_id: &str,
        progress: &mut dyn FnMut(DownloadProgress),
    ) -> Result<()> {
        let installed = self.installed(series)?;
        let media = lecture_of(&installed.course, lecture)?
            .media(media_id)
            .ok_or_else(|| err(ErrorKind::NotFound, "unknown media"))?;
        let file = media
            .file
            .clone()
            .ok_or_else(|| invalid("this media has no file"))?;
        let files = [MediaFile {
            file,
            bytes: media.bytes,
        }];
        self.fetch_files(series, &installed, &files, progress)
    }

    pub fn remove_media(&self, series: &str) -> Result<()> {
        check_series(series)?;
        self.cancel_downloads(series);
        remove_dir(self.media_root(series))
    }

    pub fn remove_course(&self, series: &str) -> Result<()> {
        check_series(series)?;
        self.cancel_downloads(series);
        match fs::remove_file(self.install_record(series)) {
            Err(e) if e.kind() != std::io::ErrorKind::NotFound => return Err(io(e)),
            _ => {}
        }
        self.forget(series);
        remove_dir(self.course_root(series))?;
        remove_dir(self.media_root(series))
    }

    // ------------------------------------------------------------ progress

    pub fn set_position(
        &self,
        series: &str,
        lecture_id: &str,
        segment_id: &str,
        media_id: Option<&str>,
        media_time_s: Option<f64>,
    ) -> Result<()> {
        let installed = self.installed(series)?;
        let lecture = lecture_of(&installed.course, lecture_id)?;
        segment_of(lecture, segment_id)?;
        if media_id.is_some_and(|m| lecture.media(m).is_none()) {
            return Err(err(ErrorKind::NotFound, "unknown media"));
        }
        if media_time_s.is_some_and(|t| !(0.0..=86400.0).contains(&t)) {
            return Err(invalid("invalid media time"));
        }
        let current = json!({
            "lecture_id": lecture_id, "segment_id": segment_id,
            "media_id": media_id, "media_time_s": media_time_s.map(num),
        });
        let visited_before = self.visited(series, &installed, lecture_id)?;
        self.present(series, lecture_id, segment_id, visited_before, true);
        self.transact(series, &installed, |draft| {
            let visited = strs(
                reducer::progress(&draft.state, lecture_id),
                "segments_visited",
            );
            if draft.state["current"] == current && visited.iter().any(|v| v == segment_id) {
                return Ok(());
            }
            let now = draft.now().to_string();
            let done = reducer::segments_done(&draft.state, lecture_id);
            set(&mut draft.state, "current", current.clone());
            let progress = reducer::progress_of(&mut draft.state, lecture_id);
            if s(progress, "status") == Some("not_started") {
                set(progress, "status", "in_progress");
            }
            let seen: Vec<&String> = lecture
                .segments
                .iter()
                .map(|s| &s.segment_id)
                .filter(|id| {
                    id.as_str() == segment_id || visited.contains(id) || done.contains(*id)
                })
                .collect();
            set(progress, "segments_visited", json!(seen));
            if progress["first_visited_at"].is_null() {
                set(progress, "first_visited_at", now.clone());
            }
            set(progress, "last_visited_at", now);
            draft.touch();
            Ok(())
        })?;
        self.keep_position(series, lecture_id, segment_id)
    }

    fn keep_position(&self, series: &str, lecture: &str, segment: &str) -> Result<()> {
        let mut all = self
            .local_file("positions.json")
            .unwrap_or_else(|_| json!({}));
        if s(&all[series], lecture) == Some(segment) {
            return Ok(());
        }
        set(at(&mut all, series), lecture, segment);
        // A convenience: failing to store it costs only the place within the lesson.
        let _ = self.write_local("positions.json", &all);
        if let Some(data) = lock(&self.inner).data.get_mut(series) {
            data.positions = all[series].clone();
        }
        Ok(())
    }

    pub fn set_step_done(
        &self,
        series: &str,
        lecture_id: &str,
        segment_id: &str,
        done: bool,
    ) -> Result<()> {
        let installed = self.installed(series)?;
        let lecture = lecture_of(&installed.course, lecture_id)?;
        segment_of(lecture, segment_id)?;
        self.transact(series, &installed, |draft| {
            draft.set_done(lecture, segment_id, done);
            Ok(())
        })
    }

    pub fn set_exercise_status(
        &self,
        series: &str,
        lecture_id: &str,
        exercise_id: &str,
        status: ExerciseStatus,
    ) -> Result<()> {
        let installed = self.installed(series)?;
        let lecture = lecture_of(&installed.course, lecture_id)?;
        if !lecture
            .exercises
            .iter()
            .any(|e| e.exercise_id == exercise_id)
        {
            return Err(err(ErrorKind::NotFound, "unknown exercise"));
        }
        let name = match status {
            ExerciseStatus::NotStarted => "not_started",
            ExerciseStatus::InProgress => "in_progress",
            ExerciseStatus::SelfReportedDone => "self_reported_done",
            ExerciseStatus::TestsPassed => return Err(invalid("the app cannot observe test runs")),
        };
        self.transact(series, &installed, |draft| {
            let current = reducer::progress(&draft.state, lecture_id)["exercises"][exercise_id]
                ["status"]
                .as_str()
                .unwrap_or("not_started")
                .to_string();
            if current != name {
                draft.set_exercise(lecture_id, exercise_id, name);
                draft.touch();
            }
            Ok(())
        })
    }

    // ------------------------------------------------------------ predictions, ui, settings

    pub(crate) fn local_file(&self, name: &str) -> Result<Value> {
        Ok(read_object(&self.layout.local().join(name))?.unwrap_or_else(|| json!({})))
    }

    pub(crate) fn write_local(&self, name: &str, value: &Value) -> Result<()> {
        atomic_write(
            &self.layout.local().join(name),
            &pretty(value),
            &self.faults,
        )
        .map_err(io)
    }

    pub(crate) fn predictions(&self) -> Value {
        // A damaged file only means the gates are asked again.
        self.local_file("predictions.json")
            .unwrap_or_else(|_| json!({}))
    }

    pub fn resolve_prediction(
        &self,
        series: &str,
        lecture_id: &str,
        segment_id: &str,
        text: Option<&str>,
        confidence: Option<Confidence>,
    ) -> Result<PredictionView> {
        let installed = self.installed(series)?;
        let lecture = lecture_of(&installed.course, lecture_id)?;
        let prediction = segment_of(lecture, segment_id)?
            .prediction
            .as_ref()
            .ok_or_else(|| invalid("this step has no prediction"))?;
        let text = match text {
            Some(t) => {
                Some(clean_text(Some(t))?.ok_or_else(|| invalid("write a prediction or skip"))?)
            }
            None => None,
        };
        let key = format!("{series}:{lecture_id}:{segment_id}");
        let _guard = lock(&self.inner);
        let mut all = self.predictions();
        if all.get(&key).is_none() {
            let entry = match text {
                Some(text) => json!({
                    "status": "committed", "text": text,
                    "confidence": confidence.map(confidence_name),
                    "at": crate::util::iso(self.now_ms()),
                }),
                None => json!({ "status": "skipped", "at": crate::util::iso(self.now_ms()) }),
            };
            set(&mut all, &key, entry);
            self.write_local("predictions.json", &all)?;
            self.record_learning(series, &installed, &HashSet::from([key.clone()]));
            self.touch_presence(series, lecture_id);
        }
        Ok(crate::views::prediction_view(prediction, all.get(&key)))
    }

    /// The learner's own comparison with the key idea (R7.3). Never touches mastery.
    pub fn rate_prediction(
        &self,
        series: &str,
        lecture_id: &str,
        segment_id: &str,
        rating: SelfRating,
    ) -> Result<PredictionView> {
        let installed = self.installed(series)?;
        let lecture = lecture_of(&installed.course, lecture_id)?;
        let prediction = segment_of(lecture, segment_id)?
            .prediction
            .as_ref()
            .ok_or_else(|| invalid("this step has no prediction"))?;
        let key = format!("{series}:{lecture_id}:{segment_id}");
        let _guard = lock(&self.inner);
        let mut all = self.predictions();
        if s(&all[&key], "status") != Some("committed") {
            return Err(invalid("commit a prediction before rating it"));
        }
        let name = match rating {
            SelfRating::HadIt => "had_it",
            SelfRating::Partly => "partly",
            SelfRating::MissedIt => "missed_it",
        };
        set(at(&mut all, &key), "self_rating", name);
        self.write_local("predictions.json", &all)?;
        self.touch_presence(series, lecture_id);
        Ok(crate::views::prediction_view(prediction, all.get(&key)))
    }

    pub fn scroll_offset(&self, series: &str, item_id: &str) -> f64 {
        self.local_file("ui_state.json")
            .ok()
            .and_then(|v| v["scroll"][series][item_id].as_f64())
            .unwrap_or(0.0)
    }

    pub fn set_scroll_offset(&self, series: &str, item_id: &str, offset: f64) -> Result<()> {
        check_series(series)?;
        if item_id.len() > 200 || !offset.is_finite() || offset < 0.0 {
            return Err(invalid("invalid scroll position"));
        }
        let _guard = lock(&self.inner);
        let mut ui = self
            .local_file("ui_state.json")
            .unwrap_or_else(|_| json!({}));
        set(at(at(&mut ui, "scroll"), series), item_id, num(offset));
        self.write_local("ui_state.json", &ui)
    }

    pub fn settings(&self) -> AppSettings {
        let v = self
            .local_file("settings.json")
            .unwrap_or_else(|_| json!({}));
        AppSettings {
            theme: match s(&v, "theme") {
                Some("light") => ThemeChoice::Light,
                Some("dark") => ThemeChoice::Dark,
                _ => ThemeChoice::System,
            },
            reading_size: v["reading_size"].as_u64().map_or(2, |n| n.min(4) as u32),
            pace: match s(&v, "pace") {
                Some("on_my_own") => Pace::OnMyOwn,
                _ => Pace::WithTeacher,
            },
            providers: list(&v, "providers")
                .iter()
                .filter_map(|p| {
                    Some(ProviderProfile {
                        kind: provider_kind(s(p, "kind")?)?,
                        base_url: string(p, "base_url"),
                        model: string(p, "model"),
                    })
                })
                .collect(),
            active_provider: s(&v, "active_provider").and_then(provider_kind),
            reply_limit: match v.get("reply_limit") {
                None => Some(DEFAULT_REPLY_LIMIT),
                Some(n) => n.as_u64().map(|n| n.min(u32::MAX.into()) as u32),
            },
            last_series_id: s(&v, "last_series_id").map(str::to_string),
            voice_id: s(&v, "voice_id").map(str::to_string),
            speed: v["voice_speed"].as_f64().map_or(1.0, voice_speed),
            read_aloud: v["read_aloud"].as_bool().unwrap_or(false),
            keep_listening: v["keep_listening"].as_bool().unwrap_or(true),
            interrupt: v["voice_interrupt"].as_bool().unwrap_or(true),
            intro_seen: v["voice_intro_seen"].as_bool().unwrap_or(false),
            panel_open: v["panel_open"].as_bool().unwrap_or(true),
            panel_width: v["panel_width"].as_f64().and_then(panel_width),
        }
    }

    pub fn save_settings(&self, settings: &AppSettings) -> Result<()> {
        // A key pasted into an address must not reach the settings file.
        for p in &settings.providers {
            let url = p.base_url.trim();
            if url.contains('@')
                || url.contains(char::is_whitespace)
                || url.matches("://").count() > 1
            {
                crate::providers::host_class(url)?;
            }
        }
        let before = self.settings();
        let _guard = lock(&self.inner);
        let mut v = self
            .local_file("settings.json")
            .unwrap_or_else(|_| json!({}));
        let theme = match settings.theme {
            ThemeChoice::System => "system",
            ThemeChoice::Light => "light",
            ThemeChoice::Dark => "dark",
        };
        set(&mut v, "theme", theme);
        set(&mut v, "reading_size", settings.reading_size.min(4));
        set(&mut v, "last_series_id", settings.last_series_id.clone());
        set(&mut v, "voice_id", settings.voice_id.clone());
        set(&mut v, "voice_speed", voice_speed(settings.speed));
        set(&mut v, "read_aloud", settings.read_aloud);
        set(&mut v, "keep_listening", settings.keep_listening);
        set(&mut v, "voice_interrupt", settings.interrupt);
        set(&mut v, "voice_intro_seen", settings.intro_seen);
        set(&mut v, "panel_open", settings.panel_open);
        set(
            &mut v,
            "panel_width",
            settings.panel_width.and_then(panel_width).map(num),
        );
        let pace = match settings.pace {
            Pace::WithTeacher => "with_teacher",
            Pace::OnMyOwn => "on_my_own",
        };
        set(&mut v, "pace", pace);
        // At most one profile per kind; the later one wins. Keys are never stored.
        let mut providers: Vec<&ProviderProfile> = Vec::new();
        for profile in &settings.providers {
            providers.retain(|p| p.kind != profile.kind);
            providers.push(profile);
        }
        let providers: Vec<Value> = providers
            .iter()
            .map(|p| {
                json!({
                    "kind": provider_name(p.kind),
                    "base_url": p.base_url.trim(), "model": p.model.trim(),
                })
            })
            .collect();
        set(&mut v, "providers", providers);
        set(
            &mut v,
            "active_provider",
            settings.active_provider.map(provider_name),
        );
        set(&mut v, "reply_limit", settings.reply_limit);
        self.write_local("settings.json", &v)?;
        // Failures of another server say nothing about this one.
        let profile = |s: &AppSettings| {
            s.providers
                .iter()
                .find(|p| Some(p.kind) == s.active_provider)
                .map(|p| {
                    (
                        p.kind,
                        p.base_url.trim().to_string(),
                        p.model.trim().to_string(),
                    )
                })
        };
        if profile(&before) != profile(settings) {
            self.retry_model();
        }
        Ok(())
    }

    // ------------------------------------------------------------ answering

    #[allow(clippy::too_many_arguments)]
    pub fn answer_quiz(
        &self,
        series: &str,
        lecture_id: &str,
        quiz_id: &str,
        op_id: Option<&str>,
        answer_index: u32,
        confidence: Option<Confidence>,
        reasoning: Option<&str>,
    ) -> Result<QuizResult> {
        let installed = self.installed(series)?;
        lecture_of(&installed.course, lecture_id)?;
        let reasoning = clean_text(reasoning)?;
        let attempt = (self.ids)();
        let lecture = lecture_of(&installed.course, lecture_id)?;
        let outcome = self.transact(series, &installed, |draft| {
            let outcome = draft.answer(&Answer {
                lecture_id,
                quiz_id,
                op_id,
                attempt_id: &attempt,
                answer_index,
                confidence: confidence.map(confidence_name),
                reasoning: reasoning.as_deref(),
            })?;
            if op_id.is_none() {
                finish_checks(draft, lecture, quiz_id);
            }
            Ok(outcome)
        })?;
        self.touch_presence(series, lecture_id);
        let result = quiz_result(&installed.course, outcome);
        // The answer is committed; a thread that cannot be written does not undo it.
        let _ = self.offer_opened(series, lecture_id, quiz_id, op_id, &result);
        Ok(result)
    }

    /// The first gap an answer opened that has work waiting in this lesson is offered.
    fn offer_opened(
        &self,
        series: &str,
        lecture_id: &str,
        quiz_id: &str,
        op_id: Option<&str>,
        result: &QuizResult,
    ) -> Result<()> {
        if result.opened_gaps.is_empty() {
            return Ok(());
        }
        let installed = self.installed(series)?;
        let course = &installed.course;
        let lecture = lecture_of(course, lecture_id)?;
        let data = self.snapshot(series, &installed)?;
        let state = data.state.as_ref().unwrap_or(&Value::Null);
        let page = match op_id {
            Some(id) => list(data.overlays.get(lecture_id).unwrap_or(&Value::Null), "ops")
                .iter()
                .find(|o| s(o, "op_id") == Some(id))
                .map(|o| crate::views::stop_id(lecture, &o["anchor"])),
            None => lecture
                .segments
                .iter()
                .find(|seg| strs(&seg.content, "quiz_ids").iter().any(|q| q == quiz_id))
                .map(|seg| seg.segment_id.clone()),
        };
        let Some(page) = page else {
            return Ok(());
        };
        for concept in &result.opened_gaps {
            let target = entries(state, "gaps")
                .filter(|(_, g)| s(g, "concept_id") == Some(concept))
                .filter_map(|(_, g)| self.gap_view(course, &data, g))
                .find_map(|g| g.target.filter(|t| t.lecture_id == lecture_id));
            let named = crate::views::concept_ref(course, concept);
            if let (Some(target), Some(named)) = (target, named) {
                return self.offer_review(series, lecture_id, &page, &target.stop_id, &named);
            }
        }
        Ok(())
    }

    pub fn answer_due_card(
        &self,
        series: &str,
        card_id: &str,
        answer_index: u32,
        confidence: Option<Confidence>,
    ) -> Result<QuizResult> {
        let installed = self.installed(series)?;
        let attempt = (self.ids)();
        let outcome = self.transact(series, &installed, |draft| {
            let card = draft.state["fsrs_cards"][card_id].clone();
            let quiz_id = s(&card, "quiz_id")
                .ok_or_else(|| err(ErrorKind::NotFound, "unknown card"))?
                .to_string();
            let lecture = crate::views::card_lecture(draft.course, &card)
                .ok_or_else(|| err(ErrorKind::NotFound, "unknown card"))?;
            draft.answer(&Answer {
                lecture_id: &lecture,
                quiz_id: &quiz_id,
                op_id: None,
                attempt_id: &attempt,
                answer_index,
                confidence: confidence.map(confidence_name),
                reasoning: None,
            })
        })?;
        Ok(quiz_result(&installed.course, outcome))
    }

    // ------------------------------------------------------------ asking

    pub fn ask(&self, request: &AskRequest) -> Result<AskResult> {
        self.check_page(
            &request.series_id,
            &request.lecture_id,
            request.page_id.as_deref(),
        )?;
        let (question_id, text) = self.record_question(request, None)?;
        let result = self.ask_result(
            &request.series_id,
            &*self.installed(&request.series_id)?,
            &question_id,
        )?;
        self.record_exchange(
            &request.series_id,
            &request.lecture_id,
            request.page_id.as_deref().or(request.segment_id.as_deref()),
            "question",
            &text,
            &result,
        )?;
        Ok(result)
    }

    /// A conversation page is one of the lecture's segments or a review stop's id.
    pub(crate) fn check_page(&self, series: &str, lecture: &str, page: Option<&str>) -> Result<()> {
        let Some(page) = page else {
            return Ok(());
        };
        let installed = self.installed(series)?;
        let lecture = lecture_of(&installed.course, lecture)?;
        if page != "start" && page != "end" && !page.contains(':') {
            segment_of(lecture, page)?;
        }
        Ok(())
    }

    /// R9.7: "What is <concept>?", classified and planned like any question.
    pub fn lost_on(
        &self,
        request_id: &str,
        series: &str,
        lecture_id: &str,
        segment_id: &str,
        concept_id: &str,
        page_id: Option<&str>,
    ) -> Result<AskResult> {
        self.check_page(series, lecture_id, page_id)?;
        let installed = self.installed(series)?;
        let title = installed
            .course
            .graph
            .get(concept_id)
            .ok_or_else(|| err(ErrorKind::NotFound, "unknown concept"))?
            .title
            .clone();
        let request = AskRequest {
            request_id: request_id.to_string(),
            series_id: series.to_string(),
            lecture_id: lecture_id.to_string(),
            segment_id: Some(segment_id.to_string()),
            media_id: None,
            media_time_s: None,
            question_text: format!("What is {title}?"),
            page_id: page_id.map(str::to_string),
        };
        let (question_id, _) = self.record_question(&request, Some(concept_id))?;
        let result = self.ask_result(series, &installed, &question_id)?;
        self.record_exchange(
            series,
            lecture_id,
            Some(page_id.unwrap_or(segment_id)),
            "lost_me",
            &title,
            &result,
        )?;
        Ok(result)
    }

    /// Records one question, once per request id. `lost_on` names the concept; otherwise
    /// it is detected from the text. Returns the question id and the cleaned text.
    fn record_question(
        &self,
        request: &AskRequest,
        lost_on: Option<&str>,
    ) -> Result<(String, String)> {
        let series = request.series_id.as_str();
        let installed = self.installed(series)?;
        let course = &installed.course;
        let lecture_id = request.lecture_id.as_str();
        let lecture = lecture_of(course, lecture_id)?;
        if !is_uuid(&request.request_id) {
            return Err(invalid("invalid request id"));
        }
        let key = request.request_id.to_ascii_lowercase();
        let text = clean_question(&request.question_text)?;
        let mut pin = json!({ "segment_id": null });
        if let Some(id) = &request.segment_id {
            segment_of(lecture, id)?;
            set(&mut pin, "segment_id", id.clone());
        }
        if let Some(id) = &request.media_id {
            if lecture.media(id).is_none() {
                return Err(err(ErrorKind::NotFound, "unknown media"));
            }
            set(&mut pin, "media_id", id.clone());
        }
        if let Some(t) = request.media_time_s {
            if !(0.0..=86400.0).contains(&t) {
                return Err(invalid("invalid media time"));
            }
            set(
                &mut pin,
                "media_time_s",
                num((t * 10.0 + 0.5).floor() / 10.0),
            );
            set(&mut pin, "time_kind", "playhead");
        }
        let hash = sha(&json!([lecture_id, text, pin]).to_string(), 16);

        let question_id = self.transact(series, &installed, |draft| {
            let retired = &draft.state["request_tombstones"][&key];
            if retired.is_object() {
                return Err(invalid(if s(retired, "request_hash") == Some(&hash) {
                    "this request has expired"
                } else {
                    "request id was used for another question"
                }));
            }
            if let Some(prior) = s(&draft.state["requests"], &key) {
                let q = &draft.state["questions"][prior];
                if s(q, "request_hash") != Some(&hash) {
                    return Err(invalid("request id was used for another question"));
                }
                if s(q, "status") == Some("expired") {
                    return Err(invalid("this request has expired"));
                }
                return Ok(prior.to_string());
            }
            let id = format!(
                "Q-{}-{}",
                crate::util::time36(draft.now_ms),
                sha(&format!("{series}|{key}"), 8)
            );
            let segment = request
                .segment_id
                .as_deref()
                .and_then(|id| lecture.segment(id));
            let objective = segment
                .and_then(|s| s.objective_ids.first())
                .or_else(|| lecture.objectives.first().map(|o| &o.0))
                .and_then(|id| lecture.objectives.iter().find(|o| &o.0 == id))
                .map(|(id, text)| json!({ "objective_id": id, "text": text }));
            let context = json!({
                "lecture_id": lecture_id, "segment_id": pin["segment_id"],
                "media_id": pin["media_id"], "media_time_s": pin["media_time_s"],
            });
            let mut question = json!({
                "question_id": id, "kind": "question", "series_id": series,
                "request_id": key, "request_hash": hash, "lecture_id": lecture_id,
                "context": context, "pin": pin, "question_text": text, "agent": "",
                "objective": objective, "asked_at": draft.now(), "status": "pending_tutor",
                "local": null, "tutor": null, "evidence": null, "gap_id": null, "op_refs": [],
                "proposal_sig": null, "proposal_errors": null,
            });
            let mastery = |c: &str| reducer::evidence_mastery(&draft.state, c);
            let segment_id = request.segment_id.as_deref();
            let analysis = match lost_on {
                Some(concept) => engine::analyze_chosen(
                    draft.course,
                    lecture_id,
                    segment_id,
                    concept,
                    "definitional",
                    &mastery,
                ),
                None => engine::analyze(draft.course, lecture_id, segment_id, &text, &mastery),
            };
            if lost_on.is_some() {
                set(&mut question, "origin", "lost_me");
            }
            draft.ask(question, &analysis);
            Ok(id)
        })?;
        self.touch_presence(series, lecture_id);
        Ok((question_id, text))
    }

    pub fn choose_concept(
        &self,
        series: &str,
        question_id: &str,
        concept_id: &str,
        page_id: Option<&str>,
    ) -> Result<AskResult> {
        let installed = self.installed(series)?;
        if let Some(page) = page_id {
            let data = self.snapshot(series, &installed)?;
            let state = data.state.as_ref().unwrap_or(&Value::Null);
            let lecture = string(&state["questions"][question_id], "lecture_id");
            self.check_page(series, &lecture, Some(page))?;
        }
        let before = self.ask_result(series, &installed, question_id).ok();
        let changed = self.apply_concept(series, &installed, question_id, concept_id, true)?;
        let mut result = self.ask_result(series, &installed, question_id)?;
        if changed {
            let data = self.snapshot(series, &installed)?;
            let state = data.state.as_ref().unwrap_or(&Value::Null);
            let lecture = string(&state["questions"][question_id], "lecture_id");
            let added = crate::views::new_minutes(&result.added, &lecture, before.as_ref());
            result.added_min = Some(added);
            self.record_choice(series, &installed, &result, concept_id, page_id)?;
        }
        Ok(result)
    }

    /// R9.6 without writing the conversation. `false` when nothing changed: the concept was
    /// already chosen, or a suggestion (`by_learner` false) came after the learner's own pick.
    pub(crate) fn apply_concept(
        &self,
        series: &str,
        installed: &Installed,
        question_id: &str,
        concept_id: &str,
        by_learner: bool,
    ) -> Result<bool> {
        if !installed.course.graph.has(concept_id) {
            return Err(err(ErrorKind::NotFound, "unknown concept"));
        }
        let mut changed = false;
        self.transact(series, installed, |draft| {
            let q = &draft.state["questions"][question_id];
            if s(q, "kind") != Some("question") {
                return Err(err(ErrorKind::NotFound, "unknown question"));
            }
            let lecture = string(q, "lecture_id");
            lecture_of(draft.course, &lecture)?;
            let picked = q["chosen_by_learner"] == json!(true) || s(q, "origin") == Some("lost_me");
            if !by_learner && picked {
                return Ok(());
            }
            let unmarked = by_learner && q["chosen_by_learner"] != json!(true);
            let chosen = s(&q["local"]["record"], "concept_id") == Some(concept_id)
                && q["local"]["clear"] == json!(true);
            if !chosen {
                draft.choose_concept(question_id, concept_id);
                draft.touch();
                changed = true;
            }
            if unmarked {
                draft.state["questions"][question_id]["chosen_by_learner"] = json!(true);
                draft.touch();
            }
            Ok(())
        })?;
        Ok(changed)
    }

    // ------------------------------------------------------------ overlays

    fn op_actions(
        &self,
        series: &str,
        lecture_id: &str,
        op_ids: &[String],
        action: OpAction,
    ) -> Result<()> {
        let installed = self.installed(series)?;
        lecture_of(&installed.course, lecture_id)?;
        self.transact(series, &installed, |draft| {
            for op_id in op_ids {
                let status = draft
                    .find_op(lecture_id, op_id)
                    .map(|op| string(op, "status"));
                // Dismissing a whole stop skips what is already finished.
                if action == OpAction::Dismiss && status.as_deref() == Some("completed") {
                    continue;
                }
                draft.op_action(lecture_id, op_id, action)?;
            }
            Ok(())
        })
    }

    pub fn complete_op(&self, series: &str, lecture: &str, op_id: &str) -> Result<()> {
        self.op_actions(series, lecture, &[op_id.to_string()], OpAction::Complete)
    }

    pub fn dismiss_ops(&self, series: &str, lecture: &str, op_ids: &[String]) -> Result<()> {
        self.op_actions(series, lecture, op_ids, OpAction::Dismiss)
    }

    pub fn restore_op(&self, series: &str, lecture: &str, op_id: &str) -> Result<()> {
        self.op_actions(series, lecture, &[op_id.to_string()], OpAction::Restore)
    }

    pub fn dismiss_gap(&self, series: &str, gap_id: &str) -> Result<()> {
        let installed = self.installed(series)?;
        self.transact(series, &installed, |draft| draft.dismiss_gap(gap_id))
    }

    // ------------------------------------------------------------ notes

    pub fn save_note(
        &self,
        series: &str,
        lecture_id: &str,
        segment_id: &str,
        note_id: Option<&str>,
        title: &str,
        body_md: &str,
    ) -> Result<NoteView> {
        let installed = self.installed(series)?;
        segment_of(lecture_of(&installed.course, lecture_id)?, segment_id)?;
        if note_id.is_some_and(|id| !notes::is_note_id(id)) {
            return Err(invalid("invalid note id"));
        }
        let _guard = lock(&self.inner);
        notes::save(
            &self.layout.notes_file(series),
            &notes::NoteInput {
                series_id: series,
                lecture_id,
                segment_id,
                note_id,
                title,
                body_md,
            },
            self.now_ms(),
            &self.faults,
        )
    }

    pub(crate) fn raw_notes(&self, series: &str) -> Result<Vec<Value>> {
        check_series(series)?;
        let _guard = lock(&self.inner);
        notes::read(&self.layout.notes_file(series))
    }

    pub fn notes(&self, series: &str, lecture: &str) -> Result<Vec<NoteView>> {
        Ok(notes::for_lecture(&self.raw_notes(series)?, lecture))
    }

    pub fn delete_note(&self, series: &str, note_id: &str) -> Result<()> {
        check_series(series)?;
        let _guard = lock(&self.inner);
        notes::delete(&self.layout.notes_file(series), note_id, &self.faults)
    }

    // ------------------------------------------------------------ data

    pub fn export_data(&self, path: &str) -> Result<()> {
        let _guard = lock(&self.inner);
        crate::archive::export(&self.layout.root, std::path::Path::new(path))
    }

    /// Moves `learner_repo` aside under `label`, along with unfinished transactions, which
    /// belong to the tree being replaced.
    fn set_aside(&self, label: &str) -> Result<()> {
        let stamp = crate::util::base36(self.now_ms().max(0) as u64);
        let mut aside = self
            .layout
            .root
            .join(format!("learner_repo.{label}-{stamp}"));
        let mut n = 1;
        while aside.exists() {
            aside = self
                .layout
                .root
                .join(format!("learner_repo.{label}-{stamp}-{n}"));
            n += 1;
        }
        let repo = self.layout.repo();
        if repo.exists() {
            fs::rename(&repo, &aside).map_err(io)?;
        }
        for entry in fs::read_dir(self.layout.local())
            .into_iter()
            .flatten()
            .flatten()
        {
            let name = entry.file_name().to_string_lossy().into_owned();
            if name.starts_with("txn.") {
                fs::create_dir_all(&aside).map_err(io)?;
                fs::rename(entry.path(), aside.join(name)).map_err(io)?;
            }
        }
        Ok(())
    }

    pub fn import_data(&self, path: &str) -> Result<()> {
        let mut inner = lock(&self.inner);
        let staging = self.layout.root.join(".import");
        let _ = fs::remove_dir_all(&staging);
        let erased = self.erasure_record();
        let result = crate::archive::extract(std::path::Path::new(path), &staging).and_then(|()| {
            if let Some(erased) = &erased {
                self.keep_erasures(&staging, erased)
                    .map_err(|e| err(ErrorKind::Io, e.to_string()))?;
            }
            fs::write(staging.join("complete"), b"").map_err(io)?;
            self.set_aside("replaced")?;
            fs::rename(staging.join("learner_repo"), self.layout.repo()).map_err(io)
        });
        let _ = fs::remove_dir_all(&staging);
        inner.data.clear();
        // Loaded again, so the records that arrived are converted.
        inner.courses.clear();
        self.forget_converted(None);
        lock(&self.presence).clear();
        result
    }

    pub fn start_fresh(&self) -> Result<()> {
        let mut inner = lock(&self.inner);
        inner.data.clear();
        self.forget_converted(None);
        let erased = self.erasure_record();
        self.set_aside("corrupt")?;
        if let Some(erased) = erased {
            if let Err(e) = self.keep_erasures(&self.layout.root, &erased) {
                log::warn!("the erasure record was not carried over: {e}");
            }
        }
        Ok(())
    }

    /// Removes a series' progress and overlays. Notes stay.
    pub fn reset_progress(&self, series: &str) -> Result<()> {
        check_series(series)?;
        let mut inner = lock(&self.inner);
        inner.data.remove(series);
        match fs::remove_file(self.layout.txn_file(series)) {
            Err(e) if e.kind() != std::io::ErrorKind::NotFound => return Err(io(e)),
            _ => {}
        }
        remove_dir(self.layout.state_dir(series))?;
        remove_dir(self.layout.overlays_dir(series))?;
        remove_dir(self.layout.conversations_dir(series))?;
        self.forget_converted(Some(series));
        self.forget_turns(series)?;
        lock(&self.presence).retain(|(s, _), _| s != series);
        let prefix = format!("{series}:");
        let mut predictions = self.predictions();
        obj(&mut predictions).retain(|k, _| !k.starts_with(&prefix));
        self.write_local("predictions.json", &predictions)?;
        let mut ui = self
            .local_file("ui_state.json")
            .unwrap_or_else(|_| json!({}));
        obj(at(&mut ui, "scroll")).shift_remove(series);
        self.write_local("ui_state.json", &ui)
    }

    /// Cards due now that still have a question.
    pub(crate) fn due<'a>(&self, state: &'a Value) -> Vec<&'a Value> {
        fsrs::due_cards(entries(state, "fsrs_cards").map(|(_, c)| c), self.now_ms())
    }
}

fn remove_dir(path: PathBuf) -> Result<()> {
    match fs::remove_dir_all(path) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(io(e)),
        _ => Ok(()),
    }
}

/// A quiz step is done once every check it now shows has an attempt (R4.4). The answer
/// may have hidden a conditional check, so the core decides, not the page on screen.
fn finish_checks(draft: &mut Draft, lecture: &Lecture, quiz_id: &str) {
    let course = draft.course;
    for seg in &lecture.segments {
        if seg.kind != StepKind::Quiz
            || !strs(&seg.content, "quiz_ids").iter().any(|q| q == quiz_id)
        {
            continue;
        }
        let records = &reducer::progress(&draft.state, &lecture.lecture_id)["quizzes"];
        let answered = crate::views::step_quizzes(course, &draft.state, lecture, seg)
            .iter()
            .all(|q| !records[&q.quiz_id].is_null());
        if answered {
            draft.set_done(lecture, &seg.segment_id, true);
        }
    }
}

fn quiz_result(course: &Course, outcome: AnswerOutcome) -> QuizResult {
    QuizResult {
        concept: outcome
            .concept_ids
            .first()
            .and_then(|id| crate::views::concept_ref(course, id)),
        verdict: QuizVerdict {
            correct: outcome.correct,
            answer_index: outcome.answer_index,
            correct_index: outcome.correct_index,
            explanation: outcome.explanation,
            high_confidence_miss: outcome.high_confidence_miss,
        },
        closed_gaps: outcome.closed_gaps,
        opened_gaps: outcome.opened_gaps,
        next_due_at: outcome.next_due_at,
    }
}
