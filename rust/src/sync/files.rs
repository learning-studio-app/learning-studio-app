//! PDFs and pictures in step (R32.10): what this device knows about them. Everything here
//! reads and writes the device alone; `files_run` is the part that uses the network.
//!
//! A record's `sha256` is the only link between it and its file. `local/files.json` keeps
//! what was last seen in the repository and of the records, so that a removed record's file
//! can be removed here and there.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io::{ErrorKind as IoKind, Read};
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

use learning_studio_core::sync::{file_path, synced, Store, MAX_FILE};
use learning_studio_core::Files;
use serde_json::{json, Map, Value};
use sha2::{Digest, Sha256};

use crate::api::types::*;
use crate::app::{lock, Core};
use crate::error::{corrupt, err, io, Result};
use crate::papers::is_paper_id;
use crate::storage::atomic_write;
use crate::util::{list, s, set, string};

/// In `local/`, which is never synced or exported.
const STATE: &str = "files.json";
const MAX_RECORD: u64 = 2 * 1024 * 1024;
const EXTENSIONS: [&str; 3] = ["pdf", "jpg", "png"];

/// When the repository is said to be getting large, and when new files stop going to it.
pub(crate) const LIMITS: (u64, u64) = (1_000_000_000, 4_000_000_000);

/// One record and its file on this device.
pub(super) struct Record {
    pub id: String,
    pub title: String,
    /// None when the record names no file, or can't be read.
    pub sha: Option<String>,
    /// The size the record says; 0 when it doesn't.
    pub bytes: u64,
    pub ext: &'static str,
    /// Where the file belongs, and its size and time of writing when it is there.
    pub path: PathBuf,
    pub file: Option<(u64, u64)>,
    pub unreadable: bool,
    /// The record has no `sha256` field at all: it was made before there was one.
    pub unsummed: bool,
}

impl Record {
    /// The file is here and, as far as is known without reading it, is the record's.
    pub fn here(&self, state: &Value) -> bool {
        let Some((size, written)) = self.file else {
            return false;
        };
        let Some(sha) = self.sha.as_deref() else {
            return true;
        };
        let checked = &state["checked"][&self.id];
        if checked["bytes"].as_u64() == Some(size) && checked["written"].as_u64() == Some(written) {
            return s(checked, "sha256") == Some(sha);
        }
        self.bytes == 0 || self.bytes == size
    }

    pub fn size(&self) -> u64 {
        self.file.map_or(self.bytes, |(size, _)| size)
    }
}

