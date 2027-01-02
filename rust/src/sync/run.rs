//! Setting up and running a sync. The device's files are read and written under the locks
//! that every other write takes; the locks are let go while the network is used, so the app
//! never waits for a sync.

use std::cell::RefCell;
use std::collections::{BTreeSet, HashMap, HashSet};
use std::rc::Rc;
use std::sync::{MutexGuard, TryLockError};

use learning_studio_core::sync::{self, Changes, Options, Remote, Snapshot, Store, Tree};
use learning_studio_core::{pages, Error, Files};
use learning_studio_remote_git::GitRemote;
use serde_json::{json, Value};

use super::merge::Merger;
use super::{problem_name, Found};
use crate::api::types::*;
use crate::app::{lock, Core, Inner};
use crate::error::{err, invalid, Result};
use crate::papers::PaperState;
use crate::util::{entries, list, parse_iso, s, set, uuid_v4};

const REPO: &str = "learner_repo";
const ERASED: &str = "knowledge/erased.jsonl";

/// The locks every write to the learner's files takes, in the order they are taken.
struct Held<'a> {
    _papers: MutexGuard<'a, PaperState>,
    inner: MutexGuard<'a, Inner>,
}

type Slot<'a> = Rc<RefCell<Option<Held<'a>>>>;

impl Core {
    fn hold(&self) -> Held<'_> {
        let _papers = lock(&self.papers);
        Held {
            _papers,
            inner: lock(&self.inner),
        }
    }
}

/// The place, with the locks let go around each use of the network.
struct Unlocked<'a> {
    core: &'a Core,
    remote: GitRemote,
    slot: Slot<'a>,
}

impl Unlocked<'_> {
    fn away<T>(&mut self, work: impl FnOnce(&mut GitRemote) -> T) -> T {
        if let Some(mut held) = self.slot.borrow_mut().take() {
            // What was read before the merge is no longer what the files hold.
            held.inner.forget();
        }
        let done = work(&mut self.remote);
        *self.slot.borrow_mut() = Some(self.core.hold());
        done
    }
}

impl Remote for Unlocked<'_> {
    fn place(&self) -> String {
        self.remote.place()
    }

    fn fetch(&mut self) -> learning_studio_core::Result<Snapshot> {
        self.away(|remote| remote.fetch())
    }

    fn publish(&mut self, version: &str, changes: &Changes) -> learning_studio_core::Result<bool> {
        self.away(|remote| remote.publish(version, changes))
    }
}

/// The synced files of this device, by path inside `learner_repo/`.
fn tree(files: &dyn Store, conversations: bool) -> learning_studio_core::Result<Tree> {
    let mut found = Tree::new();
    for path in files.list(REPO)? {
        let inside = path.strip_prefix("learner_repo/").unwrap_or_default();
        let taken = sync::synced(inside) && takes(inside, conversations);
        if taken {
            if let Some(bytes) = files.read_bytes(&path)? {
                found.insert(inside.to_string(), bytes);
            }
        }
    }
    Ok(found)
}

fn takes(path: &str, conversations: bool) -> bool {
    conversations || !path.starts_with("conversations/")
}

fn lines(bytes: &[u8]) -> impl Iterator<Item = Value> + '_ {
    bytes
        .split(|&b| b == b'\n')
        .filter_map(|line| serde_json::from_slice(line).ok())
}

/// What a side holds, in the words of R31.9.
fn side(tree: &Tree) -> SyncSide {
    let mut lessons = 0;
    let mut topics = HashSet::new();
    let mut notes = BTreeSet::new();
    let mut older = BTreeSet::new();
    let mut last = None;
    for (path, bytes) in tree {
        let parts: Vec<&str> = path.split('/').collect();
        match parts.as_slice() {
            ["state", _, "learner_state.json"] => {
                let state: Value = serde_json::from_slice(bytes).unwrap_or_default();
                lessons += entries(&state, "lecture_progress")
                    .filter(|(_, p)| s(p, "status").is_some_and(|s| s != "not_started"))
                    .count() as u32;
            }
            ["state", _, "gap_journal.jsonl"] | ["conversations", _, _] => {
                let times = lines(bytes).filter_map(|e| parse_iso(s(&e, "ts")?));
                last = last.max(times.max());
            }
            ["knowledge", "events", _] => {
                for event in lines(bytes) {
                    let ids = list(&event, "topicIds").iter();
                    topics.extend(ids.filter_map(Value::as_str).map(str::to_string));
                    last = last.max(s(&event, "at").and_then(parse_iso));
                }
            }
            ["notes", name] if name.ends_with(".jsonl") => {
                let ids = lines(bytes).filter_map(|n| s(&n, "note_id").map(str::to_lowercase));
                older.extend(ids);
            }
            ["notes", first, ..] if *first != "anchors" && path.ends_with(".md") => {
                notes.insert(path.to_lowercase());
            }
            _ => {}
        }
    }
    // An older note that was copied to Markdown is one note.
    let uncopied = older
        .iter()
        .filter(|id| !notes.iter().any(|path| path.contains(id.as_str())))
        .count();
    SyncSide {
        lessons,
        topics: topics.len() as u32,
        notes: (notes.len() + uncopied) as u32,
        last_used_ms: last,
    }
}

