//! The learner's own material (R32): PDFs and pictures added from a lesson's step. A record
//! is a paper's, with `kind`, `sha256`, `bytes`, `pages` and `steps`; a record without them
//! is a PDF attached to no step. A picture is kept at `local/papers/<id>.<ext>`.

use std::collections::BTreeSet;
use std::fs;
use std::io::{BufReader, Cursor, ErrorKind as IoKind, Read, Seek};
use std::path::Path;

use learning_studio_core::proto::{self, Area};
use learning_studio_core::{anchors, Files};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

use super::*;
use crate::picture::{self, Picture};
use crate::teach::all_anchors;
use crate::util::parse_iso;

const MAX_STEPS: usize = 64;

pub(super) fn kind_of(record: &Value) -> MaterialKind {
    match s(record, "kind") {
        Some("image") => MaterialKind::Image,
        _ => MaterialKind::Pdf,
    }
}

/// The ending of the record's file under `local/papers/`.
pub(super) fn ext_of(record: &Value) -> &'static str {
    match (kind_of(record), s(record, "ext")) {
        (MaterialKind::Image, Some("png")) => "png",
        (MaterialKind::Image, _) => "jpg",
        _ => "pdf",
    }
}

/// The checksum of the record's file, when it has said.
pub(super) fn digest_of(record: &Value) -> Option<&str> {
    s(record, "sha256")
        .or_else(|| s(record, "pdf_sha256"))
        .filter(|d| !d.is_empty())
}

/// The learner brought it, or attached it to a step of their lesson.
pub(super) fn is_yours(record: &Value) -> bool {
    let from_elsewhere = ["pdf_url", "arxiv_id", "source_url"]
        .iter()
        .any(|k| s(record, k).is_some_and(|v| !v.is_empty()))
        || !list(record, "course_links").is_empty();
    !from_elsewhere || !list(record, "steps").is_empty()
}

/// `(series, lecture, step)` of every step the record is attached to.
pub(super) fn steps_of(record: &Value) -> impl Iterator<Item = (&str, &str, &str)> {
    list(record, "steps")
        .iter()
        .take(MAX_STEPS)
        .filter_map(|x| Some((s(x, "course_id")?, s(x, "lecture_id")?, s(x, "step_id")?)))
}

fn step_value(step: &MaterialStep) -> Value {
    json!({
        "course_id": step.series_id,
        "lecture_id": step.lecture_id,
        "step_id": step.step_id,
    })
}

/// A title worth showing: not a file's or a program's default name.
pub(super) fn sensible_title(title: &str) -> Option<String> {
    let title = one_line(title, 400);
    let lower = title.to_lowercase();
    let file = [
        ".pdf", ".doc", ".docx", ".tex", ".dvi", ".ppt", ".pptx", ".key", ".indd", ".ps", ".qxd",
        ".jpg", ".jpeg", ".png", ".webp", ".heic",
    ];
    let start = ["untitled", "microsoft word -", "microsoft powerpoint -"];
    let whole = [
        "document",
        "title",
        "presentation",
        "powerpoint presentation",
    ];
    let coded = !title.contains(char::is_whitespace)
        && title.chars().any(|c| c == '_' || c.is_ascii_digit());
    let fine = title.chars().filter(|c| c.is_alphabetic()).count() >= 3
        && !coded
        && !title.contains('\\')
        && !title.starts_with('/')
        && !file.iter().any(|e| lower.ends_with(e))
        && !start.iter().any(|w| lower.starts_with(w))
        && !whole.contains(&lower.as_str());
    fine.then_some(title)
}

/// PowerPoint and Keynote, by the file's name.
pub(super) fn is_slides(name: &str) -> bool {
    let ext = name.rsplit_once('.').map_or("", |(_, e)| e);
    ["ppt", "pptx", "pps", "ppsx", "potx", "key", "odp"]
        .iter()
        .any(|e| ext.eq_ignore_ascii_case(e))
}

