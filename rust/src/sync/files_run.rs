//! The second step of a sync: files to and from the repository's `files` branch. One file is
//! held at a time, and none goes through the tree the text sync merges.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::TryLockError;

use learning_studio_core::sync::MAX_FILE;
use learning_studio_core::Error;
use learning_studio_remote_git::{Download, GitRemote, Upload};
use serde_json::{json, Map, Value};

use super::files::{digest, held, stamp, Record};
use crate::api::types::*;
use crate::app::{lock, Core};
use crate::error::{io, Result};
use crate::util::{list, s, set};

/// How often one call goes back for text written while it worked.
const ROUNDS: usize = 3;

/// Downloads wait here until their checksum is known to be right.
const STAGING: &str = "files-staging";

/// What one run has to do, worked out from the device alone.
#[derive(Default)]
struct Work {
    /// Every checksum a record names, with its size.
    wanted: BTreeMap<String, u64>,
    /// Records whose file is not here, by checksum.
    missing: BTreeMap<String, Vec<String>>,
    /// Files here that the repository was not last seen to hold.
    send: BTreeMap<String, (Upload, u64)>,
    /// To take off the repository.
    drop: Vec<String>,
}

impl Core {
    /// Whether files may travel now without being asked for.
    fn files_may_travel(&self) -> bool {
        !self.on_mobile_data() || self.files_on_mobile_data()
    }

    /// Records the checksum of each local file that has changed since it was last read.
    fn check_files(&self, records: &[Record]) -> Result<()> {
        let state = self.files_state();
        let mut found = Map::new();
        for record in records {
            let Some((size, written)) = record.file else {
                continue;
            };
            let checked = &state["checked"][&record.id];
            let same = checked["bytes"].as_u64() == Some(size)
                && checked["written"].as_u64() == Some(written);
            if record.sha.is_none() || same || size > MAX_FILE {
                continue;
            }
            if let Ok(sha) = digest(&record.path) {
                found.insert(
                    record.id.clone(),
                    json!({"sha256": sha, "bytes": size, "written": written}),
                );
            }
        }
        if found.is_empty() {
            return Ok(());
        }
        self.change_files_state(|state| {
            if !state["checked"].is_object() {
                state["checked"] = json!({});
            }
            for (id, value) in found {
                set(&mut state["checked"], &id, value);
            }
        })
    }

    fn files_work(&self, send: bool) -> Result<Work> {
        let records = self.file_records()?;
        self.check_files(&records)?;
        let state = self.files_state();
        let mut work = Work {
            drop: list(&state, "drop")
                .iter()
                .filter_map(|v| v.as_str().map(str::to_string))
                .collect(),
            ..Work::default()
        };
        for record in &records {
            let Some(sha) = record.sha.clone() else {
                continue;
            };
            if record.here(&state) {
                let size = record.size();
                work.wanted.insert(sha.clone(), size);
                if send && size <= MAX_FILE && !held(&state, &sha) {
                    let upload = Upload {
                        sha256: sha.clone(),
                        extension: record.ext.to_string(),
                        path: record.path.clone(),
                    };
                    work.send.insert(sha, (upload, size));
                }
            } else if record.bytes <= MAX_FILE {
                work.wanted.entry(sha.clone()).or_insert(record.bytes);
                work.missing.entry(sha).or_default().push(record.id.clone());
            }
        }
        Ok(work)
    }