fn holds_learning(side: &SyncSide) -> bool {
    side.lessons + side.topics + side.notes > 0
}

/// Pages and notes that hold both texts of a passage, with how many times.
fn marks(tree: &Tree) -> HashMap<&str, usize> {
    tree.iter()
        .filter(|(path, _)| path.ends_with(".md"))
        .map(|(path, bytes)| {
            let text = String::from_utf8_lossy(bytes);
            (path.as_str(), text.matches("both kept").count())
        })
        .collect()
}

fn notice(path: &str, bytes: &[u8]) -> Value {
    let text = String::from_utf8_lossy(bytes);
    let topic = path
        .strip_prefix("knowledge/wiki/topics/")
        .and_then(|p| p.strip_suffix(".md"))
        .or_else(|| (path == "knowledge/wiki/about-me.md").then_some(pages::ABOUT_ME));
    match topic {
        Some(id) => {
            let page = pages::Page::parse(text.into_owned());
            let title = match id {
                pages::ABOUT_ME => "About me".to_string(),
                id => pages::title(&page, id),
            };
            json!({"id": uuid_v4(), "kind": "page", "title": title, "topic_id": id})
        }
        None => {
            let heading = text.lines().find_map(|l| l.strip_prefix("# "));
            let title = heading.unwrap_or_default().trim();
            json!({"id": uuid_v4(), "kind": "note", "title": title})
        }
    }
}

/// The problem, or none for being offline, in what the transport said.
fn outcome_of(message: &str) -> (SyncOutcome, Option<SyncProblem>) {
    let said = message.to_lowercase();
    let any = |words: &[&str]| words.iter().any(|w| said.contains(w));
    let problem = if any(&["refused the token", "no token"]) {
        SyncProblem::SignInEnded
    } else if any(&["answered 404", "repository not found"]) {
        SyncProblem::RepositoryMissing
    } else if any(&["quota", "exceed", "too large", "disk full"]) {
        SyncProblem::PlaceFull
    } else if any(&["cannot reach the server"]) {
        return (SyncOutcome::Offline, None);
    } else {
        return (SyncOutcome::Failed, None);
    };
    (SyncOutcome::Problem, Some(problem))
}

impl Core {
    pub(super) fn answer(&self, outcome: SyncOutcome) -> Result<SyncResult> {
        let mut status = self.sync_status()?;
        // The caller's own sync is over once it has this answer.
        status.syncing = outcome == SyncOutcome::AlreadyRunning;
        Ok(SyncResult {
            outcome,
            status,
            changed: false,
            device: None,
            place: None,
        })
    }

    /// Keeps the problem for the status line, when it is about the repository in use.
    fn stopped(&self, repository: &str, problem: SyncProblem) -> Result<SyncResult> {
        self.change_sync_settings(|v| {
            if s(v, "repository") == Some(repository) {
                set(v, "problem", problem_name(problem));
            }
        })?;
        let mut answer = self.answer(SyncOutcome::Problem)?;
        answer.status.problem = Some(problem);
        Ok(answer)
    }

    /// The private check before anything is sent: `None` when the sync may go on.
    pub(super) fn refused(&self, repository: &str, token: &str) -> Result<Option<SyncResult>> {
        Ok(Some(match self.check_repository(repository, token) {
            Found::Private => return Ok(None),
            Found::Public => self.stopped(repository, SyncProblem::RepositoryPublic)?,
            Found::Missing => self.stopped(repository, SyncProblem::RepositoryMissing)?,
            Found::SignInEnded => self.stopped(repository, SyncProblem::SignInEnded)?,
            Found::Offline => self.answer(SyncOutcome::Offline)?,
            Found::Unknown => self.answer(SyncOutcome::CheckFailed)?,
        }))
    }

    pub(super) fn open_remote(
        &self,
        repository: &str,
        token: &str,
    ) -> learning_studio_core::Result<GitRemote> {
        let url = self.sync_hosts().clone_url(repository);
        let token = token.to_string();
        let folder = self.layout.local().join("sync-git");
        GitRemote::open(&url, &folder, Box::new(move || Some(token.clone())))
    }

