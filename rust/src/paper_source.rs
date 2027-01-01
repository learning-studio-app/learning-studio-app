//! Where papers come from (R29.6). The hosts are named in `sources::paper_hosts`.
//! Addresses are checked the way the plugin checks them (`paper_reader.mjs`), and the addresses connected
//! to are checked again, on every hop.

use std::io::Read;
use std::net::IpAddr;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{sync_channel, RecvTimeoutError, SyncSender};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use regex::Regex;
use ureq::config::Config;
use ureq::http::Uri;
use ureq::unversioned::resolver::{DefaultResolver, ResolvedSocketAddrs, Resolver};
use ureq::unversioned::transport::{DefaultConnector, NextTimeout};

use crate::api::types::{PaperProblem, PaperProblemKind};
use crate::sources::paper_hosts::{self, API_HOST, ARXIV_HOSTS};

pub const MAX_PDF_BYTES: u64 = 50 * 1024 * 1024;
pub const MAX_METADATA_BYTES: u64 = 1024 * 1024;
pub const METADATA_TIMEOUT: Duration = Duration::from_secs(10);
pub const PDF_TIMEOUT: Duration = Duration::from_secs(30);
const MAX_REDIRECTS: usize = 3;
const MAX_URL: usize = 600;
/// arXiv asks API clients for no more than one request in three seconds.
const API_GAP: Duration = Duration::from_secs(3);

// ---------------------------------------------------------------- problems

pub fn problem(kind: PaperProblemKind) -> PaperProblem {
    PaperProblem {
        kind,
        host: None,
        status: None,
        bytes: None,
    }
}

// ---------------------------------------------------------------- arXiv

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Arxiv {
    /// With the version, when one was given.
    pub arxiv_id: String,
    pub abs_url: String,
    pub pdf_url: String,
    pub api_url: String,
    /// The version is dropped.
    pub paper_id: String,
}

fn re(pattern: &str) -> Regex {
    // Every pattern here is a literal.
    Regex::new(pattern).expect("pattern compiles")
}

fn forbidden_in_url(c: char) -> bool {
    c <= ' ' || c == '\u{7f}' || "\\'\"`<>^{}|".contains(c)
}

/// An arXiv id or link, modern or legacy, with an optional version and `arXiv:` prefix.
pub fn arxiv(input: &str) -> Option<Arxiv> {
    let trimmed = input.trim();
    if trimmed.is_empty()
        || trimmed.len() > 300
        || trimmed.chars().any(forbidden_in_url)
        || re(r"/\.{1,2}(/|$)").is_match(trimmed)
    {
        return None;
    }
    let lower = trimmed.to_ascii_lowercase();
    let candidate = if lower.starts_with("http://") || lower.starts_with("https://") {
        let url: Uri = trimmed.split('#').next()?.parse().ok()?;
        let authority = url.authority()?.as_str();
        if authority.contains('@') || authority.contains(':') {
            return None;
        }
        if !ARXIV_HOSTS.contains(&authority.to_ascii_lowercase().as_str())
            || url.path().contains("//")
        {
            return None;
        }
        let path = re(r"^/(?i-u:abs|pdf|html|e-print|src)/(.+?)/?$")
            .captures(url.path())?
            .get(1)?
            .as_str();
        if path.to_ascii_lowercase().ends_with(".pdf") {
            path[..path.len() - 4].to_string()
        } else {
            path.to_string()
        }
    } else if lower.starts_with("arxiv:") {
        trimmed[6..].trim().to_string()
    } else {
        trimmed.to_string()
    };
    let found = re(r"(?i-u)^(\d{4}\.\d{4,5})(v\d{1,3})?$")
        .captures(&candidate)
        .or_else(|| {
            re(r"(?i-u)^([a-z-]+(?:\.[a-z]{2})?/\d{7})(v\d{1,3})?$").captures(&candidate)
        })?;
    let base = found.get(1)?.as_str();
    let version = found
        .get(2)
        .map_or_else(String::new, |v| v.as_str().to_ascii_lowercase());
    let arxiv_id = format!("{base}{version}");
    Some(Arxiv {
        abs_url: paper_hosts::arxiv_abs(&arxiv_id),
        pdf_url: paper_hosts::arxiv_pdf(&arxiv_id),
        api_url: paper_hosts::arxiv_api(&arxiv_id),
        paper_id: format!("arxiv-{}", base.to_ascii_lowercase().replace('/', "-")),
        arxiv_id,
    })
}

