//! Sync with a private repository (PLAN increment 10a, R31): two devices, each its own data
//! folder and clock, and a stand-in for GitHub on this machine.

mod common;
#[path = "common/github.rs"]
mod github;

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;

use common::{Env, SERIES};
use github::{wait_for, GitHub, Hold, REPOSITORY, TOKEN};
use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::app::Core;
use serde_json::{json, Value};

const DAY: i64 = 24 * 3600 * 1000;
const MINUTE: i64 = 60_000;

struct Device {
    env: Env,
    core: Core,
}

/// Each device makes its own ids, as real ones do.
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
    core.install_course(SERIES, &mut |_| {}).expect("install");
    core.set_sync_hosts(github.hosts(), "");
    Device { env, core }
}

impl Device {
    fn setup(&self, first: Option<FirstSync>) -> SyncResult {
        let export = self.env.path("export.zip");
        let export = export.to_str().unwrap();
        self.core
            .sync_setup(REPOSITORY, TOKEN, first, Some(export))
            .expect("setup")
    }

    fn sync(&self) -> SyncResult {
        self.env.advance(MINUTE);
        self.core.sync_now(TOKEN).expect("sync")
    }

    fn in_step(&self) -> SyncResult {
        let done = self.sync();
        assert_eq!(done.outcome, SyncOutcome::InStep, "{done:?}");
        done
    }

    fn step(&self, lecture: &str, n: u32) {
        let segment = format!("{lecture}.S{n:02}");
        self.env.advance(MINUTE);
        self.core
            .set_position(SERIES, lecture, &segment, None, None)
            .unwrap();
    }

    /// Answers the lecture's checks `from..from + n`, rightly.
    fn answer(&self, lecture: &str, from: usize, n: usize) {
        let file = common::course_dir().join(format!("lectures/{lecture}.json"));
        let quizzes = common::json_of(file)["quizzes"].clone();
        for quiz in quizzes.as_array().unwrap().iter().skip(from).take(n) {
            self.env.advance(MINUTE);
            self.core
                .answer_quiz(
                    SERIES,
                    lecture,
                    quiz["quiz_id"].as_str().unwrap(),
                    None,
                    quiz["answer_index"].as_u64().unwrap() as u32,
                    Some(Confidence::High),
                    None,
                )
                .unwrap();
        }
    }

    fn finish(&self, lecture: &str) {
        let file = common::course_dir().join(format!("lectures/{lecture}.json"));
        for segment in common::json_of(file)["segments"].as_array().unwrap() {
            let id = segment["segment_id"].as_str().unwrap();
            self.core.set_step_done(SERIES, lecture, id, true).unwrap();
        }
    }

    fn note(&self, body: &str) {
        self.env.advance(MINUTE);
        self.core
            .save_note(SERIES, "L01", "L01.S09", None, "Mine", body)
            .unwrap();
    }

    fn notes(&self) -> Vec<String> {
        let all = self.core.notes(SERIES, "L01").unwrap();
        all.into_iter().map(|n| n.body_md).collect()
    }

    fn page(&self, topic: &str) -> String {
        self.core.topic_page(SERIES, topic).unwrap().text
    }

    fn write_page(&self, topic: &str, text: impl Fn(&str) -> String) {
        self.env.advance(MINUTE);
        let base = self.page(topic);
        self.core
            .save_topic_page(SERIES, topic, &base, &text(&base))
            .unwrap();
    }

    fn answered(&self) -> usize {
        let journal = self.env.journal();
        journal
            .iter()
            .filter(|e| e["type"] == "quiz_answered")
            .count()
    }

    fn progress(&self, lecture: &str) -> Value {
        self.env.state()["lecture_progress"][lecture].clone()
    }

    fn topics(&self) -> u32 {
        let overview = self.core.knowledge_overview(SERIES).unwrap();
        overview
            .subjects
            .iter()
            .map(|s| s.topics.len() as u32)
            .sum()
    }
}

