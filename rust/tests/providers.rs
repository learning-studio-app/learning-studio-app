//! The provider layer against an in-process server speaking both wire formats, and the
//! directive parser. Nothing here leaves this machine.

use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{mpsc, Arc, Mutex, Once};
use std::thread::sleep;
use std::time::{Duration, Instant};

use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::directives::{self, Directives, DisplayFilter};
use rust_lib_learning_studio::providers::*;
use serde_json::{json, Value};

const KEY: &str = "sk-test-SECRET-0123456789";

// ------------------------------------------------------------ mock server

#[derive(Debug, Clone)]
struct Seen {
    line: String,
    headers: String,
    body: Value,
}

impl Seen {
    fn header(&self, name: &str) -> Option<&str> {
        self.headers.lines().find_map(|l| {
            let (k, v) = l.split_once(':')?;
            k.eq_ignore_ascii_case(name).then(|| v.trim())
        })
    }
}

struct Mock {
    url: String,
    seen: Arc<Mutex<Vec<Seen>>>,
}

impl Mock {
    fn new(respond: impl Fn(usize, &Seen, &mut TcpStream) + Send + Sync + 'static) -> Mock {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}", listener.local_addr().unwrap());
        let seen = Arc::new(Mutex::new(Vec::new()));
        let (log, respond) = (seen.clone(), Arc::new(respond));
        let count = Arc::new(AtomicUsize::new(0));
        std::thread::spawn(move || {
            for stream in listener.incoming() {
                let Ok(mut stream) = stream else { break };
                let (log, respond, count) = (log.clone(), respond.clone(), count.clone());
                std::thread::spawn(move || {
                    let Some(request) = read_request(&stream) else {
                        return;
                    };
                    log.lock().unwrap().push(request.clone());
                    respond(count.fetch_add(1, Ordering::SeqCst), &request, &mut stream);
                });
            }
        });
        Mock { url, seen }
    }

    fn requests(&self) -> Vec<Seen> {
        self.seen.lock().unwrap().clone()
    }

    fn provider(&self, kind: ProviderKind) -> Provider {
        Provider::new(kind, &self.url, "a-model", Some(KEY.to_string())).unwrap()
    }
}

fn read_request(stream: &TcpStream) -> Option<Seen> {
    let mut reader = BufReader::new(stream);
    let mut line = String::new();
    reader.read_line(&mut line).ok()?;
    let mut headers = String::new();
    loop {
        let mut h = String::new();
        reader.read_line(&mut h).ok()?;
        if h.trim().is_empty() {
            break;
        }
        headers.push_str(&h);
    }
    let mut seen = Seen {
        line: line.trim().to_string(),
        headers,
        body: Value::Null,
    };
    if let Some(n) = seen.header("content-length").and_then(|n| n.parse().ok()) {
        let mut body = vec![0; n];
        reader.read_exact(&mut body).ok()?;
        seen.body = serde_json::from_slice(&body).ok()?;
    }
    Some(seen)
}

fn respond(s: &mut TcpStream, status: u16, content_type: &str, body: &str) {
    let _ = write!(
        s,
        "HTTP/1.1 {status} X\r\ncontent-type: {content_type}\r\ncontent-length: {}\r\n\
         connection: close\r\n\r\n{body}",
        body.len()
    );
}

/// The head of a stream whose end is the closing of the connection.
fn open_stream(s: &mut TcpStream) {
    let _ = write!(
        s,
        "HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\nconnection: close\r\n\r\n"
    );
}

fn send(s: &mut TcpStream, text: &str) -> bool {
    s.write_all(text.as_bytes())
        .and_then(|()| s.flush())
        .is_ok()
}

fn sse(events: &[Value]) -> String {
    events.iter().map(|e| format!("data: {e}\n\n")).collect()
}

fn streaming(body: String) -> Mock {
    Mock::new(move |_, _, s| {
        open_stream(s);
        send(s, &body);
    })
}

fn fixed(status: u16, body: &str) -> Mock {
    let body = body.to_string();
    Mock::new(move |_, _, s| respond(s, status, "application/json", &body))
}

// ------------------------------------------------------------ scripts

fn claude_start() -> Value {
    json!({"type": "message_start", "message": {"model": "claude-echo",
        "usage": {"input_tokens": 20, "cache_read_input_tokens": 5, "output_tokens": 1}}})
}

fn claude_delta(text: &str) -> Value {
    json!({"type": "content_block_delta", "index": 1,
        "delta": {"type": "text_delta", "text": text}})
}

fn claude_end(reason: &str) -> [Value; 2] {
    [
        json!({"type": "message_delta", "delta": {"stop_reason": reason},
            "usage": {"output_tokens": 15}}),
        json!({"type": "message_stop"}),
    ]
}

