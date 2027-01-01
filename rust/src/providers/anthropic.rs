//! Anthropic Messages.
//!
//! - Streaming events: <https://platform.claude.com/docs/en/api/streaming>
//! - Headers: <https://platform.claude.com/docs/en/api/overview> (`x-api-key` is still
//!   accepted; the page now lists `Authorization: Bearer` first)
//! - Errors: <https://platform.claude.com/docs/en/api/errors>
//! - List models: <https://platform.claude.com/docs/en/api/models/list>

use serde_json::{json, Value};

use super::{error_kind, ChatProvider, ChatRequest, Role, Signal};
use crate::api::types::ModelInfo;
use crate::util::{flag, list, s};

const VERSION: &str = "2023-06-01";

pub struct Anthropic;

/// The base may be typed with or without its `/v1`.
fn root(base: &str) -> &str {
    base.strip_suffix("/v1").unwrap_or(base)
}

fn usage(v: &Value, out: &mut Vec<Signal>) {
    let Some(u) = v.get("usage") else { return };
    let n = |key: &str| u.get(key).and_then(Value::as_u64);
    // Cached input is counted apart from `input_tokens`.
    let input = n("input_tokens").map(|i| {
        i + n("cache_creation_input_tokens").unwrap_or(0)
            + n("cache_read_input_tokens").unwrap_or(0)
    });
    out.push(Signal::Usage {
        input,
        output: n("output_tokens"),
        cost: None,
    });
}

fn stop_reason(reason: Option<&str>, out: &mut Vec<Signal>) {
    match reason {
        Some("refusal") => out.push(Signal::Refused),
        Some("max_tokens" | "model_context_window_exceeded") => out.push(Signal::Truncated),
        Some(_) => out.push(Signal::Finished),
        None => {}
    }
}

fn error(v: &Value) -> Signal {
    let name = v
        .get("error")
        .and_then(|e| s(e, "type"))
        .unwrap_or_default();
    Signal::Failed(error_kind(name, None), None)
}

impl ChatProvider for Anthropic {
    fn chat_url(&self, base: &str) -> String {
        format!("{}/v1/messages", root(base))
    }

    fn models_url(&self, base: &str, after: Option<&str>) -> String {
        let mut url = format!("{}/v1/models?limit=1000", root(base));
        if let Some(id) = after.filter(|id| id.bytes().all(is_id_byte)) {
            url.push_str("&after_id=");
            url.push_str(id);
        }
        url
    }

    fn headers(&self, key: Option<&str>) -> Vec<(&'static str, String)> {
        let mut h = vec![("anthropic-version", VERSION.to_string())];
        if let Some(key) = key {
            h.push(("x-api-key", key.to_string()));
        }
        h
    }

    /// No `thinking`, no sampling parameters and no assistant prefill.
    fn chat_body(&self, model: &str, request: &ChatRequest) -> Value {
        let mut messages = request.messages.clone();
        while messages.last().is_some_and(|m| m.role == Role::Assistant) {
            messages.pop();
        }
        let messages: Vec<Value> = messages
            .iter()
            .filter(|m| !m.text.is_empty())
            .map(|m| json!({"role": m.role.name(), "content": m.text}))
            .collect();
        let mut body = json!({
            "model": model,
            "max_tokens": request.max_tokens,
            "stream": true,
            "messages": messages,
        });
        if !request.system.is_empty() {
            body["system"] = json!(request.system);
        }
        body
    }

    /// Thinking and signature deltas only count as signs of life.
    fn event(&self, v: &Value, out: &mut Vec<Signal>) {
        match s(v, "type").unwrap_or_default() {
            "message_start" => {
                if let Some(m) = v.get("message") {
                    if let Some(model) = s(m, "model") {
                        out.push(Signal::Model(model.to_string()));
                    }
                    usage(m, out);
                }
            }
            "content_block_start" => {
                out.push(Signal::Alive);
                if let Some(text) = v.get("content_block").and_then(|b| s(b, "text")) {
                    out.push(Signal::Text(text.to_string()));
                }
            }
            "content_block_delta" => {
                let Some(d) = v.get("delta") else { return };
                match s(d, "text") {
                    Some(t) if s(d, "type") == Some("text_delta") => {
                        out.push(Signal::Text(t.to_string()))
                    }
                    _ => out.push(Signal::Alive),
                }
            }
            "message_delta" => {
                usage(v, out);
                stop_reason(v.get("delta").and_then(|d| s(d, "stop_reason")), out);
            }
            "message_stop" => out.push(Signal::End),
            "error" => out.push(error(v)),
            _ => {}
        }
    }

    fn full(&self, v: &Value, out: &mut Vec<Signal>) {
        if s(v, "type") == Some("error") {
            out.push(error(v));
            return;
        }
        if !v.get("content").is_some_and(Value::is_array) {
            return;
        }
        if let Some(model) = s(v, "model") {
            out.push(Signal::Model(model.to_string()));
        }
        for block in list(v, "content") {
            if s(block, "type") == Some("text") {
                out.push(Signal::Text(
                    s(block, "text").unwrap_or_default().to_string(),
                ));
            }
        }
        usage(v, out);
        stop_reason(s(v, "stop_reason"), out);
        out.push(Signal::End);
    }

    fn models(&self, page: &Value) -> Vec<ModelInfo> {
        list(page, "data")
            .iter()
            .filter_map(|m| {
                Some(ModelInfo {
                    id: s(m, "id")?.to_string(),
                    name: s(m, "display_name").map(str::to_string),
                })
            })
            .collect()
    }

    fn next_page(&self, page: &Value) -> Option<String> {
        flag(page, "has_more")
            .then(|| s(page, "last_id").map(str::to_string))
            .flatten()
    }
}

fn is_id_byte(b: u8) -> bool {
    b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.')
}
