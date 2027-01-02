//! The seams a backend would replace (R26): where courses are listed and fetched from, who
//! the learner is, who hears about progress and what may be used. Each has one
//! implementation today, and no module outside these and `providers` names a host.

use std::io::Write;

use serde_json::Value;

use crate::api::types::CoreConfig;
use crate::error::{invalid, Result};
use crate::net::Http;
use crate::paper_source::{HttpsPapers, PaperSource};
use crate::util::{list, s};

const GITHUB: &str = "https://github.com/";
const RAW: &str = "https://raw.githubusercontent.com";

/// A course pinned to one commit of a public GitHub repository.
#[derive(Debug, Clone)]
pub struct Pin {
    pub git_url: String,
    pub commit: String,
    owner: String,
    repo: String,
}

impl Pin {
    pub fn parse(git_url: &str, commit: &str) -> Result<Pin> {
        let part = |p: &str| {
            !p.is_empty()
                && p != "."
                && p != ".."
                && p.bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
        };
        let path = git_url
            .strip_prefix(GITHUB)
            .map(|p| p.trim_end_matches('/'))
            .map(|p| p.strip_suffix(".git").unwrap_or(p));
        let (owner, repo) = path
            .and_then(|p| p.split_once('/'))
            .filter(|(o, r)| part(o) && part(r))
            .ok_or_else(|| invalid("unsupported course repository"))?;
        if commit.len() != 40 || !commit.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Err(invalid("course pin is not a commit"));
        }
        Ok(Pin {
            owner: owner.to_string(),
            repo: repo.to_string(),
            git_url: git_url.to_string(),
            commit: commit.to_string(),
        })
    }

    pub fn repo(&self) -> &str {
        &self.repo
    }
}

/// Lists courses and resolves a course to the source of its content.
pub trait CatalogSource: Send + Sync {
    /// Catalog entries, as in `assets/catalog.json`.
    fn courses(&self) -> &[Value];
    /// `None` while the course has nothing to fetch.
    fn source(&self, series: &str) -> Option<Pin>;
}

/// Fetches course text and media.
pub trait ContentSource: Send + Sync {
    /// Streams the file at `path` of `pin` into `out`, refusing more than `max` bytes.
    /// `on_chunk` receives each chunk's size and may stop the transfer.
    fn fetch(
        &self,
        pin: &Pin,
        path: &str,
        max: u64,
        out: &mut dyn Write,
        on_chunk: &mut dyn FnMut(u64) -> Result<()>,
    ) -> Result<u64>;
}

/// Who is learning.
pub trait Identity: Send + Sync {
    fn profile_id(&self) -> String;
}

/// Hears of each journal event after it is written here, and only with the learner's stored
/// consent. It is called inside the transaction's lock, so it must return quickly.
pub trait ProgressSink: Send + Sync {
    fn offer(&self, seq: u64, event: &Value);
}

/// What this learner may list and install.
pub trait Entitlements: Send + Sync {
    fn allows(&self, series: &str) -> bool;
}

/// The catalog and pins that ship with the app.
pub struct BundledCatalog {
    courses: Vec<Value>,
    pins: Value,
}

impl BundledCatalog {
    pub fn parse(catalog_json: &str, pins_json: &str) -> Result<BundledCatalog> {
        let catalog: Value =
            serde_json::from_str(catalog_json).map_err(|_| invalid("catalog is not JSON"))?;
        let pins = serde_json::from_str(pins_json).map_err(|_| invalid("pins are not JSON"))?;
        Ok(BundledCatalog {
            courses: list(&catalog, "courses").to_vec(),
            pins,
        })
    }
}

impl CatalogSource for BundledCatalog {
    fn courses(&self) -> &[Value] {
        &self.courses
    }

    fn source(&self, series: &str) -> Option<Pin> {
        let pin = &self.pins[series];
        Pin::parse(s(pin, "git_url")?, s(pin, "commit")?).ok()
    }
}

/// Files addressed by commit, over HTTPS.
pub struct HttpsContent {
    base: String,
    http: Http,
}

