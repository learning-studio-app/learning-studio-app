//! HTTP over rustls with bundled roots; no system TLS library.

use std::io::{Read, Write};
use std::sync::Arc;
use std::time::Duration;

use ureq::tls::{parse_pem, PemItem, RootCerts, TlsConfig};

use crate::api::types::ErrorKind;
use crate::error::{err, io, Result};

pub struct Http {
    agent: ureq::Agent,
}

/// `SSL_CERT_FILE`, for networks that intercept TLS.
fn extra_roots() -> Option<RootCerts> {
    let pem = std::fs::read(std::env::var_os("SSL_CERT_FILE")?).ok()?;
    let certs: Vec<_> = parse_pem(&pem)
        .filter_map(|item| match item {
            Ok(PemItem::Certificate(c)) => Some(c),
            _ => None,
        })
        .collect();
    (!certs.is_empty()).then(|| RootCerts::new_with_certs(&certs))
}

/// Bundled roots (plus `SSL_CERT_FILE`) over rustls with ring.
pub(crate) fn tls_config() -> TlsConfig {
    // Deprecated only for lacking post-quantum key exchange; aws-lc would add a C
    // toolchain to every target.
    #[allow(deprecated)]
    let provider = rustls::crypto::ring::default_provider();
    let mut tls = TlsConfig::builder().unversioned_rustls_crypto_provider(Arc::new(provider));
    if let Some(roots) = extra_roots() {
        tls = tls.root_certs(roots);
    }
    tls.build()
}

impl Http {
    /// `loopback`: the server is on this device, so no proxy is used.
    pub fn new(loopback: bool) -> Http {
        let mut config = ureq::Agent::config_builder()
            .http_status_as_error(false)
            .max_redirects(3)
            .timeout_resolve(Some(Duration::from_secs(15)))
            .timeout_connect(Some(Duration::from_secs(15)))
            .timeout_recv_response(Some(Duration::from_secs(30)))
            .timeout_recv_body(Some(Duration::from_secs(600)));
        if loopback {
            config = config.proxy(None);
        }
        config = config.tls_config(tls_config());
        Http {
            agent: config.build().into(),
        }
    }

    /// A GET, or a POST of `form`, answering with the status and the body as JSON (null
    /// when it is not JSON). Redirects are not followed, so a token goes only where asked.
    pub fn json(
        &self,
        url: &str,
        token: Option<&str>,
        form: Option<&[(&str, &str)]>,
    ) -> Result<(u16, serde_json::Value)> {
        let headers = [
            ("accept", "application/json".to_string()),
            ("user-agent", "learning-studio".to_string()),
        ];
        let auth = token.map(|t| ("authorization", format!("Bearer {t}")));
        let headers = headers.into_iter().chain(auth);
        let sent = match form {
            None => {
                let mut request = self.agent.get(url).config().max_redirects(0).build();
                for (name, value) in headers {
                    request = request.header(name, value);
                }
                request.call()
            }
            Some(form) => {
                let mut request = self.agent.post(url).config().max_redirects(0).build();
                for (name, value) in headers {
                    request = request.header(name, value);
                }
                request.send_form(form.iter().copied())
            }
        };
        let mut response = sent.map_err(transport)?;
        let status = response.status().as_u16();
        let body = response.body_mut().with_config().limit(4 * 1024 * 1024);
        let text = body.read_to_string().unwrap_or_default();
        Ok((status, serde_json::from_str(&text).unwrap_or_default()))
    }

    /// Streams `url` into `out`, refusing more than `max` bytes. `on_chunk` receives each
    /// chunk's size and may stop the transfer.
    pub fn fetch(
        &self,
        url: &str,
        max: u64,
        out: &mut dyn Write,
        on_chunk: &mut dyn FnMut(u64) -> Result<()>,
    ) -> Result<u64> {
        let mut response = self.agent.get(url).call().map_err(transport)?;
        let status = response.status().as_u16();
        match status {
            200 => {}
            404 | 410 => return Err(err(ErrorKind::NotFound, format!("HTTP {status}"))),
            _ => return Err(err(ErrorKind::Server, format!("HTTP {status}"))),
        }
        let mut body = response.body_mut().as_reader();
        let mut buf = vec![0u8; 16 * 1024];
        let mut total = 0u64;
        loop {
            let n = body
                .read(&mut buf)
                .map_err(|e| err(ErrorKind::Server, format!("interrupted: {e}")))?;
            if n == 0 {
                return Ok(total);
            }
            total += n as u64;
            if total > max {
                return Err(err(ErrorKind::Integrity, "file is larger than allowed"));
            }
            out.write_all(&buf[..n]).map_err(io)?;
            on_chunk(n as u64)?;
        }
    }
}

fn transport(e: ureq::Error) -> crate::api::types::StudioError {
    let kind = match &e {
        ureq::Error::Io(_) | ureq::Error::HostNotFound | ureq::Error::ConnectionFailed => {
            ErrorKind::Offline
        }
        _ => ErrorKind::Server,
    };
    err(kind, e.to_string())
}