/// The checksum of a file, read a piece at a time.
pub(super) fn digest(path: &Path) -> std::io::Result<String> {
    let mut source = fs::File::open(path)?;
    let mut hash = Sha256::new();
    let mut block = vec![0u8; 64 * 1024];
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

/// Size and time of writing of a plain file; links are not followed.
pub(super) fn stamp(path: &Path) -> Option<(u64, u64)> {
    let meta = fs::symlink_metadata(path).ok().filter(|m| m.is_file())?;
    let written = meta.modified().ok()?.duration_since(UNIX_EPOCH).ok()?;
    Some((meta.len(), written.as_nanos() as u64))
}

fn real(dir: &Path) -> bool {
    fs::symlink_metadata(dir).is_ok_and(|m| m.is_dir())
}

fn folder_bytes(dir: &Path) -> u64 {
    let entries = fs::read_dir(dir).into_iter().flatten().flatten();
    entries
        .map(|entry| match entry.metadata() {
            Ok(meta) if meta.is_dir() => folder_bytes(&entry.path()),
            Ok(meta) => meta.len(),
            Err(_) => 0,
        })
        .sum()
}

fn strings(state: &Value, key: &str) -> BTreeSet<String> {
    let all = list(state, key).iter().filter_map(Value::as_str);
    all.map(str::to_string).collect()
}

/// Whether the repository is to hold the record's file.
pub(super) fn held(state: &Value, sha: &str) -> bool {
    state["have"].get(sha).is_some()
}

impl Core {
    /// Every record, under the papers' lock.
    pub(super) fn file_records(&self) -> Result<Vec<Record>> {
        let _guard = lock(&self.papers);
        self.file_records_held()
    }

    pub(super) fn file_records_held(&self) -> Result<Vec<Record>> {
        let repo = self.layout.repo().join("papers");
        if !real(&repo) {
            return Ok(Vec::new());
        }
        let mut out = Vec::new();
        for entry in fs::read_dir(repo).map_err(io)?.flatten() {
            let Some(id) = entry.file_name().to_str().map(str::to_string) else {
                continue;
            };
            if is_paper_id(&id) {
                out.extend(self.file_record(&id));
            }
        }
        out.sort_by(|a, b| a.id.cmp(&b.id));
        Ok(out)
    }

    fn record_path(&self, id: &str) -> PathBuf {
        self.layout
            .repo()
            .join("papers")
            .join(id)
            .join("paper.json")
    }

    fn record_value(&self, id: &str) -> Option<Value> {
        let path = self.record_path(id);
        stamp(&path).filter(|(size, _)| *size <= MAX_RECORD)?;
        let record: Value = serde_json::from_slice(&fs::read(path).ok()?).ok()?;
        (s(&record, "paper_id") == Some(id)).then_some(record)
    }

    fn file_record(&self, id: &str) -> Option<Record> {
        // A folder with no record is a paper that is gone. One that can't be looked at is not.
        match fs::symlink_metadata(self.record_path(id)) {
            Err(e) if e.kind() == IoKind::NotFound => return None,
            _ => {}
        }
        let value = self.record_value(id);
        let record = value.as_ref().unwrap_or(&Value::Null);
        let ext = match (s(record, "kind"), s(record, "ext")) {
            (Some("image"), Some("png")) => "png",
            (Some("image"), _) => "jpg",
            _ => "pdf",
        };
        let sha = s(record, "sha256")
            .or_else(|| s(record, "pdf_sha256"))
            .filter(|sha| file_path(sha, ext).is_some());
        let bytes = record["bytes"]
            .as_u64()
            .filter(|n| *n > 0)
            .or_else(|| record["pdf_bytes"].as_u64());
        let folder = self.layout.local().join("papers");
        let path = folder.join(format!("{id}.{ext}"));
        Some(Record {
            id: id.to_string(),
            title: match s(record, "title") {
                Some(_) => string(record, "title"),
                None => id.to_string(),
            },
            sha: sha.map(str::to_string),
            bytes: bytes.unwrap_or(0),
            ext,
            file: stamp(&path).filter(|_| real(&folder)),
            path,
            unreadable: value.is_none(),
            unsummed: value.is_some() && record.get("sha256").is_none(),
        })
    }

    /// The state for the repository in use; another repository's is of no use to it.
    pub(super) fn files_state(&self) -> Value {
        let repository = self.sync_settings()["repository"].clone();
        match self.local_file(STATE) {
            Ok(state) if state["repository"] == repository => state,
            _ => json!({ "repository": repository }),
        }
    }

    /// Changes the state under the data lock.
    pub(super) fn change_files_state(&self, change: impl FnOnce(&mut Value)) -> Result<()> {
        let _guard = lock(&self.inner);
        let mut state = self.files_state();
        change(&mut state);
        self.write_local(STATE, &state)
    }

    /// Notes what each record names. A checksum no record names any more is to be taken off
    /// the repository, and a record that is gone takes its file on this device with it.
    pub(super) fn note_records(&self) -> Result<()> {
        let mut papers = lock(&self.papers);
        let records = self.file_records_held()?;
        let folder = self.layout.local().join("papers");
        let state = self.files_state();
        let mut seen: BTreeMap<String, String> = state["seen"]
            .as_object()
            .into_iter()
            .flatten()
            .filter_map(|(id, sha)| Some((id.clone(), sha.as_str()?.to_string())))
            .collect();
        let mut drop = strings(&state, "drop");

        let present: BTreeSet<&str> = records.iter().map(|r| r.id.as_str()).collect();
        let gone: Vec<String> = seen
            .keys()
            .filter(|id| is_paper_id(id) && !present.contains(id.as_str()))
            .cloned()
            .collect();
        for id in gone {
            drop.extend(seen.remove(&id));
            papers.deleted.insert(id.clone());
            for ext in EXTENSIONS {
                if real(&folder) {
                    match fs::remove_file(folder.join(format!("{id}.{ext}"))) {
                        Err(e) if e.kind() != IoKind::NotFound => return Err(io(e)),
                        _ => {}
                    }
                }
            }
        }
        for record in records.iter().filter(|r| !r.unreadable) {
            let before = match &record.sha {
                Some(sha) => seen.insert(record.id.clone(), sha.clone()),
                None => seen.remove(&record.id),
            };
            drop.extend(before.filter(|sha| Some(sha) != record.sha.as_ref()));
        }
        // An unreadable record's file is kept until it can be read again.
        for sha in seen.values() {
            drop.remove(sha);
        }
        self.change_files_state(|state| {
            state["seen"] = json!(seen);
            state["drop"] = json!(drop);
        })
    }

    /// Records made before they named their file's checksum get it. No lock is held while
    /// a file is read.
    pub(super) fn fill_checksums(&self) -> Result<()> {
        for record in self.file_records()?.into_iter().filter(|r| r.unsummed) {
            let Some(before) = record.file else {
                continue;
            };
            let Ok(sha) = digest(&record.path) else {
                continue;
            };
            let _guard = lock(&self.papers);
            let Some(mut value) = self.record_value(&record.id) else {
                continue;
            };
            if value.get("sha256").is_some() || stamp(&record.path) != Some(before) {
                continue;
            }
            set(&mut value, "sha256", sha);
            set(&mut value, "bytes", before.0);
            // The plugin's own layout, and the time of the last change stays.
            let mut text =
                serde_json::to_string_pretty(&value).map_err(|_| corrupt("unwritable record"))?;
            text.push('\n');
            atomic_write(&self.record_path(&record.id), text.as_bytes(), &self.faults)
                .map_err(io)?;
        }
        Ok(())
    }

    pub(super) fn keeps_files(&self) -> bool {
        self.sync_settings()["keep_files"].as_bool().unwrap_or(true)
    }

    pub(super) fn files_on_mobile_data(&self) -> bool {
        self.sync_settings()["files_mobile"] == json!(true)
    }

    pub(super) fn files_answered(&self) -> bool {
        self.sync_settings()["files_answered"] == json!(true)
    }

    pub fn sync_files(&self) -> Result<SyncFiles> {
        let settings = self.sync_settings();
        let repository = s(&settings, "repository");
        let records = self.file_records()?;
        let state = self.files_state();
        let keep = repository.is_some() && self.keeps_files();
        let sending = keep && self.files_answered();
        let full = strings(&state, "full");
        let absent = strings(&state, "absent");
        let damaged = strings(&state, "damaged");

        let mut papers = Vec::new();
        let (mut up, mut down) = (BTreeMap::new(), BTreeMap::new());
        let (mut ask, mut large) = (BTreeMap::new(), 0);
        for record in records.iter().filter(|r| !r.unreadable) {
            let sha = record.sha.as_deref();
            let size = record.size();
            let file = if record.here(&state) {
                if size > MAX_FILE {
                    large += 1;
                    FileState::TooLarge
                } else {
                    ask.insert(sha.unwrap_or(&record.id).to_string(), size);
                    match sha {
                        None => FileState::DeviceOnly,
                        Some(sha) if full.contains(sha) => FileState::NoRoom,
                        Some(sha) if held(&state, sha) => FileState::InStep,
                        Some(_) if sending => FileState::ToUpload,
                        Some(_) => FileState::DeviceOnly,
                    }
                }
            } else {
                match sha {
                    None => continue,
                    Some(sha) if damaged.contains(sha) => FileState::Damaged,
                    Some(_) if !keep || record.bytes > MAX_FILE => FileState::NotHere,
                    Some(sha) if absent.contains(sha) => FileState::NotHere,
                    Some(_) => FileState::ToDownload,
                }
            };
            // A file that is there and is not the record's waits like one that is not.
            let size = if file == FileState::ToDownload {
                record.bytes
            } else {
                size
            };
            let name = sha.unwrap_or(&record.id).to_string();
            match file {
                FileState::ToUpload => drop(up.insert(name, size)),
                FileState::ToDownload => drop(down.insert(name, size)),
                _ => {}
            }
            papers.push(PaperFileState {
                paper_id: record.id.clone(),
                title: record.title.clone(),
                state: file,
                bytes: size as i64,
            });
        }

        let total = |files: &BTreeMap<String, u64>| files.values().sum::<u64>() as i64;
        let question = repository
            .filter(|_| keep && !self.files_answered() && !ask.is_empty())
            .map(|repository| FilesQuestion {
                files: ask.len() as u32,
                bytes: total(&ask),
                too_large: large,
                repository: repository.to_string(),
            });
        let device = [
            self.layout.local().join("papers"),
            self.layout.local().join("sync-git").join("files"),
        ];
        Ok(SyncFiles {
            keep_files: self.keeps_files(),
            use_mobile_data: self.files_on_mobile_data(),
            on_mobile_data: self.on_mobile_data(),
            question,
            to_download_files: down.len() as u32,
            to_download_bytes: total(&down),
            to_upload_files: up.len() as u32,
            to_upload_bytes: total(&up),
            papers,
            stored_bytes: state["stored"].as_u64().unwrap_or(0) as i64,
            limit_bytes: self.file_limits().1 as i64,
            device_bytes: device.iter().map(|d| folder_bytes(d)).sum::<u64>() as i64,
            full: !full.is_empty(),
            large_notice: s(&state, "notice") == Some("due"),
        })
    }

    pub fn sync_pending(&self) -> Result<SyncPending> {
        let settings = self.sync_settings();
        if s(&settings, "repository").is_none() {
            return Ok(SyncPending::default());
        }
        let view = self.sync_files()?;
        let state = self.files_state();
        let removals = strings(&state, "drop")
            .iter()
            .filter(|sha| held(&state, sha))
            .count() as u32;
        let count = |wanted: &[FileState]| {
            let all = view.papers.iter().filter(|p| wanted.contains(&p.state));
            all.count() as u32
        };
        Ok(SyncPending {
            text: settings["last_success_ms"].is_null() || self.text_pending()?,
            files: view.to_upload_files + view.to_download_files + removals,
            question: view.question.is_some(),
            only_here: count(&[
                FileState::TooLarge,
                FileState::NoRoom,
                FileState::DeviceOnly,
            ]),
            not_here: count(&[FileState::NotHere, FileState::Damaged]),
        })
    }

    /// Whether the synced files differ from what the repository held when last agreed with.
    pub(super) fn text_pending(&self) -> Result<bool> {
        let conversations = self.sync_status()?.include_conversations;
        let _guard = lock(&self.inner);
        let files = self.learner_files();
        let read = |folder: &str| -> learning_studio_core::Result<BTreeMap<String, Vec<u8>>> {
            let mut found = BTreeMap::new();
            for path in files.list(folder)? {
                let inside = path.strip_prefix(folder).and_then(|p| p.strip_prefix('/'));
                let taken = inside
                    .filter(|p| synced(p) && (conversations || !p.starts_with("conversations/")));
                if let Some(inside) = taken {
                    if let Some(bytes) = files.read_bytes(&path)? {
                        found.insert(inside.to_string(), bytes);
                    }
                }
            }
            Ok(found)
        };
        let both = read("learner_repo").and_then(|here| Ok(here != read("local/sync/base")?));
        both.map_err(|e| err(ErrorKind::Io, e.to_string()))
    }

    pub fn sync_set_keep_files(&self, keep: bool) -> Result<()> {
        self.change_sync_settings(|v| {
            set(v, "keep_files", keep);
            // Turning it on or off is an answer.
            set(v, "files_answered", true);
        })
    }

    pub fn sync_set_files_on_mobile_data(&self, use_mobile_data: bool) -> Result<()> {
        self.change_sync_settings(|v| set(v, "files_mobile", use_mobile_data))
    }

    pub fn sync_answer_files(&self, choice: FilesChoice) -> Result<()> {
        self.change_sync_settings(|v| {
            let mut answers = Map::new();
            answers.insert(
                "keep_files".into(),
                json!(choice != FilesChoice::KeepOnDevice),
            );
            answers.insert("files_mobile".into(), json!(choice == FilesChoice::Upload));
            answers.insert("files_answered".into(), json!(true));
            for (key, value) in answers {
                set(v, &key, value);
            }
        })
    }

    pub fn sync_files_notice_seen(&self) -> Result<()> {
        self.change_files_state(|state| {
            if s(state, "notice") == Some("due") {
                set(state, "notice", "seen");
            }
        })
    }
}
