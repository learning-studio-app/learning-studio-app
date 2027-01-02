//! PDFs and pictures in step (PLAN slice 11s, R32.10): two devices, each its own data folder,
//! and a stand-in for GitHub on this machine.

mod common;
#[path = "common/github.rs"]
mod github;

use std::fs;
use std::io::Write;
use std::path::PathBuf;
use std::sync::atomic::{AtomicI64, AtomicU64, Ordering};
use std::sync::Arc;

use common::Env;
use github::{wait_for, GitHub, Hold, REPOSITORY, TOKEN};
use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::app::Core;
use serde_json::Value;

struct Device {
    env: Env,
    core: Core,
}

fn device(github: &GitHub) -> Device {
    static DEVICES: AtomicU64 = AtomicU64::new(1);
    let number = DEVICES.fetch_add(1, Ordering::SeqCst);
    let env = Env::new();
    let clock = env.clock.clone();
    let next = AtomicU64::new(1);
    let ids = move || {
        let n = next.fetch_add(1, Ordering::SeqCst);
        format!("{number:08}-0000-4000-8000-{n:012}")
    };
    let clock = move || clock.load(Ordering::SeqCst);
    let core = Core::with(env.config(), Box::new(clock), Box::new(ids)).expect("core opens");
    core.set_sync_hosts(github.hosts(), "");
    core.sync_set_connection(false);
    Device { env, core }
}

impl Device {
    /// A PDF of `bytes` bytes that compresses well, told apart by `name`.
    fn add(&self, name: &str, bytes: u64) -> String {
        self.env.advance(60_000);
        let path = self.env.path(&format!("{name}.pdf"));
        let mut file = fs::File::create(&path).unwrap();
        let head = format!("%PDF-1.4 {name}\n");
        file.write_all(head.as_bytes()).unwrap();
        file.set_len(bytes).unwrap();
        drop(file);
        self.take(path)
    }

    fn take(&self, path: PathBuf) -> String {
        let source = MaterialSource::Path {
            path: path.to_str().unwrap().to_string(),
        };
        let added = self.core.add_material(source, None, None, None, 0).unwrap();
        let _ = fs::remove_file(path);
        match added {
            PaperAddEvent::Done { paper_id, .. } => paper_id,
            other => panic!("{other:?}"),
        }
    }

    fn setup(&self) {
        let done = self.core.sync_setup(REPOSITORY, TOKEN, None, None).unwrap();
        assert_eq!(done.outcome, SyncOutcome::InStep, "{done:?}");
    }

    fn text(&self) {
        self.env.advance(60_000);
        let done = self.core.sync_now(TOKEN).unwrap();
        assert_eq!(done.outcome, SyncOutcome::InStep, "{done:?}");
    }

    fn files(&self, get_now: bool) -> SyncResult {
        let done = self.core.sync_files_now(TOKEN, get_now).unwrap();
        assert_eq!(self.core.sync_files_progress(), None);
        done
    }

    /// Text, then files.
    fn sync(&self) -> bool {
        self.text();
        let done = self.files(false);
        assert_eq!(done.outcome, SyncOutcome::InStep, "{done:?}");
        done.changed
    }

    fn view(&self) -> SyncFiles {
        self.core.sync_files().unwrap()
    }

    fn state(&self, id: &str) -> Option<FileState> {
        let all = self.view().papers;
        all.into_iter().find(|p| p.paper_id == id).map(|p| p.state)
    }

    fn local(&self, id: &str, ext: &str) -> PathBuf {
        self.env.path(&format!("local/papers/{id}.{ext}"))
    }

    fn bytes(&self, id: &str) -> Option<Vec<u8>> {
        fs::read(self.local(id, "pdf")).ok()
    }

    fn bytes_of(&self, id: &str, ext: &str) -> Vec<u8> {
        fs::read(self.local(id, ext)).unwrap()
    }