    /// Moves downloads that match their checksum into place. Says whether any file arrived,
    /// and which did not match.
    fn take_downloads(
        &self,
        work: &Work,
        written: &[String],
        staging: &Path,
    ) -> Result<(bool, Vec<String>)> {
        let mut changed = false;
        let mut damaged = Vec::new();
        for sha in written {
            let from = staging.join(sha);
            if digest(&from).map_err(io)? != *sha {
                log::warn!("a synced file does not match its checksum");
                damaged.push(sha.clone());
                fs::remove_file(&from).map_err(io)?;
                continue;
            }
            let _guard = lock(&self.papers);
            let records = self.file_records_held()?;
            let ids = work.missing.get(sha).into_iter().flatten();
            // Still there, and still naming this file.
            let targets: Vec<&Record> = ids
                .filter_map(|id| {
                    records
                        .iter()
                        .find(|r| r.id == *id && r.sha.as_ref() == Some(sha))
                })
                .collect();
            let folder = self.layout.local().join("papers");
            fs::create_dir_all(&folder).map_err(io)?;
            if !fs::symlink_metadata(&folder).map_err(io)?.is_dir() {
                return Err(io(std::io::ErrorKind::NotADirectory.into()));
            }
            for (n, record) in targets.iter().enumerate() {
                let part: PathBuf = match n + 1 == targets.len() {
                    true => from.clone(),
                    false => {
                        let part = staging.join(format!("{sha}.copy"));
                        fs::copy(&from, &part).map_err(io)?;
                        part
                    }
                };
                private(&part);
                fs::rename(&part, &record.path).map_err(io)?;
                changed = true;
                if let Some((size, written)) = stamp(&record.path) {
                    self.change_files_state(|state| {
                        if !state["checked"].is_object() {
                            state["checked"] = json!({});
                        }
                        let value = json!({"sha256": sha, "bytes": size, "written": written});
                        set(&mut state["checked"], &record.id, value);
                    })?;
                }
            }
        }
        Ok((changed, damaged))
    }

