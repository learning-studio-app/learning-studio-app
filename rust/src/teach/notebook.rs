//! The learner's notes on the core's store (R30.11): Markdown files under
//! `learner_repo/notes/`, each tied to its place by an anchor. Older notes
//! (`notes/<series>.jsonl`, shared with the plugin) are copied here once; only deleting a
//! note takes its line out of them. An anchor line, even a removal, marks a note as copied.
//!
//! Nothing else depends on this file: other features reach the notes through
//! `note_seam.rs`, so this change can be taken out or kept on its own.

use std::collections::HashMap;

use learning_studio_core::files::MemoryFiles;
use learning_studio_core::notes::{self as store, Note};
use learning_studio_core::pages::Page;
use learning_studio_core::proto::{self, event::What, Anchor, Area, Context};
use learning_studio_core::time::timestamp;
use learning_studio_core::{anchors, topics, Files};
use serde_json::Value;

use super::highlights::{all_anchors, marked};
use super::{failed, not_found, Known};
use crate::api::types::{NoteView, PageRect};
use crate::app::{lecture_of, lock, segment_of, Core, Installed};
use crate::course::{Lecture, Segment};
use crate::error::{invalid, io, Result};
use crate::notes as legacy;
use crate::util::{iso, parse_iso, random_bytes, s, time36};

const MAX_QUOTE: usize = 200;
/// A passage of a paper is quoted in full, as its pin is.
const MAX_PASSAGE_QUOTE: usize = 1_200;
const MAX_PAGE: u32 = 100_000;
const AROUND: usize = 40;

/// A note, where it belongs and what is shown of it.
pub(crate) struct Stored {
    pub view: NoteView,
    /// The series whose lesson it is on; empty when it is on none.
    pub series: String,
    /// The topics its anchor names.
    pub topic_ids: Vec<String>,
    /// When it was written, as its header says.
    pub created: String,
    pinned: bool,
}

/// The collected strings of a step's content: what a learner reads there.
fn strings<'a>(value: &'a Value, key: &str, out: &mut Vec<(&'static str, &'a str)>) {
    match value {
        Value::String(text) => {
            let body = matches!(key, "body_md" | "notes_md" | "excerpt_md");
            let prose = key.ends_with("_md") || matches!(key, "description" | "caption");
            if body || prose {
                out.push((if body { "body" } else { "prose" }, text));
            }
        }
        Value::Array(all) => all.iter().for_each(|v| strings(v, key, out)),
        Value::Object(all) => all.iter().for_each(|(k, v)| strings(v, k, out)),
        _ => {}
    }
}

fn step_text(segment: &Segment) -> String {
    let mut found = Vec::new();
    strings(&segment.content, "", &mut found);
    found.sort_by_key(|(kind, _)| *kind != "body");
    let all = std::iter::once(segment.title.as_str()).chain(found.into_iter().map(|f| f.1));
    all.collect::<Vec<_>>().join("\n")
}

/// The words that find a step again: its first line of text, else its title, with what is
/// around them.
fn quoted(segment: &Segment) -> (String, String, String) {
    let text = step_text(segment);
    let after_title = text.get(segment.title.len()..).unwrap_or_default();
    let line = after_title
        .lines()
        .map(str::trim)
        .find(|l| l.chars().count() > 3)
        .unwrap_or(segment.title.trim());
    let quote: String = line.chars().take(MAX_QUOTE).collect();
    let at = text.find(&quote).unwrap_or_default();
    let mut before: Vec<char> = text[..at].chars().rev().take(AROUND).collect();
    before.reverse();
    let after = text[at..].chars().skip(quote.chars().count()).take(AROUND);
    (quote.clone(), before.into_iter().collect(), after.collect())
}

/// The step an anchor is on now: `None` when it can't be placed.
fn place<'a>(anchor: &Anchor, lecture: &'a Lecture, commit: &str) -> Option<&'a Segment> {
    let context = anchor.context.as_ref()?;
    let own = lecture.segment(&context.step_id);
    if anchor.source_version == commit && own.is_some() {
        return own;
    }
    let holds = |segment: &&Segment| {
        let found = anchors::find(anchor, &step_text(segment), commit);
        found != anchors::Place::Lost
    };
    // Its own step first, then wherever the words moved to.
    own.filter(holds)
        .or_else(|| lecture.segments.iter().find(holds))
}