    fn record(&self, id: &str) -> PathBuf {
        self.env
            .path(&format!("learner_repo/papers/{id}/paper.json"))
    }

    fn record_json(&self, id: &str) -> Value {
        serde_json::from_slice(&fs::read(self.record(id)).unwrap()).unwrap()
    }
}

fn pair() -> (GitHub, Device, Device) {
    let github = GitHub::start();
    let (a, b) = (device(&github), device(&github));
    a.setup();
    b.setup();
    (github, a, b)
}

fn kept_path(a: &Device, id: &str) -> String {
    let record = a.record_json(id);
    let sha = record["sha256"].as_str().unwrap();
    let ext = record["ext"].as_str().unwrap_or("pdf");
    format!("files/{}/{sha}.{ext}", &sha[..2])
}

/// Acceptance 1, 5, 6, 12 and 15.
#[test]
fn pdfs_and_pictures_arrive_on_the_other_device_once_each() {
    let (github, a, b) = pair();
    let pdf = a.add("attention", 3_000_000);
    let pin = a.core.pin_passage(&pdf, 1, "a passage", &[]).unwrap();
    let picture = {
        let path = a.env.path("board.png");
        image::RgbImage::from_pixel(40, 30, image::Rgb([200, 10, 10]))
            .save(&path)
            .unwrap();
        a.take(path)
    };
    // The same file under two names on the two devices, and one of B's own.
    let on_a = a.add("shared", 4_000);
    let on_b = {
        let path = b.env.path("copy of shared.pdf");
        fs::write(&path, a.bytes(&on_a).unwrap()).unwrap();
        b.take(path)
    };
    assert_ne!(on_a, on_b);
    let mine = b.add("mine", 5_000);

    assert_eq!(a.state(&pdf), Some(FileState::ToUpload));
    a.sync();
    assert_eq!(a.state(&pdf), Some(FileState::InStep));
    assert!(b.sync(), "files arrived");
    a.sync();

    for (id, ext) in [(&pdf, "pdf"), (&picture, "jpg"), (&mine, "pdf")] {
        let ext = a.record_json(id)["ext"].as_str().unwrap_or(ext).to_string();
        let here = fs::read(a.local(id, &ext)).unwrap();
        assert_eq!(Some(here), fs::read(b.local(id, &ext)).ok(), "{id}");
        assert_eq!(b.state(id), Some(FileState::InStep));
    }
    assert_eq!(b.core.paper(&pdf).unwrap().pins[0].pin_id, pin.pin_id);
    assert_eq!(a.bytes(&on_b), b.bytes(&on_b));
    assert_eq!(a.bytes(&on_a), a.bytes(&on_b));
    assert_eq!(github.kept_files().len(), 4, "{:?}", github.kept_files());
    assert!(github.files().iter().all(|f| !f.starts_with("files/")));
    // Nothing left to move: the place is not asked again.
    let asked = github.seen.lock().unwrap().len();
    a.files(false);
    assert_eq!(github.seen.lock().unwrap().len(), asked);
    assert!(a.view().stored_bytes > 3_000_000);
    assert!(a.view().device_bytes > 3_000_000);
}

