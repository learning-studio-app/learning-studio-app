//! What a reply says besides its text (R23.4, R23.5): directive lines `@@concept <id>`,
//! `@@check <id>` and `@@step <id>`, and one fenced block labelled `a2ui`. Neither is ever
//! displayed, and only the directives that end a reply can ask for anything.

use std::mem::take;

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Directives {
    pub concept: Option<String>,
    pub check: Option<String>,
    pub step: Option<String>,
}

impl Directives {
    /// Drops ids that were not offered to the model.
    pub fn only_offered(mut self, concepts: &[&str], checks: &[&str], steps: &[&str]) -> Self {
        let keep = |id: &mut Option<String>, offered: &[&str]| {
            if id.as_deref().is_some_and(|i| !offered.contains(&i)) {
                *id = None;
            }
        };
        keep(&mut self.concept, concepts);
        keep(&mut self.check, checks);
        keep(&mut self.step, steps);
        self
    }
}

/// A finished reply as the text to show and what it asks for.
pub fn parse(reply: &str) -> (String, Directives) {
    let (shown, found, _) = parse_full(reply);
    (shown, found)
}

/// `parse`, with the content of the reply's `a2ui` block.
pub fn parse_full(reply: &str) -> (String, Directives, Option<String>) {
    let mut filter = DisplayFilter::default();
    let mut shown = filter.push(reply);
    shown.push_str(&filter.finish());

    let mut found = Directives::default();
    // In reading order, so the first of a repeated directive wins.
    for line in &filter.asked {
        let mut words = line.split_whitespace();
        let (Some(name), Some(id), None) = (words.next(), words.next(), words.next()) else {
            continue;
        };
        let slot = match name {
            "@@concept" => &mut found.concept,
            "@@check" => &mut found.check,
            "@@step" => &mut found.step,
            _ => continue,
        };
        slot.get_or_insert_with(|| id.to_string());
    }
    (shown, found, filter.block)
}

#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
enum Line {
    /// Not yet known what kind of line it is.
    #[default]
    Start,
    /// Seen one `@`.
    At,
    /// Starts like a code fence: it may open the `a2ui` block.
    Fence,
    Shown,
    /// A directive.
    Hidden,
    /// Inside the `a2ui` block.
    Block,
}

/// A run of at least three backticks or tildes, and what follows it on the line.
fn fence(line: &str) -> Option<(char, usize, &str)> {
    let line = line.trim_start();
    let mark = line.chars().next().filter(|c| matches!(c, '`' | '~'))?;
    let run = line.chars().take_while(|c| *c == mark).count();
    (run >= 3).then(|| (mark, run, line[run..].trim()))
}

/// Whether `head` (no indentation) can still become the line that opens the block.
fn may_open(head: &str) -> bool {
    let Some(mark) = head.chars().next() else {
        return false;
    };
    let run = head.chars().take_while(|c| *c == mark).count();
    let rest = &head[run..];
    if rest.is_empty() {
        return true;
    }
    let info = rest.trim_start_matches([' ', '\t']);
    run >= 3
        && ("a2ui".starts_with(info)
            || info
                .strip_prefix("a2ui")
                .is_some_and(|after| after.trim().is_empty()))
}

/// What follows `@@edit_page` on each such line, in reading order.
pub fn page_edits(reply: &str) -> Vec<String> {
    let mut filter = DisplayFilter::default();
    filter.push(reply);
    filter.finish();
    let asked = filter.asked.iter();
    asked
        .filter_map(|line| line.strip_prefix("@@edit_page "))
        .map(str::to_string)
        .collect()
}

/// Removes directive lines and the `a2ui` block from streamed text without ever showing part
/// of one. Blank space is held back until something visible follows it, so a reply never ends
/// in empty lines.
#[derive(Debug, Default)]
pub struct DisplayFilter {
    line: Line,
    space: String,
    any: bool,
    /// The line being read, where its whole text matters.
    head: String,
    /// The ordinary code fence that is open, in which nothing is a block.
    code: Option<(char, usize)>,
    /// The fence of the open `a2ui` block, and what it holds so far.
    open: Option<(char, usize, String)>,
    block: Option<String>,
    /// Directive lines with no visible text after them.
    asked: Vec<String>,
}