impl HttpsContent {
    /// `base` replaces the public host in tests.
    pub fn new(base: Option<&str>) -> HttpsContent {
        let base = base.filter(|b| !b.is_empty()).unwrap_or(RAW);
        let loopback = base.starts_with("http://127.0.0.1") || base.starts_with("http://localhost");
        HttpsContent {
            http: Http::new(loopback),
            base: base.trim_end_matches('/').to_string(),
        }
    }
}

impl ContentSource for HttpsContent {
    /// `path` must already have passed [`crate::course::is_safe_path`] or be a media file.
    fn fetch(
        &self,
        pin: &Pin,
        path: &str,
        max: u64,
        out: &mut dyn Write,
        on_chunk: &mut dyn FnMut(u64) -> Result<()>,
    ) -> Result<u64> {
        let url = format!(
            "{}/{}/{}/{}/{path}",
            self.base, pin.owner, pin.repo, pin.commit
        );
        self.http.fetch(&url, max, out, on_chunk)
    }
}

/// No account: one learner on this device.
pub struct LocalIdentity;

impl Identity for LocalIdentity {
    fn profile_id(&self) -> String {
        "local".to_string()
    }
}

pub struct NoSink;

impl ProgressSink for NoSink {
    fn offer(&self, _seq: u64, _event: &Value) {}
}

pub struct AllowAll;

impl Entitlements for AllowAll {
    fn allows(&self, _series: &str) -> bool {
        true
    }
}

/// One implementation of each interface.
pub struct Seams {
    pub catalog: Box<dyn CatalogSource>,
    pub content: Box<dyn ContentSource>,
    pub identity: Box<dyn Identity>,
    pub sink: Box<dyn ProgressSink>,
    pub entitlements: Box<dyn Entitlements>,
    pub papers: std::sync::Arc<dyn PaperSource>,
}

impl Seams {
    pub fn today(config: &CoreConfig) -> Result<Seams> {
        Ok(Seams {
            catalog: Box::new(BundledCatalog::parse(
                &config.catalog_json,
                &config.pins_json,
            )?),
            content: Box::new(HttpsContent::new(config.raw_base_url.as_deref())),
            identity: Box::new(LocalIdentity),
            sink: Box::new(NoSink),
            entitlements: Box::new(AllowAll),
            papers: std::sync::Arc::new(HttpsPapers::default()),
        })
    }
}

/// A lecture's video on its public site.
pub fn youtube_url(id: &str) -> String {
    format!("https://www.youtube.com/watch?v={id}")
}

pub fn youtube_clip_url(id: &str, start_s: f64) -> String {
    format!("{}&t={}s", youtube_url(id), start_s as u64)
}

/// The sites paper links lead to (R29.6).
pub mod paper_hosts {
    pub const ARXIV_HOSTS: [&str; 3] = ["arxiv.org", "www.arxiv.org", "export.arxiv.org"];
    pub const API_HOST: &str = "export.arxiv.org";

    pub fn arxiv_abs(id: &str) -> String {
        format!("https://arxiv.org/abs/{id}")
    }

    pub fn arxiv_pdf(id: &str) -> String {
        format!("https://arxiv.org/pdf/{id}.pdf")
    }

    pub fn arxiv_api(id: &str) -> String {
        format!("https://export.arxiv.org/api/query?id_list={id}")
    }

    /// Pages some publishers link to, and where their PDF is.
    pub fn academic_pdf(url: &str) -> Option<String> {
        if let Some(query) = url
            .strip_prefix("https://openreview.net/forum?")
            .or_else(|| url.strip_prefix("https://openreview.net/pdf?"))
        {
            let id = query.split('&').find_map(|p| p.strip_prefix("id="))?;
            return Some(format!("https://openreview.net/pdf?id={id}"));
        }
        let slug = url
            .strip_prefix("https://aclanthology.org/")?
            .trim_matches('/');
        (!slug.is_empty()
            && !slug.to_ascii_lowercase().ends_with(".pdf")
            && slug
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b)))
        .then(|| format!("https://aclanthology.org/{slug}.pdf"))
    }
}

// ---------------------------------------------------------------- where learning is synced