fn claude_reply(texts: &[&str], reason: &str) -> String {
    let mut events = vec![
        claude_start(),
        json!({"type": "ping"}),
        json!({"type": "content_block_start", "index": 0,
            "content_block": {"type": "thinking", "thinking": ""}}),
        json!({"type": "content_block_delta", "index": 0,
            "delta": {"type": "thinking_delta", "thinking": "HIDDEN"}}),
        json!({"type": "content_block_delta", "index": 0,
            "delta": {"type": "signature_delta", "signature": "HIDDEN"}}),
        json!({"type": "content_block_start", "index": 1,
            "content_block": {"type": "text", "text": ""}}),
    ];
    events.extend(texts.iter().map(|t| claude_delta(t)));
    events.push(json!({"type": "content_block_stop", "index": 1}));
    events.extend(claude_end(reason));
    events.push(json!({"type": "a_new_event_type"}));
    events
        .iter()
        .map(|e| {
            format!(
                "event: {}\ndata: {e}\n\n",
                e["type"].as_str().unwrap_or("?")
            )
        })
        .collect()
}

fn chunk(delta: Value, finish: Value) -> Value {
    json!({"model": "gpt-echo",
        "choices": [{"index": 0, "delta": delta, "finish_reason": finish}]})
}

fn openai_reply(texts: &[&str], finish: &str) -> String {
    let mut events = vec![chunk(
        json!({"role": "assistant", "content": ""}),
        Value::Null,
    )];
    events.push(chunk(json!({"reasoning_content": "HIDDEN"}), Value::Null));
    events.extend(
        texts
            .iter()
            .map(|t| chunk(json!({ "content": t }), Value::Null)),
    );
    events.push(chunk(json!({}), json!(finish)));
    events.push(json!({"model": "gpt-echo", "choices": [],
        "usage": {"prompt_tokens": 25, "completion_tokens": 15, "cost": 0.002}}));
    format!(
        ": OPENROUTER PROCESSING\n\n{}data: [DONE]\n\n",
        sse(&events)
    )
}

fn reply_for(kind: ProviderKind, texts: &[&str], ending: &str) -> String {
    if kind == ProviderKind::Claude {
        claude_reply(texts, ending)
    } else {
        openai_reply(texts, ending)
    }
}

const BOTH: [ProviderKind; 2] = [ProviderKind::Claude, ProviderKind::Local];

fn request() -> ChatRequest {
    ChatRequest {
        system: "Teach.".to_string(),
        messages: vec![
            Message {
                role: Role::User,
                text: "what is a Jacobian?".to_string(),
            },
            Message {
                role: Role::Assistant,
                text: "prefill".to_string(),
            },
        ],
        max_tokens: TURN_MAX_TOKENS,
    }
}

fn run(p: &Provider) -> (Reply, String) {
    let mut streamed = String::new();
    let reply = p.stream(&request(), &Cancel::default(), &mut |t| {
        streamed.push_str(t)
    });
    assert_eq!(streamed, reply.text);
    (reply, streamed)
}

fn failed(kind: FailureKind, status: Option<u16>) -> End {
    End::Failed(Failure { kind, status })
}

const COMPLETE: End = End::Complete { truncated: false };

fn quick(p: &mut Provider, first_ms: u64, idle_ms: u64) {
    p.timeouts = Timeouts {
        connect: Duration::from_secs(5),
        first_token: Duration::from_millis(first_ms),
        idle: Duration::from_millis(idle_ms),
    };
}

// ------------------------------------------------------------ addresses

#[test]
fn addresses_are_classified_and_http_is_only_for_nearby_servers() {
    use HostClass::*;
    for (url, class) in [
        ("http://localhost:11434/v1", ThisDevice),
        ("http://LocalHost:8080/v1/", ThisDevice),
        ("http://127.0.0.1", ThisDevice),
        ("http://127.8.9.1:1/v1", ThisDevice),
        ("http://[::1]:8080/v1", ThisDevice),
        ("http://10.0.0.5/v1", YourNetwork),
        ("http://172.16.0.1/v1", YourNetwork),
        ("http://172.31.255.254/v1", YourNetwork),
        ("http://192.168.1.20:11434/v1", YourNetwork),
        ("http://169.254.3.4/v1", YourNetwork),
        ("http://studio.local:8080/v1", YourNetwork),
        ("https://192.168.1.20/v1", YourNetwork),
        ("https://api.anthropic.com", Internet),
        ("https://host.example/v1", Internet),
        ("https://[2001:db8::1]/v1", Internet),
    ] {
        assert_eq!(host_class(url).unwrap(), class, "{url}");
    }
    for url in [
        "http://example.com/v1",
        "http://172.32.0.1/v1",
        "http://11.0.0.1/v1",
        "http://192.169.0.1/v1",
        "http://10.0.0.1.example.com/v1",
        "http://localhost.example.com/v1",
        "http://evil.localx/v1",
        "http://[2001:db8::1]/v1",
        "http://2130706433/v1",
    ] {
        let e = host_class(url).unwrap_err();
        assert_eq!(
            (e.kind, e.message.as_str()),
            (
                ErrorKind::Invalid,
                "Use https for servers outside your network."
            ),
            "{url}"
        );
    }
    for url in [
        "",
        "localhost:11434",
        "ftp://localhost",
        "https://",
        "https://user:pw@example.com/v1",
        "http://127.0.0.1@evil.com/v1",
        "http://127.0.0.1\\@evil.com/v1",
        "https://example.com/v1?key=1",
        "https://example.com/v1#x",
        "https://exa mple.com",
        "https://example.com:99999",
        "https://example.com:0",
        "https://example.com:+80",
        "http://[::1/v1",
    ] {
        assert_eq!(
            host_class(url).unwrap_err().kind,
            ErrorKind::Invalid,
            "{url}"
        );
    }
    let b = BaseUrl::parse(" HTTPS://Api.OpenAI.com/v1/ ").unwrap();
    assert_eq!(
        (b.url.as_str(), b.host_port.as_str()),
        ("https://api.openai.com/v1", "api.openai.com:443")
    );
    assert_eq!(
        BaseUrl::parse("http://[::1]/v1").unwrap().host_port,
        "[::1]:80"
    );
}