/// Anchors are filed by what they are in: a lesson, a paper, or a series.
fn source_of(series: &str, lecture: &str) -> String {
    match lecture {
        "" => series.to_string(),
        lecture => format!("{series}.{lecture}"),
    }
}

/// The id the app's screens use: the `N-…` id inside the file's name, else the name.
fn shown_id(stem: &str) -> String {
    let own = stem.get(11..).and_then(|rest| rest.strip_prefix("n-"));
    own.map(|rest| format!("N-{rest}"))
        .filter(|id| legacy::is_note_id(id))
        .unwrap_or_else(|| stem.to_string())
}

/// A note's title and body. The title is the first heading where the header says so.
fn read_parts(page: &Page) -> (String, String) {
    let body = page.body().trim_start_matches(['\r', '\n']).trim_end();
    if page.label("titled").as_deref() == Some("yes") {
        let (first, rest) = body.split_once('\n').unwrap_or((body, ""));
        if let Some(title) = first.strip_prefix("# ") {
            let rest = rest.trim_start_matches(['\r', '\n']);
            return (title.trim().to_string(), rest.to_string());
        }
    }
    (String::new(), body.to_string())
}

/// The page with this title and body under its header, which keeps what it had.
fn with_parts(page: &Page, title: &str, body: &str, updated: &str) -> Result<Page> {
    let header = &page.text()[..page.text().len() - page.body().len()];
    let mut header = Page::parse(header);
    let titled = if title.is_empty() { "no" } else { "yes" };
    header.set_label("titled", titled).map_err(failed)?;
    header.set_label("updated", updated).map_err(failed)?;
    let heading = match title {
        "" => String::new(),
        title => format!("# {title}\n\n"),
    };
    Ok(Page::parse(format!("{}\n{heading}{body}\n", header.text())))
}

/// A new note as the core creates it, not yet written: one that is there stays.
fn fresh(
    id: &str,
    (title, body): (&str, &str),
    updated: &str,
    (at, offset): (i64, Option<i32>),
) -> Result<Note> {
    let mut scratch = MemoryFiles::default();
    let slug = id.to_lowercase();
    let mut note = store::create(&mut scratch, &slug, &[], "", at, offset).map_err(failed)?;
    note.page = with_parts(&note.page, title, body, updated)?;
    Ok(note)
}

fn lesson_anchor(
    id: &str,
    note_id: &str,
    (series, lecture, step): (&str, &str, &str),
    installed: Option<&Installed>,
    (at, offset): (i64, Option<i32>),
) -> Anchor {
    let segment = installed
        .and_then(|i| i.course.lecture(lecture))
        .and_then(|l| l.segment(step));
    let commit = installed.map_or_else(String::new, |i| i.pin.commit.clone());
    let (quote, before, after) = segment.map(quoted).unwrap_or_default();
    Anchor {
        anchor_id: format!("A-{}", id.to_lowercase()),
        context: Some(Context {
            course_id: series.to_string(),
            course_commit: commit.clone(),
            lecture_id: lecture.to_string(),
            step_id: step.to_string(),
            ..Context::default()
        }),
        source_version: commit,
        quote,
        before,
        after,
        note_id: note_id.to_string(),
        created: Some(timestamp(at)),
        utc_offset_minutes: offset,
        ..Anchor::default()
    }
}

/// One older note still to be copied.
struct Old {
    series: String,
    value: Value,
}

impl Core {
    /// Older notes of this series, and those of no course, that have no anchor yet.
    fn uncopied(&self, series: &str) -> Result<Vec<Old>> {
        let files = self.learner_files();
        let mut found = Vec::new();
        let mut names = vec![series, "standalone"];
        names.dedup();
        let mut done = None;
        for name in names {
            let path = format!("{}/{name}.jsonl", store::FOLDER);
            let Some(text) = files.read(&path).map_err(failed)? else {
                continue;
            };
            let done = match &done {
                Some(done) => done,
                None => done.insert(marked(&files)?),
            };
            let values = text
                .lines()
                .filter_map(|l| serde_json::from_str::<Value>(l).ok());
            for value in values {
                let new = s(&value, "note_id")
                    .filter(|id| legacy::is_note_id(id))
                    .is_some_and(|id| !done.contains(&format!("A-{}", id.to_lowercase())));
                if new {
                    let series = name.to_string();
                    found.push(Old { series, value });
                }
            }
        }
        Ok(found)
    }