    /// A transport or file failure as an answer.
    pub(super) fn failure(&self, repository: &str, error: Error) -> Result<SyncResult> {
        match error {
            Error::Remote(message) => match outcome_of(&message) {
                (_, Some(problem)) => self.stopped(repository, problem),
                (outcome, None) => {
                    log::warn!("sync did not finish: {message}");
                    self.answer(outcome)
                }
            },
            Error::Refused(why) if why.contains("already running") => {
                self.answer(SyncOutcome::AlreadyRunning)
            }
            Error::Refused(why) => Err(invalid(why)),
            Error::Files(why) => Err(err(ErrorKind::Io, why)),
        }
    }

    pub fn sync_now(&self, token: &str) -> Result<SyncResult> {
        let _running = match self.sync.running.try_lock() {
            Ok(guard) => guard,
            Err(TryLockError::Poisoned(e)) => e.into_inner(),
            Err(TryLockError::WouldBlock) => return self.answer(SyncOutcome::AlreadyRunning),
        };
        let settings = self.sync_settings();
        let Some(repository) = s(&settings, "repository") else {
            return self.answer(SyncOutcome::NotSetUp);
        };
        if let Some(refused) = self.refused(repository, token)? {
            return Ok(refused);
        }
        self.run_sync(repository, token)
    }

    pub fn sync_setup(
        &self,
        repository: &str,
        token: &str,
        first: Option<FirstSync>,
        export_path: Option<&str>,
    ) -> Result<SyncResult> {
        let _running = match self.sync.running.try_lock() {
            Ok(guard) => guard,
            Err(TryLockError::Poisoned(e)) => e.into_inner(),
            Err(TryLockError::WouldBlock) => return self.answer(SyncOutcome::AlreadyRunning),
        };
        let repository = self.sync_hosts().repository(repository)?;
        if token.trim().is_empty() {
            return Err(invalid("no token"));
        }
        if let Some(refused) = self.refused(&repository, token)? {
            return Ok(refused);
        }
        let settings = self.sync_settings();
        if s(&settings, "repository") != Some(repository.as_str()) {
            let top = self.repository_top(&repository, token)?;
            let known = |n: &String| ["knowledge", "state", "notes"].contains(&n.as_str());
            if !top.is_empty() && !top.iter().any(known) {
                return self.answer(SyncOutcome::NotForLearning);
            }
            let conversations = self.sync_status()?.include_conversations;
            let here = {
                let _held = self.hold();
                tree(&self.learner_files(), conversations)
                    .map_err(|e| err(ErrorKind::Io, e.to_string()))?
            };
            let device = side(&here);
            if holds_learning(&device) {
                let there = self
                    .open_remote(&repository, token)
                    .and_then(|mut remote| remote.fetch());
                let there = match there {
                    Ok(snapshot) => snapshot.files,
                    Err(e) => return self.failure(&repository, e),
                };
                let place = side(&there);
                if holds_learning(&place) {
                    match first {
                        None => {
                            let mut answer = self.answer(SyncOutcome::NeedsChoice)?;
                            answer.device = Some(device);
                            answer.place = Some(place);
                            return Ok(answer);
                        }
                        Some(FirstSync::Join) => {}
                        Some(FirstSync::UsePlace) => {
                            let path = export_path
                                .ok_or_else(|| invalid("say where to keep this device's data"))?;
                            self.set_device_data_aside(path, conversations)?;
                        }
                        Some(FirstSync::UseDevice) => {
                            if let Err(e) = self.replace_place(&repository, token, conversations) {
                                return self.failure(&repository, e);
                            }
                        }
                    }
                }
            }
        }
        self.change_sync_settings(|v| {
            set(v, "repository", repository.clone());
            if let Some(v) = v.as_object_mut() {
                v.remove("problem");
                v.remove("last_success_ms");
            }
        })?;
        self.run_sync(&repository, token)
    }

    /// "Use what is in GitHub": an export first, then the device's synced files go.
    fn set_device_data_aside(&self, export_path: &str, conversations: bool) -> Result<()> {
        let _held = self.hold();
        crate::archive::export(&self.layout.root, std::path::Path::new(export_path))?;
        let mut files = self.learner_files();
        let here = tree(&files, conversations).map_err(|e| err(ErrorKind::Io, e.to_string()))?;
        for path in here.keys() {
            files
                .remove(&format!("{REPO}/{path}"))
                .map_err(|e| err(ErrorKind::Io, e.to_string()))?;
        }
        Ok(())
    }

