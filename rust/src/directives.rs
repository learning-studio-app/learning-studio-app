//! The teacher's directive lines (R23.4, R23.5): `@@concept <id>`, `@@check <id>` and
//! `@@step <id>`. Lines beginning `@@` are never displayed, and only the block that ends a
//! reply can ask for anything.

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
    let mut filter = DisplayFilter::default();
    let mut shown = filter.push(reply);
    shown.push_str(&filter.finish());

    let trailing: Vec<&str> = reply
        .lines()
        .rev()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .take_while(|l| l.starts_with("@@"))
        .collect();
    let mut found = Directives::default();
    // Back in reading order, so the first of a repeated directive wins.
    for line in trailing.into_iter().rev() {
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
    (shown, found)
}

#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
enum Line {
    /// Not yet known whether it is a directive.
    #[default]
    Start,
    /// Seen one `@`.
    At,
    Shown,
    Hidden,
}

/// Removes directive lines from streamed text without ever showing part of one. Blank space
/// is held back until something visible follows it, so a reply never ends in empty lines.
#[derive(Debug, Default)]
pub struct DisplayFilter {
    line: Line,
    space: String,
    any: bool,
}

impl DisplayFilter {
    /// The text that can now be shown.
    pub fn push(&mut self, chunk: &str) -> String {
        let mut out = String::new();
        for c in chunk.chars() {
            match (self.line, c) {
                (Line::Hidden, '\n') => self.line = Line::Start,
                (Line::Hidden, _) => {}
                (Line::At, '@') => {
                    // The directive takes its indentation with it.
                    let keep = self.space.rfind('\n').map_or(0, |i| i + 1);
                    self.space.truncate(keep);
                    self.line = Line::Hidden;
                }
                (Line::At, _) => {
                    self.show('@', &mut out);
                    self.line = Line::Shown;
                    self.plain(c, &mut out);
                }
                (Line::Start, '@') => self.line = Line::At,
                _ => self.plain(c, &mut out),
            }
        }
        out
    }

    /// Call once the reply has ended.
    pub fn finish(&mut self) -> String {
        let mut out = String::new();
        if self.line == Line::At {
            self.show('@', &mut out);
        }
        *self = DisplayFilter::default();
        out
    }

    fn plain(&mut self, c: char, out: &mut String) {
        if c == '\n' {
            self.space.push(c);
            self.line = Line::Start;
        } else if c.is_whitespace() {
            self.space.push(c);
        } else {
            self.show(c, out);
            self.line = Line::Shown;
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
    }
}
