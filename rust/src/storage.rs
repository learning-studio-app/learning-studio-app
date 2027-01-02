//! Learner files, laid out as the plugin's learner repository, with the same write-ahead
//! commit as `storage.mjs`: the transaction record is persisted first, then the journal,
//! the overlays and finally the state.

use std::collections::{BTreeMap, HashSet};
use std::fs::{self, File, OpenOptions};
use std::io::{Read, Seek, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicI64, Ordering};

use serde_json::{json, Value};
use sha2::{Digest, Sha256};

use crate::course::{is_lecture_id, PAPERS_DIR};
use crate::error::{corrupt, io, Result};
use crate::util::{list, pretty, random_bytes, s};

#[derive(Debug, Clone)]
pub struct Layout {
    pub root: PathBuf,
}

impl Layout {
    pub fn repo(&self) -> PathBuf {
        self.root.join("learner_repo")
    }
    pub fn local(&self) -> PathBuf {
        self.root.join("local")
    }
    pub fn state_dir(&self, series: &str) -> PathBuf {
        self.repo().join("state").join(series)
    }
    pub fn state_file(&self, series: &str) -> PathBuf {
        self.state_dir(series).join("learner_state.json")
    }
    pub fn journal(&self, series: &str) -> PathBuf {
        self.state_dir(series).join("gap_journal.jsonl")
    }
    pub fn overlays_dir(&self, series: &str) -> PathBuf {
        self.repo().join("overlays").join(series)
    }
    pub fn overlay_file(&self, series: &str, lecture: &str) -> PathBuf {
        self.overlays_dir(series)
            .join(format!("{lecture}.overlay.json"))
    }
    pub fn notes_file(&self, series: &str) -> PathBuf {
        self.repo().join("notes").join(format!("{series}.jsonl"))
    }
    /// R29.12: a paper's thread. No course can be called `papers`.
    pub fn paper_thread_file(&self, paper_id: &str) -> PathBuf {
        self.conversations_dir(PAPERS_DIR)
            .join(format!("{paper_id}.jsonl"))
    }

    pub fn conversations_dir(&self, series: &str) -> PathBuf {
        self.repo().join("conversations").join(series)
    }
    pub fn conversation_file(&self, series: &str, lecture: &str) -> PathBuf {
        self.conversations_dir(series)
            .join(format!("{lecture}.jsonl"))
    }
    pub fn txn_file(&self, series: &str) -> PathBuf {
        self.local().join(format!("txn.{series}.json"))
    }
}

/// Counts write boundaries so tests can stop a commit at any one of them.
#[derive(Debug)]
pub struct Faults(AtomicI64);

impl Default for Faults {
    fn default() -> Self {
        Faults(AtomicI64::new(i64::MAX))
    }
}

impl Faults {
    /// The `n`th boundary from now (0 = the next) and every later one fail.
    pub fn crash_after(&self, n: i64) {
        self.0.store(n, Ordering::SeqCst);
    }

    pub fn disarm(&self) {
        self.crash_after(i64::MAX);
    }

    pub fn hit(&self) -> std::io::Result<()> {
        if self.0.fetch_sub(1, Ordering::SeqCst) <= 0 {
            self.0.store(0, Ordering::SeqCst);
            return Err(std::io::Error::other("injected crash"));
        }
        Ok(())
    }
}

fn sync_dir(dir: &Path) {
    // Not supported everywhere (Windows); the rename is still atomic there.
    if let Ok(d) = File::open(dir) {
        let _ = d.sync_all();
    }
}

/// Publishes a complete file: temp file in the same directory, fsync, rename.
pub fn atomic_write(path: &Path, data: &[u8], faults: &Faults) -> std::io::Result<()> {
    replace(path, faults, |file| file.write_all(data))
}