/// Acceptance 2: papers from before the upgrade.
#[test]
fn the_question_states_what_would_go_and_is_asked_once() {
    let github = GitHub::start();
    let a = device(&github);
    let ids: Vec<String> = (1..=5)
        .map(|n| a.add(&format!("p{n}"), n * 1_000))
        .collect();
    a.add("huge", 51_000_000);
    // As records were before they named a checksum.
    for id in &ids {
        let mut record = a.record_json(id);
        let object = record.as_object_mut().unwrap();
        object.remove("sha256");
        object.remove("bytes");
        fs::write(a.record(id), serde_json::to_vec(&record).unwrap()).unwrap();
    }
    a.setup();
    let record = a.record_json(&ids[2]);
    assert_eq!(record["sha256"], record["pdf_sha256"]);
    assert_eq!(record["bytes"], 3_000);

    let question = a.view().question.expect("a question");
    assert_eq!(question.files, 5);
    assert_eq!(question.bytes, 15_000);
    assert_eq!(question.too_large, 1);
    assert_eq!(question.repository, REPOSITORY);
    // Nothing goes before the answer.
    a.files(false);
    assert!(github.kept_files().is_empty());
    assert_eq!(a.state(&ids[0]), Some(FileState::DeviceOnly));

    a.core
        .sync_answer_files(FilesChoice::UploadOnWifiOnly)
        .unwrap();
    assert_eq!(a.view().question, None);
    assert!(!a.view().use_mobile_data);
    a.sync();
    assert_eq!(github.kept_files().len(), 5);
    assert_eq!(a.view().question, None);
}

/// Acceptance 3.
#[test]
fn files_kept_on_the_device_do_not_leave_it() {
    let (github, a, b) = pair();
    let id = a.add("private", 4_000);
    a.core.sync_answer_files(FilesChoice::KeepOnDevice).unwrap();
    assert!(!a.view().keep_files);
    a.sync();
    b.sync();
    assert!(github.kept_files().is_empty());
    assert_eq!(a.state(&id), Some(FileState::DeviceOnly));
    assert_eq!(b.state(&id), Some(FileState::NotHere));
    assert_eq!(b.view().to_download_files, 0);
}

/// Acceptance 4.
#[test]
fn a_file_over_50_mb_stays_and_one_of_50_mb_goes() {
    let (github, a, b) = pair();
    let over = a.add("over", 50_000_001);
    let at = a.add("at", 50_000_000);
    a.sync();
    b.sync();
    assert_eq!(github.kept_files(), [kept_path(&a, &at)]);
    assert_eq!(a.state(&over), Some(FileState::TooLarge));
    assert_eq!(b.state(&over), Some(FileState::NotHere));
    assert_eq!(b.state(&at), Some(FileState::InStep));
}

/// Acceptance 7, and a removal with the switch off.
#[test]
fn a_deleted_paper_leaves_both_devices_and_the_branch_tip() {
    let (github, a, b) = pair();
    let gone = a.add("gone", 4_000);
    let kept = a.add("kept", 5_000);
    let later = a.add("later", 6_000);
    a.sync();
    b.sync();
    let path = kept_path(&a, &gone);

    a.core.delete_material(&gone).unwrap();
    a.sync();
    assert!(!github.kept_files().contains(&path));
    assert!(github.once_kept(&path), "history keeps it");
    b.sync();
    assert!(!b.local(&gone, "pdf").exists());
    assert!(b.local(&kept, "pdf").exists());
    assert_eq!(b.state(&gone), None);

    a.core.sync_set_keep_files(false).unwrap();
    let path = kept_path(&a, &later);
    a.core.delete_material(&later).unwrap();
    a.sync();
    assert!(!github.kept_files().contains(&path));
    assert_eq!(github.kept_files().len(), 1);
}

/// Acceptance 8: on mobile data with the switch off the branch is not touched.
#[test]
fn on_mobile_data_files_wait_until_asked_for() {
    let (github, a, b) = pair();
    let id = a.add("lecture", 4_000);
    a.sync();
    b.core.sync_set_connection(true);
    b.text();
    let its_own = b.add("own", 7_000);
    b.text();
    let asked = github.seen.lock().unwrap().len();
    b.files(false);
    assert_eq!(
        github.seen.lock().unwrap().len(),
        asked,
        "no request at all"
    );
    let view = b.view();
    assert!(view.on_mobile_data);
    assert_eq!((view.to_download_files, view.to_download_bytes), (1, 4_000));
    assert_eq!((view.to_upload_files, view.to_upload_bytes), (1, 7_000));
    assert_eq!(b.state(&id), Some(FileState::ToDownload));

    // Get it now fetches, and sends nothing.
    assert!(b.files(true).changed);
    assert_eq!(b.bytes(&id), a.bytes(&id));
    assert_eq!(b.state(&its_own), Some(FileState::ToUpload));
    assert_eq!(github.kept_files().len(), 1);

    b.core.sync_set_files_on_mobile_data(true).unwrap();
    b.files(false);
    assert_eq!(github.kept_files().len(), 2);
}

