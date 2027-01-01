//! One HTTP exchange that can be stopped and that enforces R17.6's timeouts.
//!
//! `ureq` blocks, so a worker thread owns the socket and passes bytes over a channel. The
//! caller watches the clock and the stop flag. Once the caller leaves, the worker's next
//! send fails and it drops the connection, which is what tells the server to stop.

use std::io::Read;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{sync_channel, RecvTimeoutError, SyncSender};
use std::sync::Arc;
use std::time::{Duration, Instant};

use super::{classify_status, Failure};
use crate::api::types::{FailureKind, HostClass};

/// Stops a running request from another thread.
#[derive(Debug, Clone, Default)]
pub struct Cancel(Arc<AtomicBool>);

impl Cancel {
    pub fn cancel(&self) {
        self.0.store(true, Ordering::SeqCst);
    }
    pub fn is_cancelled(&self) -> bool {
        self.0.load(Ordering::SeqCst)
    }
}

#[derive(Debug, Clone, Copy)]
pub struct Timeouts {
    pub connect: Duration,
    /// From sending the request to the first sign of model output.
    pub first_token: Duration,
    /// Longest silence after that; keep-alives count as sound.
    pub idle: Duration,
}

/// A request ready to send. Deliberately without `Debug`: the headers hold the key.
pub(super) struct Prepared {
    pub url: String,
    pub headers: Vec<(&'static str, String)>,
    /// `None` is a GET.
    pub body: Option<Vec<u8>>,
    pub host: HostClass,
}

/// What the reader made of a chunk.
pub(super) struct Step {
    /// The model has produced something, so the idle timeout now applies.
    pub token: bool,
    pub done: bool,
}

#[derive(Debug, PartialEq, Eq)]
pub(super) enum Finish {
    /// The server closed the response, or the reader saw its end.
    End,
    Stopped,
}

enum Msg {
    Head { json: bool },
    Bytes(Vec<u8>),
    End,
    Failed(Failure),
}

const SLICE: Duration = Duration::from_millis(25);
/// A backstop only, so an abandoned worker cannot wait on a silent server for ever.
const ABANDONED: Duration = Duration::from_secs(1800);

/// `ureq` writes raw request bytes, key included, to the `trace` log, and the bridge turns
/// `trace` on for Apple and Android builds.
fn quiet_wire_log() {
    if log::max_level() > log::LevelFilter::Debug {
        log::set_max_level(log::LevelFilter::Debug);
    }
}

/// Receives each chunk of a 200 response and whether it is a plain JSON body.
type OnChunk<'a> = dyn FnMut(&[u8], bool) -> Result<Step, Failure> + 'a;

pub(super) fn exchange(
    request: Prepared,
    timeouts: Timeouts,
    cancel: &Cancel,
    on: &mut OnChunk,
) -> Result<Finish, Failure> {
    if cancel.is_cancelled() {
        return Ok(Finish::Stopped);
    }
    quiet_wire_log();
    let (tx, rx) = sync_channel(16);
    std::thread::Builder::new()
        .name("model-request".into())
        .spawn(move || work(request, timeouts, &tx))
        .map_err(|_| Failure::new(FailureKind::Server))?;
    let start = Instant::now();
    let mut last = start;
    let mut token = false;
    let mut json = false;
    loop {
        if cancel.is_cancelled() {
            return Ok(Finish::Stopped);
        }
        let deadline = if token {
            last + timeouts.idle
        } else {
            start + timeouts.first_token
        };
        let now = Instant::now();
        if now >= deadline {
            return Err(Failure::new(FailureKind::Timeout));
        }
        match rx.recv_timeout(SLICE.min(deadline - now)) {
            Ok(Msg::Head { json: j }) => json = j,
            Ok(Msg::Bytes(bytes)) => {
                last = Instant::now();
                let step = on(&bytes, json)?;
                token |= step.token;
                if step.done {
                    return Ok(Finish::End);
                }
            }
            Ok(Msg::End) => return Ok(Finish::End),
            Ok(Msg::Failed(f)) => return Err(f),
            Err(RecvTimeoutError::Timeout) => {}
            Err(RecvTimeoutError::Disconnected) => return Err(Failure::new(FailureKind::Server)),
        }
    }
}

/// Every `send` error means the caller has gone; returning drops the connection.
fn work(request: Prepared, timeouts: Timeouts, tx: &SyncSender<Msg>) {
    let mut config = ureq::Agent::config_builder()
        .http_status_as_error(false)
        // A redirect could carry the key to another host.
        .max_redirects(0)
        .max_redirects_will_error(false)
        .timeout_resolve(Some(timeouts.connect))
        .timeout_connect(Some(timeouts.connect))
        .timeout_recv_response(Some(timeouts.first_token + Duration::from_secs(5)))
        .timeout_recv_body(Some(ABANDONED))
        .tls_config(crate::net::tls_config());
    if request.host != HostClass::Internet {
        config = config.proxy(None);
    }
    let agent: ureq::Agent = config.build().into();
    // Compression would hold back streamed text.
    let response = match &request.body {
        Some(body) => {
            let mut r = agent
                .post(&request.url)
                .header("accept-encoding", "identity")
                .header("content-type", "application/json");
            for (name, value) in &request.headers {
                r = r.header(*name, value);
            }
            r.send(&body[..])
        }
        None => {
            let mut r = agent
                .get(&request.url)
                .header("accept-encoding", "identity");
            for (name, value) in &request.headers {
                r = r.header(*name, value);
            }
            r.call()
        }
    };
    let mut response = match response {
        Ok(r) => r,
        // The error text is dropped: it must never carry the key into a message.
        Err(e) => {
            let _ = tx.send(Msg::Failed(transport(&e, request.host)));
            return;
        }
    };
    let status = response.status().as_u16();
    let json = response
        .headers()
        .get("content-type")
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.starts_with("application/json"));
    let mut body = response.body_mut().as_reader();
    if status != 200 {
        let mut text = Vec::new();
        let _ = body.take(64 * 1024).read_to_end(&mut text);
        let _ = tx.send(Msg::Failed(classify_status(status, &text)));
        return;
    }
    if tx.send(Msg::Head { json }).is_err() {
        return;
    }
    let mut buf = vec![0u8; 8 * 1024];
    loop {
        let msg = match body.read(&mut buf) {
            Ok(0) => Msg::End,
            Ok(n) => Msg::Bytes(buf[..n].to_vec()),
            Err(_) => Msg::Failed(Failure::new(FailureKind::Server)),
        };
        let last = !matches!(msg, Msg::Bytes(_));
        if tx.send(msg).is_err() || last {
            return;
        }
    }
}

