//! The paper reader's records (R29), in the plugin's shape (`paper_reader.mjs`). A record is
//! read as JSON and only the fields a call owns are changed, so everything else is kept.

use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::{ErrorKind as IoKind, Read, Seek};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use serde_json::{json, Value};

use crate::api::types::*;
use crate::app::{lock, Core};
use crate::conversations::{self, Under};
use crate::error::{corrupt, err, invalid, io, Result};
use crate::paper_source::{self as source, problem, Arxiv, MAX_PDF_BYTES};
use crate::sources::paper_hosts;
use crate::storage::{atomic_copy, atomic_write};
use crate::util::{
    at, f, iso, list, obj, random_bytes, s, set, sha, sha256_hex, string, strs, time36,
};

mod material;

const MAX_RECORD: usize = 2 * 1024 * 1024;
const MAX_SECTIONS: usize = 200;
const MAX_PINS: usize = 200;
const MAX_QUOTE: usize = 1_200;
const MAX_RECTS: usize = 32;
const MAX_LINKS: usize = 64;
const MAX_IDS: usize = 128;
const MAX_PAGE: u32 = 100_000;

#[derive(Default)]
pub(crate) struct PaperState {
    /// Cancel flags of the adds now running.
    adds: HashMap<String, Arc<AtomicBool>>,
    /// Papers removed while the app ran, here or by sync. A screen that still has one open
    /// may read and write: that answers nothing and does nothing.
    pub(crate) deleted: HashSet<String>,
}

/// `^[a-z0-9][a-z0-9._-]{1,79}$`, without `..`.
pub fn is_paper_id(id: &str) -> bool {
    let plain = |b: u8| b.is_ascii_lowercase() || b.is_ascii_digit();
    (2..=80).contains(&id.len())
        && id.bytes().next().is_some_and(plain)
        && id.bytes().all(|b| plain(b) || b"._-".contains(&b))
        && !id.contains("..")
}

/// The plugin's `derivePaperId`.
pub fn derive_id(seed: &str, title: &str, pdf_sha256: Option<&str>) -> String {
    let lower = title.to_lowercase();
    let lower = lower.strip_suffix(".pdf").unwrap_or(&lower);
    let words: Vec<&str> = lower
        .split(|c: char| !(c.is_ascii_lowercase() || c.is_ascii_digit()))
        .filter(|w| !w.is_empty())
        .collect();
    let mut slug = words.join("-");
    slug.truncate(40);
    if slug.is_empty() {
        slug = "doc".to_string();
    }
    let seed = match pdf_sha256 {
        Some(digest) => format!("{seed}|pdf:{digest}"),
        None => seed.to_string(),
    };
    format!("paper-{slug}-{}", sha(&seed, 6))
}

/// `text` cut to `max` UTF-16 units, the length the plugin counts.
fn clip(text: &str, max: usize) -> String {
    let mut units = 0;
    text.chars()
        .take_while(|c| {
            units += c.len_utf16();
            units <= max
        })
        .collect()
}

fn one_line(text: &str, max: usize) -> String {
    let flat = text
        .chars()
        .map(|c| if c.is_control() { ' ' } else { c })
        .collect::<String>()
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    clip(&flat, max).trim_end().to_string()
}

fn pdf_url_like(url: &str) -> bool {
    let path = url
        .split(['?', '#'])
        .next()
        .unwrap_or("")
        .to_ascii_lowercase();
    path.ends_with(".pdf") || path.ends_with("/pdf")
}

/// R29.4: the plugin's test for a course resource that is a paper.
pub fn is_paper(kind: &str, arxiv_id: Option<&str>, url: Option<&str>, pdf: Option<&str>) -> bool {
    kind == "paper"
        || arxiv_id.is_some_and(|a| !a.is_empty())
        || [url, pdf].into_iter().flatten().any(|u| {
            source::arxiv(u).is_some()
                || u.split(['?', '#'])
                    .next()
                    .is_some_and(|p| p.to_ascii_lowercase().ends_with(".pdf"))
        })
}

// ---------------------------------------------------------------- files

fn unsafe_path() -> StudioError {
    err(ErrorKind::Io, "a paper's file or folder is a link")
}

/// `root/parts…`, each a real directory. `None` when it does not exist and `create` is off.
fn real_dir(root: &Path, parts: &[&str], create: bool) -> Result<Option<PathBuf>> {
    let mut dir = root.to_path_buf();
    for part in parts {
        dir.push(part);
        match fs::symlink_metadata(&dir) {
            Ok(meta) if meta.is_dir() => {}
            Ok(_) => return Err(unsafe_path()),
            Err(e) if e.kind() == IoKind::NotFound => {
                if !create {
                    return Ok(None);
                }
                match fs::create_dir(&dir) {
                    Ok(()) => private(&dir, 0o700),
                    Err(e) if e.kind() == IoKind::AlreadyExists => {}
                    Err(e) => return Err(io(e)),
                }
            }
            Err(e) => return Err(io(e)),
        }
    }
    Ok(Some(dir))
}

#[cfg(unix)]
fn private(path: &Path, mode: u32) {
    use std::os::unix::fs::PermissionsExt;
    let _ = fs::set_permissions(path, fs::Permissions::from_mode(mode));
}

#[cfg(not(unix))]
fn private(_path: &Path, _mode: u32) {}

/// The file's size when it is a plain file; `None` when there is none.
fn plain_file(path: &Path) -> Result<Option<u64>> {
    match fs::symlink_metadata(path) {
        Ok(meta) if meta.is_file() => Ok(Some(meta.len())),
        Ok(_) => Err(unsafe_path()),
        Err(e) if e.kind() == IoKind::NotFound => Ok(None),
        Err(e) => Err(io(e)),
    }
}

/// The largest PDF the learner can bring. A file is copied a piece at a time, so this is far
/// above what is downloaded (held in memory while it arrives) and what syncs: one over
/// `sync::MAX_FILE` stays on the device.
pub const MAX_OWN_PDF_BYTES: u64 = 100 * 1024 * 1024;

/// A PDF the learner chose: looked at, not held.
struct Chosen {
    path: PathBuf,
    bytes: u64,
    sha256: String,
}