/// Acceptance 9.
#[test]
fn an_upload_cut_off_goes_on_where_it_was() {
    let github = GitHub::start();
    let a = device(&github);
    a.setup();
    for n in 1..=5 {
        a.add(&format!("big{n}"), 45_000_000);
    }
    a.text();
    // The first batch is taken, the second is not.
    github.set(|s| s.pushes = Some(Arc::new(AtomicI64::new(1))));
    let done = a.files(false);
    assert_ne!(done.outcome, SyncOutcome::InStep);
    assert_eq!(github.kept_files().len(), 2);
    github.set(|s| s.pushes = None);
    a.sync();
    assert_eq!(github.kept_files().len(), 5);
    assert_eq!(github.kept_commits(), 3, "none sent twice");
}

/// Acceptance 11.
#[test]
fn the_large_notice_comes_once_and_at_the_limit_new_files_stay() {
    let (github, a, _b) = pair();
    a.core.set_file_limits(5_000, 12_000);
    a.add("one", 6_000);
    a.sync();
    assert!(a.view().large_notice);
    a.core.sync_files_notice_seen().unwrap();
    let two = a.add("two", 7_000);
    a.sync();
    assert!(!a.view().large_notice);
    assert_eq!(a.state(&two), Some(FileState::NoRoom));
    assert!(a.view().full);
    assert_eq!(a.view().limit_bytes, 12_000);
    assert_eq!(github.kept_files().len(), 1);
}

/// Acceptance 13.
#[test]
fn a_file_that_does_not_match_its_checksum_is_refused() {
    let (github, a, b) = pair();
    let id = a.add("paper", 4_000);
    a.sync();
    github.spoil(&kept_path(&a, &id));
    b.sync();
    assert_eq!(b.state(&id), Some(FileState::Damaged));
    assert!(!b.local(&id, "pdf").exists());
    assert_eq!(b.core.paper(&id).unwrap().pdf_path, None);
    assert!(!b.env.path("local/files-staging").exists());
}

#[test]
fn a_repository_made_public_gets_no_file_and_stopping_forgets_the_files() {
    let (github, a, _b) = pair();
    a.add("paper", 4_000);
    a.text();
    github.set(|s| s.public = true);
    let done = a.files(false);
    assert_eq!(done.outcome, SyncOutcome::Problem);
    assert_eq!(done.status.problem, Some(SyncProblem::RepositoryPublic));
    assert!(github.kept_files().is_empty());

    a.core.sync_stop().unwrap();
    assert!(!a.env.path("local/files.json").exists());
    assert!(a.view().question.is_none());
    assert_eq!(a.files(false).outcome, SyncOutcome::NotSetUp);
}

/// A large PDF is added, stays on its device and is said to.
#[test]
fn a_pdf_of_100_mib_is_added_and_one_over_is_not() {
    let github = GitHub::start();
    let a = device(&github);
    a.setup();
    let id = a.add("large", 100 * 1024 * 1024);
    assert_eq!(a.bytes(&id).unwrap().len(), 100 * 1024 * 1024);
    a.sync();
    assert_eq!(a.state(&id), Some(FileState::TooLarge));
    assert_eq!(a.core.sync_pending().unwrap().only_here, 1);
    assert!(github.kept_files().is_empty());

    let path = a.env.path("over.pdf");
    let mut file = fs::File::create(&path).unwrap();
    file.write_all(b"%PDF-1.4\n").unwrap();
    file.set_len(100 * 1024 * 1024 + 1).unwrap();
    let source = MaterialSource::Path {
        path: path.to_str().unwrap().to_string(),
    };
    match a.core.add_material(source, None, None, None, 0).unwrap() {
        PaperAddEvent::Failed { problem } => {
            assert_eq!(problem.kind, PaperProblemKind::TooLarge)
        }
        other => panic!("{other:?}"),
    }
}