/// The same, for a file with no telling name: a zip holding a presentation.
fn holds_slides<R: Read + Seek>(source: R) -> bool {
    zip::ZipArchive::new(source).is_ok_and(|zip| {
        zip.file_names().take(10_000).any(|n| {
            n.starts_with("ppt/") || n == "Index/Presentation.iwa" || n == "Index/Slide.iwa"
        })
    })
}

pub(super) fn digest<R: Read>(source: &mut R) -> std::io::Result<String> {
    let mut hash = Sha256::new();
    let mut block = [0u8; 64 * 1024];
    loop {
        match source.read(&mut block) {
            Ok(0) => break,
            Ok(n) => hash.update(&block[..n]),
            Err(e) if e.kind() == IoKind::Interrupted => {}
            Err(e) => return Err(e),
        }
    }
    Ok(hash.finalize().iter().map(|b| format!("{b:02x}")).collect())
}

/// What was brought, once it is known to be a PDF or may be a picture.
enum Brought {
    Pdf(Vec<u8>),
    /// Copied from the file, never held whole.
    PdfFile(Chosen),
    /// Read from the file as it is decoded, never held whole.
    PictureFile(fs::File, String),
    PictureBytes(Vec<u8>, String),
}

fn failed(kind: PaperProblemKind) -> PaperProblem {
    problem(kind)
}

fn too_large(n: u64) -> PaperProblem {
    PaperProblem {
        bytes: Some(u32::try_from(n).unwrap_or(u32::MAX)),
        ..problem(PaperProblemKind::TooLarge)
    }
}

/// Looks at the first bytes and holds the file to its kind's limit.
fn brought(source: MaterialSource) -> std::result::Result<(Brought, String), PaperProblem> {
    let storage = |_: std::io::Error| failed(PaperProblemKind::Storage);
    match source {
        MaterialSource::Bytes { bytes, name } => {
            let name = one_line(&name, 200);
            if is_slides(&name) {
                return Err(failed(PaperProblemKind::Slides));
            }
            let size = bytes.len() as u64;
            if bytes.starts_with(b"%PDF-") {
                if size > MAX_OWN_PDF_BYTES {
                    return Err(too_large(size));
                }
                return Ok((Brought::Pdf(bytes), name));
            }
            if bytes.starts_with(b"PK") && holds_slides(Cursor::new(&bytes)) {
                return Err(failed(PaperProblemKind::Slides));
            }
            if size > picture::MAX_PICTURE_BYTES {
                return Err(too_large(size));
            }
            let digest = sha256_hex(&bytes);
            Ok((Brought::PictureBytes(bytes, digest), name))
        }
        MaterialSource::Path { path } => {
            let name = Path::new(&path)
                .file_name()
                .and_then(|n| n.to_str())
                .map_or_else(String::new, |n| one_line(n, 200));
            // Before it is opened: a Keynote file can be a folder.
            if is_slides(&name) {
                return Err(failed(PaperProblemKind::Slides));
            }
            // Looked at first, so that a pipe is never opened.
            if !fs::metadata(&path).map_err(storage)?.is_file() {
                return Err(failed(PaperProblemKind::Storage));
            }
            let mut file = fs::File::open(&path).map_err(storage)?;
            let size = file.metadata().map_err(storage)?.len();
            let mut head = Vec::new();
            (&mut file)
                .take(5)
                .read_to_end(&mut head)
                .map_err(storage)?;
            file.rewind().map_err(storage)?;
            if head == b"%PDF-" {
                return Ok((Brought::PdfFile(chosen_pdf(&path)?), name));
            }
            if head.starts_with(b"PK") && holds_slides(BufReader::new(&file)) {
                return Err(failed(PaperProblemKind::Slides));
            }
            if size > picture::MAX_PICTURE_BYTES {
                return Err(too_large(size));
            }
            file.rewind().map_err(storage)?;
            let digest = digest(&mut (&mut file).take(size)).map_err(storage)?;
            file.rewind().map_err(storage)?;
            Ok((Brought::PictureFile(file, digest), name))
        }
    }
}

fn stored_crop(record: &Value) -> Option<PageRect> {
    let c = record.get("crop")?;
    Some(PageRect {
        left: f(c, "left")?,
        top: f(c, "top")?,
        width: f(c, "width")?,
        height: f(c, "height")?,
    })
}