    /// Shows the progress of `total` bytes, and says when to stop.
    fn moving<'a>(
        &'a self,
        upload: bool,
        files: usize,
        total: u64,
        asked: bool,
    ) -> impl FnMut(u64) -> bool + 'a {
        move |done| {
            if files > 0 {
                self.set_files_progress(Some(FilesProgress {
                    upload,
                    files: files as u32,
                    done_bytes: done.min(total) as i64,
                    total_bytes: total as i64,
                }));
            }
            !self.sync_stopping() && (asked || self.files_may_travel())
        }
    }

    /// Takes removed files off the branch and forgets them.
    fn take_off(
        &self,
        remote: &mut GitRemote,
        shas: &[String],
    ) -> Result<learning_studio_core::Result<()>> {
        if let Err(e) = remote.drop_files(shas) {
            return Ok(Err(e));
        }
        self.change_files_state(|state| {
            if let Some(all) = state["drop"].as_array_mut() {
                all.retain(|v| !shas.iter().any(|d| v.as_str() == Some(d)));
            }
            if let Some(have) = state["have"].as_object_mut() {
                have.retain(|sha, _| !shas.contains(sha));
            }
        })?;
        Ok(Ok(()))
    }

    /// With nothing of this device's to send and nothing to fetch, the question does not
    /// arise: files added later go as the switches say.
    pub(super) fn answer_if_no_files(&self) -> Result<()> {
        let mut records = self.file_records()?.into_iter();
        if !self.files_answered() && !records.any(|r| r.file.is_some_and(|f| f.0 <= MAX_FILE)) {
            self.change_sync_settings(|v| set(v, "files_answered", true))?;
        }
        Ok(())
    }

    fn move_files(
        &self,
        remote: &mut GitRemote,
        work: &mut Work,
        asked: bool,
        staging: &Path,
    ) -> Result<learning_studio_core::Result<bool>> {
        let before = self.files_state();
        let wanted: Vec<(String, u64)> = work.wanted.iter().map(|(s, n)| (s.clone(), *n)).collect();
        // Looking fetches whatever is new on the branch, so this is where files come down.
        let absent = list(&before, "absent");
        let expected: Vec<u64> = work
            .missing
            .keys()
            .filter(|sha| !absent.iter().any(|a| a.as_str() == Some(sha.as_str())))
            .map(|sha| work.wanted[sha])
            .collect();
        let coming: u64 = expected.iter().sum();
        let mut progress = self.moving(false, expected.len(), coming, asked);
        // What is to be taken off is looked for too: another device may have done it already,
        // and then the branch's total does not hold it.
        let mut looked = wanted;
        for sha in &work.drop {
            let size = before["have"][sha].as_u64().unwrap_or(0);
            looked.push((sha.clone(), size));
        }
        let status = match remote.files_status(&looked, &mut progress) {
            Ok(status) => status,
            Err(e) => return Ok(Err(e)),
        };
        let have: BTreeSet<&String> = status.have.iter().collect();
        let mut stored = status.stored;

        let downloads: Vec<Download> = work
            .missing
            .keys()
            .filter(|sha| have.contains(sha))
            .map(|sha| Download {
                sha256: sha.clone(),
                to: staging.join(sha),
            })
            .collect();
        let mut arrived = (false, Vec::new());
        if !downloads.is_empty() {
            let mut progress = self.moving(false, downloads.len(), coming, asked);
            match remote.fetch_files(&downloads, &mut progress) {
                Ok(written) => arrived = self.take_downloads(work, &written, staging)?,
                Err(e) => return Ok(Err(e)),
            }
        }
        let (changed, damaged) = arrived;
        let absent: Vec<&String> = work.missing.keys().filter(|s| !have.contains(s)).collect();
        let held_now: Map<String, Value> = status
            .have
            .iter()
            .map(|sha| {
                let size = work.wanted.get(sha).copied();
                let size = size.or_else(|| before["have"][sha].as_u64());
                (sha.clone(), json!(size.unwrap_or(0)))
            })
            .collect();
        let limits = self.file_limits();
        self.change_files_state(|state| {
            state["have"] = Value::Object(held_now);
            state["absent"] = json!(absent);
            state["damaged"] = json!(damaged);
            state["stored"] = json!(stored);
        })?;

        if !asked && !work.drop.is_empty() && self.files_may_travel() {
            // Their sizes were noted while a record still named them.
            let freed: u64 = work
                .drop
                .iter()
                .filter(|sha| have.contains(sha))
                .filter_map(|sha| before["have"][sha].as_u64())
                .sum();
            if let Err(e) = self.take_off(remote, &work.drop)? {
                return Ok(Err(e));
            }
            stored = stored.saturating_sub(freed);
            self.change_files_state(|state| state["stored"] = json!(stored))?;
        }

        // What fits under the limit goes; the rest stays on this device.
        let mut send = Vec::new();
        let mut full = Vec::new();
        let mut room = limits.1.saturating_sub(stored);
        let mut sizes = BTreeMap::new();
        for (sha, (upload, size)) in std::mem::take(&mut work.send) {
            if have.contains(&sha) {
                continue;
            }
            // Never sent under a name that is not its checksum.
            if digest(&upload.path).ok().as_ref() != Some(&sha) {
                continue;
            }
            if size <= room {
                room -= size;
                sizes.insert(sha, size);
                send.push(upload);
            } else {
                full.push(sha);
            }
        }
        if !asked {
            self.change_files_state(|state| state["full"] = json!(full))?;
        }
        if !send.is_empty() {
            let total = sizes.values().sum();
            let mut progress = self.moving(true, send.len(), total, asked);
            let sent = match remote.push_files(&send, &mut progress) {
                Ok(sent) => sent,
                Err(e) => return Ok(Err(e)),
            };
            stored += sent.iter().filter_map(|s| sizes.get(s)).sum::<u64>();
            self.change_files_state(|state| {
                if !state["have"].is_object() {
                    state["have"] = json!({});
                }
                for sha in &sent {
                    if let Some(size) = sizes.get(sha) {
                        set(&mut state["have"], sha, *size);
                    }
                }
                state["stored"] = json!(stored);
            })?;
        }
        if stored >= limits.0 {
            self.change_files_state(|state| {
                if s(state, "notice").is_none() {
                    set(state, "notice", "due");
                }
            })?;
        }
        Ok(Ok(changed))
    }

    pub fn sync_files_now(&self, token: &str, get_now: bool) -> Result<SyncResult> {
        let _running = match self.sync.running.try_lock() {
            Ok(guard) => guard,
            Err(TryLockError::Poisoned(e)) => e.into_inner(),
            Err(TryLockError::WouldBlock) => return self.answer(SyncOutcome::AlreadyRunning),
        };
        let mut done = self.files_pass(token, get_now)?;
        // What was written or removed while files moved goes now, not at the next sync,
        // and the files it names or drops go after it. Bounded: the next sync has the rest.
        let mut changed = done.changed;
        for _ in 0..ROUNDS {
            let settings = self.sync_settings();
            let Some(repository) = s(&settings, "repository") else {
                break;
            };
            if done.outcome != SyncOutcome::InStep
                || self.sync_stopping()
                || settings["last_success_ms"].is_null()
                || !self.text_pending()?
            {
                break;
            }
            if let Some(refused) = self.refused(repository, token)? {
                done = refused;
                break;
            }
            done = self.run_sync(repository, token)?;
            changed |= done.changed;
            if done.outcome != SyncOutcome::InStep {
                break;
            }
            done = self.files_pass(token, false)?;
            changed |= done.changed;
        }
        done.changed = changed;
        Ok(done)
    }

    /// One round of the files. The caller holds the running lock.
    fn files_pass(&self, token: &str, get_now: bool) -> Result<SyncResult> {
        let settings = self.sync_settings();
        let Some(repository) = s(&settings, "repository") else {
            return self.answer(SyncOutcome::NotSetUp);
        };
        // Text goes first: without it there are no records, and no branch to stand beside.
        if settings["last_success_ms"].is_null() {
            return self.answer(SyncOutcome::CheckFailed);
        }
        self.note_records()?;
        self.answer_if_no_files()?;

        // Without being asked for, nothing moves before the question is answered, with the
        // switch off, or on mobile data with that switch off. Only removals go with the
        // first switch off.
        let keep = self.keeps_files();
        if !get_now && !(self.files_may_travel() && (self.files_answered() || !keep)) {
            return self.answer(SyncOutcome::InStep);
        }
        let mut work = self.files_work(keep && !get_now)?;
        let only_removals = !get_now && !keep;
        if only_removals {
            let state = self.files_state();
            work.missing.clear();
            work.drop.retain(|sha| held(&state, sha));
        }
        let drops = !get_now && !work.drop.is_empty();
        if work.send.is_empty() && work.missing.is_empty() && !drops {
            return self.answer(SyncOutcome::InStep);
        }
        if let Some(refused) = self.refused(repository, token)? {
            return Ok(refused);
        }

        let staging = self.layout.local().join(STAGING);
        let _ = fs::remove_dir_all(&staging);
        fs::create_dir_all(&staging).map_err(io)?;
        let moved = match self.open_remote(repository, token) {
            Ok(mut remote) if only_removals => self
                .take_off(&mut remote, &work.drop)
                .map(|done| done.map(|()| false)),
            Ok(mut remote) => self.move_files(&mut remote, &mut work, get_now, &staging),
            Err(e) => Ok(Err(e)),
        };
        self.set_files_progress(None);
        let _ = fs::remove_dir_all(&staging);
        match moved? {
            Ok(changed) => {
                let mut answer = self.answer(SyncOutcome::InStep)?;
                answer.changed = changed;
                Ok(answer)
            }
            // Stopped on the way: what is left waits.
            Err(Error::Remote(message)) if message == "stopped" => self.answer(SyncOutcome::InStep),
            Err(e) => self.failure(repository, e),
        }
    }
}

#[cfg(unix)]
fn private(path: &Path) {
    use std::os::unix::fs::PermissionsExt;
    let _ = fs::set_permissions(path, fs::Permissions::from_mode(0o600));
}

#[cfg(not(unix))]
fn private(_path: &Path) {}