/// `atomic_write` of a file read a piece at a time. Nothing changes unless what was read has
/// the checksum `sha256`.
pub fn atomic_copy(
    path: &Path,
    from: &mut dyn Read,
    sha256: &str,
    faults: &Faults,
) -> std::io::Result<()> {
    replace(path, faults, |file| {
        let mut hash = Sha256::new();
        let mut block = vec![0u8; 64 * 1024];
        loop {
            match from.read(&mut block) {
                Ok(0) => break,
                Ok(n) => {
                    hash.update(&block[..n]);
                    file.write_all(&block[..n])?;
                }
                Err(e) if e.kind() == std::io::ErrorKind::Interrupted => {}
                Err(e) => return Err(e),
            }
        }
        let read: String = hash.finalize().iter().map(|b| format!("{b:02x}")).collect();
        if read != sha256 {
            return Err(std::io::Error::other("the file changed while it was read"));
        }
        Ok(())
    })
}

fn replace(
    path: &Path,
    faults: &Faults,
    write: impl FnOnce(&mut File) -> std::io::Result<()>,
) -> std::io::Result<()> {
    let dir = path
        .parent()
        .ok_or_else(|| std::io::Error::other("no parent directory"))?;
    fs::create_dir_all(dir)?;
    let mut name = path.file_name().unwrap_or_default().to_os_string();
    let nonce = u64::from_le_bytes(random_bytes::<8>());
    name.push(format!(".{}.{nonce:016x}.tmp", std::process::id()));
    let tmp = dir.join(name);
    faults.hit()?;
    let mut file = OpenOptions::new().write(true).create_new(true).open(&tmp)?;
    if let Err(e) = write(&mut file) {
        let _ = fs::remove_file(&tmp);
        return Err(e);
    }
    file.sync_all()?;
    drop(file);
    faults.hit()?;
    fs::rename(&tmp, path)?;
    sync_dir(dir);
    Ok(())
}

pub fn sweep_temps(dir: &Path) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        if entry.file_type().is_ok_and(|t| t.is_dir()) {
            sweep_temps(&path);
        } else if path.extension().is_some_and(|e| e == "tmp") {
            let _ = fs::remove_file(path);
        }
    }
}

/// `None` when absent. Anything that is not a readable JSON object is corrupt, never
/// treated as a new learner.
pub fn read_object(path: &Path) -> Result<Option<Value>> {
    let bytes = match fs::read(path) {
        Ok(b) => b,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(io(e)),
    };
    match serde_json::from_slice::<Value>(&bytes) {
        Ok(v) if v.is_object() => Ok(Some(v)),
        _ => Err(corrupt(format!(
            "unreadable {}",
            path.file_name().unwrap_or_default().to_string_lossy()
        ))),
    }
}

/// Event ids already in the journal. Repairs a partial last line left by a crash.
fn load_journal(path: &Path) -> Result<HashSet<String>> {
    let mut ids = HashSet::new();
    let mut file = match OpenOptions::new().read(true).write(true).open(path) {
        Ok(f) => f,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(ids),
        Err(e) => return Err(io(e)),
    };
    let mut buf = Vec::new();
    file.read_to_end(&mut buf).map_err(io)?;
    if buf.last().is_some_and(|&b| b != b'\n') {
        let start = buf.iter().rposition(|&b| b == b'\n').map_or(0, |i| i + 1);
        if serde_json::from_slice::<Value>(&buf[start..]).is_ok() {
            file.write_all(b"\n").map_err(io)?;
        } else {
            file.set_len(start as u64).map_err(io)?;
            file.seek(std::io::SeekFrom::End(0)).map_err(io)?;
            buf.truncate(start);
        }
        file.sync_all().map_err(io)?;
    }
    for line in buf.split(|&b| b == b'\n') {
        if let Ok(e) = serde_json::from_slice::<Value>(line) {
            if let Some(id) = s(&e, "event_id") {
                ids.insert(id.to_string());
            }
        }
    }
    Ok(ids)
}

fn append_journal(
    layout: &Layout,
    series: &str,
    events: &[Value],
    known: &mut HashSet<String>,
    faults: &Faults,
) -> std::io::Result<()> {
    let fresh: Vec<&Value> = events
        .iter()
        .filter(|e| s(e, "event_id").is_some_and(|id| !known.contains(id)))
        .collect();
    if fresh.is_empty() {
        return Ok(());
    }
    let text: String = fresh.iter().map(|e| format!("{e}\n")).collect();
    let path = layout.journal(series);
    fs::create_dir_all(layout.state_dir(series))?;
    let mut file = OpenOptions::new().create(true).append(true).open(path)?;
    faults.hit()?;
    // Two writes, so that a crash can leave a partial line.
    let half = text.len() / 2;
    file.write_all(&text.as_bytes()[..half])?;
    faults.hit()?;
    file.write_all(&text.as_bytes()[half..])?;
    file.sync_all()?;
    known.extend(
        fresh
            .iter()
            .filter_map(|e| s(e, "event_id").map(str::to_string)),
    );
    Ok(())
}