fn rect_value(r: PageRect) -> Value {
    let round = |v: f64| (v * 1e5).round() / 1e5;
    json!({
        "left": round(r.left), "top": round(r.top),
        "width": round(r.width), "height": round(r.height),
    })
}

/// `second`, a rectangle within `first`, as a rectangle of the whole.
fn within(first: PageRect, second: PageRect) -> PageRect {
    PageRect {
        left: first.left + second.left * first.width,
        top: first.top + second.top * first.height,
        width: second.width * first.width,
        height: second.height * first.height,
    }
}

fn attach_picture(record: &mut Value, kept: &Picture) {
    set(record, "kind", "image");
    set(record, "ext", kept.ext);
    set(record, "sha256", sha256_hex(&kept.bytes));
    set(record, "bytes", kept.bytes.len());
    set(record, "pages", 1);
}

/// A mark while it is numbered.
struct Found {
    rect: PageRect,
    /// When the first of what is on it was made.
    at: i64,
    ids: Vec<String>,
    pin_id: Option<String>,
    note_id: Option<String>,
}

enum Of<'a> {
    Pin(&'a String),
    Note(&'a String),
}

/// The same region, as near as the screens draw it.
fn same_place(a: &PageRect, b: &PageRect) -> bool {
    [
        a.left - b.left,
        a.top - b.top,
        a.width - b.width,
        a.height - b.height,
    ]
    .iter()
    .all(|d| d.abs() < 0.002)
}

impl Core {
    pub fn add_material(
        &self,
        source: MaterialSource,
        step: Option<MaterialStep>,
        title: Option<&str>,
        crop: Option<PageRect>,
        quarter_turns: u32,
    ) -> Result<PaperAddEvent> {
        if let Some(step) = &step {
            self.known_step(step)?;
        }
        let added = self.take_in(source, title, crop, quarter_turns % 4);
        Ok(match added {
            Ok((paper_id, already_saved)) => {
                if let Some(step) = &step {
                    self.link_material(&paper_id, step)?;
                }
                saved(paper_id, already_saved, None)
            }
            Err(problem) => PaperAddEvent::Failed { problem },
        })
    }

    /// Keeps the file, or finds the one already kept. Says which paper, and whether it was.
    fn take_in(
        &self,
        source: MaterialSource,
        title: Option<&str>,
        crop: Option<PageRect>,
        turns: u32,
    ) -> std::result::Result<(String, bool), PaperProblem> {
        let (what, name) = brought(source)?;
        let digest = match &what {
            Brought::Pdf(bytes) => sha256_hex(bytes),
            Brought::PdfFile(chosen) => chosen.sha256.clone(),
            Brought::PictureFile(_, digest) | Brought::PictureBytes(_, digest) => digest.clone(),
        };
        if let Some(id) = self.kept_already(&digest).map_err(storage)? {
            return Ok((id, true));
        }
        let stem = name
            .rsplit_once('.')
            .map_or(name.as_str(), |(s, _)| s)
            .trim();
        let given = title.and_then(sensible_title);
        let is_pdf = matches!(what, Brought::Pdf(_) | Brought::PdfFile(_));
        let kept = match what {
            pdf @ (Brought::Pdf(_) | Brought::PdfFile(_)) => Err(pdf),
            Brought::PictureFile(file, _) => {
                Ok(picture::keep(BufReader::new(file), turns, crop).map_err(failed)?)
            }
            Brought::PictureBytes(bytes, _) => {
                Ok(picture::keep(Cursor::new(bytes), turns, crop).map_err(failed)?)
            }
        };
        let (fallback, from_file) = match (is_pdf, stem.is_empty()) {
            (true, false) => (stem.to_string(), true),
            (true, true) => (format!("Paper {}", &digest[..6]), true),
            (false, _) => (
                sensible_title(stem).unwrap_or_else(|| "Photo".to_string()),
                false,
            ),
        };
        let from_file = from_file && given.is_none();
        let shown = given.unwrap_or(fallback);
        let seed = format!("upload:{}", if name.is_empty() { "file" } else { &name });
        let id = derive_id(&seed, &shown, Some(&digest));

        let _guard = lock(&self.papers);
        let existing = self.read_record(&id).map_err(storage)?;
        let mut record = existing.unwrap_or_else(|| {
            let mut record = new_record(&id, &shown, &iso(self.now_ms()));
            if from_file {
                set(&mut record, "title_from", "file");
            }
            record
        });
        match kept {
            Err(Brought::Pdf(bytes)) => self.keep_pdf(&id, &mut record, Pdf::Held(&bytes))?,
            Err(Brought::PdfFile(chosen)) => {
                self.keep_pdf(&id, &mut record, Pdf::Chosen(&chosen))?
            }
            Err(_) => return Err(failed(PaperProblemKind::Storage)),
            Ok(kept) => {
                self.write_file(&id, kept.ext, &kept.bytes)?;
                attach_picture(&mut record, &kept);
                set(&mut record, "source_sha256", digest.as_str());
                set(&mut record, "turns", turns);
                if let Some(crop) = crop.and_then(picture::inside) {
                    set(&mut record, "crop", rect_value(crop));
                }
            }
        }
        self.write_record(&mut record).map_err(storage)?;
        Ok((id, false))
    }

    /// The paper that already keeps this file on this device.
    fn kept_already(&self, digest: &str) -> Result<Option<String>> {
        for paper in self.papers()? {
            if paper.unreadable || !paper.has_file {
                continue;
            }
            let record = self.paper_record(&paper.paper_id)?;
            if digest_of(&record) == Some(digest) || s(&record, "source_sha256") == Some(digest) {
                return Ok(Some(paper.paper_id));
            }
        }
        Ok(None)
    }

    /// **Add it again** for a picture: the file first brought, or a copy of the one kept.
    pub(super) fn add_picture_again(
        &self,
        paper_id: &str,
        path: &str,
    ) -> std::result::Result<(), PaperProblem> {
        let (what, _) = brought(MaterialSource::Path {
            path: path.to_string(),
        })?;
        let different = || failed(PaperProblemKind::DifferentFile);
        let Brought::PictureFile(mut file, digest) = what else {
            return Err(different());
        };
        let record = self.paper_record(paper_id).map_err(storage)?;
        let kept = if digest_of(&record) == Some(&digest) {
            let mut bytes = Vec::new();
            (&mut file)
                .take(picture::MAX_PICTURE_BYTES)
                .read_to_end(&mut bytes)
                .map_err(|_| failed(PaperProblemKind::Storage))?;
            Picture {
                bytes,
                ext: ext_of(&record),
            }
        } else if s(&record, "source_sha256") == Some(&digest) {
            let turns = f(&record, "turns").map_or(0, |t| t as u32);
            picture::keep(BufReader::new(file), turns, stored_crop(&record)).map_err(failed)?
        } else {
            return Err(different());
        };
        let _guard = lock(&self.papers);
        let mut record = self.record(paper_id).map_err(storage)?;
        self.write_file(paper_id, kept.ext, &kept.bytes)?;
        attach_picture(&mut record, &kept);
        self.write_record(&mut record).map_err(storage)
    }

    pub fn edit_picture(
        &self,
        paper_id: &str,
        crop: Option<PageRect>,
        quarter_turns: u32,
    ) -> Result<PaperView> {
        let turns = quarter_turns % 4;
        let crop = match crop.map(picture::inside) {
            Some(None) => return Err(invalid("that crop leaves nothing")),
            other => other.flatten(),
        };
        let record = self.paper_record(paper_id)?;
        if kind_of(&record) != MaterialKind::Image {
            return Err(invalid("not a picture"));
        }
        if crop.is_some() && self.marks(paper_id, &record)? > 0 {
            return Err(invalid("a picture with marks can't be cropped"));
        }
        let path = self
            .file_path(paper_id, ext_of(&record), false)?
            .filter(|p| plain_file(p).is_ok_and(|n| n.is_some()))
            .ok_or_else(|| err(ErrorKind::NotFound, "the picture is not on this device"))?;
        let file = fs::File::open(path).map_err(io)?;
        let kept = picture::keep(BufReader::new(file), turns, crop)
            .map_err(|_| corrupt("the picture cannot be read"))?;
        self.change(paper_id, |record| {
            self.write_file(paper_id, kept.ext, &kept.bytes)
                .map_err(|_| err(ErrorKind::Io, "the picture could not be written"))?;
            attach_picture(record, &kept);
            let before = stored_crop(record).map(|c| picture::turned_rect(c, turns));
            let after = match (before, crop) {
                (Some(a), Some(b)) => Some(within(a, b)),
                (a, b) => a.or(b),
            };
            let total = f(record, "turns").map_or(0, |t| t as u32) + turns;
            set(record, "turns", total % 4);
            if let Some(after) = after {
                set(record, "crop", rect_value(after));
            }
            if let Some(pins) = obj(record).get_mut("pins").and_then(Value::as_array_mut) {
                for pin in pins {
                    let Some(view) = pin_view(pin) else { continue };
                    let rects: Vec<Value> = view
                        .rects
                        .into_iter()
                        .map(|r| rect_value(picture::turned_rect(r, turns)))
                        .collect();
                    set(pin, "rects", rects);
                }
            }
            Ok((true, ()))
        })?;
        if turns != 0 {
            self.turn_anchors(paper_id, turns)?;
        }
        self.paper(paper_id)
    }

    fn turn_anchors(&self, paper_id: &str, turns: u32) -> Result<()> {
        if anchors::path(paper_id).is_err() {
            return Ok(());
        }
        let _guard = lock(&self.inner);
        let mut files = self.learner_files();
        for mut anchor in all_anchors(&files)? {
            let here = anchor
                .context
                .as_ref()
                .is_some_and(|c| c.paper_id == paper_id);
            if !here || anchor.areas.is_empty() {
                continue;
            }
            for area in &mut anchor.areas {
                let rect = PageRect {
                    left: area.x,
                    top: area.y,
                    width: area.width,
                    height: area.height,
                };
                let r = picture::turned_rect(rect, turns);
                *area = Area {
                    x: r.left,
                    y: r.top,
                    width: r.width,
                    height: r.height,
                    page: area.page,
                };
            }
            anchors::put(&mut files, paper_id, &anchor).map_err(crate::teach::failed)?;
        }
        Ok(())
    }

    /// Pins and notes; a note on a pinned region is the same mark.
    fn marks(&self, paper_id: &str, record: &Value) -> Result<u32> {
        let pins: Vec<PaperPin> = list(record, "pins").iter().filter_map(pin_view).collect();
        let on_a_pin = |a: &PageRect| {
            pins.iter().flat_map(|p| &p.rects).any(|r| {
                [
                    r.left - a.left,
                    r.top - a.top,
                    r.width - a.width,
                    r.height - a.height,
                ]
                .iter()
                .all(|d| d.abs() < 1e-3)
            })
        };
        let notes = self.paper_notes(paper_id)?;
        let more = notes
            .iter()
            .filter(|n| !n.area.as_ref().is_some_and(on_a_pin))
            .count();
        Ok(u32::try_from(pins.len() + more).unwrap_or(u32::MAX))
    }

    /// R32.3: a picture's marks, by number. A mark is a region with a pin, a note or both.
    /// Its number is given in the order marks were made and stays with it: turning changes
    /// none, and a removed mark's is not used again. The record keeps them by pin and note.
    pub fn paper_marks(&self, paper_id: &str) -> Result<Vec<PaperMark>> {
        if kind_of(&self.paper_record(paper_id)?) != MaterialKind::Image {
            return Ok(Vec::new());
        }
        let notes = self.paper_note_times(paper_id)?;
        let _guard = lock(&self.papers);
        let mut record = self.record(paper_id)?;
        let (changed, out) = {
            let mut pins: Vec<PaperPin> =
                list(&record, "pins").iter().filter_map(pin_view).collect();
            pins.sort_by(|a, b| {
                (parse_iso(&a.created_at), &a.pin_id).cmp(&(parse_iso(&b.created_at), &b.pin_id))
            });
            let mut notes: Vec<_> = notes.clone();
            notes.sort_by(|a, b| {
                (parse_iso(&a.1), &a.0.note_id).cmp(&(parse_iso(&b.1), &b.0.note_id))
            });
            let made = pins
                .iter()
                .filter_map(|p| {
                    Some((*p.rects.first()?, p.created_at.as_str(), Of::Pin(&p.pin_id)))
                })
                .chain(
                    notes
                        .iter()
                        .filter_map(|(n, at)| Some((n.area?, at.as_str(), Of::Note(&n.note_id)))),
                );
            let mut marks: Vec<Found> = Vec::new();
            for (rect, at, of) in made {
                let at = parse_iso(at).unwrap_or_default();
                let i = match marks.iter().position(|m| same_place(&m.rect, &rect)) {
                    Some(i) => i,
                    None => {
                        marks.push(Found {
                            rect,
                            at,
                            ids: Vec::new(),
                            pin_id: None,
                            note_id: None,
                        });
                        marks.len() - 1
                    }
                };
                let mark = &mut marks[i];
                mark.at = mark.at.min(at);
                match of {
                    Of::Pin(id) => {
                        mark.ids.push(id.clone());
                        mark.pin_id.get_or_insert_with(|| id.clone());
                    }
                    Of::Note(id) => {
                        mark.ids.push(id.clone());
                        mark.note_id.get_or_insert_with(|| id.clone());
                    }
                }
            }
            marks.sort_by(|a, b| (a.at, &a.ids).cmp(&(b.at, &b.ids)));

            let kept = record["mark_numbers"]
                .as_object()
                .cloned()
                .unwrap_or_default();
            let mut numbers = kept.clone();
            let number = |v: &Value| v.as_u64().and_then(|n| u32::try_from(n).ok());
            let mut next = kept.values().filter_map(number).max().unwrap_or(0);
            let mut taken = BTreeSet::new();
            let mut out = Vec::new();
            for mark in marks {
                let had = mark
                    .ids
                    .iter()
                    .filter_map(|id| kept.get(id))
                    .filter_map(number);
                // Two devices may each have given the same number while apart.
                let n = had.filter(|n| !taken.contains(n)).min().unwrap_or_else(|| {
                    next = next.saturating_add(1);
                    next
                });
                taken.insert(n);
                for id in &mark.ids {
                    numbers.insert(id.clone(), n.into());
                }
                out.push(PaperMark {
                    number: n,
                    rect: mark.rect,
                    pin_id: mark.pin_id,
                    note_id: mark.note_id,
                });
            }
            out.sort_by_key(|m| m.number);
            let changed = numbers != kept;
            if changed {
                set(&mut record, "mark_numbers", Value::Object(numbers));
            }
            (changed, out)
        };
        if changed {
            self.store_record(&record)?;
        }
        Ok(out)
    }

    fn known_step(&self, step: &MaterialStep) -> Result<()> {
        let installed = self.installed(&step.series_id)?;
        installed
            .course
            .lecture(&step.lecture_id)
            .and_then(|l| l.segment(&step.step_id))
            .map(|_| ())
            .ok_or_else(|| invalid("unknown step"))
    }

    pub fn link_material(&self, paper_id: &str, step: &MaterialStep) -> Result<()> {
        self.known_step(step)?;
        let value = step_value(step);
        self.change(paper_id, |record| {
            if list(record, "steps").contains(&value) {
                return Ok((false, ()));
            }
            let steps = crate::util::arr(at(record, "steps"));
            if steps.len() >= MAX_STEPS {
                return Err(err(ErrorKind::CapReached, "this is on 64 steps"));
            }
            steps.push(value.clone());
            Ok((true, ()))
        })?;
        // Pins made before now get their anchors with this step's topics.
        if let Err(e) = self.copy_pins(paper_id) {
            log::warn!("a pin has no anchor yet: {e:?}");
        }
        Ok(())
    }

    pub fn unlink_material(&self, paper_id: &str, step: &MaterialStep) -> Result<()> {
        if self.paper_deleted(paper_id) {
            return Ok(());
        }
        let value = step_value(step);
        self.change(paper_id, |record| {
            let had = list(record, "steps").len();
            if let Some(steps) = obj(record).get_mut("steps").and_then(Value::as_array_mut) {
                steps.retain(|x| *x != value);
            }
            Ok((list(record, "steps").len() != had, ()))
        })
    }

    pub(super) fn step_views(&self, record: &Value) -> Vec<MaterialStep> {
        steps_of(record)
            .map(|(series, lecture, step)| MaterialStep {
                series_id: series.to_string(),
                lecture_id: lecture.to_string(),
                step_id: step.to_string(),
                step_number: self.step_number(series, Some(lecture), Some(step)),
            })
            .collect()
    }

    /// What is attached to a step, or to any step of a lecture; oldest first.
    pub fn material(
        &self,
        series: &str,
        lecture: &str,
        step: Option<&str>,
    ) -> Result<Vec<MaterialItem>> {
        let mut out = Vec::new();
        for paper in self.papers()?.into_iter().filter(|p| !p.unreadable) {
            let record = self.paper_record(&paper.paper_id)?;
            let here = steps_of(&record)
                .any(|(c, l, g)| c == series && l == lecture && step.is_none_or(|s| s == g));
            if !here {
                continue;
            }
            out.push(MaterialItem {
                marks: self.marks(&paper.paper_id, &record)?,
                added_at: string(&record, "created_at"),
                steps: self.step_views(&record),
                paper,
            });
        }
        out.sort_by(|a, b| (&a.added_at, &a.paper.paper_id).cmp(&(&b.added_at, &b.paper.paper_id)));
        Ok(out)
    }

    /// The record's concepts and those of the steps it is attached to.
    pub(crate) fn material_concepts(&self, record: &Value) -> Vec<String> {
        let mut concepts = strs(record, "concept_ids");
        for (series, lecture, step) in steps_of(record) {
            let Ok(installed) = self.installed(series) else {
                continue;
            };
            let segment = installed
                .course
                .lecture(lecture)
                .and_then(|l| l.segment(step));
            for id in segment.into_iter().flat_map(|g| &g.concept_ids) {
                if !concepts.contains(id) {
                    concepts.push(id.clone());
                }
            }
        }
        concepts
    }

    pub fn delete_material(&self, paper_id: &str) -> Result<()> {
        if !is_paper_id(paper_id) {
            return Err(invalid("invalid paper id"));
        }
        for note in self.paper_notes(paper_id)? {
            self.remove_note(&note.note_id)?;
        }
        if anchors::path(paper_id).is_ok() {
            let _guard = lock(&self.inner);
            let mut files = self.learner_files();
            let path = anchors::path(paper_id).map_err(crate::teach::failed)?;
            let text = files
                .read(&path)
                .map_err(crate::teach::failed)?
                .unwrap_or_default();
            let all: Vec<proto::Anchor> = anchors::parse(&text).items;
            for anchor in all {
                anchors::remove(&mut files, paper_id, &anchor.anchor_id)
                    .map_err(crate::teach::failed)?;
            }
        }
        self.delete_paper(paper_id)
    }

    pub fn rename_paper(&self, paper_id: &str, title: &str) -> Result<()> {
        if self.paper_deleted(paper_id) {
            return Ok(());
        }
        let title = one_line(title, 400);
        if title.is_empty() {
            return Err(invalid("a title can't be empty"));
        }
        self.change(paper_id, |record| {
            let changed = s(record, "title") != Some(&title);
            set(record, "title", title.as_str());
            obj(record).remove("title_from");
            Ok((changed, ()))
        })
    }

    pub fn offer_paper_title(&self, paper_id: &str, title: &str) -> Result<bool> {
        if self.paper_deleted(paper_id) {
            return Ok(false);
        }
        let Some(title) = sensible_title(title) else {
            return Ok(false);
        };
        self.change(paper_id, |record| {
            if s(record, "title_from") != Some("file") {
                return Ok((false, false));
            }
            set(record, "title", title.as_str());
            obj(record).remove("title_from");
            Ok((true, true))
        })
    }
}
