//! R14 and R15: durability, preservation of unknown data, export, import and recovery.

mod common;

use std::io::Write;

use common::*;
use rust_lib_learning_studio::api::studio::Studio;
use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::app::Core;
use serde_json::{json, Value};

const QUESTION: &str = "Wait, what is a Jacobian?";

#[test]
fn a_crash_at_any_write_boundary_recovers() {
    let mut boundaries = 0;
    loop {
        let (env, core) = Env::installed();
        core.set_position(SERIES, "L01", "L01.S09", None, None)
            .unwrap();
        let before = env.state()["version"].as_u64().unwrap();
        core.faults.crash_after(boundaries);
        let request = AskRequest {
            request_id: "33333333-3333-4333-8333-000000000001".into(),
            series_id: SERIES.into(),
            lecture_id: "L01".into(),
            segment_id: Some("L01.S09".into()),
            media_id: None,
            media_time_s: None,
            question_text: QUESTION.into(),
            page_id: None,
            about: None,
        };
        let crashed = core.ask(&request).is_err();
        drop(core);

        let core = env.core();
        let view = core.lecture_view(SERIES, "L01").unwrap();
        env.assert_schema_valid();
        let version = env.state()["version"].as_u64().unwrap();
        // All or nothing.
        if view.added_min == 0.0 {
            assert_eq!(version, before, "boundary {boundaries}");
        } else {
            assert_eq!((view.added_min, version), (6.0, before + 1));
        }
        // The retry completes the work exactly once.
        assert_eq!(core.ask(&request).unwrap().added.len(), 4);
        let ids: Vec<Value> = env
            .journal()
            .iter()
            .map(|e| e["event_id"].clone())
            .collect();
        let mut unique = ids.clone();
        unique.sort_by_key(Value::to_string);
        unique.dedup();
        assert_eq!(unique.len(), ids.len(), "boundary {boundaries}");
        assert!(!env.path(&format!("local/txn.{SERIES}.json")).exists());
        if !crashed {
            break;
        }
        boundaries += 1;
    }
    assert!(boundaries >= 8, "{boundaries}");
}