/// One series' learner data as read from disk.
#[derive(Debug, Clone)]
pub struct SeriesData {
    /// `None` until the first commit.
    pub state: Option<Value>,
    pub overlays: BTreeMap<String, Value>,
    /// Lecture id to the step last shown there; kept by this device, not part of the record.
    pub positions: Value,
    event_ids: HashSet<String>,
}

fn materialize(
    layout: &Layout,
    series: &str,
    record: &Value,
    known: &mut HashSet<String>,
    faults: &Faults,
) -> std::io::Result<()> {
    append_journal(layout, series, list(record, "events"), known, faults)?;
    for (lecture, overlay) in crate::util::entries(record, "overlays") {
        if is_lecture_id(lecture) {
            atomic_write(
                &layout.overlay_file(series, lecture),
                &pretty(overlay),
                faults,
            )?;
        }
    }
    // The state carries the version, so it is published last.
    if let Some(state) = record.get("state") {
        atomic_write(&layout.state_file(series), &pretty(state), faults)?;
    }
    faults.hit()?;
    fs::remove_file(layout.txn_file(series))?;
    sync_dir(&layout.local());
    Ok(())
}

/// Finishes an interrupted commit. An unreadable record is left untouched.
pub fn recover(layout: &Layout, series: &str, faults: &Faults) -> Result<()> {
    let Some(record) = read_object(&layout.txn_file(series))? else {
        return Ok(());
    };
    if record["state"]["version"].as_u64().is_none() {
        return Err(corrupt("unreadable transaction record"));
    }
    let mut known = load_journal(&layout.journal(series))?;
    materialize(layout, series, &record, &mut known, faults).map_err(io)
}

impl SeriesData {
    pub fn load(layout: &Layout, series: &str, faults: &Faults) -> Result<SeriesData> {
        recover(layout, series, faults)?;
        let state = read_object(&layout.state_file(series))?;
        let mut overlays = BTreeMap::new();
        if let Ok(entries) = fs::read_dir(layout.overlays_dir(series)) {
            for entry in entries.flatten() {
                let name = entry.file_name().to_string_lossy().into_owned();
                let Some(lecture) = name.strip_suffix(".overlay.json") else {
                    continue;
                };
                if !is_lecture_id(lecture) {
                    continue;
                }
                let Some(overlay) = read_object(&entry.path())? else {
                    continue;
                };
                if s(&overlay, "lecture_id") != Some(lecture)
                    || !overlay.get("ops").is_some_and(Value::is_array)
                    || overlay["revision"].as_u64().is_none()
                {
                    return Err(corrupt(format!("malformed {name}")));
                }
                overlays.insert(lecture.to_string(), overlay);
            }
        }
        Ok(SeriesData {
            state,
            overlays,
            positions: Value::Null,
            event_ids: load_journal(&layout.journal(series))?,
        })
    }

    pub fn has_event(&self, event_id: &str) -> bool {
        self.event_ids.contains(event_id)
    }

    /// Durably applies one transaction. On error the caller must reload from disk.
    pub fn commit(
        &mut self,
        layout: &Layout,
        series: &str,
        state: Value,
        overlays: BTreeMap<String, Value>,
        events: Vec<Value>,
        faults: &Faults,
    ) -> Result<()> {
        let txn_id: String = random_bytes::<6>()
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect();
        let record = json!({
            "schema_version": 1,
            "txn_id": txn_id,
            "state": state,
            "overlays": overlays,
            "events": events,
            "meta": {},
            "remove_inbox": [],
        });
        atomic_write(
            &layout.txn_file(series),
            record.to_string().as_bytes(),
            faults,
        )
        .map_err(io)?;
        materialize(layout, series, &record, &mut self.event_ids, faults).map_err(io)?;
        self.state = Some(state);
        self.overlays.extend(overlays);
        Ok(())
    }
}