fn walk(dir: &Path, out: &mut Vec<PathBuf>) {
    for entry in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        if entry.path().is_dir() {
            walk(&entry.path(), out);
        } else {
            out.push(entry.path());
        }
    }
}

/// No file under the device's folder holds the token, in the clear or as Git sends it.
fn no_token_in(device: &Device) {
    use base64::prelude::{Engine, BASE64_STANDARD};
    let basic = BASE64_STANDARD.encode(format!("x-access-token:{TOKEN}"));
    let mut files = Vec::new();
    walk(device.env.dir.path(), &mut files);
    for file in files {
        let bytes = std::fs::read(&file).unwrap();
        let text = String::from_utf8_lossy(&bytes);
        assert!(!text.contains(TOKEN) && !text.contains(&basic), "{file:?}");
    }
}

/// A topic of L01's first checks.
const TOPIC: &str = "math.jacobian";

/// Steps 1 and 2: A finishes L01, writes a note and sets up; B connects.
fn pair() -> (GitHub, Device, Device) {
    let github = GitHub::start();
    let a = device(&github);
    for n in 1..=27 {
        a.step("L01", n);
    }
    a.answer("L01", 0, 2);
    a.answer("L01", 2, 50);
    a.finish("L01");
    a.note("Rows are outputs.");
    let done = a.setup(None);
    assert_eq!(done.outcome, SyncOutcome::InStep, "{done:?}");
    let b = device(&github);
    let done = b.setup(None);
    assert_eq!(done.outcome, SyncOutcome::InStep, "{done:?}");
    assert!(done.changed);
    (github, a, b)
}

#[test]
fn steps_1_and_2_a_second_device_takes_everything_without_a_question() {
    let (github, a, b) = pair();
    let files = github.files();
    for folder in ["knowledge/", "notes/", "state/"] {
        assert!(files.iter().any(|f| f.starts_with(folder)), "{files:?}");
    }
    for file in &files {
        assert!(
            !file.starts_with("local/") && !file.ends_with(".pdf"),
            "{file}"
        );
        assert!(!github.file(file).contains(TOKEN), "{file}");
    }
    assert_eq!(b.progress("L01"), a.progress("L01"));
    assert_eq!(b.progress("L01")["status"], "completed");
    assert_eq!(b.answered(), a.answered());
    assert_eq!(b.notes(), ["Rows are outputs."]);
    assert_eq!(b.topics(), a.topics());
    assert!(b.topics() > 0);
    let status = b.core.sync_status().unwrap();
    assert_eq!(status.repository.as_deref(), Some(REPOSITORY));
    assert!(status.last_success_ms.is_some() && status.problem.is_none());
    // Nothing to do: no new commit.
    let commits = github.commits();
    assert!(!a.in_step().changed);
    b.in_step();
    assert_eq!(github.commits(), commits);
    no_token_in(&a);
    no_token_in(&b);
}

#[test]
fn step_3_offline_work_on_both_devices_is_all_there_after_two_syncs() {
    let (_github, a, b) = pair();
    let before = a.answered();
    // Device A: three checks in L02, and further along.
    a.step("L02", 3);
    a.answer("L02", 0, 3);
    // Device B, later: its own two checks, a page edit, a step not as far.
    b.env.advance(DAY);
    b.step("L02", 2);
    b.answer("L02", 3, 2);
    b.write_page(TOPIC, |page| format!("{page}\nWritten on the iPad.\n"));
    for device in [&a, &b, &a, &b] {
        device.in_step();
    }
    for device in [&a, &b] {
        assert_eq!(device.answered(), before + 5);
        assert!(device.page(TOPIC).contains("Written on the iPad."));
        let quizzes = device.progress("L02")["quizzes"].clone();
        assert_eq!(quizzes.as_object().unwrap().len(), 5, "{quizzes:#}");
        device.env.assert_schema_valid();
        // The further place.
        assert_eq!(device.env.state()["current"]["lecture_id"], "L02");
        let journal = device.env.journal();
        let seqs: Vec<u64> = journal.iter().filter_map(|e| e["seq"].as_u64()).collect();
        assert!(seqs.windows(2).all(|w| w[0] < w[1]), "{seqs:?}");
        let times: Vec<&str> = journal.iter().filter_map(|e| e["ts"].as_str()).collect();
        assert!(times.windows(2).all(|w| w[0] <= w[1]), "{times:?}");
    }
    assert_eq!(a.env.state(), b.env.state());
    // The app opens it and carries on.
    a.answer("L02", 5, 1);
    a.env.assert_schema_valid();
}