#[derive(Debug, Default, Clone)]
pub struct Metadata {
    pub title: String,
    pub authors: Vec<String>,
    pub abstract_md: String,
    pub year: Option<i32>,
}

fn decode_xml(raw: &str) -> String {
    let raw = re(r"(?s)<!\[CDATA\[(.*?)\]\]>").replace_all(raw, "$1");
    let entity = re(r"&(#x[0-9a-fA-F]{1,6}|#[0-9]{1,7}|lt|gt|quot|apos|amp);");
    entity
        .replace_all(&raw, |c: &regex::Captures| {
            let name = &c[1];
            match name {
                "lt" => "<".to_string(),
                "gt" => ">".to_string(),
                "quot" => "\"".to_string(),
                "apos" => "'".to_string(),
                "amp" => "&".to_string(),
                _ => {
                    let code = match name.strip_prefix("#x") {
                        Some(hex) => u32::from_str_radix(hex, 16).ok(),
                        None => name[1..].parse().ok(),
                    };
                    code.and_then(char::from_u32)
                        .map_or_else(String::new, String::from)
                }
            }
        })
        .chars()
        .filter(|c| !c.is_control() || matches!(c, '\t' | '\n' | '\r'))
        .collect()
}

fn tag(block: &str, name: &str) -> String {
    re(&format!(r"(?s)<{name}(?:\s[^>]*)?>(.*?)</{name}>"))
        .captures(block)
        .map_or_else(String::new, |c| decode_xml(&c[1]))
}

fn one_line(text: &str, max: usize) -> String {
    text.split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .chars()
        .take(max)
        .collect()
}

/// The first entry of an arXiv Atom reply; `None` when arXiv has no such paper.
pub fn parse_atom(xml: &[u8]) -> Option<Metadata> {
    let text = std::str::from_utf8(xml).ok()?;
    let entry = re(r"(?s)<entry(?:\s[^>]*)?>(.*?)</entry>").captures(text)?;
    let entry = entry.get(1)?.as_str();
    let id: String = tag(entry, "id").split_whitespace().collect();
    let title = one_line(&tag(entry, "title"), 400);
    if id.contains("/api/errors") || title.is_empty() || (title == "Error" && arxiv(&id).is_none())
    {
        return None;
    }
    let authors = re(r"(?s)<author(?:\s[^>]*)?>(.*?)</author>")
        .captures_iter(entry)
        .map(|a| one_line(&tag(&a[1], "name"), 160))
        .filter(|n| !n.is_empty())
        .take(64)
        .collect();
    let abstract_md = tag(entry, "summary")
        .replace("\r\n", "\n")
        .split("\n\n")
        .map(|p| one_line(p, 16_000))
        .filter(|p| !p.is_empty())
        .collect::<Vec<_>>()
        .join("\n\n")
        .chars()
        .take(16_000)
        .collect();
    let year = tag(entry, "published")
        .trim()
        .get(..4)
        .and_then(|y| y.parse().ok())
        .filter(|y| (1900..=2100).contains(y));
    Some(Metadata {
        title,
        authors,
        abstract_md,
        year,
    })
}

// ---------------------------------------------------------------- addresses

/// Whether `ip` is an ordinary address on the internet.
pub fn is_public_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => {
            let [a, b, c, _] = v4.octets();
            !(a == 0
                || a == 10
                || a == 127
                || a >= 224
                || (a == 100 && (64..128).contains(&b))
                || (a == 169 && b == 254)
                || (a == 172 && (16..32).contains(&b))
                || (a == 192 && b == 168)
                || (a == 192 && b == 0 && (c == 0 || c == 2))
                || (a == 198 && (b == 18 || b == 19))
                || (a == 198 && b == 51 && c == 100)
                || (a == 203 && b == 0 && c == 113))
        }
        IpAddr::V6(v6) => {
            let g = v6.segments();
            let embedded = |high: u16, low: u16| {
                let [a, b] = high.to_be_bytes();
                let [c, d] = low.to_be_bytes();
                is_public_ip(IpAddr::from([a, b, c, d]))
            };
            // ::/96 and ::ffff:0:0/96 carry an IPv4 address; so does the NAT64 prefix.
            if g[..5] == [0; 5] && (g[5] == 0 || g[5] == 0xffff) {
                return !(g[5] == 0 && g[6] == 0 && g[7] <= 1) && embedded(g[6], g[7]);
            }
            if g[..6] == [0x64, 0xff9b, 0, 0, 0, 0] {
                return embedded(g[6], g[7]);
            }
            if g[0] == 0x2002 {
                return embedded(g[1], g[2]);
            }
            // Global unicast only: 2000::/3, without the documentation range.
            (g[0] & 0xe000) == 0x2000 && !(g[0] == 0x2001 && g[1] == 0x0db8)
        }
    }
}

