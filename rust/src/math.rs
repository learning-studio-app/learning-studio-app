//! Where the maths is in a markdown-lite text (R33.1). The one parser of its delimiters: the
//! app draws what this finds, and the id filter leaves it alone.

use crate::api::types::{MathSpan, MathText};
use crate::math_speech::{math_to_label, math_to_speech};

/// The longest formula typeset, in characters, and its deepest braces.
const MAX_CHARS: usize = 2_000;
const MAX_BRACES: usize = 50;

const REFUSED: [&str; 15] = [
    "def",
    "gdef",
    "edef",
    "let",
    "newcommand",
    "renewcommand",
    "newenvironment",
    "input",
    "include",
    "includegraphics",
    "href",
    "url",
    "write",
    "csname",
    "catcode",
];

const ENVIRONMENTS: [&str; 6] = [
    "equation",
    "equation*",
    "align",
    "align*",
    "gather",
    "gather*",
];

/// Stands for the first formula of a text in `MathText::text`; the next ones follow it.
const FIRST_MARK: u32 = 0xE000;
const MARKS: usize = 0x1900;

/// One formula: where it is, delimiters and all, and what is between them.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) struct Formula {
    pub start: usize,
    pub end: usize,
    body: (usize, usize),
    pub display: bool,
}

/// What reading a text finds.
#[derive(Debug, Default)]
pub(crate) struct Found {
    pub formulas: Vec<Formula>,
    /// Where each `\$` outside maths and code has its backslash.
    escaped: Vec<usize>,
    /// The first opener that more text could still close, or take the closer of away.
    pub open: Option<usize>,
}

/// A line that opens or closes a fenced code block, as the renderer reads it.
fn opens_fence(line: &str) -> Option<&'static str> {
    let line = line.trim();
    let mark = ["```", "~~~"].into_iter().find(|m| line.starts_with(m))?;
    let info = &line[3..];
    let word = info.chars().all(|c| c.is_ascii_alphanumeric() || c == '_');
    word.then_some(mark)
}

/// Whether a line starts a block of its own, which ends a paragraph.
fn starts_block(line: &str) -> bool {
    let line = line.trim_start();
    let number = line.trim_start_matches(|c: char| c.is_ascii_digit());
    line.is_empty()
        || line.starts_with(['#', '|'])
        || line.starts_with("- ")
        || (number.len() < line.len() && number.starts_with(". "))
        || opens_fence(line).is_some()
}

fn line_from(text: &str, at: usize) -> &str {
    text[at..].split('\n').next().unwrap_or_default()
}

/// The end of the code span whose first backtick is at `at`.
fn code_span(text: &str, at: usize) -> Option<usize> {
    let bytes = text.as_bytes();
    let mut i = at + 1;
    while i < bytes.len() {
        match bytes[i] {
            b'`' => return (i > at + 1).then_some(i + 1),
            b'\n' if starts_block(line_from(text, i + 1)) => return None,
            _ => i += 1,
        }
    }
    None
}

enum Closer {
    At(usize),
    /// Not in this text, but it may follow.
    NotYet,
    Never,
}

/// Where `closer` (`$$`, `\]` or `\)`) first stands from `from`, outside code.
fn closer_of(text: &str, from: usize, closer: &str, blank_ends: bool) -> Closer {
    let bytes = text.as_bytes();
    let mut i = from;
    while i < bytes.len() {
        if text[i..].starts_with(closer) {
            return Closer::At(i);
        }
        match bytes[i] {
            b'\\' => i += 2,
            b'`' if code_span(text, i).is_some() => return Closer::Never,
            b'\n' => {
                let line = line_from(text, i + 1);
                let blank = line.trim().is_empty() && i + 1 + line.len() < text.len();
                if opens_fence(line).is_some() || (blank_ends && blank) {
                    return Closer::Never;
                }
                i += 1;
            }
            _ => i += 1,
        }
    }
    Closer::NotYet
}