#[test]
fn a_concept_answered_on_both_is_the_same_as_answered_on_one() {
    let (_github, a, b) = pair();
    // Two checks of one concept, one on each device; and the same two on one device.
    let file = common::course_dir().join("lectures/L02.json");
    let quizzes = common::json_of(file)["quizzes"].clone();
    let quizzes = quizzes.as_array().unwrap();
    let concept = |n: usize| quizzes[n]["concept_ids"][0].clone();
    let (first, second) = (0..quizzes.len())
        .flat_map(|i| (i + 1..quizzes.len()).map(move |j| (i, j)))
        .find(|&(i, j)| concept(i) == concept(j))
        .expect("two checks of a concept");
    a.answer("L02", first, 1);
    b.env.advance(DAY);
    b.answer("L02", second, 1);
    let alone = device(&GitHub::start());
    alone.answer("L01", 0, 2);
    alone.answer("L02", first, 1);
    alone.env.advance(DAY);
    alone.answer("L02", second, 1);
    for device in [&a, &b, &a] {
        device.in_step();
    }
    let of = |device: &Device| {
        let state = device.env.state();
        let entry = &state["concept_mastery"][concept(first).as_str().unwrap()];
        (entry["mastery"].clone(), entry["evidence_count"].clone())
    };
    assert_eq!(of(&a), of(&alone));
    assert_eq!(of(&b), of(&alone));
}

#[test]
fn step_4_the_same_paragraph_changed_on_both_is_kept_twice_and_said_once_on_each() {
    let (_github, a, b) = pair();
    a.write_page(TOPIC, |page| format!("{page}\nA shared line.\n"));
    a.in_step();
    b.in_step();
    a.write_page(TOPIC, |p| {
        p.replace("A shared line.", "Rows, said the Mac.")
    });
    b.write_page(TOPIC, |p| {
        p.replace("A shared line.", "Columns, said the iPad.")
    });
    for device in [&a, &b, &a, &b] {
        device.in_step();
    }
    for device in [&a, &b] {
        let page = device.page(TOPIC);
        assert!(page.contains("both kept"), "{page}");
        assert!(page.contains("said the Mac") && page.contains("said the iPad"));
        let notices = device.core.sync_notices().unwrap();
        assert_eq!(notices.len(), 1, "{notices:?}");
        assert_eq!(notices[0].kind, SyncNoticeKind::Page);
        assert_eq!(notices[0].topic_id.as_deref(), Some(TOPIC));
        assert!(!notices[0].title.is_empty());
        device.core.sync_notice_seen(&notices[0].id).unwrap();
        device.in_step();
        assert!(device.core.sync_notices().unwrap().is_empty());
    }
}

#[test]
fn a_public_repository_gets_nothing_and_a_check_that_fails_refuses_too() {
    let github = GitHub::start();
    let a = device(&github);
    a.note("Private words.");
    github.set(|s| s.public = true);
    let done = a.setup(None);
    assert_eq!(done.outcome, SyncOutcome::Problem);
    assert_eq!(done.status.problem, Some(SyncProblem::RepositoryPublic));
    assert_eq!(done.status.repository, None);
    assert_eq!(github.commits(), 0);

    github.set(|s| s.public = false);
    assert_eq!(a.setup(None).outcome, SyncOutcome::InStep);
    let commits = github.commits();
    a.note("More private words.");
    // Made public later.
    github.set(|s| s.public = true);
    let done = a.sync();
    assert_eq!(done.status.problem, Some(SyncProblem::RepositoryPublic));
    assert_eq!(github.commits(), commits);
    // The check fails: nothing is sent either.
    github.set(|s| {
        s.public = false;
        s.api_fails = Some(500);
    });
    let done = a.sync();
    assert_eq!(done.outcome, SyncOutcome::CheckFailed);
    assert_eq!(github.commits(), commits);
    let pushes = |g: &GitHub| {
        let seen = g.seen.lock().unwrap();
        seen.iter()
            .filter(|r| r.contains("git-receive-pack"))
            .count()
    };
    let before = pushes(&github);
    a.sync();
    assert_eq!(pushes(&github), before);
    // Private again: syncing resumes.
    github.set(|s| s.api_fails = None);
    let done = a.in_step();
    assert_eq!(done.status.problem, None);
    assert!(github.commits() > commits);
}

