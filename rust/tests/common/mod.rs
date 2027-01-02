//! The real course served over local HTTP, and a core installed from it.
#![allow(dead_code)]

use std::collections::HashMap;
use std::io::{BufRead, BufReader, Write};
use std::net::TcpListener;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicI64, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::app::Core;
use rust_lib_learning_studio::course::Course;
use serde_json::Value;

pub const SERIES: &str = "llm-research-engineer-2027";
/// 2027-01-11T18:00:00Z
pub const START: i64 = 1_799_690_400_000;

pub fn course_dir() -> PathBuf {
    let dir = std::env::var_os("LS_COURSE_DIR").map_or_else(
        || Path::new(env!("CARGO_MANIFEST_DIR")).join("../../course-llm-research-engineer"),
        PathBuf::from,
    );
    assert!(
        dir.join("course.json").is_file(),
        "course not found at {}: set LS_COURSE_DIR",
        dir.display()
    );
    dir
}

pub fn course() -> Course {
    let dir = course_dir();
    Course::load(&|p| std::fs::read(dir.join(p)).ok(), true).expect("course loads")
}

pub fn json_of(path: impl AsRef<Path>) -> Value {
    let text = std::fs::read_to_string(path.as_ref())
        .unwrap_or_else(|e| panic!("{}: {e}", path.as_ref().display()));
    serde_json::from_str(&text).expect("JSON")
}

pub fn assert_valid(schema: &str, value: &Value) {
    let schema = json_of(course_dir().join("schemas").join(schema));
    let validator = jsonschema::validator_for(&schema).expect("schema compiles");
    let errors: Vec<String> = validator
        .iter_errors(value)
        .map(|e| format!("{} at {}", e, e.instance_path))
        .collect();
    assert!(errors.is_empty(), "{errors:?}\n{value:#}");
}

pub fn asset(name: &str) -> String {
    std::fs::read_to_string(
        Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../assets")
            .join(name),
    )
    .expect("asset")
}

#[derive(Clone)]
pub enum Fault {
    Status(u16),
    Body(Vec<u8>),
    /// Announces the full length and closes half way.
    Truncate,
}

/// Serves the course directory at `/<owner>/<repo>/<commit>/<path>`.
pub struct Server {
    pub url: String,
    pub hits: Arc<Mutex<Vec<String>>>,
    faults: Arc<Mutex<HashMap<String, Fault>>>,
}

impl Server {
    pub fn start() -> Server {
        let root = course_dir();
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let url = format!("http://{}", listener.local_addr().expect("address"));
        let hits = Arc::new(Mutex::new(Vec::new()));
        let faults: Arc<Mutex<HashMap<String, Fault>>> = Arc::default();
        let (h, f) = (hits.clone(), faults.clone());
        std::thread::spawn(move || {
            for stream in listener.incoming().flatten() {
                let (root, hits, faults) = (root.clone(), h.clone(), f.clone());
                std::thread::spawn(move || {
                    let mut reader = BufReader::new(stream);
                    let mut request = String::new();
                    if reader.read_line(&mut request).is_err() {
                        return;
                    }
                    let mut header = String::new();
                    while reader.read_line(&mut header).is_ok_and(|n| n > 2) {
                        header.clear();
                    }
                    let target = request.split_whitespace().nth(1).unwrap_or("/");
                    let path = target.splitn(5, '/').nth(4).unwrap_or("").to_string();
                    hits.lock().expect("hits").push(path.clone());
                    let fault = faults.lock().expect("faults").get(&path).cloned();
                    let file = (!path.contains("..")).then(|| std::fs::read(root.join(&path)));
                    let (status, body, cut) = match (fault, file) {
                        (Some(Fault::Status(s)), _) => (s, Vec::new(), false),
                        (Some(Fault::Body(b)), _) => (200, b, false),
                        (Some(Fault::Truncate), Some(Ok(b))) => (200, b, true),
                        (_, Some(Ok(b))) => (200, b, false),
                        _ => (404, Vec::new(), false),
                    };
                    let mut stream = reader.into_inner();
                    let _ = write!(
                        stream,
                        "HTTP/1.1 {status} X\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        body.len()
                    );
                    let keep = if cut { body.len() / 2 } else { body.len() };
                    let _ = stream.write_all(&body[..keep]);
                });
            }
        });
        Server { url, hits, faults }
    }