#[test]
fn unknown_keys_written_by_the_plugin_survive() {
    let (env, core) = Env::installed();
    ask(&core, 1, "L01", "L01.S09", QUESTION);
    drop(core);
    let mut state = env.state();
    let extra = json!({
        "proposition_mastery": { "p1": { "mastery": 0.5, "note": "ünï\u{2028}" } },
        "probe_history": [{ "at": 1.25, "big": 123456789012345678u64 }],
        "active_probe": { "probe_id": "x" },
        "something_new": [1, 0.1, -3],
    });
    for (key, value) in extra.as_object().unwrap() {
        state[key] = value.clone();
    }
    std::fs::write(env.state_path(), state.to_string()).unwrap();
    let course_overlay = env.path(&format!(
        "learner_repo/overlays/{SERIES}/course.overlay.json"
    ));
    std::fs::write(&course_overlay, br#"{"lessons":[{"lesson_id":"SUP-1"}]}"#).unwrap();

    let core = env.core();
    core.set_step_done(SERIES, "L01", "L01.S01", true).unwrap();
    let after = env.state();
    for (key, value) in extra.as_object().unwrap() {
        assert_eq!(after[key].to_string(), value.to_string(), "{key}");
    }
    assert_eq!(
        std::fs::read(course_overlay).unwrap(),
        br#"{"lessons":[{"lesson_id":"SUP-1"}]}"#
    );
}

#[test]
fn corrupt_state_is_never_overwritten() {
    let (env, core) = Env::installed();
    ask(&core, 1, "L01", "L01.S09", QUESTION);
    drop(core);
    std::fs::write(env.state_path(), "{ torn").unwrap();
    let core = env.core();
    let kind = |r: Result<CourseOverview, StudioError>| r.unwrap_err().kind;
    assert_eq!(kind(core.course_overview(SERIES)), ErrorKind::CorruptState);
    assert!(core.set_step_done(SERIES, "L01", "L01.S01", true).is_err());
    assert_eq!(std::fs::read(env.state_path()).unwrap(), b"{ torn");
    assert_eq!(core.library().unwrap()[0].lectures_completed, 0);

    let zip = env.path("rescue.zip");
    core.export_data(zip.to_str().unwrap()).unwrap();
    core.start_fresh().unwrap();
    assert_eq!(core.course_overview(SERIES).unwrap().lectures_completed, 0);
    let aside = std::fs::read_dir(env.dir.path())
        .unwrap()
        .flatten()
        .find(|e| {
            e.file_name()
                .to_string_lossy()
                .starts_with("learner_repo.corrupt-")
        })
        .expect("old tree kept");
    let old = aside
        .path()
        .join(format!("state/{SERIES}/learner_state.json"));
    assert_eq!(std::fs::read(old).unwrap(), b"{ torn");
}

#[test]
fn export_reset_import_restores_the_same_state() {
    let (env, core) = Env::installed();
    ask(&core, 1, "L01", "L01.S09", QUESTION);
    core.save_note(SERIES, "L01", "L01.S09", None, "n", "kept")
        .unwrap();
    let state = std::fs::read(env.state_path()).unwrap();
    let zip = env.path("export.zip");
    let zip = zip.to_str().unwrap();
    core.export_data(zip).unwrap();

    core.reset_progress(SERIES).unwrap();
    assert!(!env.state_path().exists());
    assert_eq!(core.lecture_view(SERIES, "L01").unwrap().added_min, 0.0);
    assert_eq!(core.notes(SERIES, "L01").unwrap().len(), 1);

    core.import_data(zip).unwrap();
    assert_eq!(std::fs::read(env.state_path()).unwrap(), state);
    assert_eq!(core.lecture_view(SERIES, "L01").unwrap().added_min, 6.0);
    assert!(std::fs::read_dir(env.dir.path())
        .unwrap()
        .flatten()
        .any(|e| e
            .file_name()
            .to_string_lossy()
            .starts_with("learner_repo.replaced-")));
}

#[test]
fn hostile_archives_change_nothing() {
    let (env, core) = Env::installed();
    ask(&core, 1, "L01", "L01.S09", QUESTION);
    let state = std::fs::read(env.state_path()).unwrap();
    let path = env.path("bad.zip");
    let options = zip::write::SimpleFileOptions::default();
    let names = [
        "../escape",
        "learner_repo/../../escape",
        "/learner_repo/x",
        "other/x",
        "learner_repo\\..\\x",
    ];
    for name in names {
        let mut zip = zip::ZipWriter::new(std::fs::File::create(&path).unwrap());
        zip.start_file("learner_repo/state/ok.json", options)
            .unwrap();
        zip.write_all(b"{}").unwrap();
        zip.start_file(name, options).unwrap();
        zip.write_all(b"x").unwrap();
        zip.finish().unwrap();
        let error = core.import_data(path.to_str().unwrap()).unwrap_err();
        assert_eq!(error.kind, ErrorKind::Invalid, "{name}");
    }
    let mut zip = zip::ZipWriter::new(std::fs::File::create(&path).unwrap());
    zip.add_symlink("learner_repo/link", "/etc/passwd", options)
        .unwrap();
    zip.finish().unwrap();
    assert!(core.import_data(path.to_str().unwrap()).is_err());
    std::fs::write(&path, b"not a zip").unwrap();
    assert!(core.import_data(path.to_str().unwrap()).is_err());
    assert_eq!(std::fs::read(env.state_path()).unwrap(), state);
    assert!(!env.path("escape").exists());
}

#[test]
fn an_interrupted_import_is_finished_on_the_next_launch() {
    let (env, core) = Env::installed();
    ask(&core, 1, "L01", "L01.S09", QUESTION);
    drop(core);
    let state = std::fs::read(env.state_path()).unwrap();
    std::fs::create_dir_all(env.path(".import")).unwrap();
    std::fs::rename(env.path("learner_repo"), env.path(".import/learner_repo")).unwrap();
    std::fs::write(env.path(".import/complete"), b"").unwrap();
    env.core();
    assert_eq!(std::fs::read(env.state_path()).unwrap(), state);
    assert!(!env.path(".import").exists());
}

fn kind_of<T>(opened: Result<T, StudioError>) -> Option<ErrorKind> {
    opened.err().map(|e| e.kind)
}

#[test]
fn a_second_core_is_refused_before_it_can_touch_anything() {
    let (env, core) = Env::installed();
    let half_written = env.path("local/settings.json.tmp");
    std::fs::write(&half_written, "{").unwrap();
    let error = Core::open(env.config()).err().expect("refused");
    assert_eq!(error.kind, ErrorKind::AlreadyOpen);
    assert!(error.message.contains("already open"));
    assert!(half_written.exists(), "the refused open swept");
    drop(core);
    env.core();
}

#[test]
fn opening_again_in_one_process_shares_the_core() {
    let env = Env::new();
    let first = Studio::open(env.config()).unwrap();
    let second = Studio::open(env.config()).unwrap();
    assert_eq!(
        kind_of(Core::open(env.config())),
        Some(ErrorKind::AlreadyOpen)
    );
    drop(first);
    assert_eq!(
        kind_of(Core::open(env.config())),
        Some(ErrorKind::AlreadyOpen)
    );
    drop(second);
    Core::open(env.config()).unwrap();
}

/// The other process of the test below; does nothing in an ordinary run.
#[test]
fn child_holds_the_data_directory() {
    let Ok(dir) = std::env::var("LS_HOLD_DIR") else {
        return;
    };
    let _core = Core::open(CoreConfig {
        data_dir: dir.clone(),
        catalog_json: asset("catalog.json"),
        pins_json: asset("course_pins.json"),
        raw_base_url: None,
        profile_root: None,
    })
    .unwrap();
    std::fs::write(std::path::Path::new(&dir).join("held"), "").unwrap();
    std::thread::sleep(std::time::Duration::from_secs(60));
}

#[test]
fn the_lock_keeps_another_process_out_and_dies_with_it() {
    let env = Env::new();
    let mut child = std::process::Command::new(std::env::current_exe().unwrap())
        .args(["--exact", "child_holds_the_data_directory"])
        .env("LS_HOLD_DIR", env.dir.path())
        .stdout(std::process::Stdio::null())
        .spawn()
        .unwrap();
    for _ in 0..600 {
        if env.path("held").exists() {
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(50));
    }
    let refused = kind_of(Studio::open(env.config()));
    child.kill().unwrap();
    child.wait().unwrap();
    assert_eq!(refused, Some(ErrorKind::AlreadyOpen));
    Studio::open(env.config()).unwrap();
}
