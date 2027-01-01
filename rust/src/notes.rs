//! Study notes in the plugin's record shape (`notes.mjs`), one JSON object per line.

use std::path::Path;

use serde_json::{json, Value};

use crate::api::types::{ErrorKind, NoteView};
use crate::error::{corrupt, err, invalid, io, Result};
use crate::storage::{atomic_write, Faults};
use crate::util::{iso, random_bytes, s, set, time36};

const MAX_TITLE: usize = 200;
const MAX_BODY: usize = 24_000;
const MAX_NOTES: usize = 2_000;
const MAX_FILE: usize = 32 * 1024 * 1024;

pub fn is_note_id(id: &str) -> bool {
    let mut parts = id.split('-');
    let (Some("N"), Some(time), Some(hex), None) =
        (parts.next(), parts.next(), parts.next(), parts.next())
    else {
        return false;
    };
    (6..=12).contains(&time.len())
        && time
            .bytes()
            .all(|b| b.is_ascii_digit() || b.is_ascii_lowercase())
        && hex.len() == 8
        && hex
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

fn text(raw: &str, max: usize, single_line: bool) -> Result<String> {
    let control = raw
        .chars()
        .any(|c| c.is_control() && !matches!(c, '\t' | '\n' | '\r'));
    let out = if single_line {
        raw.split_whitespace().collect::<Vec<_>>().join(" ")
    } else {
        raw.replace("\r\n", "\n")
            .replace('\r', "\n")
            .trim()
            .to_string()
    };
    if control || out.encode_utf16().count() > max {
        return Err(invalid("note text is not allowed"));
    }
    Ok(out)
}

pub fn read(path: &Path) -> Result<Vec<Value>> {
    let data = match std::fs::read_to_string(path) {
        Ok(d) => d,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(e) if e.kind() == std::io::ErrorKind::InvalidData => {
            return Err(corrupt("notes are not text"))
        }
        Err(e) => return Err(io(e)),
    };
    data.lines()
        .filter(|l| !l.trim().is_empty())
        .map(|line| {
            serde_json::from_str::<Value>(line)
                .ok()
                .filter(|n| s(n, "note_id").is_some_and(is_note_id))
                .ok_or_else(|| corrupt("notes have an unreadable line"))
        })
        .collect()
}

fn write(path: &Path, notes: &[Value], faults: &Faults) -> Result<()> {
    let data: String = notes.iter().map(|n| format!("{n}\n")).collect();
    if data.len() > MAX_FILE {
        return Err(invalid("too many notes"));
    }
    atomic_write(path, data.as_bytes(), faults).map_err(io)
}

pub fn view(n: &Value) -> NoteView {
    let anchor = &n["anchor"];
    NoteView {
        note_id: s(n, "note_id").unwrap_or_default().to_string(),
        lecture_id: s(anchor, "lecture_id").map(str::to_string),
        segment_id: s(anchor, "segment_id").map(str::to_string),
        title: s(n, "title").unwrap_or_default().to_string(),
        body_md: s(n, "body_md").unwrap_or_default().to_string(),
        updated_at: s(n, "updated_at").unwrap_or_default().to_string(),
    }
}

/// A lecture's notes, pinned first and then newest first.
pub fn for_lecture(notes: &[Value], lecture: &str) -> Vec<NoteView> {
    let mut found: Vec<&Value> = notes
        .iter()
        .filter(|n| s(&n["anchor"], "lecture_id") == Some(lecture))
        .collect();
    found.sort_by(|a, b| {
        let pinned = |n: &Value| n["pinned"].as_bool().unwrap_or(false);
        pinned(b)
            .cmp(&pinned(a))
            .then_with(|| s(b, "updated_at").cmp(&s(a, "updated_at")))
            .then_with(|| s(a, "note_id").cmp(&s(b, "note_id")))
    });
    found.into_iter().map(view).collect()
}

pub struct NoteInput<'a> {
    pub series_id: &'a str,
    pub lecture_id: &'a str,
    pub segment_id: &'a str,
    pub note_id: Option<&'a str>,
    pub title: &'a str,
    pub body_md: &'a str,
}

pub fn save(path: &Path, input: &NoteInput, now_ms: i64, faults: &Faults) -> Result<NoteView> {
    let title = text(input.title, MAX_TITLE, true)?;
    let body = text(input.body_md, MAX_BODY, false)?;
    if title.is_empty() && body.is_empty() {
        return Err(invalid("empty note"));
    }
    let mut notes = read(path)?;
    let now = iso(now_ms);
    let saved = match input.note_id {
        Some(id) => {
            let note = notes
                .iter_mut()
                .find(|n| s(n, "note_id") == Some(id))
                .ok_or_else(|| err(ErrorKind::NotFound, "unknown note"))?;
            set(note, "title", title);
            set(note, "body_md", body);
            set(note, "updated_at", now);
            note.clone()
        }
        None => {
            if notes.len() >= MAX_NOTES {
                return Err(invalid("too many notes"));
            }
            let hex: String = random_bytes::<4>()
                .iter()
                .map(|b| format!("{b:02x}"))
                .collect();
            let note = json!({
                "note_id": format!("N-{}-{hex}", time36(now_ms)),
                "scope": input.series_id,
                "author": "human",
                "title": title,
                "body_md": body,
                "tags": [],
                "pinned": false,
                "anchor": {
                    "kind": "segment",
                    "lecture_id": input.lecture_id,
                    "segment_id": input.segment_id,
                },
                "linked_proposition_ids": [],
                "linked_gap_ids": [],
                "directed_instruction": null,
                "created_at": now,
                "updated_at": now,
            });
            notes.push(note.clone());
            note
        }
    };
    write(path, &notes, faults)?;
    Ok(view(&saved))
}

pub fn delete(path: &Path, note_id: &str, faults: &Faults) -> Result<()> {
    let mut notes = read(path)?;
    let before = notes.len();
    notes.retain(|n| s(n, "note_id") != Some(note_id));
    if notes.len() == before {
        return Ok(());
    }
    write(path, &notes, faults)
}