// ------------------------------------------------------------ streaming

#[test]
fn claude_streams_text_usage_and_model() {
    let mock = streaming(claude_reply(&["Hel", "lo é"], "end_turn"));
    for base in [mock.url.clone(), format!("{}/v1/", mock.url)] {
        let p = Provider::new(
            ProviderKind::Claude,
            &base,
            "claude-opus-5-6",
            Some(KEY.into()),
        )
        .unwrap();
        let (reply, text) = run(&p);
        assert_eq!((reply.end, text.as_str()), (COMPLETE, "Hello é"));
        assert_eq!(reply.model.as_deref(), Some("claude-echo"));
        assert_eq!(
            reply.usage,
            Usage {
                input_tokens: Some(25),
                output_tokens: Some(15),
                cost_usd: None
            }
        );
    }
    let sent = &mock.requests()[0];
    assert_eq!(sent.line, "POST /v1/messages HTTP/1.1");
    assert_eq!(sent.header("x-api-key"), Some(KEY));
    assert_eq!(sent.header("anthropic-version"), Some("2023-06-01"));
    assert_eq!(sent.header("authorization"), None);
    assert_eq!(
        sent.body,
        json!({"model": "claude-opus-5-6", "max_tokens": 4000, "stream": true,
            "system": "Teach.",
            "messages": [{"role": "user", "content": "what is a Jacobian?"}]})
    );
    assert_eq!(mock.requests()[1].line, "POST /v1/messages HTTP/1.1");
}

#[test]
fn compatible_servers_stream_and_differ_only_in_the_limit_field() {
    use ProviderKind::*;
    for kind in [OpenAi, Gemini, OpenRouter, Local] {
        let mock = streaming(openai_reply(&["Hel", "lo"], "stop"));
        let (reply, text) = run(&mock.provider(kind));
        assert_eq!((reply.end, text.as_str()), (COMPLETE, "Hello"), "{kind:?}");
        assert_eq!(reply.model.as_deref(), Some("gpt-echo"));
        assert_eq!(
            reply.usage,
            Usage {
                input_tokens: Some(25),
                output_tokens: Some(15),
                cost_usd: Some(0.002)
            }
        );
        let sent = &mock.requests()[0];
        assert_eq!(sent.line, "POST /chat/completions HTTP/1.1");
        assert_eq!(
            sent.header("authorization"),
            Some(format!("Bearer {KEY}").as_str())
        );
        let (limit, other) = if kind == OpenAi {
            ("max_completion_tokens", "max_tokens")
        } else {
            ("max_tokens", "max_completion_tokens")
        };
        assert_eq!(sent.body[limit], json!(4000), "{kind:?}");
        assert_eq!(sent.body.get(other), None);
        assert_eq!(sent.body["stream_options"], json!({"include_usage": true}));
        assert_eq!(sent.body["messages"][0]["role"], "system");
        assert_eq!(sent.body.get("temperature"), None);
    }
}

#[test]
fn a_local_server_needs_no_key() {
    let mock = streaming(openai_reply(&["ok"], "stop"));
    for key in [None, Some("  ".to_string())] {
        let p = Provider::new(ProviderKind::Local, &mock.url, "m", key).unwrap();
        assert_eq!(run(&p).0.end, COMPLETE);
    }
    for sent in mock.requests() {
        assert_eq!(sent.header("authorization"), None);
    }
}

#[test]
fn chunks_may_split_characters_and_events_with_either_line_ending() {
    const TEXT: &str = "∂f/∂x ≈ 𝒖ᵀJ";
    for kind in BOTH {
        for crlf in [false, true] {
            let mut body = reply_for(
                kind,
                &[TEXT],
                if kind == ProviderKind::Claude {
                    "end_turn"
                } else {
                    "stop"
                },
            );
            if crlf {
                body = body.replace('\n', "\r\n");
            }
            // Chunked encoding makes every byte its own read on the client.
            let mock = Mock::new(move |_, _, s| {
                send(
                    s,
                    "HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\n\
                         transfer-encoding: chunked\r\nconnection: close\r\n\r\n",
                );
                for b in body.as_bytes() {
                    let mut one = b"1\r\n".to_vec();
                    one.extend_from_slice(&[*b, b'\r', b'\n']);
                    if s.write_all(&one).is_err() {
                        return;
                    }
                }
                send(s, "0\r\n\r\n");
            });
            let (reply, text) = run(&mock.provider(kind));
            assert_eq!(
                (reply.end, text.as_str()),
                (COMPLETE, TEXT),
                "{kind:?} {crlf}"
            );
        }
    }
}