/// A PDF to be kept.
enum Pdf<'a> {
    Held(&'a [u8]),
    Chosen(&'a Chosen),
}

impl Chosen {
    fn held_too_large(n: u64) -> PaperProblem {
        PaperProblem {
            bytes: Some(u32::try_from(n).unwrap_or(u32::MAX)),
            ..problem(PaperProblemKind::TooLarge)
        }
    }
}

fn chosen_pdf(path: &str) -> std::result::Result<Chosen, PaperProblem> {
    let storage = |_| problem(PaperProblemKind::Storage);
    if material::is_slides(path) {
        return Err(problem(PaperProblemKind::Slides));
    }
    // Looked at first, so that a pipe is never opened.
    if !fs::metadata(path).map_err(storage)?.is_file() {
        return Err(problem(PaperProblemKind::Storage));
    }
    let mut file = fs::File::open(path).map_err(storage)?;
    let size = file.metadata().map_err(storage)?.len();
    if size > MAX_OWN_PDF_BYTES {
        return Err(Chosen::held_too_large(size));
    }
    let mut head = Vec::new();
    (&mut file)
        .take(5)
        .read_to_end(&mut head)
        .map_err(storage)?;
    if head != b"%PDF-" {
        return Err(problem(PaperProblemKind::NotPdf));
    }
    file.rewind().map_err(storage)?;
    let mut counted = Counted {
        from: file.take(MAX_OWN_PDF_BYTES + 1),
        bytes: 0,
    };
    let sha256 = material::digest(&mut counted).map_err(storage)?;
    if counted.bytes > MAX_OWN_PDF_BYTES {
        return Err(Chosen::held_too_large(counted.bytes));
    }
    Ok(Chosen {
        path: PathBuf::from(path),
        bytes: counted.bytes,
        sha256,
    })
}

struct Counted<R> {
    from: R,
    bytes: u64,
}

impl<R: Read> Read for Counted<R> {
    fn read(&mut self, block: &mut [u8]) -> std::io::Result<usize> {
        let n = self.from.read(block)?;
        self.bytes += n as u64;
        Ok(n)
    }
}

fn write_problem(e: std::io::Error) -> PaperProblem {
    problem(if e.kind() == IoKind::StorageFull {
        PaperProblemKind::NoSpace
    } else {
        PaperProblemKind::Storage
    })
}

// ---------------------------------------------------------------- records

fn new_record(id: &str, title: &str, now: &str) -> Value {
    json!({
        "paper_id": id,
        "title": title,
        "authors": [],
        "year": null,
        "venue": null,
        "arxiv_id": null,
        "abstract_md": "",
        "pdf_url": null,
        "source_url": null,
        "pdf_local": false,
        "pdf_bytes": 0,
        "pdf_sha256": null,
        "sections": [],
        "related_papers": [],
        "concept_ids": [],
        "proposition_ids": [],
        "course_links": [],
        "reading_progress": {
            "status": "queued",
            "current_page": 1,
            "total_pages": null,
            "completed_sections": []
        },
        "probes": [],
        "created_at": now,
        "updated_at": now,
    })
}

fn status_of(record: &Value) -> ReadingStatus {
    match s(&record["reading_progress"], "status") {
        Some("reading") => ReadingStatus::Reading,
        Some("studied") => ReadingStatus::Studied,
        Some("implemented") => ReadingStatus::Implemented,
        _ => ReadingStatus::Queued,
    }
}

fn status_name(status: ReadingStatus) -> &'static str {
    match status {
        ReadingStatus::Queued => "queued",
        ReadingStatus::Reading => "reading",
        ReadingStatus::Studied => "studied",
        ReadingStatus::Implemented => "implemented",
    }
}

fn page_of(v: &Value, key: &str) -> Option<u32> {
    f(v, key)
        .filter(|p| p.fract() == 0.0 && *p >= 1.0 && *p <= f64::from(MAX_PAGE))
        .map(|p| p as u32)
}

fn summary(record: &Value, size: Option<u64>) -> PaperSummary {
    let progress = &record["reading_progress"];
    let kind = material::kind_of(record);
    let pdf = size.filter(|_| kind == MaterialKind::Pdf);
    PaperSummary {
        turns: material::turns_of(record),
        kind,
        yours: material::is_yours(record),
        has_file: size.is_some(),
        paper_id: string(record, "paper_id"),
        title: string(record, "title"),
        authors: strs(record, "authors"),
        year: f(record, "year").map(|y| y as i32),
        status: status_of(record),
        current_page: page_of(progress, "current_page").unwrap_or(1),
        total_pages: page_of(progress, "total_pages"),
        has_pdf: pdf.is_some(),
        pdf_bytes: pdf.map_or(0, |n| u32::try_from(n).unwrap_or(u32::MAX)),
        updated_at: string(record, "updated_at"),
        unreadable: false,
    }
}

fn unreadable(id: &str) -> PaperSummary {
    PaperSummary {
        paper_id: id.to_string(),
        title: id.to_string(),
        authors: Vec::new(),
        year: None,
        status: ReadingStatus::Queued,
        current_page: 1,
        total_pages: None,
        has_pdf: false,
        pdf_bytes: 0,
        updated_at: String::new(),
        unreadable: true,
        kind: MaterialKind::Pdf,
        yours: false,
        has_file: false,
        turns: 0,
    }
}

fn pin_view(pin: &Value) -> Option<PaperPin> {
    Some(PaperPin {
        pin_id: s(pin, "pin_id")?.to_string(),
        page: page_of(pin, "page")?,
        quote: string(pin, "quote"),
        section: s(pin, "section").map(str::to_string),
        rects: list(pin, "rects")
            .iter()
            .take(MAX_RECTS)
            .filter_map(|r| {
                Some(PageRect {
                    left: f(r, "left")?,
                    top: f(r, "top")?,
                    width: f(r, "width")?,
                    height: f(r, "height")?,
                })
            })
            .collect(),
        created_at: string(pin, "created_at"),
    })
}

