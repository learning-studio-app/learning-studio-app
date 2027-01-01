//! OpenAI-compatible Chat Completions: OpenAI, Gemini, OpenRouter and local servers.
//!
//! - OpenAI: <https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create>
//!   (`max_completion_tokens`), <https://developers.openai.com/api/docs/guides/error-codes>
//! - Gemini: <https://ai.google.dev/gemini-api/docs/openai> (Bearer key, `GET {base}/models`,
//!   `stream_options`; the page does not mention a token limit field)
//! - OpenRouter: <https://openrouter.ai/docs/api_reference/parameters>,
//!   <https://openrouter.ai/docs/api/reference/streaming> (comment keep-alives, final usage
//!   chunk), <https://openrouter.ai/docs/api/reference/errors-and-debugging> (errors inside a
//!   200), <https://openrouter.ai/docs/cookbook/administration/usage-accounting> (`usage.cost`)
//! - Ollama: <https://docs.ollama.com/api/openai-compatibility> (`max_tokens`,
//!   `stream_options.include_usage`, key ignored)
//! - MLX: <https://github.com/ml-explore/mlx-lm/blob/main/mlx_lm/server.py> (`max_tokens`,
//!   comment keep-alives)

use serde_json::{json, Value};

use super::{error_kind, ChatProvider, ChatRequest, Signal};
use crate::api::types::{ModelInfo, ProviderKind};
use crate::util::{list, s};

/// One of the four kinds that share this wire format.
pub struct OpenAiCompatible(pub ProviderKind);

fn usage(v: &Value, out: &mut Vec<Signal>) {
    let Some(u) = v.get("usage").filter(|u| u.is_object()) else {
        return;
    };
    out.push(Signal::Usage {
        input: u.get("prompt_tokens").and_then(Value::as_u64),
        output: u.get("completion_tokens").and_then(Value::as_u64),
        cost: u.get("cost").and_then(Value::as_f64),
    });
}

/// `error.code` is an HTTP status at OpenRouter and Gemini, a name at OpenAI.
fn error(e: &Value) -> Signal {
    let status = e
        .get("code")
        .and_then(Value::as_u64)
        .filter(|c| (400..600).contains(c))
        .map(|c| c as u16);
    let name = s(e, "code").or_else(|| s(e, "type")).unwrap_or_default();
    Signal::Failed(error_kind(name, status), status)
}

/// `choices[0]`, where `message` is `delta` in a stream.
fn choice(v: &Value, message: &str, out: &mut Vec<Signal>) {
    let Some(c) = list(v, "choices").first() else {
        return;
    };
    if let Some(m) = c.get(message) {
        if let Some(t) = s(m, "content").filter(|t| !t.is_empty()) {
            out.push(Signal::Text(t.to_string()));
        }
        if s(m, "refusal").is_some_and(|r| !r.is_empty()) {
            out.push(Signal::Refused);
        }
        // Models that think first: no text yet, but the model is working.
        if ["reasoning", "reasoning_content", "thinking"]
            .iter()
            .any(|k| s(m, k).is_some_and(|t| !t.is_empty()))
        {
            out.push(Signal::Alive);
        }
    }
    match s(c, "finish_reason") {
        Some("content_filter") => out.push(Signal::Refused),
        Some("length") => out.push(Signal::Truncated),
        Some("error") => out.push(Signal::Failed(error_kind("", None), None)),
        Some(_) => out.push(Signal::Finished),
        None => {}
    }
}

impl ChatProvider for OpenAiCompatible {
    fn chat_url(&self, base: &str) -> String {
        format!("{base}/chat/completions")
    }

    fn models_url(&self, base: &str, _after: Option<&str>) -> String {
        format!("{base}/models")
    }

    fn headers(&self, key: Option<&str>) -> Vec<(&'static str, String)> {
        key.map(|k| ("authorization", format!("Bearer {k}")))
            .into_iter()
            .collect()
    }

    fn chat_body(&self, model: &str, request: &ChatRequest) -> Value {
        let mut messages = Vec::new();
        if !request.system.is_empty() {
            messages.push(json!({"role": "system", "content": request.system}));
        }
        for m in request.messages.iter().filter(|m| !m.text.is_empty()) {
            messages.push(json!({"role": m.role.name(), "content": m.text}));
        }
        let limit = if self.0 == ProviderKind::OpenAi {
            "max_completion_tokens"
        } else {
            "max_tokens"
        };
        let mut body = json!({
            "model": model,
            "stream": true,
            "stream_options": {"include_usage": true},
            "messages": messages,
        });
        body[limit] = json!(request.max_tokens);
        body
    }

    fn event(&self, v: &Value, out: &mut Vec<Signal>) {
        if let Some(e) = v.get("error").filter(|e| !e.is_null()) {
            out.push(error(e));
            return;
        }
        if let Some(model) = s(v, "model").filter(|m| !m.is_empty()) {
            out.push(Signal::Model(model.to_string()));
        }
        usage(v, out);
        choice(v, "delta", out);
    }

    /// A whole reply, from a server that ignored `stream: true`.
    fn full(&self, v: &Value, out: &mut Vec<Signal>) {
        if let Some(e) = v.get("error").filter(|e| !e.is_null()) {
            out.push(error(e));
        } else if v.get("choices").is_some() {
            if let Some(model) = s(v, "model") {
                out.push(Signal::Model(model.to_string()));
            }
            usage(v, out);
            choice(v, "message", out);
            out.push(Signal::End);
        }
    }

    fn models(&self, page: &Value) -> Vec<ModelInfo> {
        list(page, "data")
            .iter()
            .filter_map(|m| {
                let mut id = s(m, "id")?;
                // Gemini's native names carry a `models/` prefix the chat call does not need.
                if self.0 == ProviderKind::Gemini {
                    id = id.strip_prefix("models/").unwrap_or(id);
                }
                Some(ModelInfo {
                    id: id.to_string(),
                    name: s(m, "name")
                        .or_else(|| s(m, "display_name"))
                        .map(str::to_string),
                })
            })
            .collect()
    }
}