    /// Writes an older note as Markdown with its anchor. The anchor goes last: it is the
    /// mark, so a copy cut short is finished the next time.
    fn copy(&self, old: &Old, known: Option<&Known>) -> Result<()> {
        let value = &old.value;
        let text = |key: &str| s(value, key).unwrap_or_default();
        let id = text("note_id");
        let created = parse_iso(text("created_at")).unwrap_or_default();
        let updated = match text("updated_at") {
            "" => iso(created),
            at => at.to_string(),
        };
        // UTC, so that every device writes the same file.
        let parts = (text("title"), text("body_md"));
        let mut note = fresh(id, parts, &updated, (created, None))?;
        if value["pinned"].as_bool() == Some(true) {
            note.page.set_label("pinned", "yes").map_err(failed)?;
        }
        let mut files = self.learner_files();
        if files.read(&note.path).map_err(failed)?.is_none() {
            files.write(&note.path, note.page.text()).map_err(failed)?;
        }

        let from = &value["anchor"];
        let at = |key: &str| s(from, key).unwrap_or_default();
        let installed = known.map(|k| k.installed.as_ref());
        let (source, mut anchor) = if at("kind") == "paper" {
            let anchor = Anchor {
                anchor_id: format!("A-{}", id.to_lowercase()),
                context: Some(Context {
                    paper_id: at("paper_id").to_string(),
                    page: from["page"].as_i64().unwrap_or(0) as i32,
                    ..Context::default()
                }),
                quote: at("quote").to_string(),
                note_id: note.id.clone(),
                created: Some(timestamp(created)),
                ..Anchor::default()
            };
            (at("paper_id").to_string(), anchor)
        } else {
            let place = (old.series.as_str(), at("lecture_id"), at("segment_id"));
            let anchor = lesson_anchor(id, &note.id, place, installed, (created, None));
            (source_of(&old.series, at("lecture_id")), anchor)
        };
        if let Some(known) = known {
            anchor.topic_ids = known.place_topics(at("lecture_id"), at("segment_id"));
        }
        // A paper or lesson id that can't name a file is filed with the series.
        let source = match anchors::path(&source) {
            Ok(_) => source,
            Err(_) => old.series.clone(),
        };
        anchors::put(&mut files, &source, &anchor).map_err(failed)
    }

    /// Brings older notes of a series onto the store. Costs two file reads when there is
    /// nothing to do.
    pub(crate) fn copy_notes(&self, series: &str) -> Result<()> {
        let waiting = {
            let _guard = lock(&self.inner);
            !self.uncopied(series)?.is_empty()
        };
        if !waiting {
            return Ok(());
        }
        if self.installed(series).is_ok() {
            // Inside, so that the course's topics are there to name.
            self.knowing(series, |known| {
                for old in self.uncopied(series)? {
                    let own = (old.series == series).then_some(&*known);
                    self.copy(&old, own)?;
                }
                Ok(())
            })
        } else {
            let _guard = lock(&self.inner);
            for old in self.uncopied(series)? {
                self.copy(&old, None)?;
            }
            Ok(())
        }
    }