#[test]
fn the_token_limit_and_refusals_are_told_apart() {
    for (kind, ending, end) in [
        (
            ProviderKind::Claude,
            "max_tokens",
            End::Complete { truncated: true },
        ),
        (
            ProviderKind::Local,
            "length",
            End::Complete { truncated: true },
        ),
        (
            ProviderKind::Claude,
            "refusal",
            failed(FailureKind::Refused, None),
        ),
        (
            ProviderKind::Local,
            "content_filter",
            failed(FailureKind::Refused, None),
        ),
    ] {
        let mock = streaming(reply_for(kind, &["part"], ending));
        let (reply, text) = run(&mock.provider(kind));
        assert_eq!((reply.end, text.as_str()), (end, "part"), "{ending}");
    }
    let mock = streaming(sse(&[
        chunk(json!({"refusal": "I cannot."}), Value::Null),
        chunk(json!({}), json!("stop")),
    ]));
    let (reply, text) = run(&mock.provider(ProviderKind::OpenAi));
    assert_eq!(
        (reply.end, text.as_str()),
        (failed(FailureKind::Refused, None), "")
    );
}

#[test]
fn an_unstreamed_json_reply_is_read_too() {
    let claude = fixed(
        200,
        &json!({"type": "message", "model": "c", "stop_reason": "end_turn",
            "content": [{"type": "thinking", "thinking": "HIDDEN"}, {"type": "text", "text": "ok"}],
            "usage": {"input_tokens": 3, "output_tokens": 1}})
        .to_string(),
    );
    let openai = fixed(
        200,
        &json!({"model": "o", "choices": [{"message": {"content": "ok"}, "finish_reason": "stop"}],
            "usage": {"prompt_tokens": 3, "completion_tokens": 1}})
        .to_string(),
    );
    for (mock, kind) in [
        (claude, ProviderKind::Claude),
        (openai, ProviderKind::OpenAi),
    ] {
        let (reply, text) = run(&mock.provider(kind));
        assert_eq!((reply.end, text.as_str()), (COMPLETE, "ok"));
        assert_eq!(reply.usage.input_tokens, Some(3));
    }
}

#[test]
fn unknown_and_broken_events_are_passed_over() {
    let body = format!(
        "data: {{not json\n\n{}data: 7\n\n{}",
        sse(&[json!({"something": "else"})]),
        openai_reply(&["ok"], "stop")
    );
    let (reply, text) = run(&streaming(body).provider(ProviderKind::Local));
    assert_eq!((reply.end, text.as_str()), (COMPLETE, "ok"));
}

#[test]
fn a_stream_may_end_without_done_or_without_a_finish_reason() {
    let no_done = sse(&[chunk(json!({"content": "ok"}), json!("stop"))]);
    let no_reason = format!(
        "{}data: [DONE]\n\n",
        sse(&[chunk(json!({"content": "ok"}), Value::Null)])
    );
    for body in [no_done, no_reason] {
        let (reply, text) = run(&streaming(body).provider(ProviderKind::Local));
        assert_eq!((reply.end, text.as_str()), (COMPLETE, "ok"));
        assert_eq!(reply.usage, Usage::default());
    }
}

// ------------------------------------------------------------ failures

#[test]
fn statuses_are_classified() {
    use FailureKind::*;
    for (status, body, kind) in [
        (401, "{}", KeyRejected),
        (403, "{}", KeyRejected),
        (404, "{}", ModelNotFound),
        (429, "{}", RateLimited),
        (408, "", Timeout),
        (500, "oops", Server),
        (503, "", Server),
        (529, "{}", Server),
        (402, "{}", Server),
        (400, "{}", Server),
        (
            400,
            r#"[{"error":{"message":"API key not valid."}}]"#,
            KeyRejected,
        ),
        (
            400,
            r#"{"error":{"code":"model_not_found"}}"#,
            ModelNotFound,
        ),
    ] {
        for provider in BOTH {
            let (reply, text) = run(&fixed(status, body).provider(provider));
            assert_eq!(reply.end, failed(kind, Some(status)), "{status} {body}");
            assert!(text.is_empty());
        }
    }
}

