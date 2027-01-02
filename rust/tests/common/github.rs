//! A stand-in for GitHub on this machine: `git http-backend` for the repositories, asking
//! for the token as Git sends it, and the few REST calls the app makes under `/api`.

#![allow(dead_code)]

use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering};
use std::sync::{Arc, Mutex};

use base64::prelude::{Engine, BASE64_STANDARD};
use rust_lib_learning_studio::sources::SyncHosts;
use serde_json::json;

pub const TOKEN: &str = "github_pat_test_secret_0123456789";
pub const REPOSITORY: &str = "learner/my-learning";

#[derive(Default, Clone)]
pub struct Settings {
    pub public: bool,
    /// The REST calls answer with this status instead.
    pub api_fails: Option<u16>,
    pub expired: bool,
    /// Holds the repository back while set.
    pub hold: Option<Arc<Hold>>,
    /// How many more pushes are taken; the ones after fail.
    pub pushes: Option<Arc<AtomicI64>>,
    /// Every request waits a second, and bodies move at this many KB a second.
    pub slow: Option<u64>,
}

pub struct GitHub {
    pub url: String,
    pub root: PathBuf,
    pub settings: Arc<Mutex<Settings>>,
    /// Every request line, and every push.
    pub seen: Arc<Mutex<Vec<String>>>,
    _dir: tempfile::TempDir,
}

fn git(dir: &Path, args: &[&str]) -> Option<String> {
    let out = Command::new("git")
        .arg("--git-dir")
        .arg(dir)
        .args(args)
        .output()
        .expect("git");
    out.status
        .success()
        .then(|| String::from_utf8_lossy(&out.stdout).into_owned())
}

impl GitHub {
    /// With one empty private repository, [`REPOSITORY`].
    pub fn start() -> GitHub {
        GitHub::start_on(0)
    }

    /// `start` on a chosen port; 0 takes a free one.
    pub fn start_on(port: u16) -> GitHub {
        let dir = tempfile::tempdir().expect("temp dir");
        let root = dir.path().to_path_buf();
        let bare = root.join(format!("{REPOSITORY}.git"));
        std::fs::create_dir_all(&bare).unwrap();
        git(&bare, &["init", "--bare", "--quiet", "-b", "main"]).unwrap();
        git(&bare, &["config", "http.receivepack", "true"]).unwrap();
        let listener = TcpListener::bind(("127.0.0.1", port)).unwrap();
        let url = format!("http://{}", listener.local_addr().unwrap());
        let settings: Arc<Mutex<Settings>> = Arc::default();
        let seen: Arc<Mutex<Vec<String>>> = Arc::default();
        let shared = (root.clone(), settings.clone(), seen.clone());
        std::thread::spawn(move || {
            for stream in listener.incoming().flatten() {
                let (root, settings, seen) = shared.clone();
                std::thread::spawn(move || {
                    let settings = settings.lock().unwrap().clone();
                    answer(stream, &root, &settings, &seen);
                });
            }
        });
        GitHub {
            url,
            root,
            settings,
            seen,
            _dir: dir,
        }
    }

    pub fn hosts(&self) -> SyncHosts {
        SyncHosts {
            api: format!("{}/api", self.url),
            git: self.url.clone(),
            web: self.url.clone(),
        }
    }

    fn bare(&self) -> PathBuf {
        self.root.join(format!("{REPOSITORY}.git"))
    }

    /// Every file of the repository.
    pub fn files(&self) -> Vec<String> {
        git(&self.bare(), &["ls-tree", "-r", "--name-only", "main"])
            .unwrap_or_default()
            .lines()
            .map(str::to_string)
            .collect()
    }

    pub fn file(&self, path: &str) -> String {
        git(&self.bare(), &["show", &format!("main:{path}")]).expect("file")
    }

    pub fn commits(&self) -> usize {
        git(&self.bare(), &["rev-list", "--count", "main"])
            .and_then(|n| n.trim().parse().ok())
            .unwrap_or(0)
    }

    /// Every file of the `files` branch.
    pub fn kept_files(&self) -> Vec<String> {
        git(&self.bare(), &["ls-tree", "-r", "--name-only", "files"])
            .unwrap_or_default()
            .lines()
            .map(str::to_string)
            .collect()
    }

    /// The commits of the `files` branch, and whether any of them has `path`.
    pub fn kept_commits(&self) -> usize {
        git(&self.bare(), &["rev-list", "--count", "files"])
            .and_then(|n| n.trim().parse().ok())
            .unwrap_or(0)
    }