/// What a course says about a paper it cites.
struct CourseUse {
    series_id: String,
    lecture_id: Option<String>,
    segment_id: Option<String>,
    resource_id: Option<String>,
    section: Option<String>,
    concept_ids: Vec<String>,
    authors: Vec<String>,
    year: Option<i32>,
    title: String,
}

/// Where a paper is to be added from, worked out before anything is fetched.
#[derive(Default)]
struct Plan {
    id: String,
    arxiv: Option<Arxiv>,
    title: String,
    source_url: Option<String>,
    pdf_url: Option<String>,
    /// Fetch this; `pdf_url` is only recorded.
    fetch: Option<String>,
    course: Option<CourseUse>,
}

fn link_title(url: &str) -> String {
    let path = url.split('?').next().unwrap_or(url);
    let last = path.trim_end_matches('/').rsplit('/').next().unwrap_or("");
    let stem = last.strip_suffix(".pdf").unwrap_or(last);
    one_line(stem, 400)
}

/// The record's title and id for an `https` link, as the plugin derives them.
fn plan_link(text: &str) -> std::result::Result<Plan, PaperProblem> {
    let text = text.trim();
    if let Some(a) = source::arxiv(text) {
        return Ok(plan_arxiv(a));
    }
    if !text.contains("://") {
        return Err(problem(PaperProblemKind::NotAnAddress));
    }
    let url = source::public_url(text)?;
    let derived = paper_hosts::academic_pdf(&url);
    let looks = pdf_url_like(&url);
    let source_url = (!looks).then(|| url.clone());
    let pdf_url = derived.clone().or_else(|| looks.then(|| url.clone()));
    let seed = source_url.as_deref().or(pdf_url.as_deref()).unwrap_or(&url);
    Ok(Plan {
        id: derive_id(seed, "paper", None),
        title: link_title(&url),
        fetch: Some(derived.unwrap_or_else(|| url.clone())),
        source_url,
        pdf_url,
        ..Plan::default()
    })
}

fn plan_arxiv(a: Arxiv) -> Plan {
    Plan {
        id: a.paper_id.clone(),
        title: format!("arXiv:{}", a.arxiv_id),
        source_url: Some(a.abs_url.clone()),
        pdf_url: Some(a.pdf_url.clone()),
        fetch: Some(a.pdf_url.clone()),
        arxiv: Some(a),
        ..Plan::default()
    }
}

/// The plan for a course resource: arXiv when any of its links is, else its link.
fn plan_course(used: CourseUse, links: &[String]) -> Plan {
    let mut plan = match links.iter().find_map(|l| source::arxiv(l)) {
        Some(a) => plan_arxiv(a),
        None => {
            let urls: Vec<String> = links
                .iter()
                .filter_map(|l| source::public_url(l).ok())
                .collect();
            let source_url = urls.first().cloned();
            let pdf_url = urls
                .iter()
                .find(|u| pdf_url_like(u))
                .cloned()
                .or_else(|| source_url.as_deref().and_then(paper_hosts::academic_pdf));
            let seed = source_url
                .clone()
                .or_else(|| pdf_url.clone())
                .unwrap_or_else(|| {
                    format!(
                        "{}|{}|{}",
                        used.series_id,
                        used.resource_id.as_deref().unwrap_or(""),
                        used.title
                    )
                });
            Plan {
                id: derive_id(&seed, &used.title, None),
                fetch: pdf_url.clone(),
                source_url,
                pdf_url,
                ..Plan::default()
            }
        }
    };
    if !used.title.is_empty() {
        plan.title.clone_from(&used.title);
    }
    plan.course = Some(used);
    plan
}

fn merge_course(record: &mut Value, used: &CourseUse) {
    let mut link = json!({ "series_id": used.series_id });
    for (key, value) in [
        ("lecture_id", &used.lecture_id),
        ("segment_id", &used.segment_id),
        ("resource_id", &used.resource_id),
        ("recommended_section", &used.section),
    ] {
        if let Some(value) = value.as_deref().filter(|v| !v.is_empty()) {
            set(&mut link, key, value);
        }
    }
    let same = |a: &Value| {
        ["series_id", "lecture_id", "segment_id", "resource_id"]
            .iter()
            .all(|k| s(a, k).unwrap_or("") == s(&link, k).unwrap_or(""))
    };
    let links = crate::util::arr(at(record, "course_links"));
    match links.iter_mut().find(|l| same(l)) {
        Some(existing) => {
            if let Some(section) = s(&link, "recommended_section") {
                set(existing, "recommended_section", section);
            }
        }
        None => {
            if links.len() < MAX_LINKS {
                links.push(link);
            }
        }
    }
    let ids = crate::util::arr(at(record, "concept_ids"));
    for id in &used.concept_ids {
        if ids.len() < MAX_IDS && !ids.iter().any(|x| x.as_str() == Some(id)) {
            ids.push(json!(id));
        }
    }
}

impl Core {
    fn paper_record_path(&self, id: &str, create: bool) -> Result<Option<PathBuf>> {
        if !is_paper_id(id) {
            return Err(invalid("invalid paper id"));
        }
        fs::create_dir_all(&self.layout.root).map_err(io)?;
        Ok(
            real_dir(&self.layout.root, &["learner_repo", "papers", id], create)?
                .map(|d| d.join("paper.json")),
        )
    }

    /// `local/papers/<id>.<ext>`, where a record's file is kept.
    fn file_path(&self, id: &str, ext: &str, create: bool) -> Result<Option<PathBuf>> {
        if !is_paper_id(id) {
            return Err(invalid("invalid paper id"));
        }
        Ok(real_dir(&self.layout.root, &["local", "papers"], create)?
            .map(|d| d.join(format!("{id}.{ext}"))))
    }

    /// The size of the record's saved file.
    fn file_size(&self, record: &Value) -> Option<u64> {
        let id = s(record, "paper_id")?;
        let path = self.file_path(id, material::ext_of(record), false).ok()??;
        plain_file(&path)
            .ok()?
            .filter(|n| (5..=MAX_OWN_PDF_BYTES).contains(n))
    }

    fn summary_of(&self, record: &Value) -> PaperSummary {
        summary(record, self.file_size(record))
    }