#[test]
fn step_6_offline_is_not_a_problem_and_the_app_goes_on() {
    let (github, a, _b) = pair();
    let last = a.core.sync_status().unwrap().last_success_ms;
    let mut gone = github.hosts();
    gone.api = "http://127.0.0.1:9/api".into();
    gone.git = "http://127.0.0.1:9".into();
    a.core.set_sync_hosts(gone, "");
    a.step("L02", 2);
    a.answer("L02", 0, 1);
    a.note("Written on a plane.");
    let done = a.sync();
    assert_eq!(done.outcome, SyncOutcome::Offline);
    assert_eq!(done.status.problem, None);
    assert_eq!(done.status.last_success_ms, last);
    assert!(!done.changed);
    assert_eq!(a.notes().len(), 2);
}

#[test]
fn step_7_both_sides_with_data_are_asked_about_and_join_keeps_everything() {
    let (github, a, _b) = pair();
    let c = device(&github);
    for lecture in ["L01", "L02", "L03"] {
        c.step(lecture, 2);
    }
    c.answer("L03", 0, 1);
    c.note("From the third.");
    let commits = github.commits();
    let asked = c.setup(None);
    assert_eq!(asked.outcome, SyncOutcome::NeedsChoice, "{asked:?}");
    let (here, there) = (asked.device.unwrap(), asked.place.unwrap());
    assert_eq!((here.lessons, here.notes), (3, 1), "{here:?}");
    assert_eq!((there.lessons, there.notes), (1, 1), "{there:?}");
    assert!(here.topics > 0 && there.topics > 0);
    assert!(here.last_used_ms.is_some() && there.last_used_ms.is_some());
    // Asking keeps and sends nothing.
    assert_eq!(github.commits(), commits);
    assert_eq!(c.core.sync_status().unwrap().repository, None);

    let both = a.answered() + 1;
    assert_eq!(c.setup(Some(FirstSync::Join)).outcome, SyncOutcome::InStep);
    a.in_step();
    for device in [&a, &c] {
        assert_eq!(device.answered(), both);
        for lecture in ["L01", "L02", "L03"] {
            assert_ne!(device.progress(lecture)["status"], Value::Null, "{lecture}");
        }
        assert_eq!(device.progress("L01")["status"], "completed");
        let mut notes = device.notes();
        notes.sort();
        assert_eq!(notes, ["From the third.", "Rows are outputs."]);
        device.env.assert_schema_valid();
    }
}

#[test]
fn step_7_use_what_is_in_github_exports_first() {
    let (_github, _a, _b) = pair();
    let c = device(&_github);
    c.answer("L03", 0, 1);
    c.note("Only on the third.");
    assert_eq!(
        c.setup(Some(FirstSync::UsePlace)).outcome,
        SyncOutcome::InStep
    );
    assert_eq!(c.notes(), ["Rows are outputs."]);
    assert_eq!(c.answered(), _a.answered());
    let zip = std::fs::File::open(c.env.path("export.zip")).unwrap();
    let mut zip = zip::ZipArchive::new(zip).unwrap();
    let mut kept = String::new();
    for i in 0..zip.len() {
        use std::io::Read;
        let mut bytes = Vec::new();
        zip.by_index(i).unwrap().read_to_end(&mut bytes).unwrap();
        kept.push_str(&String::from_utf8_lossy(&bytes));
    }
    assert!(kept.contains("Only on the third."));
    assert!(!kept.contains(TOKEN));
}

