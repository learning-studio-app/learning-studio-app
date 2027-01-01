//! R1–R3: installing, updating, removing and media, against a local HTTP server.

mod common;

use common::*;
use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::app::Core;
use serde_json::{json, Value};

fn availability(core: &Core) -> Availability {
    core.library()
        .unwrap()
        .into_iter()
        .find(|c| c.series_id == SERIES)
        .unwrap()
        .availability
}

fn install_error(env: &Env, core: &Core) -> ErrorKind {
    let error = core.install_course(SERIES, &mut |_| {}).unwrap_err();
    assert_eq!(availability(core), Availability::Available);
    let courses = env.path(&format!("courses/{SERIES}"));
    assert_eq!(
        std::fs::read_dir(courses).map_or(0, |d| d.count()),
        0,
        "no partial course"
    );
    error.kind
}

#[test]
fn install_reports_progress_and_persists() {
    let env = Env::new();
    let core = env.core();
    assert_eq!(availability(&core), Availability::Available);
    assert_eq!(
        core.course_overview(SERIES).unwrap_err().kind,
        ErrorKind::NotFound
    );
    let mut seen = Vec::new();
    core.install_course(SERIES, &mut |p| seen.push(p)).unwrap();
    let last = seen.last().unwrap();
    assert!(last.done && last.files_done == 27 && last.files_total == 27);
    assert!(seen.iter().rev().skip(1).all(|p| !p.done));
    drop(core);

    let core = env.core();
    assert_eq!(availability(&core), Availability::Installed);
    assert_eq!(core.library().unwrap()[0].series_id, SERIES);
    let overview = core.course_overview(SERIES).unwrap();
    assert_eq!(overview.lectures_total, 24);
    assert_eq!(overview.phases.len(), 6);
    let resume = overview.resume.unwrap();
    assert!(!resume.started && resume.step_number == 1 && resume.lecture_id == "L01");
    let manifest = json_of(env.path(&format!(
        "courses/{SERIES}/{}/manifest.json",
        overview.commit
    )));
    assert_eq!(manifest["files"].as_object().unwrap().len(), 27);
}