    /// Every note on the store, placed on the course as it is now. `series` names the
    /// course whose older notes are copied first.
    pub(crate) fn notebook(&self, series: &str) -> Result<Vec<Stored>> {
        self.copy_notes(series)?;
        let (all, anchors) = {
            let _guard = lock(&self.inner);
            let files = self.learner_files();
            let all = store::list(&files).map_err(failed)?;
            (all, all_anchors(&files)?)
        };
        let anchors: HashMap<&str, &Anchor> = anchors
            .iter()
            .filter(|a| !a.note_id.is_empty())
            .map(|a| (a.note_id.as_str(), a))
            .collect();
        let mut courses = HashMap::new();
        let mut out = Vec::new();
        for note in all {
            let anchor = anchors.get(note.id.as_str()).copied();
            let context = anchor.and_then(|a| a.context.as_ref());
            let series = context.map_or("", |c| c.course_id.as_str()).to_string();
            let lecture_id = context
                .map(|c| c.lecture_id.clone())
                .filter(|l| !l.is_empty());
            let installed = courses
                .entry(series.clone())
                .or_insert_with(|| self.installed(&series).ok());
            let segment_id = match (anchor, &lecture_id, installed) {
                (Some(anchor), Some(id), Some(installed)) => installed
                    .course
                    .lecture(id)
                    .and_then(|l| place(anchor, l, &installed.pin.commit))
                    .map(|s| s.segment_id.clone()),
                _ => None,
            };
            let paper = context.filter(|c| !c.paper_id.is_empty());
            let (title, body_md) = read_parts(&note.page);
            let updated = note.page.label("updated");
            out.push(Stored {
                created: note.page.label("created").unwrap_or_default(),
                view: NoteView {
                    note_id: shown_id(&note.id),
                    place_lost: lecture_id.is_some() && segment_id.is_none(),
                    lecture_id,
                    segment_id,
                    title,
                    body_md,
                    updated_at: updated
                        .or_else(|| note.page.label("created"))
                        .unwrap_or_default(),
                    paper_id: paper.map(|c| c.paper_id.clone()),
                    quote: paper
                        .and(anchor)
                        .map(|a| a.quote.clone())
                        .filter(|q| !q.is_empty()),
                    page: paper
                        .and_then(|c| u32::try_from(c.page).ok())
                        .filter(|p| *p > 0),
                    area: paper
                        .and(anchor)
                        .and_then(|a| a.areas.first())
                        .map(|a| PageRect {
                            left: a.x,
                            top: a.y,
                            width: a.width,
                            height: a.height,
                        }),
                },
                series,
                topic_ids: anchor.map(|a| a.topic_ids.clone()).unwrap_or_default(),
                pinned: note.page.label("pinned").as_deref() == Some("yes"),
            });
        }
        Ok(out)
    }

