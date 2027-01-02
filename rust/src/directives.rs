//! What a reply says besides its text (R23.4, R23.5): directive lines `@@concept <id>`,
//! `@@check <id>` and `@@step <id>`, and one fenced block labelled `a2ui`. Neither is ever
//! displayed, and only the directives that end a reply can ask for anything.

use std::mem::take;

use crate::math::{self, Formula};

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
    parse_with(DisplayFilter::default(), reply)
}

/// `parse_full` for a reply beside a paper.
pub fn parse_named(reply: &str, names: Names) -> (String, Directives, Option<String>) {
    parse_with(DisplayFilter::with_names(names), reply)
}

fn parse_with(mut filter: DisplayFilter, reply: &str) -> (String, Directives, Option<String>) {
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

/// The words that join ids into one list.
const JOINING: [&str; 3] = ["and", "or", "to"];

/// What an id names, by its letter: what stands in for one id, and for several.
const NAMED: [(u8, [&str; 2], [&str; 2]); 4] = [
    (b'S', ["that", "step"], ["those", "steps"]),
    (b'Q', ["the", "check"], ["those", "checks"]),
    (b'M', ["the", "figure"], ["those", "figures"]),
    (b'V', ["the", "video"], ["those", "videos"]),
];

/// Words that say what an id beside them names: in turn of a step, a check, a figure and a
/// video.
const NOUNS: [&str; 12] = [
    "step",
    "steps",
    "segment",
    "check",
    "checks",
    "question",
    "questions",
    "quiz",
    "figure",
    "figures",
    "video",
    "videos",
];

fn nouns(letter: u8) -> &'static [&'static str] {
    match letter {
        b'S' => &NOUNS[..3],
        b'Q' => &NOUNS[3..8],
        b'M' => &NOUNS[8..10],
        _ => &NOUNS[10..],
    }
}

/// Words after which only the noun is missing.
const BEFORE_NOUN: [&str; 13] = [
    "the", "this", "that", "these", "those", "a", "an", "your", "next", "last", "same", "previous",
    "first",
];

/// The highest number a bare `S03` or `Q01` is taken for an id with.
const LAST_BARE: u32 = 30;

/// A step, check, figure or video id at the start of `text`: its length and its letter.
/// `L01.S09`, `L01.M3`, and the short `S09` and `Q01` a course's own text uses. A lesson's,
/// `L01`, is its name on screen and stays.
fn id_at(text: &str) -> Option<(usize, u8)> {
    let b = text.as_bytes();
    let digit = |i: usize| b.get(i).is_some_and(u8::is_ascii_digit);
    let full = b.first() == Some(&b'L') && digit(1) && digit(2) && b.get(3) == Some(&b'.');
    let from = if full { 4 } else { 0 };
    let letter = *b.get(from)?;
    let digits = (from + 1..).take_while(|i| digit(*i)).count();
    let end = from + 1 + digits;
    let part = match letter {
        b'S' | b'Q' => {
            digits == 2 && (full || text[1..end].parse::<u32>().is_ok_and(|n| n <= LAST_BARE))
        }
        b'M' | b'V' => full && (1..=2).contains(&digits),
        _ => false,
    };
    if !part {
        return None;
    }
    // Not the start of a longer word or a file's name.
    let after = text[end..].chars().next();
    let next = text[end..].chars().nth(1);
    let longer = after.is_some_and(|c| c.is_alphanumeric() || c == '_')
        || (after == Some('/') && id_at(&text[end + 1..]).is_none())
        || (after == Some('.') && next.is_some_and(char::is_alphanumeric));
    (!longer).then_some((end, letter))
}