#[test]
fn install_failures_leave_nothing_behind() {
    let env = Env::new();
    let core = env.core();
    let path = "lectures/L07.json";
    let cases = [
        (Fault::Status(404), ErrorKind::NotFound),
        (Fault::Status(503), ErrorKind::Server),
        (Fault::Truncate, ErrorKind::Server),
        (Fault::Body(b"{ not json".to_vec()), ErrorKind::Integrity),
        (
            Fault::Body(vec![b' '; 6 * 1024 * 1024]),
            ErrorKind::Integrity,
        ),
    ];
    for (fault, expected) in cases {
        env.server.heal();
        env.server.fail(path, fault);
        assert_eq!(install_error(&env, &core), expected);
    }
    env.server.heal();
    env.server.fail(
        "course.json",
        Fault::Body(br#"{"schema_version": 2}"#.to_vec()),
    );
    assert_eq!(install_error(&env, &core), ErrorKind::NeedsNewerApp);
    env.server.heal();
    core.install_course(SERIES, &mut |_| {}).unwrap();

    let mut offline = env.config();
    offline.raw_base_url = Some("http://127.0.0.1:1".into());
    let dir = tempfile::tempdir().unwrap();
    offline.data_dir = dir.path().to_string_lossy().into_owned();
    let error = Core::open(offline)
        .unwrap()
        .install_course(SERIES, &mut |_| {})
        .unwrap_err();
    assert_eq!(error.kind, ErrorKind::Offline);
}

#[test]
fn hostile_index_paths_are_refused_before_any_request() {
    let env = Env::new();
    let core = env.core();
    for bad in [
        "../../etc/passwd",
        "/etc/passwd",
        "a\\b.json",
        "a b.json",
        "x/./y.json",
    ] {
        let mut index = json_of(course_dir().join("course.json"));
        index["files"]["concept_graph"] = json!(bad);
        env.server.heal();
        env.server
            .fail("course.json", Fault::Body(index.to_string().into_bytes()));
        env.server.hits.lock().unwrap().clear();
        assert_eq!(install_error(&env, &core), ErrorKind::Integrity, "{bad}");
        assert_eq!(*env.server.hits.lock().unwrap(), ["course.json"], "{bad}");
    }
}

#[test]
fn install_can_be_cancelled() {
    let env = Env::new();
    let core = env.core();
    let error = core
        .install_course(SERIES, &mut |p| {
            if p.files_done == 3 {
                core.cancel_downloads(SERIES);
            }
        })
        .unwrap_err();
    assert_eq!(error.kind, ErrorKind::Cancelled);
    assert_eq!(availability(&core), Availability::Available);
    core.install_course(SERIES, &mut |_| {}).unwrap();
}

#[test]
fn media_is_verified_cached_and_resumed() {
    let (env, core) = Env::installed();
    let detail = core.lecture_detail(SERIES, "L01").unwrap();
    assert!(detail.media_bytes > 0 && detail.media_bytes_cached == 0);
    assert!(!detail.row.media_cached);

    let file = "media/lecture_01/l01_jax_execution_pipeline.png";
    env.server.fail(file, Fault::Body(vec![0; 10]));
    let error = core
        .download_media(SERIES, Some("L01"), &mut |_| {})
        .unwrap_err();
    assert_eq!(error.kind, ErrorKind::Integrity);
    env.server.heal();
    env.server.hits.lock().unwrap().clear();
    let mut seen = Vec::new();
    core.download_media(SERIES, Some("L01"), &mut |p| seen.push(p))
        .unwrap();
    assert!(seen.last().unwrap().done);
    assert_eq!(seen.last().unwrap().bytes_done, detail.media_bytes);
    // Files fetched before the failure are not fetched again.
    let first = env.server.hits.lock().unwrap().len();
    assert!(first >= 1 && first <= seen[0].files_total as usize);

    env.server.hits.lock().unwrap().clear();
    core.download_media(SERIES, Some("L01"), &mut |_| {})
        .unwrap();
    assert!(env.server.hits.lock().unwrap().is_empty());
    assert!(core.lecture_detail(SERIES, "L01").unwrap().row.media_cached);
    let storage = &core.storage().unwrap()[0];
    assert_eq!(storage.media_bytes_cached, detail.media_bytes);
    assert!(storage.media_bytes_total > storage.media_bytes_cached);
    assert!(storage.text_bytes > 1_000_000);

    let view = core.lecture_view(SERIES, "L01").unwrap();
    let media: Vec<MediaView> = view
        .items
        .iter()
        .filter_map(|i| match i {
            TimelineItem::Step(s) => s.media.clone(),
            _ => None,
        })
        .collect();
    assert!(media.iter().any(|m| m.local_path.is_some()));
    assert!(media
        .iter()
        .filter_map(|m| m.clip.as_ref())
        .all(|c| c.url.starts_with("https://www.youtube.com/watch?v=")));

    core.remove_media(SERIES).unwrap();
    assert_eq!(core.storage().unwrap()[0].media_bytes_cached, 0);
    core.download_step_media(SERIES, "L01", "L01.M3", &mut |_| {})
        .unwrap();
    assert!(core.storage().unwrap()[0].media_bytes_cached > 0);

    let cancelled = core
        .download_media(SERIES, None, &mut |_| core.cancel_downloads(SERIES))
        .unwrap_err();
    assert_eq!(cancelled.kind, ErrorKind::Cancelled);
}

#[test]
fn removing_a_course_keeps_learner_data() {
    let (env, core) = Env::installed();
    ask(&core, 1, "L01", "L01.S09", "Wait, what is a Jacobian?");
    let state = std::fs::read(env.state_path()).unwrap();
    core.remove_course(SERIES).unwrap();
    assert_eq!(availability(&core), Availability::Available);
    assert_eq!(std::fs::read(env.state_path()).unwrap(), state);
    core.install_course(SERIES, &mut |_| {}).unwrap();
    assert_eq!(core.lecture_view(SERIES, "L01").unwrap().added_min, 6.0);
}

#[test]
fn a_new_pin_updates_and_rebases_without_guessing_anchors() {
    let (env, core) = Env::installed();
    ask(&core, 1, "L01", "L01.S09", "Wait, what is a Jacobian?");
    drop(core);

    let mut lecture: Value = json_of(course_dir().join("lectures/L01.json"));
    lecture["segments"]
        .as_array_mut()
        .unwrap()
        .retain(|s| s["segment_id"] != "L01.S09");
    env.server.fail(
        "lectures/L01.json",
        Fault::Body(lecture.to_string().into_bytes()),
    );
    let mut config = env.config();
    let mut pins: Value = serde_json::from_str(&config.pins_json).unwrap();
    pins[SERIES]["commit"] = json!("a".repeat(40));
    config.pins_json = pins.to_string();
    let core = Core::open(config).unwrap();
    let course = core.library().unwrap().remove(0);
    assert!(course.update_available);
    core.install_course(SERIES, &mut |_| {}).unwrap();
    assert!(!core.library().unwrap()[0].update_available);
    assert_eq!(core.course_overview(SERIES).unwrap().commit, "a".repeat(40));
    let installs = std::fs::read_dir(env.path(&format!("courses/{SERIES}")))
        .unwrap()
        .count();
    assert_eq!(installs, 1);

    let view = core.lecture_view(SERIES, "L01").unwrap();
    assert_eq!(view.added_min, 0.0);
    let statuses: Vec<Value> = env.overlay("L01")["ops"]
        .as_array()
        .unwrap()
        .iter()
        .map(|o| o["status"].clone())
        .collect();
    assert_eq!(statuses, vec![json!("orphaned"); 3]);
    env.assert_schema_valid();
}

#[test]
fn one_bad_lecture_disables_only_itself() {
    let (env, core) = Env::installed();
    let commit = core.course_overview(SERIES).unwrap().commit;
    drop(core);
    std::fs::write(
        env.path(&format!("courses/{SERIES}/{commit}/lectures/L02.json")),
        "broken",
    )
    .unwrap();
    let core = env.core();
    let overview = core.course_overview(SERIES).unwrap();
    let rows: Vec<&LectureRow> = overview.phases.iter().flat_map(|p| &p.lectures).collect();
    assert_eq!(rows.len(), 24);
    assert_eq!(rows[1].status, LectureStatus::Unreadable);
    assert_eq!(
        core.lecture_view(SERIES, "L02").unwrap_err().kind,
        ErrorKind::Integrity
    );
    core.lecture_view(SERIES, "L01").unwrap();
}