#[test]
fn errors_inside_a_200_are_classified_and_keep_the_text() {
    use FailureKind::*;
    for (name, kind) in [
        ("overloaded_error", Server),
        ("rate_limit_error", RateLimited),
        ("authentication_error", KeyRejected),
        ("not_found_error", ModelNotFound),
    ] {
        let mock = streaming(sse(&[
            claude_start(),
            claude_delta("par"),
            json!({"type": "error", "error": {"type": name, "message": "m"}}),
            claude_delta("never"),
        ]));
        let (reply, text) = run(&mock.provider(ProviderKind::Claude));
        assert_eq!((reply.end, text.as_str()), (failed(kind, None), "par"));
    }
    // OpenRouter's mid-stream shape.
    let mock = streaming(sse(&[
        chunk(json!({"content": "par"}), Value::Null),
        json!({"error": {"code": 429, "message": "m"},
            "choices": [{"delta": {}, "finish_reason": "error"}]}),
    ]));
    let (reply, text) = run(&mock.provider(ProviderKind::OpenRouter));
    assert_eq!(
        (reply.end, text.as_str()),
        (failed(RateLimited, Some(429)), "par")
    );
    // And without streaming.
    let mock = fixed(200, r#"{"error":{"code":502,"message":"down"}}"#);
    let (reply, _) = run(&mock.provider(ProviderKind::OpenRouter));
    assert_eq!(reply.end, failed(Server, Some(502)));
}

#[test]
fn a_dropped_stream_keeps_what_arrived() {
    for kind in BOTH {
        let partial = if kind == ProviderKind::Claude {
            sse(&[claude_start(), claude_delta("par")])
        } else {
            sse(&[chunk(json!({"content": "par"}), Value::Null)])
        };
        // Closed cleanly, but before the reply said it was over.
        let clean = streaming(partial.clone());
        // Cut inside chunked encoding.
        let cut = Mock::new(move |_, _, s| {
            send(
                s,
                "HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\n\
                     transfer-encoding: chunked\r\nconnection: close\r\n\r\n",
            );
            send(s, &format!("{:x}\r\n{partial}\r\n", partial.len()));
        });
        for mock in [clean, cut] {
            let (reply, text) = run(&mock.provider(kind));
            assert_eq!(
                (reply.end, text.as_str()),
                (failed(FailureKind::Server, None), "par"),
                "{kind:?}"
            );
        }
    }
}

#[test]
fn a_page_that_is_not_a_reply_fails() {
    let mock = Mock::new(|_, _, s| respond(s, 200, "text/html", "<html>sign in</html>"));
    for kind in BOTH {
        assert_eq!(
            run(&mock.provider(kind)).0.end,
            failed(FailureKind::Server, None)
        );
    }
}

#[test]
fn a_redirect_is_not_followed() {
    let target = fixed(200, "{}");
    let to = target.url.clone();
    let mock = Mock::new(move |_, _, s| {
        send(
            s,
            &format!(
            "HTTP/1.1 307 X\r\nlocation: {to}\r\ncontent-length: 0\r\nconnection: close\r\n\r\n"
        ),
        );
    });
    for kind in BOTH {
        let (reply, _) = run(&mock.provider(kind));
        assert_eq!(reply.end, failed(FailureKind::Server, Some(307)));
    }
    assert!(target.requests().is_empty());
}

#[test]
fn a_closed_port_is_unreachable() {
    let port = TcpListener::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap()
        .port();
    let url = format!("http://127.0.0.1:{port}/v1");
    let p = Provider::new(ProviderKind::Local, &url, "m", None).unwrap();
    let (reply, _) = run(&p);
    assert_eq!(reply.end, failed(FailureKind::Unreachable, None));
    let failure = p.test(&Cancel::default()).failure.unwrap();
    assert_eq!(failure.kind, FailureKind::Unreachable);
    assert_eq!(failure.host, format!("127.0.0.1:{port}"));
    assert_eq!(
        p.models(&Cancel::default()).unwrap_err().kind,
        ErrorKind::Offline
    );
}

// ------------------------------------------------------------ time

#[test]
fn keep_alives_do_not_stand_in_for_a_first_token() {
    let mock = Mock::new(|_, _, s| {
        open_stream(s);
        while send(s, ": keepalive\n\n") {
            sleep(Duration::from_millis(30));
        }
    });
    let mut p = mock.provider(ProviderKind::Local);
    quick(&mut p, 400, 5_000);
    let start = Instant::now();
    assert_eq!(run(&p).0.end, failed(FailureKind::Timeout, None));
    assert!(start.elapsed() < Duration::from_secs(3));
}

#[test]
fn a_silent_server_times_out_before_its_first_byte() {
    let mock = Mock::new(|_, _, _s| sleep(Duration::from_secs(3)));
    let mut p = mock.provider(ProviderKind::Claude);
    quick(&mut p, 300, 5_000);
    assert_eq!(run(&p).0.end, failed(FailureKind::Timeout, None));
}

#[test]
fn silence_after_text_times_out_but_keep_alives_hold_it_open() {
    let stalled = Mock::new(|_, _, s| {
        open_stream(s);
        send(s, &sse(&[chunk(json!({"content": "par"}), Value::Null)]));
        sleep(Duration::from_secs(3));
    });
    let mut p = stalled.provider(ProviderKind::Local);
    quick(&mut p, 5_000, 300);
    let (reply, text) = run(&p);
    assert_eq!(
        (reply.end, text.as_str()),
        (failed(FailureKind::Timeout, None), "par")
    );

    // Longer than the idle limit in all, but never that long without a sound.
    let slow = Mock::new(|_, _, s| {
        open_stream(s);
        send(s, &sse(&[chunk(json!({"content": "a"}), Value::Null)]));
        for _ in 0..8 {
            sleep(Duration::from_millis(100));
            send(s, ": keepalive\n\n");
        }
        send(s, &sse(&[chunk(json!({"content": "b"}), json!("stop"))]));
    });
    let mut p = slow.provider(ProviderKind::Local);
    quick(&mut p, 5_000, 500);
    let (reply, text) = run(&p);
    assert_eq!((reply.end, text.as_str()), (COMPLETE, "ab"));
}

#[test]
fn thinking_counts_as_the_first_token() {
    let mock = Mock::new(|_, _, s| {
        open_stream(s);
        send(s, &sse(&[chunk(json!({"reasoning": "hm"}), Value::Null)]));
        sleep(Duration::from_millis(600));
        send(s, &openai_reply(&["ok"], "stop"));
    });
    let mut p = mock.provider(ProviderKind::Local);
    quick(&mut p, 300, 5_000);
    assert_eq!(run(&p).0.end, COMPLETE);
}

// ------------------------------------------------------------ stop

#[test]
fn stop_keeps_the_text_and_closes_the_connection() {
    for kind in BOTH {
        let (closed_tx, closed_rx) = mpsc::channel();
        let closed_tx = Mutex::new(closed_tx);
        let mock = Mock::new(move |_, _, s| {
            open_stream(s);
            let one = if kind == ProviderKind::Claude {
                sse(&[claude_delta("a")])
            } else {
                sse(&[chunk(json!({"content": "a"}), Value::Null)])
            };
            let end = Instant::now() + Duration::from_secs(10);
            while send(s, &one) && Instant::now() < end {
                sleep(Duration::from_millis(20));
            }
            let _ = closed_tx.lock().unwrap().send(Instant::now() < end);
        });
        let cancel = Cancel::default();
        let stopper = cancel.clone();
        let mut pieces = 0;
        let reply = mock.provider(kind).stream(&request(), &cancel, &mut |_| {
            pieces += 1;
            if pieces == 3 {
                stopper.cancel();
            }
        });
        assert_eq!(
            (reply.end, reply.text.as_str(), pieces),
            (End::Stopped, "aaa", 3)
        );
        assert!(closed_rx.recv_timeout(Duration::from_secs(15)).unwrap());
    }
}

#[test]
fn stop_does_not_wait_for_a_silent_server() {
    let mock = Mock::new(|_, _, _s| sleep(Duration::from_secs(5)));
    let cancel = Cancel::default();
    let stopper = cancel.clone();
    std::thread::spawn(move || {
        sleep(Duration::from_millis(200));
        stopper.cancel();
    });
    let start = Instant::now();
    let reply = mock
        .provider(ProviderKind::Claude)
        .stream(&request(), &cancel, &mut |_| {});
    assert_eq!(reply.end, End::Stopped);
    assert!(start.elapsed() < Duration::from_secs(2));
}

#[test]
fn a_request_stopped_before_it_starts_is_never_sent() {
    let mock = fixed(200, "{}");
    let cancel = Cancel::default();
    cancel.cancel();
    let p = mock.provider(ProviderKind::OpenAi);
    assert_eq!(p.stream(&request(), &cancel, &mut |_| {}).end, End::Stopped);
    assert_eq!(p.models(&cancel).unwrap_err().kind, ErrorKind::Cancelled);
    sleep(Duration::from_millis(100));
    assert!(mock.requests().is_empty());
}

// ------------------------------------------------------------ models and test

#[test]
fn claude_models_are_paged() {
    let mock = Mock::new(|n, _, s| {
        let page = if n == 0 {
            json!({"data": [{"id": "claude-opus-5-6", "display_name": "Claude Opus 5.6"}],
                "has_more": true, "last_id": "claude-opus-5-6"})
        } else {
            json!({"data": [{"id": "claude-haiku-5-5"}, {"nope": 1}], "has_more": false})
        };
        respond(s, 200, "application/json", &page.to_string());
    });
    let models = list_models(ProviderKind::Claude, &mock.url, Some(KEY.into())).unwrap();
    let got: Vec<_> = models
        .iter()
        .map(|m| (m.id.as_str(), m.name.as_deref()))
        .collect();
    assert_eq!(
        got,
        [
            ("claude-opus-5-6", Some("Claude Opus 5.6")),
            ("claude-haiku-5-5", None)
        ]
    );
    let seen = mock.requests();
    assert_eq!(seen[0].line, "GET /v1/models?limit=1000 HTTP/1.1");
    assert_eq!(
        seen[1].line,
        "GET /v1/models?limit=1000&after_id=claude-opus-5-6 HTTP/1.1"
    );
    assert_eq!(seen[1].header("x-api-key"), Some(KEY));
}

#[test]
fn compatible_models_are_listed_and_gemini_prefixes_dropped() {
    let mock = fixed(
        200,
        r#"{"object":"list","data":[{"id":"models/g-1"},{"id":"v/m","name":"M"}]}"#,
    );
    let ids = |kind| -> Vec<String> {
        list_models(kind, &mock.url, None)
            .unwrap()
            .into_iter()
            .map(|m| m.id)
            .collect()
    };
    assert_eq!(ids(ProviderKind::Gemini), ["g-1", "v/m"]);
    assert_eq!(ids(ProviderKind::OpenRouter), ["models/g-1", "v/m"]);
    assert_eq!(mock.requests()[0].line, "GET /models HTTP/1.1");
}

#[test]
fn a_failed_model_list_is_an_error_not_a_panic() {
    for (status, body, kind) in [
        (401, "{}", ErrorKind::KeyRejected),
        (404, "{}", ErrorKind::NotFound),
        (429, "{}", ErrorKind::RateLimited),
        (501, "{}", ErrorKind::Server),
        (200, "not json", ErrorKind::Server),
        (200, r#"{"models":[]}"#, ErrorKind::Server),
    ] {
        let e = list_models(ProviderKind::Local, &fixed(status, body).url, None).unwrap_err();
        assert_eq!(e.kind, kind, "{status} {body}");
    }
}

#[test]
fn any_well_formed_200_passes_the_test() {
    for kind in BOTH {
        let (long, refused) = if kind == ProviderKind::Claude {
            ("max_tokens", "refusal")
        } else {
            ("length", "content_filter")
        };
        for body in [
            reply_for(kind, &["ok"], "end_turn"),
            reply_for(kind, &["Sure! Here is a long answer."], long),
            reply_for(kind, &[], long),
            reply_for(kind, &[], refused),
        ] {
            let mock = streaming(body);
            let profile = ProviderProfile {
                kind,
                base_url: mock.url.clone(),
                model: "asked".to_string(),
            };
            let result = test_provider(&profile, None).unwrap();
            assert!(result.failure.is_none(), "{:?}", result.failure);
            assert!(result.model.ends_with("-echo"));
            let sent = &mock.requests()[0].body;
            let limit = sent.get("max_tokens").unwrap();
            assert_eq!(limit, &json!(1024));
            assert_eq!(
                sent["messages"].as_array().unwrap().last().unwrap()["content"],
                "Reply with the single word: ok"
            );
        }
    }
}

#[test]
fn each_test_outcome_is_reported() {
    use FailureKind::*;
    for (status, kind) in [
        (401, KeyRejected),
        (404, ModelNotFound),
        (429, RateLimited),
        (500, Server),
    ] {
        let mock = fixed(status, "{}");
        let result = mock.provider(ProviderKind::OpenAi).test(&Cancel::default());
        let failure = result.failure.unwrap();
        assert_eq!((failure.kind, failure.status), (kind, Some(status)));
        assert_eq!(result.model, "a-model");
        assert!(!failure.fell_back);
    }
    let slow = Mock::new(|_, _, s| {
        sleep(Duration::from_millis(150));
        open_stream(s);
        send(s, &openai_reply(&["ok"], "stop"));
    });
    let mut p = slow.provider(ProviderKind::Local);
    let result = p.test(&Cancel::default());
    assert!(result.failure.is_none() && result.latency_ms >= 150);
    quick(&mut p, 50, 50);
    assert_eq!(p.test(&Cancel::default()).failure.unwrap().kind, Timeout);
    let profile = ProviderProfile {
        kind: ProviderKind::Local,
        base_url: "http://example.com/v1".to_string(),
        model: "m".to_string(),
    };
    let e = test_provider(&profile, None).unwrap_err();
    assert_eq!(e.kind, ErrorKind::Invalid);
}

// ------------------------------------------------------------ keys

struct Capture;
static RECORDS: Mutex<Vec<(log::Level, String, String)>> = Mutex::new(Vec::new());

impl log::Log for Capture {
    fn enabled(&self, _: &log::Metadata) -> bool {
        true
    }
    fn log(&self, r: &log::Record) {
        RECORDS
            .lock()
            .unwrap()
            .push((r.level(), r.target().to_string(), r.args().to_string()));
    }
    fn flush(&self) {}
}

/// As the bridge does on Apple and Android builds.
fn trace_everything() {
    static ONCE: Once = Once::new();
    ONCE.call_once(|| log::set_logger(&Capture).unwrap());
    log::set_max_level(log::LevelFilter::Trace);
}

#[test]
fn a_key_never_reaches_logs_errors_or_debug_output() {
    trace_everything();
    // A server that echoes the key back in every way it can.
    let echo = format!(r#"{{"error":{{"code":401,"message":"bad key {KEY}"}}}}"#);
    let mock = fixed(401, &echo);
    let mut shown = Vec::new();
    for kind in BOTH {
        let p = mock.provider(kind);
        shown.push(format!("{p:?}"));
        shown.push(format!("{:?}", run(&p).0));
        shown.push(format!("{:?}", p.test(&Cancel::default())));
        shown.push(format!("{:?}", p.models(&Cancel::default()).unwrap_err()));
    }
    let bad = Provider::new(
        ProviderKind::OpenAi,
        &mock.url,
        "m",
        Some(format!("{KEY}\nx")),
    );
    shown.push(format!("{:?}", bad.unwrap_err()));
    for text in &shown {
        assert!(!text.contains("SECRET"), "{text}");
    }
    assert!(mock.requests().iter().any(|r| r.headers.contains(KEY)));
    for (level, target, text) in RECORDS.lock().unwrap().iter() {
        assert!(!text.contains("SECRET"), "{target}: {text}");
        // `trace` in these crates is a hex dump of the wire, headers included.
        assert!(
            *level != log::Level::Trace || !target.starts_with("ureq"),
            "{target}: {text}"
        );
    }
}

// ------------------------------------------------------------ directives

fn asks(concept: Option<&str>, check: Option<&str>, step: Option<&str>) -> Directives {
    Directives {
        concept: concept.map(str::to_string),
        check: check.map(str::to_string),
        step: step.map(str::to_string),
    }
}

#[test]
fn directive_table() {
    let none = Directives::default();
    for (reply, shown, found) in [
        ("Just text.", "Just text.", none.clone()),
        (
            "Text.\n@@concept math.jacobian",
            "Text.",
            asks(Some("math.jacobian"), None, None),
        ),
        (
            "Text.\r\n\r\n@@concept a.b\r\n@@check L01.Q03\r\n@@step L01.S07\r\n",
            "Text.",
            asks(Some("a.b"), Some("L01.Q03"), Some("L01.S07")),
        ),
        (
            "T\n  @@step L01.S07  \n\n",
            "T",
            asks(None, None, Some("L01.S07")),
        ),
        ("T\n@@check A\n@@check B", "T", asks(None, Some("A"), None)),
        ("T\n@@concept", "T", none.clone()),
        ("T\n@@concept two words", "T", none.clone()),
        ("T\n@@conceptx id", "T", none.clone()),
        ("T\n@@grade perfect", "T", none.clone()),
        ("T\n@@", "T", none.clone()),
        (
            "T\n@@concept a\n@@ nonsense",
            "T",
            asks(Some("a"), None, None),
        ),
        ("One\n@@concept a\nTwo", "One\nTwo", none.clone()),
        (
            "Write @@concept like this.",
            "Write @@concept like this.",
            none.clone(),
        ),
        ("a\n@b\n@", "a\n@b\n@", none.clone()),
        ("@@concept only", "", asks(Some("only"), None, None)),
        ("\n\n  - a\n\n  b\n\n", "  - a\n\n  b", none.clone()),
        ("", "", none.clone()),
    ] {
        assert_eq!(
            directives::parse(reply),
            (shown.to_string(), found),
            "{reply:?}"
        );
    }
}

#[test]
fn ids_that_were_not_offered_are_dropped() {
    let (_, d) = directives::parse("@@concept a\n@@check q\n@@step s");
    assert_eq!(
        d.only_offered(&["a", "b"], &["other"], &[]),
        asks(Some("a"), None, None)
    );
}

#[test]
fn the_stream_never_shows_part_of_a_directive() {
    let reply = "∂ is @ partial.\n\n@@concept math.jacobian\r\n@ home\n@@step L01.S07\n@@ch";
    let whole = directives::parse(reply).0;
    assert_eq!(whole, "∂ is @ partial.\n\n@ home");
    let chars: Vec<char> = reply.chars().collect();
    for size in 1..=chars.len() {
        let mut filter = DisplayFilter::default();
        let mut shown = String::new();
        for piece in chars.chunks(size) {
            shown.push_str(&filter.push(&piece.iter().collect::<String>()));
            assert!(whole.starts_with(&shown), "{size}: {shown:?}");
        }
        shown.push_str(&filter.finish());
        assert_eq!(shown, whole, "{size}");
    }
}

#[test]
fn two_addresses_run_together_are_refused() {
    use rust_lib_learning_studio::providers::host_class;
    for url in [
        "https://api.openai.com/v1http://localhost:11434/v1",
        "https://api.openai.com/v1 /x",
        "https://api.openai.com/v1\thttp://localhost",
    ] {
        assert!(host_class(url).is_err(), "{url}");
    }
    assert!(host_class("http://localhost:11434/v1").is_ok());
}

#[test]
fn the_test_passes_at_the_first_text_and_hangs_up() {
    for kind in BOTH {
        let (closed_tx, closed_rx) = mpsc::channel();
        let closed_tx = Mutex::new(closed_tx);
        let mock = Mock::new(move |_, _, s| {
            open_stream(s);
            let one = if kind == ProviderKind::Claude {
                sse(&[claude_start(), claude_delta("ok")])
            } else {
                sse(&[chunk(json!({"content": "ok"}), Value::Null)])
            };
            // A reply that takes far longer than anyone should wait.
            let end = Instant::now() + Duration::from_secs(10);
            while send(s, &one) && Instant::now() < end {
                sleep(Duration::from_millis(20));
            }
            let _ = closed_tx.lock().unwrap().send(Instant::now() < end);
        });
        let start = Instant::now();
        let result = mock.provider(kind).test(&Cancel::default());
        assert!(result.failure.is_none(), "{:?}", result.failure);
        assert!(start.elapsed() < Duration::from_secs(5));
        assert!(closed_rx.recv_timeout(Duration::from_secs(15)).unwrap());
    }
}