#[test]
fn use_what_is_on_this_device_replaces_what_is_there() {
    let (github, a, _b) = pair();
    let c = device(&github);
    c.note("Only on the third.");
    c.answer("L03", 0, 1);
    assert_eq!(
        c.setup(Some(FirstSync::UseDevice)).outcome,
        SyncOutcome::InStep
    );
    assert_eq!(c.notes(), ["Only on the third."]);
    assert!(!github.files().is_empty());
    assert!(!github
        .files()
        .iter()
        .any(|f| { f.ends_with(".md") && github.file(f).contains("Rows are outputs.") }));
    // Git keeps what was there.
    assert!(github.commits() > 1);
    a.in_step();
    assert_eq!(a.notes(), ["Only on the third."]);
}

#[test]
fn step_8_an_erased_topic_goes_everywhere_and_a_stale_copy_does_not_bring_it_back() {
    let (_github, a, b) = pair();
    a.write_page(TOPIC, |page| format!("{page}\nERASE-ME-MARK\n"));
    a.in_step();
    b.in_step();
    assert!(b.page(TOPIC).contains("ERASE-ME-MARK"));
    let page = format!("learner_repo/knowledge/wiki/topics/{TOPIC}.md");
    let stale = std::fs::read(b.env.path(&page)).unwrap();
    a.env.advance(DAY);
    a.core.erase_topic(TOPIC).unwrap();
    a.in_step();
    b.in_step();
    // Erased from every file, and not only from the page.
    let holds = |d: &Device| {
        let mut files = Vec::new();
        walk(&d.env.path("learner_repo/knowledge"), &mut files);
        files
            .iter()
            .any(|f| String::from_utf8_lossy(&std::fs::read(f).unwrap()).contains("ERASE-ME-MARK"))
    };
    assert!(!holds(&b));
    // A copy of the page from before, as a restored backup has it.
    std::fs::create_dir_all(b.env.path(&page).parent().unwrap()).unwrap();
    std::fs::write(b.env.path(&page), stale).unwrap();
    b.core.sync_stop().unwrap();
    assert_eq!(b.setup(Some(FirstSync::Join)).outcome, SyncOutcome::InStep);
    a.in_step();
    assert!(!holds(&a) && !holds(&b));
}

#[test]
fn step_9_an_expired_token_is_one_problem_and_signing_in_again_clears_it() {
    let (github, a, _b) = pair();
    github.set(|s| s.expired = true);
    a.note("Not yet sent.");
    let done = a.sync();
    assert_eq!(done.outcome, SyncOutcome::Problem);
    assert_eq!(done.status.problem, Some(SyncProblem::SignInEnded));
    github.set(|s| s.expired = false);
    assert_eq!(a.in_step().status.problem, None);
    a.core
        .export_data(a.env.path("all.zip").to_str().unwrap())
        .unwrap();
    no_token_in(&a);
}

#[test]
fn stopping_keeps_every_file_on_both_sides_and_setup_lists_and_checks() {
    let (github, a, _b) = pair();
    let files = github.files();
    a.core.sync_stop().unwrap();
    assert_eq!(a.core.sync_status().unwrap().repository, None);
    assert_eq!(
        a.core.sync_now(TOKEN).unwrap().outcome,
        SyncOutcome::NotSetUp
    );
    assert_eq!(a.notes(), ["Rows are outputs."]);
    assert_eq!(github.files(), files);
    assert!(!a.env.path("local/sync").exists() && !a.env.path("local/sync-git").exists());

    let repositories = a.core.sync_repositories(TOKEN).unwrap();
    assert_eq!(repositories[0].name, REPOSITORY);
    assert!(repositories[0].private);
    let missing = a
        .core
        .sync_setup("learner/nothing", TOKEN, None, None)
        .unwrap();
    assert_eq!(missing.status.problem, Some(SyncProblem::RepositoryMissing));
    assert!(a.core.sync_setup("not a name", TOKEN, None, None).is_err());

    // Someone's other repository is left alone.
    let other = GitHub::start();
    other.put("main.py", "print()\n");
    let c = device(&other);
    let done = c.setup(None);
    assert_eq!(done.outcome, SyncOutcome::NotForLearning);
    assert_eq!(other.commits(), 1);
}