    /// A lecture's notes, pinned first and then newest first.
    pub fn notes(&self, series: &str, lecture: &str) -> Result<Vec<NoteView>> {
        crate::app::check_series(series)?;
        let mut found: Vec<Stored> = self
            .notebook(series)?
            .into_iter()
            .filter(|n| n.series == series && n.view.lecture_id.as_deref() == Some(lecture))
            .collect();
        found.sort_by(|a, b| {
            b.pinned
                .cmp(&a.pinned)
                .then_with(|| b.view.updated_at.cmp(&a.view.updated_at))
                .then_with(|| a.view.note_id.cmp(&b.view.note_id))
        });
        Ok(found.into_iter().map(|n| n.view).collect())
    }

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
        let (title, body) = legacy::clean(title, body_md)?;
        let saved = match note_id {
            Some(id) => {
                self.edit_note(series, id, &title, &body)?;
                id.to_string()
            }
            None => self.add_note(series, lecture_id, segment_id, &title, &body)?,
        };
        let found = self.notebook(series)?.into_iter();
        found
            .map(|n| n.view)
            .find(|n| n.note_id == saved)
            .ok_or_else(|| not_found("unknown note"))
    }

    fn add_note(
        &self,
        series: &str,
        lecture_id: &str,
        segment_id: &str,
        title: &str,
        body: &str,
    ) -> Result<String> {
        self.copy_notes(series)?;
        self.knowing(series, |known| {
            let mut files = self.learner_files();
            let there = store::list(&files).map_err(failed)?;
            if there.len() >= legacy::MAX_NOTES {
                return Err(invalid("too many notes"));
            }
            let hex: String = random_bytes::<4>()
                .iter()
                .map(|b| format!("{b:02x}"))
                .collect();
            let id = format!("N-{}-{hex}", time36(known.now));
            let when = (known.now, known.offset);
            let note = fresh(&id, (title, body), &iso(known.now), when)?;
            files.write(&note.path, note.page.text()).map_err(failed)?;

            let place = (series, lecture_id, segment_id);
            let mut anchor = lesson_anchor(&id, &note.id, place, Some(&known.installed), when);
            anchor.topic_ids = known.place_topics(lecture_id, segment_id);
            let source = source_of(series, lecture_id);
            anchors::put(&mut files, &source, &anchor).map_err(failed)?;

            // A note was taken; it is never proof of skill.
            let taken = proto::NoteTaken {
                note_id: note.id,
                anchor_id: anchor.anchor_id,
            };
            let context = known.step(lecture_id, segment_id);
            let topic_ids = anchor.topic_ids;
            self.write_event(known, What::NoteTaken(taken), context, topic_ids)?;
            Ok(id)
        })
    }

    /// The learner's own change to their note. Its anchor stays where it was.
    fn edit_note(&self, series: &str, id: &str, title: &str, body: &str) -> Result<()> {
        self.copy_notes(series)?;
        let _guard = lock(&self.inner);
        let mut files = self.learner_files();
        let all = store::list(&files).map_err(failed)?;
        let note = all.into_iter().find(|n| shown_id(&n.id) == id);
        let note = note.ok_or_else(|| not_found("unknown note"))?;
        let page = with_parts(&note.page, title, body, &iso(self.now_ms()))?;
        files.write(&note.path, page.text()).map_err(failed)
    }

    pub fn delete_note(&self, series: &str, note_id: &str) -> Result<()> {
        crate::app::check_series(series)?;
        self.copy_notes(series)?;
        self.remove_note(note_id)
    }

    pub(crate) fn remove_note(&self, note_id: &str) -> Result<()> {
        let _guard = lock(&self.inner);
        // The older files first, so that the text is gone from them too.
        self.delete_older_note(note_id)?;
        let mut files = self.learner_files();
        let all = store::list(&files).map_err(failed)?;
        let Some(note) = all.into_iter().find(|n| shown_id(&n.id) == note_id) else {
            return Ok(());
        };
        for path in files.list(anchors::FOLDER).map_err(failed)? {
            let source = path
                .rsplit('/')
                .next()
                .and_then(|n| n.strip_suffix(".jsonl"))
                .unwrap_or_default();
            let text = files.read(&path).map_err(failed)?.unwrap_or_default();
            for anchor in anchors::parse(&text).items {
                if anchor.note_id == note.id {
                    anchors::remove(&mut files, source, &anchor.anchor_id).map_err(failed)?;
                }
            }
        }
        files.remove(&note.path).map_err(failed)
    }
}

/// Notes on a passage of a paper (R29.3). They belong to no course, and stay when the
/// paper is removed.
impl Core {
    /// Every paper's notes, with older ones of any installed course copied first.
    fn paper_note_book(&self) -> Result<Vec<Stored>> {
        for series in self.installed_series() {
            self.copy_notes(&series)?;
        }
        self.notebook("standalone")
    }

    /// When each of a paper's notes was written.
    pub(crate) fn paper_note_times(&self, paper_id: &str) -> Result<Vec<(NoteView, String)>> {
        let found = self.paper_note_book()?.into_iter();
        let here = found.filter(|n| n.view.paper_id.as_deref() == Some(paper_id));
        Ok(here.map(|n| (n.view, n.created)).collect())
    }

    /// A paper's notes, by page, and then pinned and newest first.
    pub fn paper_notes(&self, paper_id: &str) -> Result<Vec<NoteView>> {
        let mut found: Vec<Stored> = self
            .paper_note_book()?
            .into_iter()
            .filter(|n| n.view.paper_id.as_deref() == Some(paper_id))
            .collect();
        found.sort_by(|a, b| {
            a.view
                .page
                .cmp(&b.view.page)
                .then_with(|| b.pinned.cmp(&a.pinned))
                .then_with(|| b.view.updated_at.cmp(&a.view.updated_at))
                .then_with(|| a.view.note_id.cmp(&b.view.note_id))
        });
        Ok(found.into_iter().map(|n| n.view).collect())
    }