fn public_host(host: &str) -> bool {
    let h = host.to_ascii_lowercase();
    h.contains('.')
        && !h.starts_with('[')
        && !h.ends_with('.')
        && !h.contains(':')
        && !h.bytes().all(|b| b.is_ascii_digit() || b == b'.')
        && !re(r"(^|\.)(localhost|local|internal|lan|home|test|invalid|corp|arpa|localdomain|intranet)$")
            .is_match(&h)
}

/// A plain `https` address on a public host, with its host name lowercased: no credentials,
/// port, fragment or dot segments.
pub fn public_url(raw: &str) -> Result<String, PaperProblem> {
    let not_an_address = || problem(PaperProblemKind::NotAnAddress);
    let not_public = || problem(PaperProblemKind::NotPublic);
    if raw.len() > MAX_URL || raw.chars().any(forbidden_in_url) || !raw.is_ascii() {
        return Err(not_an_address());
    }
    let lower = raw.to_ascii_lowercase();
    if lower.starts_with("http://") {
        return Err(not_public());
    }
    if !lower.starts_with("https://") || re(r"/\.{1,2}(/|$|\?)").is_match(raw) {
        return Err(not_an_address());
    }
    if raw.contains('#') {
        return Err(not_an_address());
    }
    let url: Uri = raw.parse().map_err(|_| not_an_address())?;
    let authority = url.authority().ok_or_else(not_an_address)?.as_str();
    if authority.contains('@') || authority.contains(':') || !public_host(authority) {
        return Err(not_public());
    }
    let path = url.path();
    if path.contains("//") {
        return Err(not_an_address());
    }
    let query = url.query().map_or_else(String::new, |q| format!("?{q}"));
    Ok(format!(
        "https://{}{path}{query}",
        authority.to_ascii_lowercase()
    ))
}

pub fn host_of(url: &str) -> Option<String> {
    url.parse::<Uri>()
        .ok()?
        .host()
        .map(|h| h.to_ascii_lowercase())
}

/// Where `location` points from `from`, if that is allowed at all.
fn redirect_target(location: &str, from: &str) -> Result<String, PaperProblem> {
    let location = location.trim();
    let blocked = || problem(PaperProblemKind::NotPublic);
    if location.is_empty() {
        return Err(blocked());
    }
    let from: Uri = from.parse().map_err(|_| blocked())?;
    let origin = format!("https://{}", from.host().ok_or_else(blocked)?);
    let target = if location.contains("://") {
        location.to_string()
    } else if let Some(rest) = location.strip_prefix("//") {
        format!("https://{rest}")
    } else if location.starts_with('/') {
        format!("{origin}{location}")
    } else {
        let dir = from.path().rsplit_once('/').map_or("", |(dir, _)| dir);
        format!("{origin}{dir}/{location}")
    };
    public_url(&target).map_err(|_| blocked())
}

// ---------------------------------------------------------------- fetching

pub struct Reply {
    pub status: u16,
    pub location: Option<String>,
    pub content_type: Option<String>,
    /// The declared `Content-Length`.
    pub length: Option<u64>,
    pub body: Box<dyn Read + Send>,
}

/// One `GET` that follows no redirect. The implementation refuses addresses that are not
/// public when it connects.
pub trait PaperSource: Send + Sync {
    fn get(&self, url: &str, timeout: Duration) -> Result<Reply, PaperProblem>;
}

#[derive(Debug)]
struct Blocked;