/// Where the text stops being certain: before the run of ids, joining words and marks at
/// its end, which more text could turn into something to remove.
fn settled(text: &str) -> usize {
    let mut end = text.len();
    loop {
        let head = text[..end].trim_end_matches(|c: char| !c.is_alphanumeric() && c != '\n');
        let start = head
            .rfind(|c: char| !(c.is_alphanumeric() || c == '.'))
            .map_or(0, |i| {
                i + head[i..].chars().next().map_or(1, char::len_utf8)
            });
        let word = &head[start..];
        let id_like = word.starts_with(['L', 'S', 'Q'])
            && word[1..]
                .chars()
                .all(|c| c.is_ascii_digit() || matches!(c, '.' | 'S' | 'Q' | 'M' | 'V'));
        let mut may_follow = JOINING.iter().chain(&NOUNS);
        let lower = word.to_lowercase();
        if word.is_empty() || !(id_like || may_follow.any(|j| j.starts_with(&lower))) {
            return head.len();
        }
        end = start;
    }
}

/// What the ids of a paper's turn stand for (R29.22b).
#[derive(Debug, Default, Clone)]
pub struct Names {
    /// Ids that can be resolved, with the words for each: a section's and a concept's title,
    /// "the passage you pinned on page 6", the paper's title.
    pub known: Vec<(String, String)>,
    /// The beginnings of concept ids, such as `math.`, by which an invented one is told.
    pub areas: Vec<String>,
}

/// Words that name what an id beside them is, and go when a phrase takes the id's place.
const PAPER_NOUNS: [&str; 7] = [
    "section", "passage", "pin", "concept", "idea", "paper", "id",
];

const ARTICLES: [&str; 4] = ["the", "a", "this", "that"];

/// A character an id is made of.
fn in_id(c: char) -> bool {
    c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-')
}

/// `sec-3`, `PIN-abc-0123abcd`, `arxiv-1706.03762` or `paper-a-title-0123ab`: what stands in
/// for one that names nothing here.
fn unknown(token: &str) -> Option<&'static str> {
    let digits = |t: &str| !t.is_empty() && t.bytes().all(|b| b.is_ascii_digit() || b == b'.');
    let hex = |t: &str, n: usize| t.len() == n && t.bytes().all(|b| b.is_ascii_hexdigit());
    let last = |t: &str, n: usize| t.rsplit_once('-').is_some_and(|(_, h)| hex(h, n));
    if token.strip_prefix("sec-").is_some_and(digits) {
        return Some("that section");
    }
    if token.strip_prefix("PIN-").is_some_and(|t| last(t, 8)) {
        return Some("that passage");
    }
    let arxiv = token.strip_prefix("arxiv-").is_some_and(digits);
    let paper = token.strip_prefix("paper-").is_some_and(|t| last(t, 6));
    (arxiv || paper).then_some("that paper")
}

impl Names {
    fn words(&self, token: &str) -> Option<&str> {
        let known = self.known.iter().find(|(id, _)| id == token);
        known
            .map(|(_, words)| words.as_str())
            .or_else(|| unknown(token))
    }