/// `$ … $` from the `$` at `at`.
fn inline_dollar(text: &str, at: usize) -> Closer {
    let before = text[..at].chars().next_back();
    let after = text[at + 1..].chars().next();
    if before.is_some_and(char::is_alphanumeric) || after.is_some_and(char::is_whitespace) {
        return Closer::Never;
    }
    let bytes = text.as_bytes();
    let mut i = at + 1;
    while i < bytes.len() {
        match bytes[i] {
            b'\\' => i += 2,
            b'\n' => return Closer::Never,
            b'`' if code_span(text, i).is_some() => return Closer::Never,
            b'$' => {
                let before = text[..i].chars().next_back();
                let after = text[i + 1..].chars().next();
                let closes = i > at + 1
                    && !before.is_some_and(char::is_whitespace)
                    && !after.is_some_and(|c| c.is_ascii_digit());
                return if closes { Closer::At(i) } else { Closer::Never };
            }
            _ => i += 1,
        }
    }
    Closer::NotYet
}

/// A `\begin{X}` environment that starts a line at `at`: where it ends, and `X`.
fn environment(text: &str, at: usize) -> Option<(Closer, &str)> {
    let line_start = text[..at].rfind('\n').map_or(0, |i| i + 1);
    if !text[line_start..at].trim().is_empty() {
        return None;
    }
    let named = text[at..].strip_prefix("\\begin{")?;
    let name = &named[..named.find('}')?];
    if !ENVIRONMENTS.contains(&name) {
        return None;
    }
    let (begin, end) = (format!("\\begin{{{name}}}"), format!("\\end{{{name}}}"));
    let bytes = text.as_bytes();
    let mut depth = 0;
    let mut i = at;
    while i < bytes.len() {
        match bytes[i] {
            b'\\' if text[i..].starts_with(&begin) => {
                depth += 1;
                i += begin.len();
            }
            b'\\' if text[i..].starts_with(&end) => {
                depth -= 1;
                i += end.len();
                if depth == 0 {
                    return Some((Closer::At(i), name));
                }
            }
            b'\\' => i += 2,
            b'\n' if opens_fence(line_from(text, i + 1)).is_some() => {
                return Some((Closer::Never, name));
            }
            _ => i += 1,
        }
    }
    Some((Closer::NotYet, name))
}

/// Reads `text` left to right, setting code aside and trying the delimiters in order.
pub(crate) fn find(text: &str) -> Found {
    let mut found = Found::default();
    let bytes = text.as_bytes();
    let mut i = 0;
    let mut line_start = true;
    while i < bytes.len() {
        if line_start {
            line_start = false;
            if let Some(mark) = opens_fence(line_from(text, i)) {
                // To the closing line, or the end.
                i += line_from(text, i).len() + 1;
                while i < bytes.len() {
                    let line = line_from(text, i);
                    i += line.len() + 1;
                    if line.trim() == mark {
                        break;
                    }
                }
                line_start = true;
                continue;
            }
        }
        let (width, closer) = match bytes[i] {
            b'\n' => {
                line_start = true;
                i += 1;
                continue;
            }
            b'`' => {
                i = code_span(text, i).unwrap_or(i + 1);
                continue;
            }
            b'$' if text[i..].starts_with("$$") => (2, closer_of(text, i + 2, "$$", false)),
            b'$' => (1, inline_dollar(text, i)),
            b'\\' if text[i..].starts_with("\\[") => (2, closer_of(text, i + 2, "\\]", false)),
            b'\\' if text[i..].starts_with("\\(") => (2, closer_of(text, i + 2, "\\)", true)),
            b'\\' => {
                if let Some((closer, _)) = environment(text, i) {
                    match closer {
                        Closer::At(end) => {
                            found.formulas.push(Formula {
                                start: i,
                                end,
                                body: (i, end),
                                display: true,
                            });
                            i = end;
                        }
                        other => {
                            if matches!(other, Closer::NotYet) {
                                found.open.get_or_insert(i);
                            }
                            i += 2;
                        }
                    }
                    continue;
                }
                if text[i..].starts_with("\\$") {
                    found.escaped.push(i);
                }
                // The escaped character goes with its backslash.
                let next = text[i + 1..].chars().next();
                i += 1 + next.filter(|c| *c != '\n').map_or(0, char::len_utf8);
                continue;
            }
            _ => {
                i += text[i..].chars().next().map_or(1, char::len_utf8);
                continue;
            }
        };
        match closer {
            Closer::At(at) if !text[i + width..at].trim().is_empty() => {
                let end = at + width;
                found.formulas.push(Formula {
                    start: i,
                    end,
                    body: (i + width, at),
                    display: width == 2 && bytes[i + 1] != b'(',
                });
                // A digit may still follow a closing `$`.
                if width == 1 && end == text.len() {
                    found.open.get_or_insert(i);
                }
                i = end;
            }
            other => {
                if matches!(other, Closer::NotYet) {
                    found.open.get_or_insert(i);
                }
                i += width;
            }
        }
    }
    found
}