    fn remove_files(&self, id: &str) -> Result<()> {
        for ext in ["pdf", "jpg", "png"] {
            if let Some(path) = self.file_path(id, ext, false)? {
                // `remove_file` takes a link itself, not what it points to.
                match fs::remove_file(path) {
                    Err(e) if e.kind() != IoKind::NotFound => return Err(io(e)),
                    _ => {}
                }
            }
        }
        Ok(())
    }

    fn read_record(&self, id: &str) -> Result<Option<Value>> {
        let Some(path) = self.paper_record_path(id, false)? else {
            return Ok(None);
        };
        let Some(size) = plain_file(&path)? else {
            return Ok(None);
        };
        if size > MAX_RECORD as u64 {
            return Err(corrupt("the paper's record is too large"));
        }
        let bytes = fs::read(&path).map_err(io)?;
        let record: Value = serde_json::from_slice(&bytes)
            .map_err(|_| corrupt("the paper's record cannot be read"))?;
        if s(&record, "paper_id") != Some(id) {
            return Err(corrupt("the paper's record is for another paper"));
        }
        Ok(Some(record))
    }

    fn record(&self, id: &str) -> Result<Value> {
        self.read_record(id)?
            .ok_or_else(|| err(ErrorKind::NotFound, "unknown paper"))
    }

    fn write_record(&self, record: &mut Value) -> Result<()> {
        set(record, "updated_at", iso(self.now_ms()));
        self.store_record(record)
    }

    /// `write_record` for what the app notes down by itself: the paper was not changed.
    fn store_record(&self, record: &Value) -> Result<()> {
        let id = string(record, "paper_id");
        // The plugin's own layout: two spaces and a final newline.
        let mut text =
            serde_json::to_string_pretty(record).map_err(|_| corrupt("unwritable record"))?;
        text.push('\n');
        if text.len() > MAX_RECORD {
            return Err(err(ErrorKind::CapReached, "the paper's record is full"));
        }
        let path = self.paper_record_path(&id, true)?.ok_or_else(unsafe_path)?;
        plain_file(&path)?;
        atomic_write(&path, text.as_bytes(), &self.faults).map_err(io)
    }

    /// Changes one record under the papers' lock.
    fn change<T>(&self, id: &str, edit: impl FnOnce(&mut Value) -> Result<(bool, T)>) -> Result<T> {
        let _guard = lock(&self.papers);
        let mut record = self.record(id)?;
        let (changed, out) = edit(&mut record)?;
        if changed {
            self.write_record(&mut record)?;
        }
        Ok(out)
    }

    /// Removed while the app ran, and not added again since.
    pub(crate) fn paper_deleted(&self, id: &str) -> bool {
        let papers = lock(&self.papers);
        papers.deleted.contains(id) && matches!(self.read_record(id), Ok(None))
    }

    /// A write that came after the paper was removed does nothing.
    fn late<T: Default>(&self, id: &str, done: Result<T>) -> Result<T> {
        match done {
            Err(e) if e.kind == ErrorKind::NotFound && self.paper_deleted(id) => Ok(T::default()),
            done => done,
        }
    }

    pub fn papers(&self) -> Result<Vec<PaperSummary>> {
        let _guard = lock(&self.papers);
        let Some(dir) = real_dir(&self.layout.root, &["learner_repo", "papers"], false)? else {
            return Ok(Vec::new());
        };
        let mut out = Vec::new();
        for entry in fs::read_dir(dir).map_err(io)?.flatten() {
            let Some(id) = entry.file_name().to_str().map(str::to_string) else {
                continue;
            };
            if !is_paper_id(&id) {
                continue;
            }
            match self.read_record(&id) {
                Ok(Some(record)) => out.push(self.summary_of(&record)),
                Ok(None) => {}
                Err(_) => out.push(unreadable(&id)),
            }
        }
        out.sort_by(|a, b| {
            (a.unreadable, &b.updated_at, &a.paper_id).cmp(&(
                b.unreadable,
                &a.updated_at,
                &b.paper_id,
            ))
        });
        Ok(out)
    }

    fn zoom_file(&self) -> PathBuf {
        self.layout.local().join("paper_zoom.json")
    }

    fn zooms(&self) -> Value {
        fs::read(self.zoom_file())
            .ok()
            .and_then(|b| serde_json::from_slice(&b).ok())
            .unwrap_or_else(|| json!({}))
    }

    fn step_number(
        &self,
        series: &str,
        lecture: Option<&str>,
        segment: Option<&str>,
    ) -> Option<u32> {
        let installed = self.installed(series).ok()?;
        installed.course.lecture(lecture?)?.segment_number(segment?)
    }

    pub fn paper(&self, id: &str) -> Result<PaperView> {
        let (record, file, zoom) = {
            let _guard = lock(&self.papers);
            let record = self.record(id)?;
            let file = match self.file_size(&record) {
                Some(size) => self
                    .file_path(id, material::ext_of(&record), false)?
                    .map(|p| (p, size)),
                None => None,
            };
            (record, file, f(&self.zooms(), id))
        };
        let text = |key: &str| {
            s(&record, key)
                .filter(|v| !v.is_empty())
                .map(str::to_string)
        };
        let link = |key: &str| text(key).and_then(|u| source::public_url(&u).ok());
        let done = strs(&record["reading_progress"], "completed_sections");
        let sections = list(&record, "sections")
            .iter()
            .take(MAX_SECTIONS)
            .filter_map(|x| {
                let section_id = s(x, "section_id")?.to_string();
                Some(PaperSection {
                    title: string(x, "title"),
                    page: page_of(x, "page"),
                    summary_md: s(x, "summary_md").map(str::to_string),
                    done: done.contains(&section_id),
                    section_id,
                })
            })
            .collect();
        let mut pins: Vec<PaperPin> = list(&record, "pins").iter().filter_map(pin_view).collect();
        pins.reverse();
        let used_in = list(&record, "course_links")
            .iter()
            .take(MAX_LINKS)
            .filter_map(|l| {
                let series_id = s(l, "series_id")?.to_string();
                let lecture_id = s(l, "lecture_id").map(str::to_string);
                let segment_id = s(l, "segment_id").map(str::to_string);
                Some(PaperUse {
                    step_number: self.step_number(
                        &series_id,
                        lecture_id.as_deref(),
                        segment_id.as_deref(),
                    ),
                    recommended_section: s(l, "recommended_section").map(str::to_string),
                    series_id,
                    lecture_id,
                    segment_id,
                })
            })
            .collect();
        let summary = summary(&record, file.as_ref().map(|(_, n)| *n));
        let path = file.map(|(p, _)| p.to_string_lossy().into_owned());
        let (pdf_path, image_path) = match summary.kind {
            MaterialKind::Pdf => (path, None),
            MaterialKind::Image => (None, path),
        };
        Ok(PaperView {
            steps: self.step_views(&record),
            image_path,
            summary,
            venue: text("venue"),
            arxiv_id: text("arxiv_id"),
            abstract_md: string(&record, "abstract_md"),
            source_url: link("source_url"),
            pdf_url: link("pdf_url"),
            pdf_path,
            zoom,
            sections,
            pins,
            used_in,
            asked_in_plugin: list(&record, "probes")
                .iter()
                .filter_map(|p| s(p, "question_text"))
                .map(str::to_string)
                .collect(),
        })
    }

