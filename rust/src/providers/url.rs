//! Server address rules (R17.3) and where an address points.

use std::net::{Ipv4Addr, Ipv6Addr};

use crate::api::types::HostClass;
use crate::error::{invalid, Result};

/// A base URL that passed R17.3.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BaseUrl {
    /// Normalised, without a trailing slash.
    pub url: String,
    pub host: HostClass,
    /// `host:port`, for "Can't reach ...".
    pub host_port: String,
}

const NOT_AN_ADDRESS: &str = "Enter an address that starts with https:// or http://.";

impl BaseUrl {
    pub fn parse(text: &str) -> Result<BaseUrl> {
        let text = text.trim();
        // Backslashes and spaces are read differently by different parsers.
        if text
            .chars()
            .any(|c| c.is_whitespace() || c.is_control() || c == '\\')
        {
            return Err(invalid(NOT_AN_ADDRESS));
        }
        let (scheme, rest) = text
            .split_once("://")
            .ok_or_else(|| invalid(NOT_AN_ADDRESS))?;
        let scheme = scheme.to_ascii_lowercase();
        if scheme != "http" && scheme != "https" {
            return Err(invalid(NOT_AN_ADDRESS));
        }
        let end = rest.find(['/', '?', '#']).unwrap_or(rest.len());
        let (authority, path) = rest.split_at(end);
        if authority.contains('@') {
            return Err(invalid(
                "The address must not contain a user name or password.",
            ));
        }
        // Two addresses pasted together would send the key to the first one.
        if path.contains("://") {
            return Err(invalid(NOT_AN_ADDRESS));
        }
        if path.contains(['?', '#']) {
            return Err(invalid("The address must not contain ? or #."));
        }
        let (name, port, v6) = match authority.strip_prefix('[') {
            Some(inner) => {
                let (name, after) = inner
                    .split_once(']')
                    .ok_or_else(|| invalid(NOT_AN_ADDRESS))?;
                let port = match after.strip_prefix(':') {
                    Some(p) => Some(p),
                    None if after.is_empty() => None,
                    None => return Err(invalid(NOT_AN_ADDRESS)),
                };
                (name, port, true)
            }
            None => match authority.split_once(':') {
                Some((name, port)) => (name, Some(port), false),
                None => (authority, None, false),
            },
        };
        let name = name.to_ascii_lowercase();
        let port = match port {
            Some(p) => match p.parse::<u16>() {
                Ok(n) if n > 0 && p.bytes().all(|b| b.is_ascii_digit()) => Some(n),
                _ => return Err(invalid("The port in the address is not a number.")),
            },
            None => None,
        };
        let host = if v6 {
            let ip: Ipv6Addr = name.parse().map_err(|_| invalid(NOT_AN_ADDRESS))?;
            if ip.is_loopback() {
                HostClass::ThisDevice
            } else {
                HostClass::Internet
            }
        } else {
            let plain = |b: u8| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_');
            if name.is_empty() || !name.bytes().all(plain) {
                return Err(invalid(NOT_AN_ADDRESS));
            }
            classify(&name)
        };
        if scheme == "http" && host == HostClass::Internet {
            return Err(invalid("Use https for servers outside your network."));
        }
        let shown = if v6 { format!("[{name}]") } else { name };
        let authority = match port {
            Some(p) => format!("{shown}:{p}"),
            None => shown.clone(),
        };
        let default = if scheme == "https" { 443 } else { 80 };
        Ok(BaseUrl {
            url: format!("{scheme}://{authority}{}", path.trim_end_matches('/')),
            host,
            host_port: format!("{shown}:{}", port.unwrap_or(default)),
        })
    }
}

fn classify(name: &str) -> HostClass {
    if let Ok(ip) = name.parse::<Ipv4Addr>() {
        if ip.is_loopback() {
            HostClass::ThisDevice
        } else if ip.is_private() || ip.is_link_local() {
            HostClass::YourNetwork
        } else {
            HostClass::Internet
        }
    } else if name == "localhost" {
        HostClass::ThisDevice
    } else if name.ends_with(".local") {
        HostClass::YourNetwork
    } else {
        HostClass::Internet
    }
}
