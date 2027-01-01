//! The language models a learner may connect (R17).
//!
//! [`Provider`] is the one client: it streams, stops, times out and classifies failures.
//! A [`ChatProvider`] adapter supplies what differs between the two wire formats. Keys
//! arrive with each call and are never written, logged or put in an error.

mod anthropic;
mod client;
mod openai;
mod sse;
mod url;

use std::fmt;
use std::time::{Duration, Instant};

use serde_json::Value;

use crate::api::types::*;
use crate::error::{err, invalid, Result};
pub use client::{Cancel, Timeouts};
pub use url::BaseUrl;

/// Room for models that reason before answering (R23.4).
pub const TURN_MAX_TOKENS: u32 = 4_000;
pub const TEST_MAX_TOKENS: u32 = 1_024;
const TEST_PROMPT: &str = "Reply with the single word: ok";
/// Longest reply kept; no model can fill `TURN_MAX_TOKENS` past this.
const MAX_REPLY: usize = 200_000;
const MAX_LIST: usize = 8 << 20;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Role {
    User,
    Assistant,
}

impl Role {
    fn name(self) -> &'static str {
        match self {
            Role::User => "user",
            Role::Assistant => "assistant",
        }
    }
}

#[derive(Debug, Clone)]
pub struct Message {
    pub role: Role,
    pub text: String,
}

#[derive(Debug, Clone)]
pub struct ChatRequest {
    pub system: String,
    pub messages: Vec<Message>,
    pub max_tokens: u32,
}

/// What an adapter reads out of one event or body.
#[derive(Debug)]
pub enum Signal {
    Text(String),
    /// Output that is not shown, such as thinking.
    Alive,
    Model(String),
    Usage {
        input: Option<u64>,
        output: Option<u64>,
        cost: Option<f64>,
    },
    /// The reply is complete.
    Finished,
    /// Complete, but cut short by the token limit.
    Truncated,
    Refused,
    Failed(FailureKind, Option<u16>),
    /// Nothing more will follow.
    End,
}