    pub fn open_paper(&self, id: &str) -> Result<PaperView> {
        self.change(id, |record| {
            let queued = status_of(record) == ReadingStatus::Queued;
            if queued {
                set(at(record, "reading_progress"), "status", "reading");
            }
            Ok((queued, ()))
        })?;
        self.paper(id)
    }

    pub fn save_paper_position(
        &self,
        id: &str,
        page: u32,
        total: u32,
        zoom: Option<f64>,
    ) -> Result<()> {
        let valid = |p: u32| (1..=MAX_PAGE).contains(&p);
        if !valid(page) || !valid(total) {
            return Err(invalid("page out of range"));
        }
        if self.paper_deleted(id) {
            return Ok(());
        }
        self.change(id, |record| {
            let progress = at(record, "reading_progress");
            let moved = page_of(progress, "current_page") != Some(page)
                || page_of(progress, "total_pages") != Some(total);
            if moved {
                set(progress, "current_page", page);
                set(progress, "total_pages", total);
                if digest_present(record) {
                    set(record, "pages", total);
                }
            }
            Ok((moved, ()))
        })?;
        if let Some(zoom) = zoom.filter(|z| z.is_finite() && *z > 0.0) {
            let _guard = lock(&self.papers);
            let mut zooms = self.zooms();
            if f(&zooms, id) != Some(zoom) {
                set(&mut zooms, id, zoom);
                atomic_write(
                    &self.zoom_file(),
                    zooms.to_string().as_bytes(),
                    &self.faults,
                )
                .map_err(io)?;
            }
        }
        Ok(())
    }

    pub fn set_paper_status(&self, id: &str, status: ReadingStatus) -> Result<()> {
        let done = self.change(id, |record| {
            let changed = status_of(record) != status;
            set(
                at(record, "reading_progress"),
                "status",
                status_name(status),
            );
            Ok((changed, ()))
        });
        self.late(id, done)
    }

    pub fn save_paper_outline(&self, id: &str, entries: &[OutlineEntry]) -> Result<()> {
        if self.paper_deleted(id) {
            return Ok(());
        }
        self.change(id, |record| {
            if !list(record, "sections").is_empty() {
                return Ok((false, ()));
            }
            let sections: Vec<Value> = entries
                .iter()
                .filter(|e| (1..=MAX_PAGE).contains(&e.page))
                .filter_map(|e| {
                    let title = one_line(&e.title, 200);
                    (!title.is_empty()).then_some((title, e.page))
                })
                .take(MAX_SECTIONS)
                .enumerate()
                .map(|(i, (title, page))| {
                    json!({ "section_id": format!("sec-{}", i + 1), "title": title, "page": page })
                })
                .collect();
            let changed = !sections.is_empty();
            if changed {
                set(record, "sections", sections);
            }
            Ok((changed, ()))
        })
    }

    /// The stored record, for what is kept about a paper outside it.
    pub(crate) fn paper_record(&self, id: &str) -> Result<Value> {
        let _guard = lock(&self.papers);
        self.record(id)
    }

    /// Adds to a paper's thread, unless the paper was removed meanwhile (R29.12).
    pub(crate) fn add_to_paper_thread(
        &self,
        id: &str,
        under: Option<Under>,
        messages: &[Value],
    ) -> Result<()> {
        let _guard = lock(&self.papers);
        if self.record(id).is_err() {
            return Ok(());
        }
        conversations::add(
            &self.layout.paper_thread_file(id),
            under,
            messages,
            &self.faults,
        )
    }

    pub fn pin_passage(
        &self,
        id: &str,
        page: u32,
        quote: &str,
        rects: &[PageRect],
    ) -> Result<PaperPin> {
        if !(1..=MAX_PAGE).contains(&page) {
            return Err(invalid("page out of range"));
        }
        let quote = clip(quote.replace('\r', "").trim(), MAX_QUOTE);
        let unit = |v: f64| {
            if v.is_finite() {
                (v.clamp(0.0, 1.0) * 1e5).round() / 1e5
            } else {
                0.0
            }
        };
        let rects: Vec<Value> = rects
            .iter()
            .take(MAX_RECTS)
            .map(|r| {
                json!({
                    "left": unit(r.left), "top": unit(r.top),
                    "width": unit(r.width), "height": unit(r.height),
                })
            })
            .collect();
        let now = self.now_ms();
        let pin_id = format!(
            "PIN-{}-{:08x}",
            time36(now),
            u32::from_le_bytes(random_bytes::<4>())
        );
        let pinned = self.change(id, |record| {
            // The last section that starts at or before the page.
            let section = list(record, "sections")
                .iter()
                .filter(|x| page_of(x, "page").is_some_and(|p| p <= page))
                .max_by_key(|x| page_of(x, "page"))
                .and_then(|x| s(x, "title"))
                .map(str::to_string);
            let mut pin = json!({ "pin_id": pin_id, "page": page, "quote": quote });
            if let Some(section) = section {
                set(&mut pin, "section", section);
            }
            set(&mut pin, "rects", rects);
            set(&mut pin, "created_at", iso(now));
            let pins = crate::util::arr(at(record, "pins"));
            if pins.len() >= MAX_PINS {
                return Err(err(ErrorKind::CapReached, "this paper has 200 pins"));
            }
            let view = pin_view(&pin).ok_or_else(|| invalid("pin"))?;
            pins.push(pin);
            Ok((true, view))
        })?;
        // The pin is kept either way; a missing anchor is written the next time.
        if let Err(e) = self.copy_pins(id) {
            log::warn!("the pin has no anchor yet: {e:?}");
        }
        Ok(pinned)
    }