    pub fn once_kept(&self, path: &str) -> bool {
        git(&self.bare(), &["rev-list", "files"])
            .unwrap_or_default()
            .lines()
            .any(|c| git(&self.bare(), &["cat-file", "-e", &format!("{c}:{path}")]).is_some())
    }

    /// Changes a file of the `files` branch as someone with the repository could.
    pub fn spoil(&self, path: &str) {
        let work = tempfile::tempdir().unwrap();
        let run = |args: &[&str]| {
            let done = Command::new("git")
                .current_dir(work.path())
                .args(["-c", "user.name=t", "-c", "user.email=t@example.invalid"])
                .args(args)
                .output()
                .expect("git");
            assert!(done.status.success(), "git {args:?}: {done:?}");
        };
        let bare = self.bare();
        run(&[
            "clone",
            "--quiet",
            "-b",
            "files",
            bare.to_str().unwrap(),
            ".",
        ]);
        std::fs::write(work.path().join(path), "%PDF-1.4 something else").unwrap();
        run(&["commit", "--quiet", "-am", "spoilt"]);
        run(&["push", "--quiet", "origin", "files"]);
    }

    /// Puts a file in the repository as another Git client would.
    pub fn put(&self, path: &str, text: &str) {
        let work = tempfile::tempdir().unwrap();
        let run = |args: &[&str]| {
            let done = Command::new("git")
                .current_dir(work.path())
                .args(args)
                .output()
                .expect("git");
            assert!(done.status.success(), "git {args:?}: {done:?}");
        };
        run(&["clone", "--quiet", self.bare().to_str().unwrap(), "."]);
        let full = work.path().join(path);
        std::fs::create_dir_all(full.parent().unwrap()).unwrap();
        std::fs::write(full, text).unwrap();
        run(&["add", "-A"]);
        run(&[
            "-c",
            "user.name=t",
            "-c",
            "user.email=t@example.invalid",
            "commit",
            "--quiet",
            "-m",
            "by hand",
        ]);
        run(&["push", "--quiet", "origin", "HEAD:main"]);
    }

    pub fn set(&self, change: impl FnOnce(&mut Settings)) {
        change(&mut self.settings.lock().unwrap());
    }
}

/// Git requests wait here from when the first has `reached` it until it is `open`.
#[derive(Debug, Default)]
pub struct Hold {
    pub reached: AtomicBool,
    pub open: AtomicBool,
}