/// One wire format.
pub trait ChatProvider: Send + Sync {
    fn chat_url(&self, base: &str) -> String;
    fn models_url(&self, base: &str, after: Option<&str>) -> String;
    fn headers(&self, key: Option<&str>) -> Vec<(&'static str, String)>;
    /// The body of a streaming request.
    fn chat_body(&self, model: &str, request: &ChatRequest) -> Value;
    /// One streamed event.
    fn event(&self, data: &Value, out: &mut Vec<Signal>);
    /// A whole JSON body; leaves `out` empty when it is not a reply.
    fn full(&self, body: &Value, out: &mut Vec<Signal>);
    fn models(&self, page: &Value) -> Vec<ModelInfo>;
    /// The cursor of the next page of models.
    fn next_page(&self, _page: &Value) -> Option<String> {
        None
    }
}

pub fn adapter(kind: ProviderKind) -> Box<dyn ChatProvider> {
    match kind {
        ProviderKind::Claude => Box::new(anthropic::Anthropic),
        _ => Box::new(openai::OpenAiCompatible(kind)),
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Failure {
    pub kind: FailureKind,
    pub status: Option<u16>,
}

impl Failure {
    fn new(kind: FailureKind) -> Failure {
        Failure { kind, status: None }
    }
}

/// An error named in a body or a stream.
fn error_kind(name: &str, status: Option<u16>) -> FailureKind {
    match (name, status) {
        ("authentication_error" | "permission_error" | "invalid_api_key", _)
        | (_, Some(401 | 403)) => FailureKind::KeyRejected,
        ("not_found_error" | "model_not_found", _) | (_, Some(404)) => FailureKind::ModelNotFound,
        ("rate_limit_error" | "rate_limit_exceeded" | "insufficient_quota", _) | (_, Some(429)) => {
            FailureKind::RateLimited
        }
        ("timeout_error", _) | (_, Some(408)) => FailureKind::Timeout,
        _ => FailureKind::Server,
    }
}

fn classify_status(status: u16, body: &[u8]) -> Failure {
    let body = String::from_utf8_lossy(body);
    // Gemini answers a bad key with 400, and some servers do the same for an unknown model.
    let name = if status != 400 {
        ""
    } else if body.contains("API_KEY_INVALID") || body.contains("API key not valid") {
        "invalid_api_key"
    } else if body.contains("model_not_found") {
        "model_not_found"
    } else {
        ""
    };
    Failure {
        kind: error_kind(name, Some(status)),
        status: Some(status),
    }
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum End {
    /// `truncated` when the token limit cut the reply short.
    Complete { truncated: bool },
    /// The learner stopped it; the text so far stands.
    Stopped,
    /// Includes [`FailureKind::Refused`]; text that arrived first is still in the reply.
    Failed(Failure),
}

#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct Usage {
    pub input_tokens: Option<u64>,
    pub output_tokens: Option<u64>,
    /// Only when the server itself reported a cost.
    pub cost_usd: Option<f64>,
}

#[derive(Debug, Clone)]
pub struct Reply {
    pub text: String,
    pub end: End,
    /// The model id the server echoed.
    pub model: Option<String>,
    pub usage: Usage,
    /// The server answered 200 with something in the expected format.
    well_formed: bool,
}

impl Reply {
    fn take(&mut self, signal: Signal, state: &mut State, on_text: &mut dyn FnMut(&str)) {
        match signal {
            Signal::Text(t) => {
                if !t.is_empty() && self.text.len() < MAX_REPLY {
                    state.token = true;
                    self.text.push_str(&t);
                    on_text(&t);
                }
            }
            Signal::Alive => state.token = true,
            Signal::Model(m) => self.model = Some(m),
            Signal::Usage {
                input,
                output,
                cost,
            } => {
                let u = &mut self.usage;
                u.input_tokens = input.or(u.input_tokens);
                u.output_tokens = output.or(u.output_tokens);
                u.cost_usd = cost.or(u.cost_usd);
            }
            Signal::Finished => state.finished = true,
            Signal::Truncated => {
                state.finished = true;
                state.truncated = true;
            }
            Signal::Refused => state.refused = true,
            Signal::Failed(kind, status) => state.failure = Some(Failure { kind, status }),
            Signal::End => state.ended = true,
        }
        self.well_formed = true;
    }
}

#[derive(Default)]
struct State {
    token: bool,
    finished: bool,
    truncated: bool,
    refused: bool,
    ended: bool,
    failure: Option<Failure>,
}

#[derive(Clone)]
struct ApiKey(String);

impl fmt::Debug for ApiKey {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("ApiKey(***)")
    }
}

/// A server, a model and the key for one call.
#[derive(Debug, Clone)]
pub struct Provider {
    kind: ProviderKind,
    base: BaseUrl,
    model: String,
    key: Option<ApiKey>,
    pub timeouts: Timeouts,
}

impl Provider {
    /// `Invalid` when the address breaks R17.3 or the key could not be sent.
    pub fn new(
        kind: ProviderKind,
        base_url: &str,
        model: &str,
        api_key: Option<String>,
    ) -> Result<Provider> {
        let key = api_key
            .map(|k| k.trim().to_string())
            .filter(|k| !k.is_empty());
        if key
            .as_ref()
            .is_some_and(|k| !k.bytes().all(|b| (0x20..0x7f).contains(&b)))
        {
            return Err(invalid("The key contains characters a key cannot have."));
        }
        let first_token = if kind == ProviderKind::Local { 120 } else { 60 };
        Ok(Provider {
            kind,
            base: BaseUrl::parse(base_url)?,
            model: model.trim().to_string(),
            key: key.map(ApiKey),
            timeouts: Timeouts {
                connect: Duration::from_secs(10),
                first_token: Duration::from_secs(first_token),
                idle: Duration::from_secs(30),
            },
        })
    }

    pub fn base(&self) -> &BaseUrl {
        &self.base
    }

    fn prepare(&self, url: String, body: Option<Vec<u8>>) -> client::Prepared {
        client::Prepared {
            url,
            headers: adapter(self.kind).headers(self.key.as_ref().map(|k| k.0.as_str())),
            body,
            host: self.base.host,
        }
    }

    /// Runs one request, forwarding text as it arrives. Never retries.
    pub fn stream(
        &self,
        request: &ChatRequest,
        cancel: &Cancel,
        on_text: &mut dyn FnMut(&str),
    ) -> Reply {
        self.exchange_reply(request, cancel, false, on_text)
    }

    /// `first_text`: the first piece of text is all that is wanted, and the
    /// connection is dropped once it has come.
    fn exchange_reply(
        &self,
        request: &ChatRequest,
        cancel: &Cancel,
        first_text: bool,
        on_text: &mut dyn FnMut(&str),
    ) -> Reply {
        let wire = adapter(self.kind);
        let body = wire
            .chat_body(&self.model, request)
            .to_string()
            .into_bytes();
        let prepared = self.prepare(wire.chat_url(&self.base.url), Some(body));
        let mut reply = Reply {
            text: String::new(),
            end: End::Stopped,
            model: None,
            usage: Usage::default(),
            well_formed: false,
        };
        let mut state = State::default();
        let mut events = sse::Sse::default();
        let mut whole = Vec::new();
        let mut signals = Vec::new();
        let result = client::exchange(prepared, self.timeouts, cancel, &mut |bytes, json| {
            if json {
                whole.extend_from_slice(bytes);
                if whole.len() > MAX_LIST {
                    return Err(Failure::new(FailureKind::Server));
                }
            } else {
                let ok = events.push(bytes, &mut |data| decode(&*wire, data, &mut signals));
                if !ok {
                    return Err(Failure::new(FailureKind::Server));
                }
                for signal in signals.drain(..) {
                    // Nothing after a stop, even from the same chunk.
                    if cancel.is_cancelled() || state.ended || state.failure.is_some() {
                        break;
                    }
                    reply.take(signal, &mut state, on_text);
                }
            }
            Ok(client::Step {
                token: state.token,
                done: state.ended
                    || state.failure.is_some()
                    || reply.text.len() >= MAX_REPLY
                    || (first_text && !reply.text.is_empty()),
            })
        });
        if matches!(result, Ok(client::Finish::End)) && !state.ended && state.failure.is_none() {
            events.finish(&mut |data| decode(&*wire, data, &mut signals));
            if let Ok(v) = serde_json::from_slice::<Value>(&whole) {
                wire.full(&v, &mut signals);
            }
            for signal in signals.drain(..) {
                reply.take(signal, &mut state, on_text);
            }
        }
        reply.end = match result {
            Ok(client::Finish::Stopped) => End::Stopped,
            _ if cancel.is_cancelled() => End::Stopped,
            _ if state.failure.is_some() => End::Failed(state.failure.expect("checked")),
            _ if state.refused => End::Failed(Failure::new(FailureKind::Refused)),
            // Once the server said the reply was over, a broken connection loses nothing.
            _ if state.finished || reply.text.len() >= MAX_REPLY => End::Complete {
                truncated: state.truncated || !state.finished,
            },
            _ if first_text && !reply.text.is_empty() => End::Complete { truncated: false },
            Err(f) => End::Failed(f),
            // `[DONE]` from a server that sends no finish reason.
            Ok(_) if state.ended => End::Complete { truncated: false },
            Ok(_) => End::Failed(Failure::new(FailureKind::Server)),
        };
        reply
    }

    /// The failure of a reply in the shell's terms.
    pub fn turn_failure(&self, failure: Failure, fell_back: bool) -> TurnFailure {
        TurnFailure {
            kind: failure.kind,
            status: failure.status,
            host: self.base.host_port.clone(),
            fell_back,
        }
    }

    /// Every model the server lists. The learner can type an id when this fails.
    pub fn models(&self, cancel: &Cancel) -> Result<Vec<ModelInfo>> {
        let wire = adapter(self.kind);
        let mut models = Vec::new();
        let mut after: Option<String> = None;
        // Bounded in case a server keeps saying there is more.
        for _ in 0..20 {
            let url = wire.models_url(&self.base.url, after.as_deref());
            let mut body = Vec::new();
            let result = client::exchange(
                self.prepare(url, None),
                self.timeouts,
                cancel,
                &mut |bytes, _| {
                    body.extend_from_slice(bytes);
                    if body.len() > MAX_LIST {
                        return Err(Failure::new(FailureKind::Server));
                    }
                    Ok(client::Step {
                        token: true,
                        done: false,
                    })
                },
            );
            match result {
                Ok(client::Finish::End) => {}
                Ok(client::Finish::Stopped) => return Err(err(ErrorKind::Cancelled, "stopped")),
                Err(f) => return Err(self.error(f)),
            }
            let page: Value = serde_json::from_slice(&body)
                .ok()
                .filter(|v: &Value| v.get("data").is_some_and(Value::is_array))
                .ok_or_else(|| err(ErrorKind::Server, "the model list could not be read"))?;
            models.extend(wire.models(&page));
            after = wire.next_page(&page);
            if after.is_none() {
                break;
            }
        }
        Ok(models)
    }

    fn error(&self, f: Failure) -> StudioError {
        let kind = match f.kind {
            FailureKind::Offline | FailureKind::Unreachable | FailureKind::Timeout => {
                ErrorKind::Offline
            }
            FailureKind::KeyRejected => ErrorKind::KeyRejected,
            FailureKind::RateLimited => ErrorKind::RateLimited,
            FailureKind::ModelNotFound => ErrorKind::NotFound,
            FailureKind::Refused | FailureKind::Server => ErrorKind::Server,
        };
        let status = f.status.map_or(String::new(), |s| format!(" (HTTP {s})"));
        err(
            kind,
            format!("{}: {:?}{status}", self.base.host_port, f.kind),
        )
    }

    /// One request (R17.5). Any well-formed 200 passes, whatever it says, and a
    /// stream passes at its first text without being read to the end.
    pub fn test(&self, cancel: &Cancel) -> ProviderTest {
        let request = ChatRequest {
            system: String::new(),
            messages: vec![Message {
                role: Role::User,
                text: TEST_PROMPT.to_string(),
            }],
            max_tokens: TEST_MAX_TOKENS,
        };
        let start = Instant::now();
        let reply = self.exchange_reply(&request, cancel, true, &mut |_| {});
        let failure = match reply.end {
            End::Failed(Failure {
                kind: FailureKind::Refused,
                ..
            }) => None,
            End::Failed(f) => Some(self.turn_failure(f, false)),
            End::Complete { .. } if reply.well_formed => None,
            _ => Some(self.turn_failure(Failure::new(FailureKind::Server), false)),
        };
        ProviderTest {
            failure,
            latency_ms: u32::try_from(start.elapsed().as_millis()).unwrap_or(u32::MAX),
            model: reply.model.unwrap_or_else(|| self.model.clone()),
        }
    }
}

/// Data that is not JSON, such as `[DONE]` or noise, carries nothing else.
fn decode(wire: &dyn ChatProvider, data: &str, out: &mut Vec<Signal>) {
    if data.trim() == "[DONE]" {
        out.push(Signal::End);
    } else if let Ok(v) = serde_json::from_str::<Value>(data) {
        wire.event(&v, out);
    }
}

// ------------------------------------------------------------ calls behind the bridge

pub fn host_port(base_url: &str) -> Result<String> {
    BaseUrl::parse(base_url).map(|b| b.host_port)
}

pub fn host_class(base_url: &str) -> Result<HostClass> {
    BaseUrl::parse(base_url).map(|b| b.host)
}

pub fn list_models(
    kind: ProviderKind,
    base_url: &str,
    api_key: Option<String>,
) -> Result<Vec<ModelInfo>> {
    Provider::new(kind, base_url, "", api_key)?.models(&Cancel::default())
}

pub fn test_provider(profile: &ProviderProfile, api_key: Option<String>) -> Result<ProviderTest> {
    let provider = Provider::new(profile.kind, &profile.base_url, &profile.model, api_key)?;
    Ok(provider.test(&Cancel::default()))
}