#[test]
fn a_repository_with_only_the_files_github_starts_it_with_counts_as_empty() {
    let github = GitHub::start();
    let starters = [
        "README.md",
        "LICENSE",
        "LICENCE.txt",
        "COPYING",
        ".gitignore",
        ".gitattributes",
    ];
    for name in starters {
        github.put(name, &format!("# {name}\n"));
    }
    let a = device(&github);
    a.note("Kept.");
    let done = a.setup(None);
    assert_eq!(done.outcome, SyncOutcome::InStep, "{done:?}");
    let files = github.files();
    assert!(files.iter().any(|f| f.starts_with("notes/")), "{files:?}");
    for name in starters {
        assert_eq!(github.file(name), format!("# {name}\n"));
        assert!(!a.env.path(&format!("learner_repo/{name}")).exists());
    }
}

#[test]
fn signing_in_with_a_code_waits_for_a_client_id() {
    let github = GitHub::start();
    let a = device(&github);
    assert!(!a.core.sync_info().device_sign_in);
    assert!(a.core.sync_device_code().is_err());
    a.core.set_sync_hosts(github.hosts(), "Iv1.test");
    assert!(a.core.sync_info().device_sign_in);
    let code = a.core.sync_device_code().unwrap();
    assert_eq!(code.user_code, "WXYZ-1234");
    let token = a.core.sync_device_token(&code.device_code).unwrap();
    assert_eq!(token.as_deref(), Some(TOKEN));
}

#[test]
fn older_notes_changed_on_both_devices_keep_both_and_a_deletion_travels() {
    let (_github, a, b) = pair();
    let path = format!("learner_repo/notes/{SERIES}.jsonl");
    let line = |id: &str, body: &str| {
        let anchor = json!({"kind": "segment", "lecture_id": "L01", "segment_id": "L01.S09"});
        format!(
            "{}\n",
            json!({"note_id": id, "title": "Old", "body_md": body, "anchor": anchor,
                "created_at": "2027-01-02T10:00:00.000Z",
                "updated_at": "2027-01-03T10:00:00.000Z"})
        )
    };
    let (kept, gone) = ("N-abc123-0a1b2c3d", "N-abc124-0a1b2c3d");
    let write = |d: &Device, text: String| std::fs::write(d.env.path(&path), text).unwrap();
    write(&a, line(kept, "first") + &line(gone, "DELETE-ME"));
    a.in_step();
    b.in_step();
    // The plugin on A's side edits one; B deletes the other.
    assert_eq!(b.notes().len(), 3);
    write(&a, line(kept, "said on A") + &line(gone, "DELETE-ME"));
    b.core.delete_note(SERIES, gone).unwrap();
    let on_b = std::fs::read_to_string(b.env.path(&path)).unwrap();
    assert!(!on_b.contains("DELETE-ME"));
    write(&b, line(kept, "said on B"));
    for device in [&a, &b, &a] {
        device.in_step();
    }
    for device in [&a, &b] {
        let text = std::fs::read_to_string(device.env.path(&path)).unwrap();
        assert!(!text.contains("DELETE-ME"), "{text}");
        assert!(
            text.contains("said on A") && text.contains("said on B"),
            "{text}"
        );
        assert!(!device.notes().contains(&"DELETE-ME".to_string()));
    }
}