    pub fn remove_pin(&self, id: &str, pin_id: &str) -> Result<()> {
        if self.paper_deleted(id) {
            return Ok(());
        }
        self.remove_pin_anchor(id, pin_id)?;
        self.change(id, |record| {
            let had = list(record, "pins").len();
            if let Some(pins) = obj(record).get_mut("pins").and_then(Value::as_array_mut) {
                pins.retain(|p| s(p, "pin_id") != Some(pin_id));
            }
            Ok((list(record, "pins").len() != had, ()))
        })
    }

    pub fn remove_paper_pdf(&self, id: &str) -> Result<()> {
        if self.paper_deleted(id) {
            return Ok(());
        }
        self.change(id, |record| {
            self.remove_files(id)?;
            set(record, "sha256", Value::Null);
            set(record, "bytes", 0);
            set(record, "pdf_local", false);
            set(record, "pdf_bytes", 0);
            set(record, "pdf_sha256", Value::Null);
            Ok((true, ()))
        })
    }

    pub fn delete_paper(&self, id: &str) -> Result<()> {
        let mut papers = lock(&self.papers);
        if !is_paper_id(id) {
            return Err(invalid("invalid paper id"));
        }
        papers.deleted.insert(id.to_string());
        self.remove_files(id)?;
        // `remove_dir_all` does not follow links inside.
        if let Some(dir) = real_dir(&self.layout.root, &["learner_repo", "papers", id], false)? {
            fs::remove_dir_all(dir).map_err(io)?;
        }
        // R29.12: its conversation goes with it.
        match fs::remove_file(self.layout.paper_thread_file(id)) {
            Err(e) if e.kind() != IoKind::NotFound => return Err(io(e)),
            _ => {}
        }
        Ok(())
    }

    // ------------------------------------------------------------ adding

    pub fn cancel_paper_add(&self, add_id: &str) {
        if let Some(flag) = lock(&self.papers).adds.get(add_id) {
            flag.store(true, Ordering::SeqCst);
        }
    }

    pub fn add_paper(
        &self,
        add_id: &str,
        input: PaperInput,
        on: &mut dyn FnMut(PaperAddEvent),
    ) -> Result<()> {
        let cancelled = Arc::new(AtomicBool::new(false));
        lock(&self.papers)
            .adds
            .insert(add_id.to_string(), cancelled.clone());
        let done = self.add(input, &cancelled, on);
        lock(&self.papers).adds.remove(add_id);
        on(done.unwrap_or_else(|problem| PaperAddEvent::Failed { problem }));
        Ok(())
    }

    fn add(
        &self,
        input: PaperInput,
        cancelled: &AtomicBool,
        on: &mut dyn FnMut(PaperAddEvent),
    ) -> std::result::Result<PaperAddEvent, PaperProblem> {
        match input {
            PaperInput::Link { text } => self.add_remote(plan_link(&text)?, cancelled, on),
            PaperInput::Course {
                series_id,
                lecture_id,
                segment_id,
                paper,
            } => {
                let plan = self.course_plan(series_id, lecture_id, segment_id, paper)?;
                self.add_remote(plan, cancelled, on)
            }
            PaperInput::File { path } => self.add_file(&path),
            PaperInput::Attach { paper_id, path } => {
                let record = self.record(&paper_id).map_err(storage)?;
                if material::kind_of(&record) == MaterialKind::Image {
                    self.add_picture_again(&paper_id, &path)?;
                    return Ok(saved(paper_id, false, None));
                }
                let chosen = chosen_pdf(&path)?;
                // The learner's own file has no address to say which it was but this.
                let own = ["pdf_url", "arxiv_id", "source_url"]
                    .iter()
                    .all(|k| s(&record, k).is_none_or(str::is_empty));
                let other = material::digest_of(&record).is_some_and(|d| d != chosen.sha256);
                if own && other {
                    return Err(problem(PaperProblemKind::DifferentFile));
                }
                self.save_pdf(&paper_id, Pdf::Chosen(&chosen), None)?;
                Ok(saved(paper_id, false, None))
            }
            PaperInput::Download { paper_id } => {
                let record = self.record(&paper_id).map_err(storage)?;
                let url = s(&record, "pdf_url")
                    .map(str::to_string)
                    .or_else(|| source::arxiv(s(&record, "arxiv_id")?).map(|a| a.pdf_url))
                    .ok_or_else(|| problem(PaperProblemKind::NotAnAddress))?;
                let bytes = self.download(&url, cancelled, on)?;
                self.save_pdf(&paper_id, Pdf::Held(&bytes), Some(&url))?;
                Ok(saved(paper_id, false, None))
            }
        }
    }