    /// An invented concept id, told by its area and by being called a concept or an idea.
    /// Anything else of that shape, such as `jax.jit`, is left as written.
    fn invented(&self, token: &str, before: [&str; 2]) -> Option<&'static str> {
        let area = self.areas.iter().any(|a| {
            let rest = token.strip_prefix(a.as_str());
            rest.is_some_and(|r| r.starts_with(|c: char| c.is_ascii_lowercase()))
        });
        if !area {
            return None;
        }
        // The last words before it, from `out` when the piece has none.
        let near = before
            .iter()
            .rev()
            .map(|t| t.trim_end())
            .find(|t| !t.is_empty());
        let word = near
            .unwrap_or_default()
            .rsplit(' ')
            .next()
            .unwrap_or_default();
        ["concept", "idea"]
            .contains(&word.to_lowercase().as_str())
            .then_some("that idea")
    }

    /// The ids of `piece`, which is no code, replaced; `out` ends with what came before.
    fn name(&self, piece: &str, out: &mut String) {
        let mut rest = piece;
        // Where the last words put in place of an id start, and what they were.
        let mut last: Option<(usize, String)> = None;
        while let Some(at) = rest.find(in_id) {
            let end = rest[at..]
                .find(|c: char| !in_id(c))
                .map_or(rest.len(), |n| at + n);
            let token = rest[at..end].trim_end_matches(['.', '-']);
            let found = self.words(token);
            let found = found.or_else(|| self.invented(token, [out.as_str(), &rest[..at]]));
            let Some(words) = found else {
                out.push_str(&rest[..end]);
                rest = &rest[end..];
                continue;
            };
            out.push_str(&rest[..at]);
            rest = &rest[at + token.len()..];
            // The same words twice in a row are said once.
            if let Some((from, before)) = &last {
                let between = out[*from + before.len()..].trim_matches([' ', ',', '&', '/']);
                if before.eq_ignore_ascii_case(words) && matches!(between, "" | "and" | "or") {
                    out.truncate(*from + before.len());
                    continue;
                }
            }
            let phrase = words.starts_with("that ") || words.starts_with("the ");
            if phrase {
                drop_noun(out);
            }
            let mut said = words.to_string();
            let before = out.trim_end();
            if phrase
                && (before.is_empty() || before.ends_with(['.', '!', '?']) || out.ends_with('\n'))
            {
                said[..1].make_ascii_uppercase();
            }
            last = Some((out.len(), said.clone()));
            out.push_str(&said);
        }
        out.push_str(rest);
    }

    /// Takes the backticks off an id written as code.
    fn uncode(&self, line: &str) -> String {
        let pieces: Vec<&str> = line.split('`').collect();
        let mut out = String::new();
        let mut bare = false;
        for (i, piece) in pieces.iter().enumerate() {
            let id = i % 2 == 1 && i + 1 < pieces.len() && self.words(piece.trim()).is_some();
            if i > 0 && !id && !bare {
                out.push('`');
            }
            out.push_str(piece);
            bare = id;
        }
        out
    }
}

/// Takes "the section " and the like off the end of `out`.
fn drop_noun(out: &mut String) {
    let ends_word = |out: &str, words: &[&str]| {
        let head = out.strip_suffix(' ')?;
        let from = head.rfind(|c: char| !c.is_alphanumeric()).map_or(0, |i| {
            i + head[i..].chars().next().map_or(1, char::len_utf8)
        });
        let word = head[from..].to_lowercase();
        words.contains(&word.as_str()).then_some(from)
    };
    let Some(noun) = ends_word(out, &PAPER_NOUNS) else {
        return;
    };
    out.truncate(noun);
    if let Some(article) = ends_word(out, &ARTICLES) {
        out.truncate(article);
    }
}

/// Stands for a formula while ids are looked for around it.
const HELD: u32 = 0xF_0000;

/// `work` on `text` with the formulas set aside: maths is never read for ids (R33.1).
/// Those of `formulas` that `text` holds whole.
fn around_maths(text: &str, formulas: &[Formula], work: impl FnOnce(&str) -> String) -> String {
    let mut masked = String::new();
    let mut kept = Vec::new();
    let mut from = 0;
    for f in formulas.iter().take_while(|f| f.end <= text.len()) {
        let Some(mark) = char::from_u32(HELD + kept.len() as u32) else {
            break;
        };
        masked.push_str(&text[from..f.start]);
        masked.push(mark);
        kept.push((mark, &text[f.start..f.end]));
        from = f.end;
    }
    masked.push_str(&text[from..]);
    let done = work(&masked);
    if kept.is_empty() {
        return done;
    }
    let mut out = String::with_capacity(text.len());
    for c in done.chars() {
        let at = (c as u32).checked_sub(HELD).map(|n| n as usize);
        match at.and_then(|n| kept.get(n)) {
            Some((_, formula)) => out.push_str(formula),
            None => out.push(c),
        }
    }
    out
}

/// `without_ids`, and with a paper's names its ids in words too.
pub fn worded(text: &str, names: Option<&Names>) -> String {
    around_maths(text, &math::find(text).formulas, |t| words_for(t, names))
}