/// The commands of `latex`, by name.
fn commands(latex: &str) -> impl Iterator<Item = &str> {
    let mut rest = latex;
    std::iter::from_fn(move || {
        let at = rest.find('\\')?;
        let after = &rest[at + 1..];
        let mut len = after
            .find(|c: char| !c.is_ascii_alphabetic())
            .unwrap_or(after.len());
        if len == 0 {
            len = after.chars().next().map_or(0, char::len_utf8);
        }
        rest = &after[len..];
        Some(&after[..len])
    })
}

fn too_deep(latex: &str) -> bool {
    let mut depth = 0usize;
    let mut escaped = false;
    for c in latex.chars() {
        match c {
            _ if escaped => {}
            '{' => depth += 1,
            '}' => depth = depth.saturating_sub(1),
            _ => {}
        }
        escaped = !escaped && c == '\\';
        if depth > MAX_BRACES {
            return true;
        }
    }
    false
}

/// Whether a formula may be typeset: within the limits, with no refused command.
fn allowed(body: &str) -> bool {
    body.chars().count() <= MAX_CHARS
        && !too_deep(body)
        && !commands(body).any(|c| REFUSED.contains(&c) || c.starts_with("html"))
}

/// The source to draw: the environments a widget does not know, rewritten.
fn normalised(body: &str) -> String {
    let mut out = body.to_string();
    for (from, to) in [
        ("equation", None),
        ("align", Some("aligned")),
        ("gather", Some("gathered")),
    ] {
        for star in ["*", ""] {
            for edge in ["begin", "end"] {
                let old = format!("\\{edge}{{{from}{star}}}");
                let new = to.map_or_else(String::new, |to| format!("\\{edge}{{{to}}}"));
                out = out.replace(&old, &new);
            }
        }
    }
    out.trim().to_string()
}

fn span(text: &str, formula: &Formula) -> MathSpan {
    let source = &text[formula.start..formula.end];
    let body = &text[formula.body.0..formula.body.1];
    let typeset = allowed(body);
    let latex = normalised(body);
    let fence = if formula.display { "$$" } else { "$" };
    MathSpan {
        source: source.to_string(),
        display: formula.display,
        typeset,
        copy: format!("{fence}{latex}{fence}"),
        spoken: if typeset {
            math_to_speech(&latex)
        } else {
            body.trim().to_string()
        },
        latex,
    }
}

/// `text` with each formula, and each `\$`, replaced by what `with` and a `$` say.
fn rewritten(text: &str, found: &Found, mut with: impl FnMut(usize, &Formula) -> String) -> String {
    let mut out = String::new();
    let mut from = 0;
    let mut escaped = found.escaped.iter().peekable();
    let mut copy = |out: &mut String, from: usize, to: usize| {
        let mut at = from;
        while let Some(&&slash) = escaped.peek() {
            if slash >= to {
                break;
            }
            escaped.next();
            out.push_str(&text[at..slash]);
            at = slash + 1;
        }
        out.push_str(&text[at..to]);
    };
    for (i, formula) in found.formulas.iter().enumerate() {
        copy(&mut out, from, formula.start);
        out.push_str(&with(i, formula));
        from = formula.end;
    }
    copy(&mut out, from, text.len());
    out
}

/// The formulas of `text`, and the text with one character standing for each.
pub fn parse(text: &str) -> MathText {
    // A character of the range that stands for formulas is none of theirs.
    let taken = |c: char| (FIRST_MARK..FIRST_MARK + MARKS as u32).contains(&(c as u32));
    let text: String = text
        .chars()
        .map(|c| if taken(c) { '\u{FFFD}' } else { c })
        .collect();
    let found = find(&text);
    let mut spans = Vec::new();
    let marked = rewritten(&text, &found, |_, formula| {
        match char::from_u32(FIRST_MARK + spans.len() as u32).filter(|_| spans.len() < MARKS) {
            Some(mark) => {
                spans.push(span(&text, formula));
                mark.to_string()
            }
            None => text[formula.start..formula.end].to_string(),
        }
    });
    MathText {
        text: marked,
        spans,
    }
}