impl DisplayFilter {
    /// The text that can now be shown.
    pub fn push(&mut self, chunk: &str) -> String {
        let mut out = String::new();
        for c in chunk.chars() {
            match (self.line, c) {
                (Line::Hidden, '\n') => self.end_directive(),
                (Line::Hidden, _) => self.head.push(c),
                (Line::Block, '\n') => self.end_block_line(),
                (Line::Block, _) => self.head.push(c),
                (Line::At, '@') => {
                    // The directive takes its indentation with it.
                    let keep = self.space.rfind('\n').map_or(0, |i| i + 1);
                    self.space.truncate(keep);
                    self.head = "@@".to_string();
                    self.line = Line::Hidden;
                }
                (Line::At, _) => {
                    self.show('@', &mut out);
                    self.line = Line::Shown;
                    self.plain(c, &mut out);
                }
                (Line::Start, '@') => self.line = Line::At,
                (Line::Start, '`' | '~') => {
                    self.head = c.to_string();
                    self.line = Line::Fence;
                }
                (Line::Fence, '\n') => self.end_fence_line(&mut out),
                (Line::Fence, _) => {
                    self.head.push(c);
                    if self.code.is_some() || !may_open(&self.head) {
                        self.flush_head(&mut out);
                    }
                }
                _ => self.plain(c, &mut out),
            }
        }
        out
    }

    /// Call once the reply has ended; `block` then holds the `a2ui` block, if there was one.
    pub fn finish(&mut self) -> String {
        let mut out = String::new();
        match self.line {
            Line::At => self.show('@', &mut out),
            Line::Hidden => self.end_directive(),
            Line::Block => self.end_block_line(),
            // An unfinished opener is not shown.
            Line::Fence if self.head.contains('a') && may_open(&self.head) => {}
            Line::Fence => self.flush_head(&mut out),
            Line::Shown => self.track_code(),
            Line::Start => {}
        }
        if let Some((_, _, body)) = self.open.take() {
            self.block.get_or_insert(body);
        }
        self.line = Line::Start;
        self.space.clear();
        self.head.clear();
        self.code = None;
        self.any = false;
        out
    }

    pub fn block(&self) -> Option<&str> {
        self.block.as_deref()
    }

    fn end_directive(&mut self) {
        self.asked.push(self.head.trim().to_string());
        self.head.clear();
        self.line = Line::Start;
    }

    fn end_block_line(&mut self) {
        let line = take(&mut self.head);
        let Some((mark, run, body)) = &mut self.open else {
            self.line = Line::Start;
            return;
        };
        let closes =
            fence(&line).is_some_and(|(m, n, rest)| m == *mark && n >= *run && rest.is_empty());
        if closes {
            // Only the first block counts.
            let body = take(body);
            self.block.get_or_insert(body);
            self.open = None;
            self.line = Line::Start;
        } else {
            body.push_str(&line);
            body.push('\n');
        }
    }

    /// A held line turns out to be ordinary text.
    fn flush_head(&mut self, out: &mut String) {
        let head = self.head.clone();
        for c in head.chars() {
            self.show(c, out);
        }
        self.line = Line::Shown;
    }

    fn end_fence_line(&mut self, out: &mut String) {
        match fence(&self.head) {
            Some((mark, run, info)) if self.code.is_none() && info == "a2ui" => {
                // The block takes its indentation with it.
                let keep = self.space.rfind('\n').map_or(0, |i| i + 1);
                self.space.truncate(keep);
                self.open = Some((mark, run, String::new()));
                self.head.clear();
                self.line = Line::Block;
            }
            _ => {
                self.flush_head(out);
                self.plain('\n', out);
            }
        }
    }

    /// Opens or closes an ordinary code fence at the end of a shown line.
    fn track_code(&mut self) {
        let line = take(&mut self.head);
        let Some((mark, run, info)) = fence(&line) else {
            return;
        };
        match self.code {
            None => self.code = Some((mark, run)),
            Some((m, n)) if m == mark && run >= n && info.is_empty() => self.code = None,
            Some(_) => {}
        }
    }

    fn plain(&mut self, c: char, out: &mut String) {
        if c == '\n' {
            self.track_code();
            self.space.push(c);
            self.line = Line::Start;
        } else if c.is_whitespace() {
            self.space.push(c);
            if !self.head.is_empty() {
                self.head.push(c);
            }
        } else {
            self.show(c, out);
            self.line = Line::Shown;
            if !self.head.is_empty() {
                self.head.push(c);
            }
        }
    }

    fn show(&mut self, c: char, out: &mut String) {
        let space = take(&mut self.space);
        if self.any {
            out.push_str(&space);
        } else {
            // Leading blank lines go; the first line keeps its indentation.
            out.push_str(&space[space.rfind('\n').map_or(0, |i| i + 1)..]);
        }
        out.push(c);
        self.any = true;
        self.asked.clear();
    }
}