    /// What the installed course knows about the resource; the shell's copy is used only
    /// for a link the course does not list as a lecture resource.
    fn course_plan(
        &self,
        series: String,
        lecture_id: Option<String>,
        segment_id: Option<String>,
        paper: PaperRef,
    ) -> std::result::Result<Plan, PaperProblem> {
        let installed = self.installed(&series).map_err(storage)?;
        let course = &installed.course;
        let lecture = lecture_id.as_deref().and_then(|l| course.lecture(l));
        let resource = paper.resource_id.as_deref().and_then(|id| {
            lecture
                .and_then(|l| l.resource(id))
                .or_else(|| course.lectures().find_map(|l| l.resource(id)))
        });
        let segment = lecture
            .zip(segment_id.as_deref())
            .and_then(|(l, id)| l.segments.iter().find(|g| g.segment_id == id));
        let links: Vec<String> = match resource {
            Some(r) => [r.arxiv_id.clone(), r.url.clone(), r.pdf_url.clone()]
                .into_iter()
                .flatten()
                .collect(),
            None => paper.url.clone().into_iter().collect(),
        };
        let section = segment
            .and_then(|g| s(&g.content, "section"))
            .map(str::to_string)
            .or(paper.section);
        let used = CourseUse {
            lecture_id: lecture.map(|l| l.lecture_id.clone()),
            segment_id: segment.map(|g| g.segment_id.clone()),
            concept_ids: segment.map_or_else(Vec::new, |g| g.concept_ids.clone()),
            resource_id: resource.map(|r| r.resource_id.clone()),
            section: section.map(|x| one_line(&x, 200)),
            authors: resource
                .and_then(|r| r.authors.as_deref())
                .map_or_else(Vec::new, |a| {
                    a.split(',')
                        .map(|n| one_line(n, 160))
                        .filter(|n| !n.is_empty())
                        .take(64)
                        .collect()
                }),
            year: resource.and_then(|r| r.year),
            title: one_line(resource.map_or(&paper.title, |r| &r.title), 400),
            series_id: series,
        };
        Ok(plan_course(used, &links))
    }

    /// The paper already saved for a course resource, by id or by its course link.
    pub(crate) fn saved_paper(
        &self,
        links: &[String],
        series: &str,
        resource_id: Option<&str>,
        title: &str,
    ) -> Option<String> {
        let used = CourseUse {
            series_id: series.to_string(),
            lecture_id: None,
            segment_id: None,
            resource_id: resource_id.map(str::to_string),
            section: None,
            concept_ids: Vec::new(),
            authors: Vec::new(),
            year: None,
            title: one_line(title, 400),
        };
        let id = plan_course(used, links).id;
        self.read_record(&id).ok().flatten().map(|_| id)
    }

    fn download(
        &self,
        url: &str,
        cancelled: &AtomicBool,
        on: &mut dyn FnMut(PaperAddEvent),
    ) -> std::result::Result<Vec<u8>, PaperProblem> {
        let short = |n: u64| u32::try_from(n).unwrap_or(u32::MAX);
        let mut told = 0;
        let got = source::fetch(
            &self.paper_source,
            url,
            MAX_PDF_BYTES,
            source::PDF_TIMEOUT,
            cancelled,
            &mut |read, of| {
                // An event per 128 KiB is plenty for a progress bar.
                if read >= told + 128 * 1024 || Some(read) == of {
                    told = read;
                    on(PaperAddEvent::Downloading {
                        received: short(read),
                        total: of.map(short),
                    });
                }
            },
        )?;
        if !got.bytes.starts_with(b"%PDF-") {
            let page = got
                .content_type
                .is_some_and(|t| t.to_ascii_lowercase().contains("html"))
                || got
                    .bytes
                    .iter()
                    .find(|b| !b.is_ascii_whitespace())
                    .is_some_and(|b| *b == b'<');
            return Err(PaperProblem {
                host: source::host_of(url),
                ..problem(if page {
                    PaperProblemKind::WebPage
                } else {
                    PaperProblemKind::NotPdf
                })
            });
        }
        Ok(got.bytes)
    }

    /// Writes the PDF, then says so in the record.
    fn save_pdf(
        &self,
        id: &str,
        pdf: Pdf,
        from: Option<&str>,
    ) -> std::result::Result<(), PaperProblem> {
        let _guard = lock(&self.papers);
        let mut record = self.record(id).map_err(storage)?;
        self.keep_pdf(id, &mut record, pdf)?;
        if let Some(url) = from {
            if s(&record, "pdf_url").is_none() {
                set(&mut record, "pdf_url", url);
            }
        }
        self.write_record(&mut record).map_err(storage)
    }

    fn write_file(
        &self,
        id: &str,
        ext: &str,
        bytes: &[u8],
    ) -> std::result::Result<(), PaperProblem> {
        let path = self
            .file_path(id, ext, true)
            .map_err(storage)?
            .ok_or_else(|| problem(PaperProblemKind::Storage))?;
        plain_file(&path).map_err(storage)?;
        atomic_write(&path, bytes, &self.faults).map_err(write_problem)?;
        private(&path, 0o600);
        Ok(())
    }

    /// Writes the PDF's file and says so in `record`, which the caller writes.
    fn keep_pdf(
        &self,
        id: &str,
        record: &mut Value,
        pdf: Pdf,
    ) -> std::result::Result<(), PaperProblem> {
        match pdf {
            Pdf::Held(bytes) => {
                self.write_file(id, "pdf", bytes)?;
                attach(record, bytes.len() as u64, &sha256_hex(bytes));
            }
            Pdf::Chosen(chosen) => {
                let path = self
                    .file_path(id, "pdf", true)
                    .map_err(storage)?
                    .ok_or_else(|| problem(PaperProblemKind::Storage))?;
                plain_file(&path).map_err(storage)?;
                let from = fs::File::open(&chosen.path).map_err(write_problem)?;
                // One byte more, so that a file that grew does not match.
                let mut from = from.take(chosen.bytes + 1);
                atomic_copy(&path, &mut from, &chosen.sha256, &self.faults)
                    .map_err(write_problem)?;
                private(&path, 0o600);
                attach(record, chosen.bytes, &chosen.sha256);
            }
        }
        Ok(())
    }