fn words_for(text: &str, names: Option<&Names>) -> String {
    let Some(names) = names else {
        return scrubbed(text);
    };
    let mut out = String::new();
    let mut fenced: Option<char> = None;
    for line in scrubbed(text).split_inclusive('\n') {
        match (fence(line), fenced) {
            (Some((mark, _, _)), None) => fenced = Some(mark),
            (Some((mark, _, rest)), Some(open)) if mark == open && rest.is_empty() => fenced = None,
            (_, None) => {
                for (i, piece) in names.uncode(line).split('`').enumerate() {
                    if i > 0 {
                        out.push('`');
                    }
                    if i % 2 == 0 {
                        names.name(piece, &mut out);
                    } else {
                        out.push_str(piece);
                    }
                }
                continue;
            }
            _ => {}
        }
        out.push_str(line);
    }
    out
}

/// `settled` for a paper's ids: before the words at the end that more text could change,
/// which are the one still being written, and any run of ids, joining words, nouns and
/// articles there. An open backtick holds its whole line.
fn settled_named(text: &str, names: &Names) -> usize {
    let line = text.rfind('\n').map_or(0, |i| i + 1);
    let ticks = text[line..].matches('`').count();
    let mut end = match text[line..].rfind('`') {
        Some(at) if ticks % 2 == 1 => line + at,
        _ => text.len(),
    };
    let mut writing = true;
    loop {
        let head = text[..end].trim_end_matches(|c: char| !in_id(c) && c != '\n');
        let start = head.rfind(|c: char| !in_id(c)).map_or(0, |i| {
            i + head[i..].chars().next().map_or(1, char::len_utf8)
        });
        let word = head[start..].trim_end_matches(['.', '-']);
        let lower = word.to_lowercase();
        // The last word may not be whole yet.
        let unfinished = writing && head.len() == text.len();
        writing = false;
        let linking = JOINING
            .iter()
            .chain(&NOUNS)
            .chain(&PAPER_NOUNS)
            .chain(&ARTICLES)
            .any(|w| *w == lower);
        if head[start..].is_empty() || !(unfinished || linking || names.words(word).is_some()) {
            return head.len();
        }
        end = start;
    }
}

/// `text` with bare course ids (and lists of them) replaced by what they name, outside code
/// and maths. Where that is already said, and in brackets, the id just goes.
pub fn without_ids(text: &str) -> String {
    around_maths(text, &math::find(text).formulas, scrubbed)
}

fn scrubbed(text: &str) -> String {
    let mut out = String::new();
    let mut fenced: Option<char> = None;
    for line in text.split_inclusive('\n') {
        match (fence(line), fenced) {
            (Some((mark, _, _)), None) => fenced = Some(mark),
            (Some((mark, _, rest)), Some(open)) if mark == open && rest.is_empty() => fenced = None,
            (_, None) => {
                // Every other piece between backticks is code.
                for (i, piece) in line.split('`').enumerate() {
                    if i > 0 {
                        out.push('`');
                    }
                    if i % 2 == 0 {
                        scrub(piece, &mut out);
                    } else {
                        out.push_str(piece);
                    }
                }
                continue;
            }
            _ => {}
        }
        out.push_str(line);
    }
    out
}