    /// Writes a note on a passage, or the learner's change to one: a change keeps the place
    /// it was made on, whatever `page`, `quote` and `section` say.
    #[allow(clippy::too_many_arguments)]
    pub fn save_paper_note(
        &self,
        paper_id: &str,
        note_id: Option<&str>,
        title: &str,
        body_md: &str,
        page: u32,
        quote: Option<&str>,
        section: Option<&str>,
        area: Option<PageRect>,
    ) -> Result<NoteView> {
        let (title, body) = legacy::clean(title, body_md)?;
        let saved = match note_id {
            Some(id) => {
                let there = self.paper_notes(paper_id)?;
                if !there.iter().any(|n| n.note_id == id) {
                    return Err(not_found("unknown note"));
                }
                self.edit_note("standalone", id, &title, &body)?;
                // The new words may name other ideas. A removed paper's note keeps its own.
                if self.paper(paper_id).is_ok() {
                    self.retag_paper_note(paper_id, id, &title, &body)?;
                }
                id.to_string()
            }
            None => self.add_paper_note(paper_id, (&title, &body), page, quote, section, area)?,
        };
        let found = self.paper_notes(paper_id)?.into_iter();
        found
            .into_iter()
            .find(|n| n.note_id == saved)
            .ok_or_else(|| not_found("unknown note"))
    }

    fn add_paper_note(
        &self,
        paper_id: &str,
        parts: (&str, &str),
        page: u32,
        quote: Option<&str>,
        section: Option<&str>,
        area: Option<PageRect>,
    ) -> Result<String> {
        let view = self.paper(paper_id)?;
        if !(1..=MAX_PAGE).contains(&page) {
            return Err(invalid("page out of range"));
        }
        let section = section.filter(|s| !s.is_empty());
        if section.is_some_and(|id| !view.sections.iter().any(|s| s.section_id == id)) {
            return Err(invalid("unknown section"));
        }
        let record = self.paper_record(paper_id)?;
        let quote: String = quote
            .unwrap_or_default()
            .replace('\r', "")
            .trim()
            .chars()
            .take(MAX_PASSAGE_QUOTE)
            .collect();
        anchors::path(paper_id).map_err(failed)?;
        let round = |v: f64| (v * 1e5).round() / 1e5;
        let areas: Vec<Area> = match area.map(crate::picture::inside) {
            Some(None) => return Err(invalid("that mark has no size")),
            other => other.flatten(),
        }
        .iter()
        .map(|r| Area {
            x: round(r.left),
            y: round(r.top),
            width: round(r.width),
            height: round(r.height),
            page: page as i32,
        })
        .collect();

        let write = |id_at: (i64, Option<i32>), topic_ids: &[String]| -> Result<_> {
            let (now, offset) = id_at;
            let mut files = self.learner_files();
            let there = store::list(&files).map_err(failed)?;
            if there.len() >= legacy::MAX_NOTES {
                return Err(invalid("too many notes"));
            }
            let hex: String = random_bytes::<4>()
                .iter()
                .map(|b| format!("{b:02x}"))
                .collect();
            let id = format!("N-{}-{hex}", time36(now));
            let mut note = fresh(&id, parts, &iso(now), id_at)?;
            if let Some(section) = section {
                note.page.set_label("section", section).map_err(failed)?;
            }
            files.write(&note.path, note.page.text()).map_err(failed)?;
            let context = Context {
                paper_id: paper_id.to_string(),
                page: page as i32,
                ..Context::default()
            };
            let anchor = Anchor {
                anchor_id: format!("A-{}", id.to_lowercase()),
                context: Some(context.clone()),
                source_version: s(&record, "sha256")
                    .or_else(|| s(&record, "pdf_sha256"))
                    .unwrap_or_default()
                    .to_string(),
                areas: areas.clone(),
                quote: quote.clone(),
                note_id: note.id.clone(),
                topic_ids: topic_ids.to_vec(),
                created: Some(timestamp(now)),
                utc_offset_minutes: offset,
                ..Anchor::default()
            };
            anchors::put(&mut files, paper_id, &anchor).map_err(failed)?;
            let taken = proto::NoteTaken {
                note_id: note.id,
                anchor_id: anchor.anchor_id,
            };
            Ok((id, What::NoteTaken(taken), context))
        };

        match self.note_ideas(paper_id, &[&quote, parts.0, parts.1])? {
            (Some(series), concepts) => self.knowing(&series, |known| {
                let topic_ids = known.topic_ids(&concepts);
                let (id, what, context) = write((known.now, known.offset), &topic_ids)?;
                self.write_event(known, what, context, topic_ids)?;
                Ok(id)
            }),
            (None, concepts) => {
                let _guard = lock(&self.inner);
                let topic_ids = self.filed_topics(&concepts)?;
                let at = (self.now_ms(), self.utc_offset());
                let (id, what, context) = write(at, &topic_ids)?;
                self.add_event(at, what, context, topic_ids)?;
                Ok(id)
            }
        }
    }