/// Waits for `done`, for a minute at most.
pub fn wait_for(done: impl Fn() -> bool) {
    for _ in 0..6000 {
        if done() {
            return;
        }
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
    panic!("waited too long");
}

/// Waits as long as `bytes` take at `rate` KB a second.
fn pace(rate: Option<u64>, bytes: usize) {
    if let Some(rate) = rate {
        let millis = bytes as u64 / rate.max(1);
        std::thread::sleep(std::time::Duration::from_millis(millis));
    }
}

fn reply(stream: &mut TcpStream, status: &str, extra: &str, body: &[u8]) {
    let head = format!(
        "HTTP/1.1 {status}\r\n{extra}Content-Length: {}\r\nConnection: close\r\n\r\n",
        body.len()
    );
    let _ = stream.write_all(head.as_bytes());
    let _ = stream.write_all(body);
}

fn answer(mut stream: TcpStream, root: &Path, settings: &Settings, seen: &Mutex<Vec<String>>) {
    let mut reader = BufReader::new(stream.try_clone().unwrap());
    let mut line = String::new();
    if reader.read_line(&mut line).is_err() {
        return;
    }
    let mut words = line.split_whitespace();
    let (Some(method), Some(target)) = (words.next(), words.next()) else {
        return;
    };
    let (method, target) = (method.to_string(), target.to_string());
    seen.lock().unwrap().push(format!("{method} {target}"));
    let (mut length, mut kind, mut auth) = (0, String::new(), String::new());
    loop {
        let mut header = String::new();
        reader.read_line(&mut header).unwrap();
        let Some((name, value)) = header.trim_end().split_once(": ") else {
            break;
        };
        match name.to_ascii_lowercase().as_str() {
            "content-length" => length = value.parse().unwrap(),
            "content-type" => kind = value.to_owned(),
            "authorization" => auth = value.to_owned(),
            _ => {}
        }
    }
    if settings.slow.is_some() {
        std::thread::sleep(std::time::Duration::from_secs(1));
    }
    let mut body = vec![0; length];
    for part in body.chunks_mut(64 * 1024) {
        reader.read_exact(part).unwrap();
        pace(settings.slow, part.len());
    }
    let (path, query) = target.split_once('?').unwrap_or((&target, ""));

    if path == "/login/device/code" {
        let code = json!({"user_code": "WXYZ-1234", "device_code": "dev-1",
            "verification_uri": "https://example.invalid/device", "interval": 1});
        return reply(&mut stream, "200 OK", "", code.to_string().as_bytes());
    }
    if path == "/login/oauth/access_token" {
        let token = json!({"access_token": TOKEN});
        return reply(&mut stream, "200 OK", "", token.to_string().as_bytes());
    }
    if let Some(api) = path.strip_prefix("/api/") {
        if let Some(status) = settings.api_fails {
            return reply(&mut stream, &format!("{status} X"), "", b"{}");
        }
        if settings.expired || auth != format!("Bearer {TOKEN}") {
            return reply(&mut stream, "401 Unauthorized", "", b"{}");
        }
        let repository = json!({"full_name": REPOSITORY, "private": !settings.public,
            "visibility": if settings.public { "public" } else { "private" }});
        if api == "user/repos" {
            return reply(
                &mut stream,
                "200 OK",
                "",
                json!([repository]).to_string().as_bytes(),
            );
        }
        let Some(name) = api.strip_prefix("repos/") else {
            return reply(&mut stream, "404 Not Found", "", b"{}");
        };
        let (name, contents) = match name.strip_suffix("/contents") {
            Some(name) => (name, true),
            None => (name, false),
        };
        let bare = root.join(format!("{name}.git"));
        if !bare.is_dir() {
            return reply(&mut stream, "404 Not Found", "", b"{}");
        }
        if !contents {
            return reply(&mut stream, "200 OK", "", repository.to_string().as_bytes());
        }
        return match git(&bare, &["ls-tree", "--name-only", "main"]) {
            Some(names) => {
                let all: Vec<_> = names.lines().map(|n| json!({"name": n})).collect();
                reply(&mut stream, "200 OK", "", json!(all).to_string().as_bytes())
            }
            None => reply(&mut stream, "404 Not Found", "", b"{}"),
        };
    }

    let expected = BASE64_STANDARD.encode(format!("x-access-token:{TOKEN}"));
    if settings.expired || auth != format!("Basic {expected}") {
        let ask = "WWW-Authenticate: Basic\r\n";
        return reply(&mut stream, "401 Unauthorized", ask, b"");
    }
    if method == "POST" && path.ends_with("git-receive-pack") {
        if let Some(left) = &settings.pushes {
            if left.fetch_sub(1, Ordering::SeqCst) <= 0 {
                return reply(&mut stream, "500 Internal Server Error", "", b"");
            }
        }
    }
    if path.ends_with("git-upload-pack") || path.ends_with("info/refs") {
        if let Some(hold) = &settings.hold {
            hold.reached.store(true, Ordering::SeqCst);
            wait_for(|| hold.open.load(Ordering::SeqCst));
        }
    }
    let mut backend = Command::new("git")
        .arg("http-backend")
        .env("GIT_PROJECT_ROOT", root)
        .env("GIT_HTTP_EXPORT_ALL", "1")
        .env("REMOTE_USER", "learner")
        .env("REQUEST_METHOD", &method)
        .env("PATH_INFO", path)
        .env("QUERY_STRING", query)
        .env("CONTENT_TYPE", kind)
        .env("CONTENT_LENGTH", length.to_string())
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    backend.stdin.take().unwrap().write_all(&body).unwrap();
    let output = backend.wait_with_output().unwrap().stdout;
    let split = output.windows(4).position(|w| w == b"\r\n\r\n").unwrap();
    let headers = std::str::from_utf8(&output[..split]).unwrap();
    let status = headers
        .lines()
        .find_map(|l| l.strip_prefix("Status: "))
        .unwrap_or("200 OK");
    let extra: String = headers
        .lines()
        .filter(|l| !l.starts_with("Status:"))
        .map(|l| format!("{l}\r\n"))
        .collect();
    let body = &output[split + 4..];
    if settings.slow.is_none() {
        return reply(&mut stream, status, &extra, body);
    }
    let head = format!(
        "HTTP/1.1 {status}\r\n{extra}Content-Length: {}\r\nConnection: close\r\n\r\n",
        body.len()
    );
    let _ = stream.write_all(head.as_bytes());
    for part in body.chunks(64 * 1024) {
        let _ = stream.write_all(part);
        pace(settings.slow, part.len());
    }
}