/// Appends `piece`, which is no code, to `out` without its ids.
fn scrub(piece: &str, out: &mut String) {
    let mut rest = piece;
    loop {
        let found = rest.char_indices().find_map(|(at, _)| {
            let before = rest[..at]
                .chars()
                .next_back()
                .or_else(|| out.chars().next_back());
            let bare = !before.is_some_and(|c| c.is_alphanumeric() || "._-/".contains(c));
            let (len, letter) = bare.then(|| id_at(&rest[at..])).flatten()?;
            Some((at, at + len, letter))
        });
        let Some((from, mut to, letter)) = found else {
            out.push_str(rest);
            return;
        };
        let mut several = false;
        // The ids that follow as one list.
        loop {
            let tail = &rest[to..];
            let mut next = tail.trim_start_matches([' ', ',', '/', '&', '-', '\u{2013}']);
            if let Some(after) = JOINING.iter().find_map(|j| next.strip_prefix(j)) {
                next = after.trim_start_matches(' ');
            }
            let skipped = tail.len() - next.len();
            match id_at(next).filter(|_| skipped > 0) {
                Some((len, _)) => {
                    to += skipped + len;
                    several = true;
                }
                None => break,
            }
        }
        out.push_str(&rest[..from]);
        rest = &rest[to..];
        if stand_in(out, &mut rest, letter, several) {
            continue;
        }
        for (open, close) in [("**", "**"), ("(", ")"), ("[", "]")] {
            if out.ends_with(open) && rest.starts_with(close) {
                out.truncate(out.len() - open.len());
                rest = &rest[close.len()..];
            }
        }
        let line_start = out.is_empty() || out.ends_with('\n');
        if line_start {
            rest = rest.trim_start_matches([' ', ':', '\u{2014}']);
        } else if out.ends_with(' ') && rest.starts_with(' ') {
            rest = &rest[1..];
        } else if rest
            .chars()
            .next()
            .is_none_or(|c| c.is_whitespace() || ".,;:!?)".contains(c))
        {
            out.truncate(out.trim_end_matches(' ').len());
        }
    }
}

/// Ends `out` with what the id removed before `rest` names. False if it can just go.
fn stand_in(out: &mut String, rest: &mut &str, letter: u8, several: bool) -> bool {
    let bold = out.ends_with("**") && rest.starts_with("**");
    let (mark, after) = if bold {
        ("**", &rest[2..])
    } else {
        ("", *rest)
    };
    let mut before = &out[..out.len() - mark.len()];
    let word = |c: char| !c.is_alphanumeric();
    let last_word = |text: &str| {
        let line = text.rsplit('\n').next().unwrap_or_default();
        let last = line.trim_end_matches([' ', '*']).rsplit(word).next();
        last.unwrap_or_default().to_lowercase()
    };
    let lacks_noun = |text: &str| BEFORE_NOUN.contains(&last_word(text).as_str());

    // "step L01.S03": the noun goes with its id, unless it stands on its own.
    let mut named = false;
    let last = last_word(before);
    if before.ends_with(' ') && nouns(letter).contains(&last.as_str()) {
        let upto = before.trim_end_matches([' ', '*']);
        let head = &upto[..upto.len() - last.len()];
        if upto.len() == before.trim_end_matches(' ').len() {
            if lacks_noun(head) {
                return false;
            }
            before = head;
            named = true;
        }
    }

    let next = after.chars().next();
    let pair = matches!(
        (before.chars().next_back(), next),
        (Some('('), Some(')')) | (Some('['), Some(']'))
    );
    if pair && !bold {
        let keep = before[..before.len() - 1].trim_end_matches(' ').len();
        let space = before.len() - 1 > keep;
        out.truncate(keep);
        *rest = &after[1..];
        let joins = rest.chars().next().is_some_and(char::is_alphanumeric);
        if space && joins {
            out.push(' ');
        }
        return true;
    }

    let line = before.rsplit('\n').next().unwrap_or_default();
    let label = after.trim_start_matches(' ').chars().next();
    let ends = label.is_none_or(|c| matches!(c, ':' | '.' | '\u{2014}' | '\n'));
    if line.trim().is_empty() && ends && !named {
        return false;
    }
    let following = after.strip_prefix(' ').unwrap_or_default();
    let following = following.split(word).next().unwrap_or_default();
    let noun_follows = nouns(letter).contains(&following);
    let lacks = lacks_noun(before);
    if noun_follows && lacks {
        return false;
    }
    let Some((_, one, many)) = NAMED.iter().find(|(l, _, _)| *l == letter) else {
        return false;
    };
    let [mut which, noun] = *if several { many } else { one };
    let titled = after.trim_start_matches(' ').strip_prefix('(');
    if titled.is_some_and(|t| id_at(t).is_none()) && !several {
        which = "the";
    }
    let said = line.trim_end();
    let starts = said.is_empty() || (said.len() < line.len() && said.ends_with(['.', '!', '?']));
    let which = if starts {
        which[..1].to_uppercase() + &which[1..]
    } else {
        which.to_string()
    };
    let words = match (lacks, noun_follows) {
        (true, _) => noun.to_string(),
        (_, true) => which,
        _ => format!("{which} {noun}"),
    };
    let keep = before.len();
    out.truncate(keep);
    out.push_str(mark);
    out.push_str(&words);
    true
}