#[test]
fn a_sync_holds_nothing_up_and_keeps_what_is_written_meanwhile() {
    let (github, a, b) = pair();
    a.note("From the Mac.");
    a.in_step();
    let hold = Arc::new(Hold::default());
    github.set(|s| s.hold = Some(hold.clone()));
    std::thread::scope(|scope| {
        let running = scope.spawn(|| b.sync());
        wait_for(|| hold.reached.load(Ordering::SeqCst));
        assert!(b.core.sync_status().unwrap().syncing);
        assert_eq!(
            b.core.sync_now(TOKEN).unwrap().outcome,
            SyncOutcome::AlreadyRunning
        );
        b.answer("L02", 0, 1);
        b.note("Written while it ran.");
        // GitHub still hasn't answered, so neither waited for the sync.
        assert!(!running.is_finished() && b.core.sync_status().unwrap().syncing);
        hold.open.store(true, Ordering::SeqCst);
        let done = running.join().unwrap();
        assert_eq!(done.outcome, SyncOutcome::InStep, "{done:?}");
        assert!(!done.status.syncing);
    });
    github.set(|s| s.hold = None);
    b.in_step();
    a.in_step();
    for device in [&a, &b] {
        assert_eq!(device.notes().len(), 3);
        assert!(device.progress("L02")["quizzes"].is_object());
        device.env.assert_schema_valid();
    }
}

#[test]
fn questions_asked_on_both_devices_are_both_kept_with_their_conversation_and_plan() {
    let (github, a, b) = pair();
    let asks = |d: &Device, n: u32, text: &str| {
        d.env.advance(MINUTE);
        common::ask(&d.core, n, "L02", "L02.S02", text);
    };
    asks(&a, 1, "what is a pytree?");
    b.env.advance(DAY);
    asks(&b, 2, "what is a Jacobian?");
    for device in [&a, &b, &a] {
        device.in_step();
    }
    assert!(github
        .files()
        .iter()
        .any(|f| f.starts_with("conversations/")));
    for device in [&a, &b] {
        let thread = device.core.lesson_transcript(SERIES, "L02").unwrap();
        let text = format!("{thread:?}");
        assert!(text.contains("what is a pytree?"), "{text}");
        assert!(text.contains("what is a Jacobian?"), "{text}");
        let state = device.env.state();
        assert_eq!(state["questions"].as_object().unwrap().len(), 2);
        device.env.assert_schema_valid();
    }
    assert_eq!(a.env.state(), b.env.state());
    // Switched off: conversations stay on the device.
    a.core.sync_set_include_conversations(false).unwrap();
    let before = github.files().len();
    asks(&a, 3, "what is vmap?");
    a.in_step();
    b.in_step();
    let thread = b.core.lesson_transcript(SERIES, "L02").unwrap();
    assert!(!format!("{thread:?}").contains("what is vmap?"));
    assert!(github.files().len() >= before);
}

// Slice 8b (R29.21, acceptance 13). The files are written as the reader writes them.

const PAPER: &str = "arxiv-1706.03762";

fn record_path() -> String {
    format!("learner_repo/papers/{PAPER}/paper.json")
}

fn thread_path() -> String {
    format!("learner_repo/conversations/papers/{PAPER}.jsonl")
}

fn pin(id: &str) -> Value {
    json!({"pin_id": id, "page": 3, "quote": id, "rects": [],
           "created_at": "2027-01-05T10:00:00Z"})
}

impl Device {
    fn write(&self, path: &str, text: &str) {
        let path = self.env.path(path);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, text).unwrap();
    }

    fn read(&self, path: &str) -> String {
        std::fs::read_to_string(self.env.path(path)).unwrap_or_default()
    }

    fn record(&self) -> Value {
        serde_json::from_str(&self.read(&record_path())).unwrap()
    }

    fn change_pins(&self, change: impl FnOnce(&mut Vec<Value>)) {
        let mut record = self.record();
        change(record["pins"].as_array_mut().unwrap());
        self.write(&record_path(), &record.to_string());
    }

    fn pins(&self) -> Vec<String> {
        let record = self.record();
        let pins = record["pins"].as_array().unwrap().iter();
        let mut ids: Vec<String> = pins
            .map(|p| p["pin_id"].as_str().unwrap().to_string())
            .collect();
        ids.sort();
        ids
    }

    fn say(&self, id: &str, minute: u32) {
        let line = json!({"msg_id": id, "ts": format!("2027-01-05T10:{minute:02}:00Z"),
                          "role": "learner", "page": 3, "text_md": id});
        let thread = self.read(&thread_path());
        self.write(&thread_path(), &format!("{thread}{line}\n"));
    }

    fn said(&self) -> Vec<String> {
        self.read(&thread_path())
            .lines()
            .map(|line| serde_json::from_str::<Value>(line).unwrap())
            .map(|m| m["msg_id"].as_str().unwrap().to_string())
            .collect()
    }
}

