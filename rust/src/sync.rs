//! Keeping the learner's files the same here and in a private GitHub repository (R31). The
//! engine and the merging are the core's `sync`; this adds setup, the private check, the
//! merging of the course's own records, status and notices. The token is passed in for each
//! call and is never written or logged.
//!
//! Built without the `sync-git` feature (and for wasm), the calls that need Git answer that
//! syncing is not available.
#![cfg_attr(
    not(all(feature = "sync-git", not(target_family = "wasm"))),
    allow(dead_code)
)]

mod files;
#[cfg(all(feature = "sync-git", not(target_family = "wasm")))]
mod files_run;
#[cfg(all(feature = "sync-git", not(target_family = "wasm")))]
mod merge;
#[cfg(all(feature = "sync-git", not(target_family = "wasm")))]
mod run;
#[cfg(not(all(feature = "sync-git", not(target_family = "wasm"))))]
mod run {
    use crate::api::types::*;
    use crate::app::Core;
    use crate::error::{invalid, Result};

    impl Core {
        pub fn sync_setup(
            &self,
            _: &str,
            _: &str,
            _: Option<FirstSync>,
            _: Option<&str>,
        ) -> Result<SyncResult> {
            Err(invalid("syncing is not available in this build"))
        }

        pub fn sync_now(&self, _: &str) -> Result<SyncResult> {
            Err(invalid("syncing is not available in this build"))
        }

        pub fn sync_files_now(&self, _: &str, _: bool) -> Result<SyncResult> {
            Err(invalid("syncing is not available in this build"))
        }
    }
}

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Mutex, TryLockError};

use serde_json::{json, Value};

use crate::api::types::*;
use crate::app::{lock, Core};
use crate::error::{err, invalid, Result};
use crate::net::Http;
use crate::sources::{SyncHosts, GITHUB_CLIENT_ID};
use crate::util::{list, s, set};

/// In `local/`, which is never synced or exported.
const SETTINGS: &str = "sync.json";

pub(crate) struct SyncState {
    hosts: Mutex<SyncHosts>,
    client_id: Mutex<String>,
    /// Held while a sync runs: one at a time.
    running: Mutex<()>,
    on_mobile_data: AtomicBool,
    /// Set while **Stop syncing** waits for the files on the way.
    stopping: AtomicBool,
    progress: Mutex<Option<FilesProgress>>,
    limits: Mutex<(u64, u64)>,
}

impl Default for SyncState {
    fn default() -> SyncState {
        SyncState {
            hosts: Mutex::new(start_hosts()),
            client_id: Mutex::new(GITHUB_CLIENT_ID.to_string()),
            running: Mutex::new(()),
            // Until the shell says: a phone or tablet may be paying for its data.
            on_mobile_data: AtomicBool::new(cfg!(any(target_os = "ios", target_os = "android"))),
            stopping: AtomicBool::new(false),
            progress: Mutex::new(None),
            limits: Mutex::new(files::LIMITS),
        }
    }
}

/// GitHub. A debug build started with `LEARNING_STUDIO_TEST_SYNC_HOST` talks to a stand-in
/// on this machine instead (tool/stand_in_github); release builds never read the variable.
fn start_hosts() -> SyncHosts {
    #[cfg(debug_assertions)]
    if let Some(value) = std::env::var_os("LEARNING_STUDIO_TEST_SYNC_HOST") {
        return value.to_str().and_then(test_hosts).unwrap_or_else(|| {
            log::warn!("the test sync host is not on this machine; nothing will sync");
            // Nothing listens there: a mistyped value must not fall back to GitHub.
            one_host("http://127.0.0.1:9")
        });
    }
    SyncHosts::default()
}

#[cfg(debug_assertions)]
fn one_host(base: &str) -> SyncHosts {
    SyncHosts {
        api: format!("{base}/api"),
        git: base.to_string(),
        web: base.to_string(),
    }
}