/// `text` for a single-line label: each formula on one line in Unicode, or in words where a
/// line can't show it. One that isn't typeset keeps its source.
pub fn plain(text: &str) -> String {
    let found = find(text);
    rewritten(text, &found, |_, f| {
        let body = &text[f.body.0..f.body.1];
        let source = || body.split_whitespace().collect::<Vec<_>>().join(" ");
        if !allowed(body) {
            return source();
        }
        math_to_label(&normalised(body)).unwrap_or_else(|| span(text, f).spoken)
    })
}

/// `text` for reading aloud: each formula in words, a display formula on its own line.
pub fn speakable(text: &str) -> String {
    let found = find(text);
    rewritten(text, &found, |_, f| {
        let said = span(text, f).spoken;
        let line = text[..f.start].rsplit('\n').next().unwrap_or_default();
        if f.display && !line.trim_start().starts_with('|') {
            format!("\n{said}\n")
        } else {
            said
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn spans(text: &str) -> Vec<(String, bool, bool)> {
        let all = parse(text).spans.into_iter();
        all.map(|s| (s.latex, s.display, s.typeset)).collect()
    }

    fn one(latex: &str, display: bool) -> Vec<(String, bool, bool)> {
        vec![(latex.to_string(), display, true)]
    }

    #[test]
    fn the_delimiters_of_r33_1() {
        assert_eq!(spans("$x^2$"), one("x^2", false));
        assert_eq!(spans("see $$x$$ here"), one("x", true));
        assert_eq!(spans("\\(a\\)"), one("a", false));
        assert_eq!(spans("\\[a\\]"), one("a", true));
        assert_eq!(
            spans("\\begin{align} a &= b \\\\ c &= d \\end{align}"),
            one("\\begin{aligned} a &= b \\\\ c &= d \\end{aligned}", true)
        );
        assert_eq!(
            spans("\\begin{gather*}\na\n\\end{gather*}"),
            one("\\begin{gathered}\na\n\\end{gathered}", true)
        );
        assert_eq!(
            spans("\\begin{equation}\n E \n\\end{equation}"),
            one("E", true)
        );
        assert_eq!(spans("$$\na\n+ b\n$$"), one("a\n+ b", true));
        assert_eq!(spans("$a_b*c*$"), one("a_b*c*", false));
        assert_eq!(spans("costs $5, and $x$ is"), one("x", false));
    }

    #[test]
    fn money_code_and_open_formulas_stay_text() {
        for text in [
            "It costs $5 and $10",
            "a $5 bill and a $10 bill",
            "$5\u{2013}$10",
            "US$5",
            "$ x$",
            "$x $",
            "`$x$`",
            "``` \n$x$\n```",
            "```python\nprice = '$x$'\n```",
            "$x",
            "$$x",
            "$$ $$",
            "\\(a\n\nb\\)",
            "a `$x` and `y$` b",
            "see \\begin{align} x \\end{align}",
        ] {
            assert_eq!(parse(text).spans, [], "{text}");
            assert_eq!(parse(text).text, text);
        }
        let escaped = parse("\\$x$ and `\\$`");
        assert!(escaped.spans.is_empty());
        assert_eq!(escaped.text, "$x$ and `\\$`");
    }

    #[test]
    fn the_text_keeps_a_mark_for_each_formula() {
        let read = parse("| $|x|$ | \\$3 |\nand $$y$$.");
        assert_eq!(read.text, "| \u{E000} | $3 |\nand \u{E001}.");
        assert_eq!(read.spans[0].source, "$|x|$");
        assert_eq!(read.spans[0].copy, "$|x|$");
        assert_eq!(read.spans[0].spoken, "the absolute value of x");
        assert_eq!(read.spans[1].copy, "$$y$$");
        assert_eq!(parse("\\(a\\)").spans[0].copy, "$a$");
        assert_eq!(parse("\u{E000}").text, "\u{FFFD}");
    }

    #[test]
    fn limits_and_refused_commands_show_the_source() {
        let read = parse("$\\def\\a{b}$");
        assert!(!read.spans[0].typeset);
        assert_eq!(read.spans[0].source, "$\\def\\a{b}$");
        assert_eq!(read.spans[0].spoken, "\\def\\a{b}");
        for refused in [
            "gdef",
            "edef",
            "let",
            "newcommand",
            "renewcommand",
            "newenvironment",
            "input",
            "include",
            "includegraphics",
            "href",
            "url",
            "write",
            "csname",
            "catcode",
            "htmlClass",
            "html",
        ] {
            assert!(
                !parse(&format!("$\\{refused}{{a}}$")).spans[0].typeset,
                "{refused}"
            );
        }
        assert!(parse("$\\\\def + \\definecolor$").spans[0].typeset);
        assert!(parse(&format!("${}$", "a".repeat(2_000))).spans[0].typeset);
        assert!(!parse(&format!("${}$", "a".repeat(2_001))).spans[0].typeset);
        let braces = |n| format!("${}x{}$", "{".repeat(n), "}".repeat(n));
        assert!(parse(&braces(50)).spans[0].typeset);
        assert!(!parse(&braces(51)).spans[0].typeset);
    }

    #[test]
    fn labels_and_speech_drop_the_delimiters() {
        assert_eq!(plain("The $x^2$ term, \\$5"), "The x² term, $5");
        assert_eq!(
            speakable("So $x^2$.\n$$\\frac{a}{b}$$"),
            "So x squared.\n\na over b\n"
        );
    }
}

#[cfg(test)]
mod filter_tests {
    use crate::directives::{parse, parse_named, DisplayFilter, Names};

    fn names() -> Names {
        Names {
            known: vec![("sec-1".into(), "Scaled attention".into())],
            areas: vec!["math.".into()],
        }
    }

    /// The text streamed in chunks of `size` characters.
    fn streamed(mut filter: DisplayFilter, reply: &str, size: usize) -> Vec<String> {
        let chars: Vec<char> = reply.chars().collect();
        let mut out: Vec<String> = chars
            .chunks(size)
            .map(|c| filter.push(&c.iter().collect::<String>()))
            .collect();
        out.push(filter.finish());
        out
    }

    #[test]
    fn ids_in_maths_stay_and_streaming_equals_the_kept_text() {
        for (reply, kept) in [
            (
                "$S_{03}$ and $S03$ then S03.",
                "$S_{03}$ and $S03$ then that step.",
            ),
            ("See $Q01 + L01.S09$ here.", "See $Q01 + L01.S09$ here."),
            (
                "$$\nS03, sec-1\n$$\nand S03",
                "$$\nS03, sec-1\n$$\nand that step",
            ),
            (
                "\\[ S03 \\] or \\( sec-1 \\)",
                "\\[ S03 \\] or \\( sec-1 \\)",
            ),
            (
                "\\begin{align}\nS03 &= 1\n\\end{align}",
                "\\begin{align}\nS03 &= 1\n\\end{align}",
            ),
            (
                "It costs $5 for S03\nnot $10",
                "It costs $5 for that step\nnot $10",
            ),
            ("an open $$ S03 stays", "an open $$ that step stays"),
            ("open $x + S03", "open $x + that step"),
            ("no: $S03$5 here", "no: $that step$5 here"),
            ("\\$S03$ x", "\\$that step$ x"),
            ("`$S03$` and $a$ S03", "`$S03$` and $a$ that step"),
            ("the section $sec-1$ in sec-1", "the section $sec-1$ in"),
        ] {
            for paper in [false, true] {
                let filter = || match paper {
                    true => DisplayFilter::with_names(names()),
                    false => DisplayFilter::default(),
                };
                let whole = match paper {
                    true => parse_named(reply, names()).0,
                    false => parse(reply).0,
                };
                if !reply.contains("sec-1") {
                    assert_eq!(whole, kept, "{reply}");
                }
                for size in 1..=reply.chars().count() {
                    let chunks = streamed(filter(), reply, size);
                    assert_eq!(chunks.concat(), whole, "{reply} by {size}");
                }
            }
        }
    }

    #[test]
    fn a_reply_with_money_is_not_held_back() {
        let mut filter = DisplayFilter::default();
        let first = filter.push("A $5 bill buys one of them, and then ");
        assert!(first.starts_with("A $5 bill buys one"), "{first}");
        let mut filter = DisplayFilter::default();
        assert!(filter
            .push("Take $$ x + y and see ")
            .starts_with("Take $$ x + y"));
    }
}