    /// "Use what is on this device": the place's synced files become the device's. Git keeps
    /// what was there. What was erased there stays erased.
    fn replace_place(
        &self,
        repository: &str,
        token: &str,
        conversations: bool,
    ) -> learning_studio_core::Result<()> {
        let mut remote = self.open_remote(repository, token)?;
        for _ in 0..3 {
            let there = remote.fetch()?;
            let here = {
                let mut held = self.hold();
                if let Some(erased) = there.files.get(ERASED) {
                    let erased = String::from_utf8_lossy(erased);
                    self.keep_erasures(&self.layout.root, &erased)?;
                    held.inner.forget();
                }
                tree(&self.learner_files(), conversations)?
            };
            let mut changes: Changes = here
                .iter()
                .filter(|(path, bytes)| there.files.get(*path) != Some(bytes))
                .map(|(path, bytes)| (path.clone(), Some(bytes.clone())))
                .collect();
            let gone = there
                .files
                .keys()
                .filter(|p| !here.contains_key(*p) && takes(p, conversations));
            changes.extend(gone.map(|path| (path.clone(), None)));
            if changes.is_empty() || remote.publish(&there.version, &changes)? {
                return Ok(());
            }
        }
        Err(Error::Remote("the files kept changing".to_string()))
    }

    /// One sync, after the private check. The caller holds the running lock.
    pub(super) fn run_sync(&self, repository: &str, token: &str) -> Result<SyncResult> {
        let remote = match self.open_remote(repository, token) {
            Ok(remote) => remote,
            Err(e) => return self.failure(repository, e),
        };
        // Loaded before the locks are taken: the merge of the course's records needs them.
        let mut courses = HashMap::new();
        let states = self.layout.root.join(REPO).join("state");
        for entry in std::fs::read_dir(states).into_iter().flatten().flatten() {
            let series = entry.file_name().to_string_lossy().into_owned();
            if let Ok(installed) = self.installed(&series) {
                courses.insert(series, installed);
            }
        }
        // Before the merge: the checksums travel with it, and what a record named is noted
        // before the merge can remove the record.
        self.fill_checksums()?;
        self.note_records()?;
        let options = Options {
            conversations: self.sync_status()?.include_conversations,
        };
        let mut merger = Merger {
            courses,
            now_ms: self.now_ms(),
            kept_notes: Vec::new(),
        };

        let slot: Slot = Rc::new(RefCell::new(Some(self.hold())));
        // A commit cut off by a crash is finished first, so that it isn't written over what
        // the merge brings.
        for entry in std::fs::read_dir(self.layout.local())
            .into_iter()
            .flatten()
            .flatten()
        {
            let name = entry.file_name().to_string_lossy().into_owned();
            let series = name
                .strip_prefix("txn.")
                .and_then(|n| n.strip_suffix(".json"));
            if let Some(series) = series {
                crate::storage::recover(&self.layout, series, &self.faults)?;
            }
        }
        let mut files = self.learner_files();
        let before =
            tree(&files, options.conversations).map_err(|e| err(ErrorKind::Io, e.to_string()))?;
        let mut place = Unlocked {
            core: self,
            remote,
            slot: slot.clone(),
        };
        let synced = sync::sync(
            &mut files,
            &mut place,
            &mut |conflict| merger.resolve(conflict),
            options,
        );
        // Whatever happened, files may have changed: everything is read again.
        let after =
            tree(&files, options.conversations).map_err(|e| err(ErrorKind::Io, e.to_string()))?;
        let changed = before != after;
        if let Some(mut held) = slot.borrow_mut().take() {
            held.inner.forget();
        }
        if changed {
            self.forget_converted(None);
        }

        // "Both kept" is said once on each device, whichever did the merging.
        let (was, now) = (marks(&before), marks(&after));
        let mut found: Vec<Value> = now
            .iter()
            .filter(|(path, n)| was.get(*path).is_some_and(|had| had < n))
            .map(|(path, _)| notice(path, &after[*path]))
            .collect();
        found.extend(
            merger
                .kept_notes
                .iter()
                .map(|title| json!({"id": uuid_v4(), "kind": "note", "title": title})),
        );
        if !found.is_empty() {
            self.change_sync_settings(|v| {
                let mut all = list(v, "notices").to_vec();
                all.extend(found);
                set(v, "notices", all);
            })?;
        }

        let mut answer = match synced {
            Ok(_) => {
                self.note_records()?;
                self.answer_if_no_files()?;
                let now = self.now_ms();
                self.change_sync_settings(|v| {
                    set(v, "last_success_ms", now);
                    if let Some(v) = v.as_object_mut() {
                        v.remove("problem");
                    }
                })?;
                self.answer(SyncOutcome::InStep)?
            }
            Err(e) => self.failure(repository, e)?,
        };
        answer.changed = changed;
        Ok(answer)
    }
}