/// `http://<loopback>:<port>` and nothing else.
#[cfg(debug_assertions)]
fn test_hosts(value: &str) -> Option<SyncHosts> {
    let rest = value.trim().strip_prefix("http://")?;
    let rest = rest.strip_suffix('/').unwrap_or(rest);
    let (host, port) = rest.rsplit_once(':')?;
    let loopback = ["127.0.0.1", "localhost", "[::1]"].contains(&host);
    let port: u16 = port.parse().ok().filter(|p| *p > 0)?;
    loopback.then(|| one_host(&format!("http://{host}:{port}")))
}

/// What asking GitHub about a repository found.
pub(crate) enum Found {
    Private,
    Public,
    Missing,
    SignInEnded,
    Offline,
    Unknown,
}

pub(crate) fn problem_name(problem: SyncProblem) -> &'static str {
    match problem {
        SyncProblem::SignInEnded => "sign_in_ended",
        SyncProblem::RepositoryPublic => "public",
        SyncProblem::RepositoryMissing => "missing",
        SyncProblem::PlaceFull => "full",
    }
}

fn problem_of(name: &str) -> Option<SyncProblem> {
    [
        SyncProblem::SignInEnded,
        SyncProblem::RepositoryPublic,
        SyncProblem::RepositoryMissing,
        SyncProblem::PlaceFull,
    ]
    .into_iter()
    .find(|p| problem_name(*p) == name)
}

/// A read-me, a licence or Git's own settings.
fn starter_file(entry: &Value) -> bool {
    let name = s(entry, "name").unwrap_or_default();
    let upper = name.to_ascii_uppercase();
    let named = ["README", "LICENSE", "LICENCE", "COPYING"];
    let known = named.iter().any(|start| upper.starts_with(start))
        || [".gitignore", ".gitattributes"].contains(&name);
    known && s(entry, "type") != Some("dir")
}

fn http(url: &str) -> Http {
    let here = crate::providers::host_class(url).is_ok_and(|h| h == HostClass::ThisDevice);
    Http::new(here)
}

impl Core {
    pub(crate) fn sync_hosts(&self) -> SyncHosts {
        lock(&self.sync.hosts).clone()
    }

    /// For tests: another server in GitHub's place, and a client id.
    pub fn set_sync_hosts(&self, hosts: SyncHosts, client_id: &str) {
        *lock(&self.sync.hosts) = hosts;
        *lock(&self.sync.client_id) = client_id.to_string();
    }

    pub fn sync_set_connection(&self, mobile_data: bool) {
        self.sync
            .on_mobile_data
            .store(mobile_data, Ordering::SeqCst);
    }

    pub(crate) fn on_mobile_data(&self) -> bool {
        self.sync.on_mobile_data.load(Ordering::SeqCst)
    }

    pub fn sync_files_progress(&self) -> Option<FilesProgress> {
        *lock(&self.sync.progress)
    }

    #[allow(dead_code)]
    pub(crate) fn set_files_progress(&self, progress: Option<FilesProgress>) {
        *lock(&self.sync.progress) = progress;
    }

    #[allow(dead_code)]
    pub(crate) fn sync_stopping(&self) -> bool {
        self.sync.stopping.load(Ordering::SeqCst)
    }

    pub(crate) fn file_limits(&self) -> (u64, u64) {
        *lock(&self.sync.limits)
    }

    /// For tests: other sizes for the notice and the stop.
    pub fn set_file_limits(&self, notice: u64, stop: u64) {
        *lock(&self.sync.limits) = (notice, stop);
    }

    pub(crate) fn sync_settings(&self) -> Value {
        self.local_file(SETTINGS).unwrap_or_else(|_| json!({}))
    }

    /// Changes the sync settings under the data lock.
    pub(crate) fn change_sync_settings(&self, change: impl FnOnce(&mut Value)) -> Result<()> {
        let _guard = lock(&self.inner);
        let mut settings = self.sync_settings();
        change(&mut settings);
        self.write_local(SETTINGS, &settings)
    }

    pub fn sync_info(&self) -> SyncInfo {
        let hosts = self.sync_hosts();
        SyncInfo {
            device_sign_in: !lock(&self.sync.client_id).is_empty(),
            new_repository_url: hosts.new_repository_url(),
            token_url: hosts.token_url(),
            access_url: hosts.access_url(),
        }
    }