/// Two devices that hold the same paper with one pin.
fn paper_pair() -> (GitHub, Device, Device) {
    let github = GitHub::start();
    let a = device(&github);
    let record = json!({"paper_id": PAPER, "title": "Attention", "pins": [pin("PIN-0")]});
    a.write(&record_path(), &record.to_string());
    a.write(&format!("local/papers/{PAPER}.pdf"), "%PDF-1.7");
    let b = device(&github);
    for device in [&a, &b] {
        let done = device.setup(None);
        assert_eq!(done.outcome, SyncOutcome::InStep, "{done:?}");
    }
    assert_eq!(b.pins(), ["PIN-0"]);
    (github, a, b)
}

#[test]
fn a_paper_pinned_and_asked_about_on_two_devices_keeps_both() {
    let (github, a, b) = paper_pair();
    a.change_pins(|pins| pins.push(pin("PIN-A")));
    // B is later in time but syncs second, so its lines have to go in between.
    b.change_pins(|pins| pins.push(pin("PIN-B")));
    a.say("A-1", 1);
    a.say("A-3", 3);
    b.say("B-2", 2);
    for device in [&a, &b, &a] {
        device.in_step();
    }
    for device in [&a, &b] {
        assert_eq!(device.pins(), ["PIN-0", "PIN-A", "PIN-B"]);
        assert_eq!(device.said(), ["A-1", "B-2", "A-3"]);
    }
    assert!(github.files().iter().all(|f| !f.ends_with(".pdf")));

    // A pin removed on one device and untouched on the other is removed.
    a.change_pins(|pins| pins.retain(|p| p["pin_id"] != "PIN-0"));
    b.change_pins(|pins| pins.push(pin("PIN-C")));
    for device in [&a, &b, &a] {
        device.in_step();
    }
    for device in [&a, &b] {
        assert_eq!(device.pins(), ["PIN-A", "PIN-B", "PIN-C"]);
    }

    // Clearing the conversation travels.
    std::fs::remove_file(a.env.path(&thread_path())).unwrap();
    a.in_step();
    b.in_step();
    assert!(!b.env.path(&thread_path()).exists());
}

#[test]
fn with_conversations_off_a_paper_thread_stays_and_pins_still_merge() {
    let (github, a, b) = paper_pair();
    a.core.sync_set_include_conversations(false).unwrap();
    a.say("A-1", 1);
    a.change_pins(|pins| pins.push(pin("PIN-A")));
    b.say("B-2", 2);
    b.change_pins(|pins| pins.push(pin("PIN-B")));
    for device in [&b, &a, &b] {
        device.in_step();
    }
    assert_eq!(a.said(), ["A-1"]);
    assert_eq!(b.said(), ["B-2"]);
    assert!(github
        .file(&thread_path()["learner_repo/".len()..])
        .contains("B-2"));
    for device in [&a, &b] {
        assert_eq!(device.pins(), ["PIN-0", "PIN-A", "PIN-B"]);
    }

    // The export carries the thread, and importing it brings it back.
    let export = a.env.path("papers.zip");
    let export = export.to_str().unwrap();
    a.core.export_data(export).unwrap();
    std::fs::remove_file(a.env.path(&thread_path())).unwrap();
    a.core.import_data(export).unwrap();
    assert_eq!(a.said(), ["A-1"]);
    // A course's reset leaves it alone.
    a.core.reset_progress(SERIES).unwrap();
    assert_eq!(a.said(), ["A-1"]);
}