    /// The topics on file that `concepts` are in, for when there is no course.
    fn filed_topics(&self, concepts: &[String]) -> Result<Vec<String>> {
        let about = |t: &proto::Topic| {
            let mut named = t.concepts.iter().filter(|c| c.confirmed);
            named.any(|c| concepts.contains(&c.concept_id))
        };
        let all = topics::read(&self.learner_files()).map_err(failed)?.items;
        Ok(all.into_iter().filter(about).map(|t| t.topic_id).collect())
    }

    /// Gives a paper note's anchor the topics of its quote and words as they are now.
    fn retag_paper_note(&self, paper_id: &str, id: &str, title: &str, body: &str) -> Result<()> {
        let anchor = {
            let _guard = lock(&self.inner);
            let files = self.learner_files();
            let all = store::list(&files).map_err(failed)?;
            let note = all.into_iter().find(|n| shown_id(&n.id) == id);
            let note = note.ok_or_else(|| not_found("unknown note"))?;
            let anchors = all_anchors(&files)?;
            anchors.into_iter().find(|a| a.note_id == note.id)
        };
        let Some(mut anchor) = anchor else {
            return Ok(());
        };
        let (series, concepts) = self.note_ideas(paper_id, &[&anchor.quote, title, body])?;
        let put = |anchor: &Anchor| {
            let mut files = self.learner_files();
            anchors::put(&mut files, paper_id, anchor).map_err(failed)
        };
        match series {
            Some(series) => self.knowing(&series, |known| {
                anchor.topic_ids = known.topic_ids(&concepts);
                put(&anchor)
            }),
            None => {
                let _guard = lock(&self.inner);
                anchor.topic_ids = self.filed_topics(&concepts)?;
                put(&anchor)
            }
        }
    }

    pub fn delete_paper_note(&self, paper_id: &str, note_id: &str) -> Result<()> {
        // Another paper's note, or a lesson's, is not deleted by this call.
        let all = self.paper_note_book()?;
        let other = all
            .iter()
            .any(|n| n.view.note_id == note_id && n.view.paper_id.as_deref() != Some(paper_id));
        if other {
            return Err(not_found("unknown note"));
        }
        self.remove_note(note_id)
    }
}

impl Core {
    /// Takes a note's line out of `notes/*.jsonl`, whichever file has it.
    fn delete_older_note(&self, note_id: &str) -> Result<()> {
        let folder = self.layout.root.join(store::FOLDER);
        let entries = match std::fs::read_dir(&folder) {
            Ok(entries) => entries,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(()),
            Err(e) => return Err(io(e)),
        };
        for entry in entries {
            let entry = entry.map_err(io)?;
            let path = entry.path();
            if entry.file_type().map_err(io)?.is_file()
                && path.extension().is_some_and(|e| e == "jsonl")
            {
                legacy::delete(&path, note_id, &self.faults)?;
            }
        }
        Ok(())
    }
}

impl Known {
    /// The topics of a step; none for a place that is not in the course.
    fn place_topics(&self, lecture: &str, step: &str) -> Vec<String> {
        let segment = self.course().lecture(lecture).and_then(|l| l.segment(step));
        segment.map_or_else(Vec::new, |s| self.topic_ids(&s.concept_ids))
    }
}