    pub fn sync_status(&self) -> Result<SyncStatus> {
        let settings = self.sync_settings();
        let syncing = matches!(self.sync.running.try_lock(), Err(TryLockError::WouldBlock));
        Ok(SyncStatus {
            repository: s(&settings, "repository").map(str::to_string),
            include_conversations: settings["include_conversations"].as_bool().unwrap_or(true),
            syncing,
            last_success_ms: settings["last_success_ms"].as_i64(),
            problem: s(&settings, "problem").and_then(problem_of),
        })
    }

    pub fn sync_set_include_conversations(&self, include: bool) -> Result<()> {
        self.change_sync_settings(|v| set(v, "include_conversations", include))
    }

    /// Forgets the place; every file stays here and there.
    pub fn sync_stop(&self) -> Result<()> {
        // Not while a sync is writing. Files on the way are let go first.
        self.sync.stopping.store(true, Ordering::SeqCst);
        let _running = lock(&self.sync.running);
        self.sync.stopping.store(false, Ordering::SeqCst);
        let _guard = lock(&self.inner);
        let local = self.layout.local();
        let gone = |r: std::io::Result<()>| match r {
            Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(crate::error::io(e)),
            _ => Ok(()),
        };
        gone(std::fs::remove_file(local.join(SETTINGS)))?;
        gone(std::fs::remove_file(local.join("files.json")))?;
        gone(std::fs::remove_dir_all(local.join("sync")))?;
        gone(std::fs::remove_dir_all(local.join("sync-git")))
    }

    pub fn sync_notices(&self) -> Result<Vec<SyncNotice>> {
        let settings = self.sync_settings();
        Ok(list(&settings, "notices")
            .iter()
            .map(|n| SyncNotice {
                id: s(n, "id").unwrap_or_default().to_string(),
                kind: match s(n, "kind") {
                    Some("page") => SyncNoticeKind::Page,
                    _ => SyncNoticeKind::Note,
                },
                title: s(n, "title").unwrap_or_default().to_string(),
                topic_id: s(n, "topic_id").map(str::to_string),
            })
            .collect())
    }

    pub fn sync_notice_seen(&self, id: &str) -> Result<()> {
        self.change_sync_settings(|v| {
            if let Some(all) = v["notices"].as_array_mut() {
                all.retain(|n| s(n, "id") != Some(id));
            }
        })
    }

    /// Whether a repository may be synced with, asked of GitHub.
    pub(crate) fn check_repository(&self, repository: &str, token: &str) -> Found {
        let url = format!("{}/repos/{repository}", self.sync_hosts().api);
        match http(&url).json(&url, Some(token), None) {
            Ok((200, v)) => match (v["private"].as_bool(), s(&v, "visibility")) {
                (Some(true), None | Some("private")) => Found::Private,
                (Some(_), _) => Found::Public,
                (None, _) => Found::Unknown,
            },
            Ok((401, _)) => Found::SignInEnded,
            Ok((403, v)) if s(&v, "message").is_some_and(|m| m.contains("rate limit")) => {
                Found::Unknown
            }
            Ok((403, _)) => Found::SignInEnded,
            Ok((404, _)) => Found::Missing,
            Ok(_) => Found::Unknown,
            Err(e) if e.kind == ErrorKind::Offline => Found::Offline,
            Err(_) => Found::Unknown,
        }
    }

    /// The names at the top of a repository, without the files GitHub offers to start one
    /// with; none when it is empty but for those.
    pub(crate) fn repository_top(&self, repository: &str, token: &str) -> Result<Vec<String>> {
        let url = format!("{}/repos/{repository}/contents", self.sync_hosts().api);
        match http(&url).json(&url, Some(token), None)? {
            (200, v) => Ok(v
                .as_array()
                .into_iter()
                .flatten()
                .filter(|e| !starter_file(e))
                .filter_map(|e| s(e, "name").map(str::to_string))
                .collect()),
            (404, _) => Ok(Vec::new()),
            (status, _) => Err(err(ErrorKind::Server, format!("HTTP {status}"))),
        }
    }