/// A failure before any response arrived.
fn transport(e: &ureq::Error, host: HostClass) -> Failure {
    use std::io::ErrorKind as Io;
    // Only an internet address can be out of reach because this device is offline.
    let offline = if host == HostClass::Internet {
        FailureKind::Offline
    } else {
        FailureKind::Unreachable
    };
    Failure::new(match e {
        ureq::Error::HostNotFound => offline,
        ureq::Error::Timeout(ureq::Timeout::Connect | ureq::Timeout::Resolve) => {
            FailureKind::Unreachable
        }
        ureq::Error::Timeout(_) => FailureKind::Timeout,
        ureq::Error::Io(e) => match e.kind() {
            Io::NetworkUnreachable | Io::NetworkDown => offline,
            Io::ConnectionReset | Io::ConnectionAborted | Io::UnexpectedEof | Io::BrokenPipe => {
                FailureKind::Server
            }
            _ => FailureKind::Unreachable,
        },
        ureq::Error::ConnectionFailed | ureq::Error::Tls(_) | ureq::Error::Rustls(_) => {
            FailureKind::Unreachable
        }
        _ => FailureKind::Server,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_an_internet_address_can_be_offline() {
        let kind = |e: ureq::Error, host| transport(&e, host).kind;
        let unreachable_net = || std::io::Error::from(std::io::ErrorKind::NetworkUnreachable);
        for host in [HostClass::ThisDevice, HostClass::YourNetwork] {
            assert_eq!(
                kind(ureq::Error::HostNotFound, host),
                FailureKind::Unreachable
            );
        }
        assert_eq!(
            kind(ureq::Error::HostNotFound, HostClass::Internet),
            FailureKind::Offline
        );
        assert_eq!(
            kind(ureq::Error::Io(unreachable_net()), HostClass::Internet),
            FailureKind::Offline
        );
        assert_eq!(
            kind(
                ureq::Error::Timeout(ureq::Timeout::Connect),
                HostClass::Internet
            ),
            FailureKind::Unreachable
        );
        assert_eq!(
            kind(
                ureq::Error::Timeout(ureq::Timeout::RecvResponse),
                HostClass::Internet
            ),
            FailureKind::Timeout
        );
    }
}