impl std::fmt::Display for Blocked {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("not a public address")
    }
}

impl std::error::Error for Blocked {}

/// Resolves as usual and refuses the name if any of its addresses is not public. The
/// connection is made to exactly the addresses checked. The learner's own proxy is exempt;
/// behind one, the proxy resolves the target and only the address itself can be checked.
#[derive(Debug, Default)]
struct PublicOnly(DefaultResolver);

impl Resolver for PublicOnly {
    fn resolve(
        &self,
        uri: &Uri,
        config: &Config,
        timeout: NextTimeout,
    ) -> Result<ResolvedSocketAddrs, ureq::Error> {
        let found = self.0.resolve(uri, config, timeout)?;
        let is_proxy = config.proxy().is_some_and(|p| {
            uri.host() == Some(p.host()) && uri.port_u16().is_none_or(|n| n == p.port())
        });
        if !is_proxy && found.iter().any(|a| !is_public_ip(a.ip())) {
            return Err(ureq::Error::Other(Box::new(Blocked)));
        }
        Ok(found)
    }
}

pub struct HttpsPapers {
    agent: ureq::Agent,
    last_api: Mutex<Option<Instant>>,
}

impl Default for HttpsPapers {
    fn default() -> Self {
        let config = ureq::Agent::config_builder()
            .http_status_as_error(false)
            .max_redirects(0)
            .max_redirects_will_error(false)
            .https_only(true)
            .user_agent("LearningStudio/1.0")
            .tls_config(crate::net::tls_config())
            .build();
        HttpsPapers {
            agent: ureq::Agent::with_parts(
                config,
                DefaultConnector::default(),
                PublicOnly::default(),
            ),
            last_api: Mutex::new(None),
        }
    }
}

impl HttpsPapers {
    fn pace(&self, url: &str) {
        if host_of(url).as_deref() != Some(API_HOST) {
            return;
        }
        let mut last = self.last_api.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(wait) = last.and_then(|at| API_GAP.checked_sub(at.elapsed())) {
            std::thread::sleep(wait);
        }
        *last = Some(Instant::now());
    }
}

impl PaperSource for HttpsPapers {
    fn get(&self, url: &str, timeout: Duration) -> Result<Reply, PaperProblem> {
        self.pace(url);
        let response = self
            .agent
            .get(url)
            .config()
            .timeout_global(Some(timeout))
            .build()
            .call()
            .map_err(|e| {
                problem(match &e {
                    ureq::Error::Timeout(_) => PaperProblemKind::TimedOut,
                    ureq::Error::Other(other) if other.is::<Blocked>() => {
                        PaperProblemKind::NotPublic
                    }
                    ureq::Error::Io(_)
                    | ureq::Error::HostNotFound
                    | ureq::Error::ConnectionFailed => PaperProblemKind::Offline,
                    _ => PaperProblemKind::Refused,
                })
            })?;
        let header = |name: &str| {
            response
                .headers()
                .get(name)
                .and_then(|v| v.to_str().ok())
                .map(str::to_string)
        };
        let (location, content_type) = (header("location"), header("content-type"));
        let length = header("content-length").and_then(|n| n.parse().ok());
        Ok(Reply {
            status: response.status().as_u16(),
            location,
            content_type,
            length,
            body: Box::new(response.into_body().into_reader()),
        })
    }
}

enum Step {
    Read(u64, Option<u64>),
    Done(Result<Fetched, PaperProblem>),
}

pub struct Fetched {
    pub bytes: Vec<u8>,
    pub content_type: Option<String>,
}

