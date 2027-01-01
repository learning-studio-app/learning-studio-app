//! R26: each interface takes another implementation, and only they name hosts.

mod common;

use std::io::Write;
use std::sync::{Arc, Mutex};

use common::*;
use rust_lib_learning_studio::app::Core;
use rust_lib_learning_studio::error::Result;
use rust_lib_learning_studio::sources::*;
use rust_lib_learning_studio::util::uuid_v4;
use serde_json::Value;

type Log = Arc<Mutex<Vec<String>>>;

fn open(env: &Env, change: impl FnOnce(&mut Seams)) -> Core {
    let config = env.config();
    let mut seams = Seams::today(&config).unwrap();
    change(&mut seams);
    Core::with_seams(config, seams, Box::new(|| START), Box::new(uuid_v4)).unwrap()
}

fn install(core: &Core) -> Result<()> {
    core.install_course(SERIES, &mut |_| {})
}

struct Catalog(BundledCatalog, Vec<Value>);

impl CatalogSource for Catalog {
    fn courses(&self) -> &[Value] {
        &self.1
    }
    fn source(&self, series: &str) -> Option<Pin> {
        self.0.source(series)
    }
}

#[test]
fn another_catalog_decides_what_is_listed() {
    let env = Env::new();
    let core = open(&env, |s| {
        let mut entry = s.catalog.courses()[0].clone();
        entry["title"] = "Elsewhere".into();
        let config = env.config();
        let inner = BundledCatalog::parse(&config.catalog_json, &config.pins_json).unwrap();
        s.catalog = Box::new(Catalog(inner, vec![entry]));
    });
    let listed = core.library().unwrap();
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0].title, "Elsewhere");
}

struct Disk(Log);

impl ContentSource for Disk {
    fn fetch(
        &self,
        _pin: &Pin,
        path: &str,
        _max: u64,
        out: &mut dyn Write,
        on_chunk: &mut dyn FnMut(u64) -> Result<()>,
    ) -> Result<u64> {
        self.0.lock().unwrap().push(path.to_string());
        let body = std::fs::read(course_dir().join(path)).unwrap();
        out.write_all(&body).unwrap();
        on_chunk(body.len() as u64)?;
        Ok(body.len() as u64)
    }
}

#[test]
fn another_content_source_installs_a_course() {
    let env = Env::new();
    let log = Log::default();
    let core = open(&env, |s| s.content = Box::new(Disk(log.clone())));
    install(&core).unwrap();
    assert!(log.lock().unwrap().iter().any(|p| p == "course.json"));
    assert!(env.server.hits.lock().unwrap().is_empty());
}

struct Someone;

impl Identity for Someone {
    fn profile_id(&self) -> String {
        "someone".to_string()
    }
}

#[test]
fn another_identity_names_the_learner() {
    let env = Env::new();
    let core = open(&env, |s| s.identity = Box::new(Someone));
    install(&core).unwrap();
    core.set_position(SERIES, "L01", "L01.S01", None, None)
        .unwrap();
    assert_eq!(env.state()["learner_id"], "someone");
}

struct Heard(Arc<Mutex<Vec<(u64, String)>>>);

impl ProgressSink for Heard {
    fn offer(&self, seq: u64, event: &Value) {
        let kind = event["type"].as_str().unwrap().to_string();
        self.0.lock().unwrap().push((seq, kind));
    }
}

#[test]
fn a_progress_sink_hears_nothing_without_consent_then_every_new_event() {
    let env = Env::new();
    let heard = Arc::default();
    let core = open(&env, |s| s.sink = Box::new(Heard(Arc::clone(&heard))));
    install(&core).unwrap();
    ask(&core, 1, "L01", "L01.S09", "what is a Jacobian?");
    assert!(!env.journal().is_empty());
    assert!(heard.lock().unwrap().is_empty());

    // No screen sets the flag yet.
    std::fs::write(env.path("local/consent.json"), r#"{"progress_sync":true}"#).unwrap();
    let before = env.journal().len();
    ask(&core, 2, "L01", "L01.S09", "what is the chain rule?");
    let journal = env.journal();
    let written: Vec<(u64, String)> = journal[before..]
        .iter()
        .map(|e| {
            let kind = e["type"].as_str().unwrap().to_string();
            (e["seq"].as_u64().unwrap(), kind)
        })
        .collect();
    assert!(!written.is_empty());
    assert_eq!(*heard.lock().unwrap(), written);
}

struct Nothing;

impl Entitlements for Nothing {
    fn allows(&self, _series: &str) -> bool {
        false
    }
}

#[test]
fn entitlements_are_asked_before_listing_and_installing() {
    let env = Env::new();
    let core = open(&env, |s| s.entitlements = Box::new(Nothing));
    assert!(core.library().unwrap().is_empty());
    assert!(install(&core).is_err());
    assert!(env.server.hits.lock().unwrap().is_empty());
}

#[test]
fn learner_files_follow_the_profile_root_and_courses_do_not() {
    let env = Env::new();
    let profile = tempfile::tempdir().unwrap();
    let mut config = env.config();
    config.profile_root = Some(profile.path().to_string_lossy().into_owned());
    let core = Core::open(config).unwrap();
    install(&core).unwrap();
    core.set_position(SERIES, "L01", "L01.S01", None, None)
        .unwrap();
    assert!(profile.path().join("learner_repo").is_dir());
    assert!(!env.path("learner_repo").exists());
    assert!(env.path("courses").is_dir());
    assert!(!profile.path().join("courses").exists());
}

#[test]
fn only_the_implementations_and_providers_name_a_host() {
    let src = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("src");
    let mut dirs = vec![src.clone()];
    let mut found = Vec::new();
    while let Some(dir) = dirs.pop() {
        for entry in std::fs::read_dir(dir).unwrap().flatten() {
            let path = entry.path();
            let name = path.strip_prefix(&src).unwrap().to_path_buf();
            if name.starts_with("providers") || name.ends_with("sources.rs") {
                continue;
            }
            if path.is_dir() {
                dirs.push(path);
                continue;
            }
            let text = std::fs::read_to_string(&path).unwrap();
            for line in text.lines().filter(|l| !l.trim_start().starts_with("//")) {
                let named = line
                    .match_indices("://")
                    .any(|(at, _)| line[at + 3..].starts_with(|c: char| c.is_ascii_alphanumeric()));
                if named {
                    found.push(format!("{}: {line}", name.display()));
                }
            }
        }
    }
    assert!(found.is_empty(), "{found:#?}");
}