#[test]
fn what_is_left_to_do_is_said_until_it_is_done() {
    let (_github, a, b) = pair();
    assert_eq!(a.core.sync_pending().unwrap(), SyncPending::default());
    let id = a.add("paper", 4_000);
    let pending = a.core.sync_pending().unwrap();
    assert!(pending.text);
    assert_eq!(pending.files, 1);
    a.text();
    let pending = a.core.sync_pending().unwrap();
    assert_eq!((pending.text, pending.files), (false, 1));
    a.files(false);
    assert_eq!(a.core.sync_pending().unwrap(), SyncPending::default());

    b.core.sync_set_connection(true);
    b.text();
    assert_eq!(b.core.sync_pending().unwrap().files, 1);
    b.files(true);
    assert_eq!(b.core.sync_pending().unwrap(), SyncPending::default());

    // A removal is pending until the branch has let the file go.
    a.core.delete_material(&id).unwrap();
    assert!(a.core.sync_pending().unwrap().text);
    a.text();
    assert_eq!(a.core.sync_pending().unwrap().files, 1);
    a.files(false);
    assert_eq!(a.core.sync_pending().unwrap(), SyncPending::default());
}

#[test]
fn what_is_written_or_removed_during_an_upload_goes_with_it() {
    let (github, a, _b) = pair();
    let old = a.add("old", 4_000);
    a.sync();
    let old_path = kept_path(&a, &old);
    a.add("first", 5_000);
    a.text();

    let hold: Arc<Hold> = Arc::default();
    github.set(|s| s.hold = Some(hold.clone()));
    let during = std::thread::scope(|scope| {
        let running = scope.spawn(|| a.core.sync_files_now(TOKEN, false).unwrap());
        wait_for(|| hold.reached.load(Ordering::SeqCst));
        let during = a.add("during", 6_000);
        a.core.delete_material(&old).unwrap();
        github.set(|s| s.hold = None);
        hold.open.store(true, Ordering::SeqCst);
        assert_eq!(running.join().unwrap().outcome, SyncOutcome::InStep);
        during
    });
    let record = format!("papers/{during}/paper.json");
    assert!(github.files().contains(&record), "{:?}", github.files());
    assert!(!github.files().contains(&format!("papers/{old}/paper.json")));
    assert!(github.kept_files().contains(&kept_path(&a, &during)));
    assert!(!github.kept_files().contains(&old_path));
    assert_eq!(a.core.sync_pending().unwrap(), SyncPending::default());
}

/// A screen may still have a removed paper open.
#[test]
fn late_calls_for_a_removed_paper_do_nothing() {
    let (_github, a, b) = pair();
    let here = a.add("here", 4_000);
    let there = a.add("there", 5_000);
    // A side left with nothing is taken for a new one, and deletes nothing.
    a.add("stays", 6_000);
    a.sync();
    b.sync();
    a.core.open_paper(&here).unwrap();
    b.core.open_paper(&there).unwrap();
    // The opening is in step first: a removal loses to a change made since.
    b.sync();
    a.sync();
    a.core.delete_material(&here).unwrap();
    a.core.delete_material(&there).unwrap();
    a.sync();
    b.sync();

    for (device, id) in [(&a, &here), (&b, &there)] {
        let core = &device.core;
        core.save_paper_position(id, 2, 3, Some(1.5)).unwrap();
        core.set_paper_status(id, ReadingStatus::Studied).unwrap();
        core.save_paper_outline(id, &[]).unwrap();
        core.remove_pin(id, "PIN-x").unwrap();
        core.rename_paper(id, "Another").unwrap();
        assert!(!core.offer_paper_title(id, "A better title").unwrap());
        assert!(core.paper_brief(id, None).unwrap().needs.is_empty());
        assert!(core.paper_thread(id, None).unwrap().messages.is_empty());
        assert!(core.paper_notes(id).unwrap().is_empty());
        assert!(!device.record(id).exists());
    }
    // Where the paper was removed, no folder came back. (A sync leaves an empty one.)
    assert!(!a.record(&here).parent().unwrap().exists());
    // One that never was is still said to be unknown.
    assert!(a
        .core
        .set_paper_status("paper-none", ReadingStatus::Studied)
        .is_err());
}