    pub fn sync_repositories(&self, token: &str) -> Result<Vec<SyncRepository>> {
        let api = self.sync_hosts().api;
        let url = format!("{api}/user/repos?per_page=100&sort=updated");
        match http(&url).json(&url, Some(token), None)? {
            (200, v) => Ok(v
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(|r| {
                    Some(SyncRepository {
                        name: s(r, "full_name")?.to_string(),
                        private: r["private"].as_bool() == Some(true),
                    })
                })
                .collect()),
            (401 | 403, _) => Err(err(ErrorKind::KeyRejected, "the token was refused")),
            (status, _) => Err(err(ErrorKind::Server, format!("HTTP {status}"))),
        }
    }

    fn client_id(&self) -> Result<String> {
        let id = lock(&self.sync.client_id).clone();
        if id.is_empty() {
            return Err(invalid("signing in with a code is not available yet"));
        }
        Ok(id)
    }

    pub fn sync_device_code(&self) -> Result<DeviceCode> {
        let id = self.client_id()?;
        let url = format!("{}/login/device/code", self.sync_hosts().web);
        let form = [("client_id", id.as_str()), ("scope", "repo")];
        let (status, v) = http(&url).json(&url, None, Some(&form))?;
        let text = |key: &str| s(&v, key).map(str::to_string);
        match (
            text("user_code"),
            text("verification_uri"),
            text("device_code"),
        ) {
            (Some(user_code), Some(verification_url), Some(device_code)) if status == 200 => {
                Ok(DeviceCode {
                    user_code,
                    verification_url,
                    device_code,
                    interval_seconds: v["interval"].as_u64().unwrap_or(5) as u32,
                })
            }
            _ => Err(err(ErrorKind::Server, format!("HTTP {status}"))),
        }
    }

    pub fn sync_device_token(&self, device_code: &str) -> Result<Option<String>> {
        let id = self.client_id()?;
        let url = format!("{}/login/oauth/access_token", self.sync_hosts().web);
        let form = [
            ("client_id", id.as_str()),
            ("device_code", device_code),
            ("grant_type", "urn:ietf:params:oauth:grant-type:device_code"),
        ];
        let (status, v) = http(&url).json(&url, None, Some(&form))?;
        match (s(&v, "access_token"), s(&v, "error")) {
            (Some(token), _) => Ok(Some(token.to_string())),
            (None, Some("authorization_pending" | "slow_down")) => Ok(None),
            (None, Some(_)) => Err(err(ErrorKind::KeyRejected, "the code was not accepted")),
            (None, None) => Err(err(ErrorKind::Server, format!("HTTP {status}"))),
        }
    }
}

#[cfg(all(test, debug_assertions))]
mod tests {
    use super::test_hosts;

    #[test]
    fn a_test_sync_host_must_be_on_this_machine() {
        for fine in [
            "http://127.0.0.1:8080",
            "http://127.0.0.1:8080/",
            "http://localhost:1",
            "http://[::1]:65535",
        ] {
            assert!(test_hosts(fine).is_some(), "{fine}");
        }
        let hosts = test_hosts("http://127.0.0.1:8080").unwrap();
        assert_eq!(hosts.api, "http://127.0.0.1:8080/api");
        assert_eq!(hosts.git, "http://127.0.0.1:8080");
        for refused in [
            "http://192.168.1.5:8080",
            "http://10.0.2.2:8080",
            "http://0.0.0.0:8080",
            "http://example.com:80",
            "http://127.0.0.1.example.com:80",
            "http://localhost.example.com:80",
            "http://127.0.0.1@example.com:80",
            "http://example.com:80@127.0.0.1:80",
            "http://127.0.0.1:80/path",
            "http://127.0.0.1:0",
            "http://127.0.0.1",
            "https://127.0.0.1:443",
            "127.0.0.1:8080",
            "",
        ] {
            assert!(test_hosts(refused).is_none(), "{refused}");
        }
    }
}