    pub fn fail(&self, path: &str, fault: Fault) {
        self.faults
            .lock()
            .expect("faults")
            .insert(path.into(), fault);
    }

    pub fn heal(&self) {
        self.faults.lock().expect("faults").clear();
    }
}

pub struct Env {
    pub dir: tempfile::TempDir,
    pub server: Server,
    pub clock: Arc<AtomicI64>,
}

impl Env {
    pub fn new() -> Env {
        Env {
            dir: tempfile::tempdir().expect("temp dir"),
            server: Server::start(),
            clock: Arc::new(AtomicI64::new(START)),
        }
    }

    pub fn config(&self) -> CoreConfig {
        CoreConfig {
            data_dir: self.dir.path().to_string_lossy().into_owned(),
            catalog_json: asset("catalog.json"),
            pins_json: asset("course_pins.json"),
            raw_base_url: Some(self.server.url.clone()),
            profile_root: None,
        }
    }

    pub fn core(&self) -> Core {
        let clock = self.clock.clone();
        let next = AtomicU64::new(1);
        Core::with(
            self.config(),
            Box::new(move || clock.load(Ordering::SeqCst)),
            Box::new(move || {
                format!(
                    "00000000-0000-4000-8000-{:012}",
                    next.fetch_add(1, Ordering::SeqCst)
                )
            }),
        )
        .expect("core opens")
    }

    pub fn installed() -> (Env, Core) {
        let env = Env::new();
        let core = env.core();
        core.install_course(SERIES, &mut |_| {}).expect("install");
        (env, core)
    }

    pub fn advance(&self, ms: i64) {
        self.clock.fetch_add(ms, Ordering::SeqCst);
    }

    pub fn path(&self, rel: &str) -> PathBuf {
        self.dir.path().join(rel)
    }

    pub fn state_path(&self) -> PathBuf {
        self.path(&format!("learner_repo/state/{SERIES}/learner_state.json"))
    }

    pub fn state(&self) -> Value {
        json_of(self.state_path())
    }

    pub fn overlay(&self, lecture: &str) -> Value {
        json_of(self.path(&format!(
            "learner_repo/overlays/{SERIES}/{lecture}.overlay.json"
        )))
    }

    pub fn journal(&self) -> Vec<Value> {
        let path = self.path(&format!("learner_repo/state/{SERIES}/gap_journal.jsonl"));
        std::fs::read_to_string(path)
            .unwrap_or_default()
            .lines()
            .map(|l| serde_json::from_str(l).expect("journal line"))
            .collect()
    }

    /// Every learner file against the course's schemas.
    pub fn assert_schema_valid(&self) {
        assert_valid("learner_state.schema.json", &self.state());
        for event in self.journal() {
            assert_valid("gap_journal_event.schema.json", &event);
        }
        let overlays = self.path(&format!("learner_repo/overlays/{SERIES}"));
        for entry in std::fs::read_dir(overlays).into_iter().flatten().flatten() {
            assert_valid("overlay.schema.json", &json_of(entry.path()));
        }
    }
}

pub fn ask(core: &Core, n: u32, lecture: &str, segment: &str, text: &str) -> AskResult {
    core.ask(&AskRequest {
        request_id: format!("11111111-1111-4111-8111-{n:012}"),
        series_id: SERIES.into(),
        lecture_id: lecture.into(),
        segment_id: Some(segment.into()),
        media_id: None,
        media_time_s: None,
        question_text: text.into(),
        page_id: None,
        about: None,
    })
    .expect("ask")
}
