//! Study notes in the plugin's record shape (`notes.mjs`), one JSON object per line: how
//! notes were kept before `teach/notebook.rs`, which copies them from here. The app reads
//! these files, and writes them only to delete a note.

use std::path::Path;

use serde_json::Value;

use crate::error::{corrupt, invalid, io, Result};
use crate::storage::{atomic_write, Faults};
use crate::util::s;

const MAX_TITLE: usize = 200;
const MAX_BODY: usize = 24_000;
pub const MAX_NOTES: usize = 2_000;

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

/// Takes a note's line out. Every other line stays byte for byte, readable or not.
pub fn delete(path: &Path, note_id: &str, faults: &Faults) -> Result<()> {
    let data = match std::fs::read(path) {
        Ok(d) => d,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(()),
        Err(e) => return Err(io(e)),
    };
    let named = |line: &[u8]| {
        let value = serde_json::from_slice::<Value>(line).ok();
        value.is_some_and(|n| s(&n, "note_id") == Some(note_id))
    };
    let lines = data.split_inclusive(|&b| b == b'\n');
    let kept: Vec<u8> = lines.filter(|l| !named(l)).flatten().copied().collect();
    if kept.len() == data.len() {
        return Ok(());
    }
    atomic_write(path, &kept, faults).map_err(io)
}

/// The title on one line and the body with plain line ends, within their limits.
pub fn clean(title: &str, body_md: &str) -> Result<(String, String)> {
    let title = text(title, MAX_TITLE, true)?;
    let body = text(body_md, MAX_BODY, false)?;
    if title.is_empty() && body.is_empty() {
        return Err(invalid("empty note"));
    }
    Ok((title, body))
}