/// Fetches `url`, following at most three checked redirects, refusing more than `max`
/// bytes and giving up after `timeout` in all. Runs on a thread of its own, so that
/// `cancelled` is seen while the server is silent.
pub fn fetch(
    source: &Arc<dyn PaperSource>,
    url: &str,
    max: u64,
    timeout: Duration,
    cancelled: &AtomicBool,
    progress: &mut dyn FnMut(u64, Option<u64>),
) -> Result<Fetched, PaperProblem> {
    let url = public_url(url)?;
    let host = host_of(&url);
    let named = |mut p: PaperProblem| {
        p.host = p.host.or_else(|| host.clone());
        p
    };
    if cancelled.load(Ordering::SeqCst) {
        return Err(problem(PaperProblemKind::Cancelled));
    }
    let (send, receive) = sync_channel(16);
    let source = source.clone();
    let deadline = Instant::now() + timeout;
    std::thread::Builder::new()
        .spawn(move || {
            let done = follow(source.as_ref(), url, max, deadline, &send);
            let _ = send.send(Step::Done(done));
        })
        .map_err(|_| problem(PaperProblemKind::Storage))?;
    loop {
        if cancelled.load(Ordering::SeqCst) {
            return Err(problem(PaperProblemKind::Cancelled));
        }
        if Instant::now() >= deadline {
            return Err(named(problem(PaperProblemKind::TimedOut)));
        }
        match receive.recv_timeout(Duration::from_millis(50)) {
            Ok(Step::Read(n, of)) => progress(n, of),
            Ok(Step::Done(done)) => return done.map_err(named),
            Err(RecvTimeoutError::Timeout) => {}
            Err(RecvTimeoutError::Disconnected) => {
                return Err(named(problem(PaperProblemKind::Offline)))
            }
        }
    }
}

/// The body of `fetch`. It stops when the caller has stopped listening.
fn follow(
    source: &dyn PaperSource,
    mut url: String,
    max: u64,
    deadline: Instant,
    send: &SyncSender<Step>,
) -> Result<Fetched, PaperProblem> {
    for _ in 0..=MAX_REDIRECTS {
        let left = deadline
            .checked_duration_since(Instant::now())
            .ok_or_else(|| problem(PaperProblemKind::TimedOut))?;
        let mut reply = source.get(&url, left)?;
        let at = |kind| PaperProblem {
            host: host_of(&url),
            ..problem(kind)
        };
        if (300..400).contains(&reply.status) {
            url = redirect_target(reply.location.as_deref().unwrap_or(""), &url)?;
            continue;
        }
        if reply.status != 200 {
            return Err(PaperProblem {
                status: Some(reply.status),
                ..at(PaperProblemKind::Refused)
            });
        }
        let too_large = |bytes: Option<u64>| PaperProblem {
            bytes: bytes.map(|b| u32::try_from(b).unwrap_or(u32::MAX)),
            ..at(PaperProblemKind::TooLarge)
        };
        if reply.length.is_some_and(|n| n > max) {
            return Err(too_large(reply.length));
        }
        let mut bytes = Vec::new();
        let mut buf = vec![0u8; 64 * 1024];
        loop {
            let n = reply.body.read(&mut buf).map_err(|e| {
                at(
                    if e.kind() == std::io::ErrorKind::TimedOut || Instant::now() >= deadline {
                        PaperProblemKind::TimedOut
                    } else {
                        PaperProblemKind::Offline
                    },
                )
            })?;
            if n == 0 {
                break;
            }
            bytes.extend_from_slice(&buf[..n]);
            if bytes.len() as u64 > max {
                return Err(too_large(None));
            }
            if send
                .send(Step::Read(bytes.len() as u64, reply.length))
                .is_err()
                || Instant::now() >= deadline
            {
                return Err(at(PaperProblemKind::TimedOut));
            }
        }
        return Ok(Fetched {
            bytes,
            content_type: reply.content_type,
        });
    }
    Err(problem(PaperProblemKind::TooManyRedirects))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_name_that_resolves_to_this_device_is_refused_when_connecting() {
        // `localhost` passes no lexical check of ours; this calls the transport itself.
        let listener = std::net::TcpListener::bind("127.0.0.1:0").expect("bind");
        listener.set_nonblocking(true).expect("nonblocking");
        let port = listener.local_addr().expect("address").port();
        let papers = HttpsPapers {
            agent: ureq::Agent::with_parts(
                ureq::Agent::config_builder().proxy(None).build(),
                DefaultConnector::default(),
                PublicOnly::default(),
            ),
            last_api: Mutex::new(None),
        };
        let got = papers.get(
            &format!("http://{}:{port}/x.pdf", "localhost"),
            Duration::from_secs(5),
        );
        assert_eq!(got.err().map(|p| p.kind), Some(PaperProblemKind::NotPublic));
        assert!(listener.accept().is_err(), "nothing connected");
    }
}