/// The core's delete rule: reading a paper, unlike changing it, does not bring it back.
#[test]
fn a_paper_only_read_on_one_device_goes_from_both_when_removed_on_the_other() {
    let (github, a, b) = pair();
    let first = a.add("first", 4_000);
    let second = a.add("second", 5_000);
    a.add("stays", 6_000);
    a.sync();
    b.sync();
    assert!(b.local(&first, "pdf").exists() && b.local(&second, "pdf").exists());
    let read = |id: &str| {
        b.env.advance(60_000);
        b.core.open_paper(id).unwrap();
        b.core.save_paper_position(id, 3, 9, Some(1.5)).unwrap();
    };

    // The removal is synced first, then the reading.
    let path = kept_path(&a, &first);
    a.env.advance(60_000);
    a.core.delete_material(&first).unwrap();
    a.sync();
    read(&first);
    b.sync();
    a.sync();

    // The reading is synced first, then the removal, and it comes back to the reader.
    read(&second);
    b.sync();
    a.env.advance(60_000);
    let later = kept_path(&a, &second);
    a.core.delete_material(&second).unwrap();
    a.sync();
    b.sync();

    for (id, path) in [(&first, path), (&second, later)] {
        for device in [&a, &b] {
            assert!(!device.record(id).exists(), "{id}");
            assert!(!device.local(id, "pdf").exists(), "{id}");
            assert_eq!(device.state(id), None);
        }
        assert!(!github.kept_files().contains(&path));
    }
    assert_eq!(github.kept_files().len(), 1);
}

/// A turn is one number in the record: it costs no file, and of two the later one stands.
#[test]
fn a_turn_sends_no_file_and_two_devices_turning_end_alike() {
    let (github, a, b) = pair();
    let mut png = std::io::Cursor::new(Vec::new());
    image::DynamicImage::new_rgb8(40, 20)
        .write_to(&mut png, image::ImageFormat::Png)
        .unwrap();
    let path = a.env.path("photo.png");
    fs::write(&path, png.into_inner()).unwrap();
    let id = a.take(path);
    a.sync();
    b.sync();
    let kept = github.kept_files();

    a.env.advance(60_000);
    a.core.edit_picture(&id, None, Some(1)).unwrap();
    b.env.advance(120_000);
    b.core.edit_picture(&id, None, Some(3)).unwrap();
    a.sync();
    b.sync();
    a.sync();
    for device in [&a, &b] {
        assert_eq!(device.record_json(&id)["turns"], 3);
    }
    assert_eq!(a.bytes_of(&id, "png"), b.bytes_of(&id, "png"));
    assert_eq!(github.kept_files(), kept);
}

/// The total of what the repository holds, on a device that did not do the removing.
#[test]
fn after_a_removal_both_devices_count_what_is_still_kept() {
    let (_github, a, b) = pair();
    let gone = a.add("gone", 4_000);
    a.add("stays", 6_000);
    a.sync();
    b.sync();
    a.core.delete_material(&gone).unwrap();
    a.sync();
    b.sync();
    for device in [&a, &b] {
        assert_eq!(device.view().stored_bytes, 6_000);
    }
}