/// How the JSON of a cards block begins, blank space aside.
const CARDS: [&str; 2] = ["{\"card", "[{\"card"];

/// Stands for the fence of cards that came without one.
const BARE: char = '{';

/// Whether what a fence holds is cards: `None` while it may still be.
fn is_cards(body: &str) -> Option<bool> {
    let start: String = body
        .chars()
        .filter(|c| !c.is_whitespace())
        .take(7)
        .collect();
    if CARDS.iter().any(|c| start.starts_with(c)) {
        return Some(true);
    }
    (!CARDS.iter().any(|c| c.starts_with(&start))).then_some(false)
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

/// The labels a block of cards comes with. Under `json`, or none, only its content tells.
const LABELS: [&str; 2] = ["a2ui", "json"];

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
        && LABELS.iter().any(|label| {
            label.starts_with(info)
                || info
                    .strip_prefix(label)
                    .is_some_and(|after| after.trim().is_empty())
        })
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
    /// What came before the content held back (a fence not labelled `a2ui`, or nothing but
    /// indentation), until the content tells whether it is cards.
    unsure: Option<String>,
    /// The text being read again holds no cards.
    ordinary: bool,
    block: Option<String>,
    /// Directive lines with no visible text after them.
    asked: Vec<String>,
    /// The visible text so far, ids and all, and how much of it has been handed on
    /// without them.
    seen: String,
    handed: usize,
    /// The ids of a paper's turn, which are put in words too.
    names: Option<Names>,
}

impl DisplayFilter {
    /// A filter for a reply beside a paper.
    pub fn with_names(names: Names) -> DisplayFilter {
        DisplayFilter {
            names: Some(names),
            ..DisplayFilter::default()
        }
    }

    /// The text that can now be shown.
    pub fn push(&mut self, chunk: &str) -> String {
        let mut out = String::new();
        self.read(chunk, &mut out);
        self.seen.push_str(&out);
        let stable = self.stable();
        self.hand_on(&stable)
    }

    /// As much of `seen` as more text can't change, with its ids in words.
    fn stable(&self) -> String {
        let names = self.names.as_ref();
        let found = math::find(&self.seen);
        // An end that may yet prove to be part of an id is held back.
        let settle = |text: &str| {
            let upto = settled(text);
            names.map_or(upto, |n| upto.min(settled_named(text, n)))
        };
        let mut upto = settle(&self.seen);
        loop {
            // Never part of a formula, nor an id after an opener that may yet close.
            let inside = found
                .formulas
                .iter()
                .find(|f| f.start < upto && upto < f.end)
                .map(|f| f.start);
            let open = found.open.filter(|&at| {
                let tail = &self.seen[at..];
                at < upto && words_for(tail, names) != tail
            });
            match inside.into_iter().chain(open).min() {
                Some(cut) => upto = settle(&self.seen[..cut]),
                None => break,
            }
        }
        around_maths(&self.seen[..upto], &found.formulas, |t| words_for(t, names))
    }