/// The app's GitHub client id, for signing in with a code. Empty until the app is
/// registered there: then only a token signs in.
pub const GITHUB_CLIENT_ID: &str = "";

/// GitHub's addresses. Tests put a server on this machine here.
#[derive(Debug, Clone)]
pub struct SyncHosts {
    /// The REST API.
    pub api: String,
    /// Where repositories are cloned from.
    pub git: String,
    /// The pages a learner is sent to, and device sign-in.
    pub web: String,
}

impl Default for SyncHosts {
    fn default() -> SyncHosts {
        SyncHosts {
            api: "https://api.github.com".to_string(),
            git: GITHUB.trim_end_matches('/').to_string(),
            web: GITHUB.trim_end_matches('/').to_string(),
        }
    }
}

impl SyncHosts {
    /// GitHub. A debug build started with `LEARNING_STUDIO_TEST_SYNC_HOST` talks to a
    /// stand-in on this machine instead (tool/stand_in_github); release builds never read
    /// the variable.
    pub fn at_start() -> SyncHosts {
        #[cfg(debug_assertions)]
        if let Some(value) = std::env::var_os("LEARNING_STUDIO_TEST_SYNC_HOST") {
            return value
                .to_str()
                .and_then(SyncHosts::stand_in)
                .unwrap_or_else(|| {
                    log::warn!("the test sync host is not on this machine; nothing will sync");
                    // Nothing listens there: a mistyped value must not fall back to GitHub.
                    SyncHosts::one("http://127.0.0.1:9")
                });
        }
        SyncHosts::default()
    }

    #[cfg(debug_assertions)]
    fn one(base: &str) -> SyncHosts {
        SyncHosts {
            api: format!("{base}/api"),
            git: base.to_string(),
            web: base.to_string(),
        }
    }

    /// `http://<loopback>:<port>` and nothing else.
    #[cfg(debug_assertions)]
    fn stand_in(value: &str) -> Option<SyncHosts> {
        let rest = value.trim().strip_prefix("http://")?;
        let rest = rest.strip_suffix('/').unwrap_or(rest);
        let (host, port) = rest.rsplit_once(':')?;
        let loopback = ["127.0.0.1", "localhost", "[::1]"].contains(&host);
        let port: u16 = port.parse().ok().filter(|p| *p > 0)?;
        loopback.then(|| SyncHosts::one(&format!("http://{host}:{port}")))
    }

    /// `owner/name`, from what the learner typed: that, or the repository's address.
    pub fn repository(&self, typed: &str) -> Result<String> {
        let typed = typed.trim();
        let path = typed.strip_prefix(GITHUB).unwrap_or(typed);
        let path = path.trim_end_matches('/');
        let path = path.strip_suffix(".git").unwrap_or(path);
        let part = |p: &str| {
            !p.is_empty()
                && p != "."
                && p != ".."
                && p.bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
        };
        path.split_once('/')
            .filter(|(owner, name)| part(owner) && part(name))
            .map(|_| path.to_string())
            .ok_or_else(|| invalid("not a repository name"))
    }

    pub fn clone_url(&self, repository: &str) -> String {
        format!("{}/{repository}.git", self.git)
    }

    pub fn new_repository_url(&self) -> String {
        format!("{}/new?name=my-learning&visibility=private", self.web)
    }

    pub fn token_url(&self) -> String {
        format!("{}/settings/personal-access-tokens/new", self.web)
    }

    pub fn access_url(&self) -> String {
        format!("{}/settings/tokens", self.web)
    }
}

#[cfg(all(test, debug_assertions))]
mod tests {
    use super::SyncHosts;

    #[test]
    fn a_test_sync_host_must_be_on_this_machine() {
        for fine in [
            "http://127.0.0.1:8080",
            "http://127.0.0.1:8080/",
            "http://localhost:1",
            "http://[::1]:65535",
        ] {
            assert!(SyncHosts::stand_in(fine).is_some(), "{fine}");
        }
        let hosts = SyncHosts::stand_in("http://127.0.0.1:8080").unwrap();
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
            assert!(SyncHosts::stand_in(refused).is_none(), "{refused}");
        }
    }
}
