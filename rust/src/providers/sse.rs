//! Server-sent events from arbitrary byte chunks.
//! <https://html.spec.whatwg.org/multipage/server-sent-events.html#event-stream-interpretation>

/// Longest line accepted; a server that never ends a line is not speaking SSE.
const MAX_LINE: usize = 1 << 20;

/// Collects the `data` of each event. Event names are ignored: both wire formats repeat
/// the type inside the JSON.
#[derive(Default)]
pub struct Sse {
    line: Vec<u8>,
    data: String,
    has_data: bool,
    after_cr: bool,
}

impl Sse {
    /// Feeds bytes, calling `on` for every completed event. Lines end in CRLF, LF or CR.
    /// A chunk may stop anywhere, including inside a UTF-8 character: bytes are only
    /// decoded once their line is complete. Returns `false` on an over-long line.
    pub fn push(&mut self, bytes: &[u8], on: &mut dyn FnMut(&str)) -> bool {
        for &b in bytes {
            match b {
                b'\n' if self.after_cr => self.after_cr = false,
                b'\n' | b'\r' => {
                    self.after_cr = b == b'\r';
                    self.end_line(on);
                }
                _ => {
                    self.after_cr = false;
                    self.line.push(b);
                    if self.line.len() > MAX_LINE || self.data.len() > MAX_LINE {
                        return false;
                    }
                }
            }
        }
        true
    }

    /// Flushes an event the server did not terminate before closing.
    pub fn finish(&mut self, on: &mut dyn FnMut(&str)) {
        if !self.line.is_empty() {
            self.end_line(on);
        }
        self.end_line(on);
    }

    fn end_line(&mut self, on: &mut dyn FnMut(&str)) {
        if self.line.is_empty() {
            if self.has_data {
                on(&self.data);
            }
            self.data.clear();
            self.has_data = false;
            return;
        }
        let line = String::from_utf8_lossy(&self.line);
        // A line starting with ':' is a comment (keep-alives); its field name is empty.
        let (field, value) = line.split_once(':').unwrap_or((&line, ""));
        if field == "data" {
            if self.has_data {
                self.data.push('\n');
            }
            self.data.push_str(value.strip_prefix(' ').unwrap_or(value));
            self.has_data = true;
        }
        self.line.clear();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn any_split_and_any_line_ending_give_the_same_events() {
        for end in ["\n", "\r\n", "\r"] {
            let text = [
                ": keep-alive",
                "event: x",
                "data: {\"t\":\"é→𝒙\"}",
                "",
                "data:a",
                "data: b",
                "",
                "id: 1",
                "",
                "data: last",
            ]
            .join(end);
            let bytes = text.as_bytes();
            for cut in 0..=bytes.len() {
                let mut got = Vec::new();
                let mut sse = Sse::default();
                let mut on = |d: &str| got.push(d.to_string());
                assert!(sse.push(&bytes[..cut], &mut on));
                assert!(sse.push(&bytes[cut..], &mut on));
                sse.finish(&mut on);
                assert_eq!(got, ["{\"t\":\"é→𝒙\"}", "a\nb", "last"], "{end:?} at {cut}");
            }
        }
    }

    #[test]
    fn a_line_without_end_is_refused() {
        let mut sse = Sse::default();
        assert!(!sse.push(&vec![b'x'; MAX_LINE + 1], &mut |_| {}));
    }
}