    fn read(&mut self, text: &str, out: &mut String) {
        for c in text.chars() {
            match (self.line, c) {
                (Line::Start, '{' | '[') if self.code.is_none() && !self.ordinary => {
                    self.hold_json(c);
                }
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
                    self.show('@', out);
                    self.line = Line::Shown;
                    self.plain(c, out);
                }
                (Line::Start, '@') => self.line = Line::At,
                (Line::Start, '`' | '~') => {
                    self.head = c.to_string();
                    self.line = Line::Fence;
                }
                (Line::Fence, '\n') => self.end_fence_line(out),
                (Line::Fence, _) => {
                    self.head.push(c);
                    if self.code.is_some() || !may_open(&self.head) {
                        self.flush_head(out);
                    }
                }
                _ => self.plain(c, out),
            }
            self.tell_cards(out);
            if matches!(c, '}' | ']') {
                self.end_json();
            }
        }
    }

    /// A line begins like JSON: it may be cards without a fence.
    fn hold_json(&mut self, first: char) {
        let keep = self.space.rfind('\n').map_or(0, |i| i + 1);
        self.unsure = Some(self.space.split_off(keep));
        self.open = Some((BARE, 0, String::new()));
        self.head = first.to_string();
        self.line = Line::Block;
    }

    /// Cards without a fence end where their JSON does.
    fn end_json(&mut self) {
        let Some((BARE, _, body)) = &self.open else {
            return;
        };
        let json = format!("{body}{}", self.head);
        if self.unsure.is_none() && serde_json::from_str::<serde_json::Value>(&json).is_ok() {
            self.block.get_or_insert(json);
            self.open = None;
            self.head.clear();
            self.line = Line::Start;
        }
    }

    /// Settles what the open fence holds once its content tells.
    fn tell_cards(&mut self, out: &mut String) {
        if self.unsure.is_none() {
            return;
        }
        let Some((_, _, body)) = &self.open else {
            return;
        };
        match is_cards(&format!("{body}{}", self.head)) {
            None => {}
            Some(true) => self.unsure = None,
            Some(false) => self.read_as_code(out),
        }
    }

    /// Shows the fence held back, which holds no cards.
    fn read_as_code(&mut self, out: &mut String) {
        let Some(opener) = self.unsure.take() else {
            return;
        };
        let (_, _, body) = self.open.take().unwrap_or_default();
        let held = opener + &body + &take(&mut self.head);
        self.line = Line::Start;
        self.ordinary = true;
        self.read(&held, out);
    }

    fn hand_on(&mut self, text: &str) -> String {
        let new = text.get(self.handed..).unwrap_or_default().to_string();
        self.handed = self.handed.max(text.len());
        new
    }

    /// Call once the reply has ended; `block` then holds the `a2ui` block, if there was one.
    pub fn finish(&mut self) -> String {
        let mut out = String::new();
        self.read_as_code(&mut out);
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
        self.seen.push_str(&out);
        let all = worded(&self.seen, self.names.as_ref());
        let rest = self.hand_on(all.trim_end());
        self.seen.clear();
        self.handed = 0;
        rest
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
        let closes = if *mark == BARE {
            line.trim().is_empty()
        } else {
            fence(&line).is_some_and(|(m, n, rest)| m == *mark && n >= *run && rest.is_empty())
        };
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
            Some((mark, run, info))
                if self.code.is_none() && (info == "a2ui" || !self.ordinary) =>
            {
                // The block takes its indentation with it.
                let keep = self.space.rfind('\n').map_or(0, |i| i + 1);
                let indent = self.space.split_off(keep);
                self.unsure = (info != "a2ui").then(|| indent + &self.head + "\n");
                self.open = Some((mark, run, String::new()));
                self.head.clear();
                self.line = Line::Block;
            }
            _ => {
                self.ordinary = false;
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
        if matches!(c, '{' | '[') {
            self.ordinary = false;
        }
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

#[cfg(test)]
mod id_tests {
    use super::{parse_full, without_ids, DisplayFilter};

    const SAID: &str = "You missed L01.Q01, L01.Q02 and L01.Q03 today.\n\
        See step L01.S09 (L01.S05) for the shapes, as in L01.\n\
        **L01.Q04** asks it. Keep `L01.Q01`, L01.py and the L2 norm.\n\
        ```\nid = L01.S09\n```\nDone with L02.";

    const SHOWN: &str = "You missed those checks today.\n\
        See that step for the shapes, as in L01.\n\
        **The check** asks it. Keep `L01.Q01`, L01.py and the L2 norm.\n\
        ```\nid = L01.S09\n```\nDone with L02.";

    /// The reply's text, the same however the reply is cut, and its block.
    fn shown(said: &str) -> (String, Option<String>) {
        let (whole, _, block) = parse_full(said);
        for size in 1..12 {
            let mut filter = DisplayFilter::default();
            let mut shown = String::new();
            let chars: Vec<char> = said.chars().collect();
            for chunk in chars.chunks(size) {
                shown.push_str(&filter.push(&chunk.iter().collect::<String>()));
                assert!(whole.starts_with(&shown), "{size}: {shown:?}");
            }
            shown.push_str(&filter.finish());
            assert_eq!(shown, whole, "{size}");
            assert_eq!(filter.block(), block.as_deref(), "{size}");
        }
        (whole, block)
    }

    #[test]
    fn bare_ids_are_not_shown_however_the_reply_is_cut() {
        assert_eq!(without_ids(SAID), SHOWN);
        assert_eq!(shown(SAID).0, SHOWN);
    }

    #[test]
    fn an_id_becomes_what_it_names() {
        for (said, expected) in [
            (
                "But I can attach L01.Q01 so you can take it properly.",
                "But I can attach the check so you can take it properly.",
            ),
            ("You met it in S03 and S04.", "You met it in those steps."),
            ("Look at L01.M3 again.", "Look at the figure again."),
            ("Open the L01.S03 step now.", "Open the step now."),
            ("Open the S03 stack.", "Open the step stack."),
            (
                "The rules are in S03/S04 here.",
                "The rules are in those steps here.",
            ),
            (
                "See **S03 (execution pipeline)** and S04 (four rules).",
                "See **the step (execution pipeline)** and the step (four rules).",
            ),
            (
                "Want to open step L01.S04 to see?",
                "Want to open that step to see?",
            ),
            ("Step L01.S04 shows it.", "That step shows it."),
            ("Open step **L01.S04** now.", "Open **that step** now."),
            (
                "Walk through the example (step L01.S04) to see.",
                "Walk through the example to see.",
            ),
            ("In L01.S03 step one.", "In that step one."),
            ("See S03/shapes.py and [S04].", "See S03/shapes.py and."),
            ("Try this L01.Q02.", "Try this check."),
            ("Q01: what is traced?", "what is traced?"),
            ("It holds. S04 shows why.", "It holds. That step shows why."),
            (
                "An H100, S3, GPT Q99 and Sam.",
                "An H100, S3, GPT Q99 and Sam.",
            ),
        ] {
            assert_eq!(shown(said).0, expected);
        }
    }

    #[test]
    fn cards_are_a_block_whatever_their_label() {
        let json = "{\"cards\": [{\"card\": \"StepLink\", \"segment_id\": \"L01.S03\"}]}";
        for label in ["a2ui", "json", ""] {
            let (text, block) = shown(&format!("Look here.\n\n```{label}\n{json}\n```"));
            assert_eq!(text, "Look here.", "{label}");
            assert_eq!(block.as_deref(), Some(format!("{json}\n").as_str()));
        }
        let (text, block) = shown(&format!("Look here.\n\n  {json}\n\nThen go on."));
        assert_eq!(text, "Look here.\n\n\n\nThen go on.");
        assert_eq!(block.as_deref(), Some(json));
    }

    #[test]
    fn other_code_is_still_shown() {
        for code in [
            "```json\n{\"lr\": 0.1}\n```",
            "```\n{\n```",
            "{\n  a set }",
            "  [a link](b) and [x]",
            "```\n```",
            "  ```\n  x = 1\n\n  ```",
            "```json\n[{\"a\": 1}]\n```\nThen:\n```\nx = f(1)\n```",
        ] {
            let said = format!("Like this:\n{code}\nDone.");
            let (text, block) = shown(&said);
            assert_eq!(text, said);
            assert_eq!(block, None);
        }
        assert_eq!(shown("So:\n```json\n{").0, "So:\n```json\n{");
    }
}