    fn add_file(&self, path: &str) -> std::result::Result<PaperAddEvent, PaperProblem> {
        let chosen = chosen_pdf(path)?;
        let digest = chosen.sha256.clone();
        let name = Path::new(path)
            .file_name()
            .and_then(|n| n.to_str())
            .map_or_else(String::new, |n| one_line(n, 200));
        let stem = match name.to_ascii_lowercase().ends_with(".pdf") {
            true => name[..name.len() - 4].trim(),
            false => name.as_str(),
        };
        let title = if stem.is_empty() {
            format!("Paper {}", &digest[..6])
        } else {
            stem.to_string()
        };
        let seed = format!("upload:{}", if name.is_empty() { "pdf" } else { &name });
        let id = derive_id(&seed, &title, Some(&digest));

        let _guard = lock(&self.papers);
        let existing = self.read_record(&id).map_err(storage)?;
        if existing
            .as_ref()
            .is_some_and(|r| self.file_size(r).is_some())
        {
            return Ok(saved(id, true, None));
        }
        let mut record = existing.unwrap_or_else(|| {
            let mut record = new_record(&id, &title, &iso(self.now_ms()));
            set(&mut record, "title_from", "file");
            record
        });
        self.keep_pdf(&id, &mut record, Pdf::Chosen(&chosen))?;
        self.write_record(&mut record).map_err(storage)?;
        Ok(saved(id, false, None))
    }

    fn add_remote(
        &self,
        plan: Plan,
        cancelled: &AtomicBool,
        on: &mut dyn FnMut(PaperAddEvent),
    ) -> std::result::Result<PaperAddEvent, PaperProblem> {
        let id = plan.id.clone();
        let (existed, has_pdf) = {
            let _guard = lock(&self.papers);
            let existing = self.read_record(&id).map_err(storage)?;
            let has_pdf = existing
                .as_ref()
                .is_some_and(|r| self.file_size(r).is_some());
            if has_pdf {
                if let (Some(mut record), Some(used)) = (existing.clone(), &plan.course) {
                    let before = record.clone();
                    merge_course(&mut record, used);
                    if record != before {
                        self.write_record(&mut record).map_err(storage)?;
                    }
                }
            }
            (existing.is_some(), has_pdf)
        };
        if has_pdf {
            return Ok(saved(id, true, None));
        }

        // Details first: without any, there is nothing to save.
        let mut details = None;
        let mut offline = None;
        if let (Some(a), false) = (&plan.arxiv, existed) {
            on(PaperAddEvent::Details);
            let got = source::fetch(
                &self.paper_source,
                &a.api_url,
                source::MAX_METADATA_BYTES,
                source::METADATA_TIMEOUT,
                cancelled,
                &mut |_, _| {},
            )
            .and_then(|reply| {
                source::parse_atom(&reply.bytes)
                    .ok_or_else(|| problem(PaperProblemKind::NoSuchArxivId))
            });
            match got {
                Ok(found) => details = Some(found),
                // The course already names the paper, so it is saved all the same.
                Err(p)
                    if plan.course.is_some()
                        && p.kind != PaperProblemKind::Cancelled
                        && p.kind != PaperProblemKind::NoSuchArxivId =>
                {
                    offline = Some(p);
                }
                Err(p) => return Err(p),
            }
        }

        let mut pdf = None;
        let mut pdf_problem = None;
        match (&plan.fetch, offline) {
            // One refusal is enough: no second request to a server that just failed.
            (_, Some(p)) => pdf_problem = Some(p),
            (Some(url), None) => match self.download(url, cancelled, on) {
                Ok(bytes) => pdf = Some(bytes),
                Err(p) => {
                    use PaperProblemKind as K;
                    let named = plan.arxiv.is_some() || plan.course.is_some() || existed;
                    let keeps = matches!(
                        p.kind,
                        K::WebPage | K::Refused | K::TooManyRedirects | K::TimedOut
                    );
                    if p.kind == K::Cancelled || !(named || keeps) {
                        return Err(p);
                    }
                    pdf_problem = Some(p);
                }
            },
            (None, None) => {}
        }
        if cancelled.load(Ordering::SeqCst) {
            return Err(problem(PaperProblemKind::Cancelled));
        }

        let _guard = lock(&self.papers);
        // Read again: the fetch may have taken a while.
        let mut record = match self.read_record(&id).map_err(storage)? {
            Some(record) => record,
            None => {
                let now = iso(self.now_ms());
                let title = if plan.title.is_empty() {
                    &id
                } else {
                    &plan.title
                };
                let mut record = new_record(&id, title, &now);
                for (key, value) in [("source_url", &plan.source_url), ("pdf_url", &plan.pdf_url)] {
                    if let Some(value) = value {
                        set(&mut record, key, value.as_str());
                    }
                }
                if let Some(a) = &plan.arxiv {
                    set(&mut record, "arxiv_id", a.arxiv_id.as_str());
                }
                if let Some(used) = &plan.course {
                    set(&mut record, "authors", used.authors.clone());
                    if let Some(year) = used.year {
                        set(&mut record, "year", year);
                    }
                }
                if let Some(found) = details {
                    set(&mut record, "title", found.title);
                    set(&mut record, "authors", found.authors);
                    set(&mut record, "abstract_md", found.abstract_md);
                    if let Some(year) = found.year {
                        set(&mut record, "year", year);
                    }
                }
                record
            }
        };
        if let Some(used) = &plan.course {
            merge_course(&mut record, used);
        }
        if let Some(bytes) = &pdf {
            self.keep_pdf(&id, &mut record, Pdf::Held(bytes))?;
            if s(&record, "pdf_url").is_none() {
                if let Some(url) = &plan.fetch {
                    set(&mut record, "pdf_url", url.as_str());
                }
            }
        }
        self.write_record(&mut record).map_err(storage)?;
        Ok(saved(id, false, pdf_problem))
    }
}

fn digest_present(record: &Value) -> bool {
    material::digest_of(record).is_some()
}

fn attach(record: &mut Value, bytes: u64, sha256: &str) {
    set(record, "kind", "pdf");
    set(record, "sha256", sha256);
    set(record, "bytes", bytes);
    set(record, "pdf_local", true);
    set(record, "pdf_bytes", bytes);
    set(record, "pdf_sha256", sha256);
}

fn saved(
    paper_id: String,
    already_saved: bool,
    pdf_problem: Option<PaperProblem>,
) -> PaperAddEvent {
    PaperAddEvent::Done {
        paper_id,
        already_saved,
        pdf_problem,
    }
}

fn storage(e: StudioError) -> PaperProblem {
    problem(match e.kind {
        ErrorKind::Invalid | ErrorKind::NotFound => PaperProblemKind::NotAnAddress,
        _ => PaperProblemKind::Storage,
    })
}
