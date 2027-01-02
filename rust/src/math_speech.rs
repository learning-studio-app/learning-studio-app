//! LaTeX said in words, for screen readers and read aloud (R33.1). English only.
//!
//! This module uses nothing of the app, so that it can move to the core as it is.

/// Braces and environments deeper than this are read as they are written.
const DEPTH: usize = 60;

/// `latex`, without delimiters, as it is said aloud.
pub fn math_to_speech(latex: &str) -> String {
    let mut parser = Parser {
        chars: latex.chars().collect(),
        at: 0,
        depth: 0,
        too_deep: false,
    };
    let mut nodes = Vec::new();
    loop {
        nodes.extend(parser.sequence());
        // A stray `}` or `\end` is passed over.
        if parser.at >= parser.chars.len() || parser.too_deep {
            break;
        }
        parser.stray();
    }
    if parser.too_deep {
        return latex.to_string();
    }
    // Lines broken outside an environment.
    let lines: Vec<String> = nodes
        .split(|n| matches!(n, Node::Break))
        .map(|line| say(line, false))
        .filter(|line| !line.is_empty())
        .collect();
    lines.join(". Then ")
}

/// `latex` on one line in Unicode, for a label: "J_ij = ∂f_i/∂x_j". `None` where it has
/// something a line of characters can't show, and it is better said in words.
pub fn math_to_label(latex: &str) -> Option<String> {
    let mut parser = Parser {
        chars: latex.chars().collect(),
        at: 0,
        depth: 0,
        too_deep: false,
    };
    let nodes = parser.sequence();
    if parser.too_deep || parser.at < parser.chars.len() {
        return None;
    }
    let out = line_of(&nodes)?;
    (!out.is_empty()).then_some(out)
}

/// The character of a command that stands for one.
fn command_char(name: &str) -> Option<&'static str> {
    Some(match name {
        "alpha" => "α",
        "beta" => "β",
        "gamma" => "γ",
        "delta" => "δ",
        "epsilon" | "varepsilon" => "ε",
        "zeta" => "ζ",
        "eta" => "η",
        "theta" | "vartheta" => "θ",
        "iota" => "ι",
        "kappa" => "κ",
        "lambda" => "λ",
        "mu" => "μ",
        "nu" => "ν",
        "xi" => "ξ",
        "omicron" => "ο",
        "pi" => "π",
        "rho" => "ρ",
        "sigma" => "σ",
        "tau" => "τ",
        "upsilon" => "υ",
        "phi" | "varphi" => "φ",
        "chi" => "χ",
        "psi" => "ψ",
        "omega" => "ω",
        "Gamma" => "Γ",
        "Delta" => "Δ",
        "Theta" => "Θ",
        "Lambda" => "Λ",
        "Xi" => "Ξ",
        "Pi" => "Π",
        "Sigma" => "Σ",
        "Phi" => "Φ",
        "Psi" => "Ψ",
        "Omega" => "Ω",
        "neq" | "ne" => "≠",
        "lt" => "<",
        "gt" => ">",
        "le" | "leq" => "≤",
        "ge" | "geq" => "≥",
        "ll" => "≪",
        "gg" => "≫",
        "approx" => "≈",
        "equiv" => "≡",
        "propto" => "∝",
        "sim" => "∼",
        "in" => "∈",
        "notin" => "∉",
        "subset" => "⊂",
        "subseteq" => "⊆",
        "cup" => "∪",
        "cap" => "∩",
        "to" | "rightarrow" => "→",
        "leftarrow" | "gets" => "←",
        "Rightarrow" | "implies" => "⇒",
        "mapsto" => "↦",
        "cdot" => "·",
        "times" => "×",
        "pm" => "±",
        "odot" => "⊙",
        "otimes" => "⊗",
        "oplus" => "⊕",
        "circ" => "∘",
        "ast" => "∗",
        "star" => "⋆",
        "mid" => "|",
        "forall" => "∀",
        "exists" => "∃",
        "infty" => "∞",
        "partial" => "∂",
        "nabla" => "∇",
        "ell" => "ℓ",
        "top" => "⊤",
        "prime" => "′",
        "ldots" | "cdots" | "dots" | "vdots" | "ddots" => "…",
        "sum" => "∑",
        "prod" => "∏",
        "int" => "∫",
        "langle" => "⟨",
        "rangle" => "⟩",
        "openbrace" => "{",
        "closebrace" => "}",
        _ => return None,
    })
}

/// A sign that stands between two things, with a space on each side.
fn between(c: &str) -> bool {
    matches!(
        c,
        "=" | "+"
            | "−"
            | "<"
            | ">"
            | "≠"
            | "≤"
            | "≥"
            | "≪"
            | "≫"
            | "≈"
            | "≡"
            | "∝"
            | "∼"
            | "∈"
            | "∉"
            | "⊂"
            | "⊆"
            | "∪"
            | "∩"
            | "→"
            | "←"
            | "⇒"
            | "↦"
            | "×"
            | "±"
            | "|"
    )
}

fn raised(text: &str) -> Option<String> {
    text.chars()
        .map(|c| {
            Some(match c {
                '0'..='9' => "⁰¹²³⁴⁵⁶⁷⁸⁹".chars().nth(c.to_digit(10)? as usize)?,
                '−' => '⁻',
                '+' => '⁺',
                'n' => 'ⁿ',
                'T' | '⊤' => 'ᵀ',
                '′' => '′',
                _ => return None,
            })
        })
        .collect()
}

fn lowered(text: &str) -> Option<String> {
    text.chars()
        .map(|c| "₀₁₂₃₄₅₆₇₈₉".chars().nth(c.to_digit(10)? as usize))
        .collect()
}

/// In brackets unless it is one word.
fn grouped(text: String) -> String {
    match text.chars().all(|c| c.is_alphanumeric() || c == '∂') {
        true => text,
        false => format!("({text})"),
    }
}

/// Whether a denominator holds together without brackets: one thing, or `∂x` and `dx`.
fn one_thing(nodes: &[Node]) -> bool {
    match nodes {
        [_] => true,
        [Node::Command(c), _] => c == "partial" || c == "nabla",
        [Node::Letter('d'), _] => true,
        _ => nodes.iter().all(|n| matches!(n, Node::Number(_))),
    }
}

fn line_of(nodes: &[Node]) -> Option<String> {
    let mut out = String::new();
    // Whether what was written last is something a sign can follow.
    let mut operand = false;
    for (i, node) in nodes.iter().enumerate() {
        let more = i + 1 < nodes.len();
        let (text, is_operand) = match node {
            Node::Number(n) => (n.clone(), true),
            Node::Letter(c) => (c.to_string(), true),
            Node::Symbol(c @ (',' | ';' | ':')) => {
                out.push(*c);
                if more {
                    out.push(' ');
                }
                operand = false;
                continue;
            }
            Node::Symbol(c) => {
                let c = if *c == '-' { '−' } else { *c };
                let text = c.to_string();
                let closes = matches!(c, ')' | ']' | '!' | '%' | '′');
                // A bar may open or close, and is written as it stands.
                if c != '|' && between(&text) {
                    (text, false)
                } else {
                    (text, closes)
                }
            }
            Node::Command(name) => {
                let c = command_char(name)?;
                let sign = between(c)
                    || matches!(
                        c,
                        "∂" | "∇" | "∑" | "∏" | "∫" | "·" | "∘" | "⊙" | "⊗" | "⊕" | "⟨"
                    );
                (c.to_string(), !sign)
            }
            Node::Group(inner) => (line_of(inner)?, true),
            Node::Text(t) => (t.clone(), true),
            Node::Function(name) => {
                let next = nodes.get(i + 1);
                let opens = matches!(next, Some(Node::Symbol('(' | '[')));
                let space = if more && !opens { " " } else { "" };
                (format!("{name}{space}"), false)
            }
            Node::Fraction(over, under) => {
                let top = line_of(over)?;
                let top = match top.contains([' ', '/']) {
                    true => format!("({top})"),
                    false => top,
                };
                let bottom = line_of(under)?;
                let bottom = match one_thing(under) && !bottom.contains([' ', '/']) {
                    true => bottom,
                    false => format!("({bottom})"),
                };
                (format!("{top}/{bottom}"), true)
            }
            Node::Root(None, inner) => (format!("√{}", grouped(line_of(inner)?)), true),
            Node::Root(Some(_), _) => return None,
            Node::Choose(n, k) => (format!("C({}, {})", line_of(n)?, line_of(k)?), true),
            Node::Blackboard(inner) => {
                let text = line_of(inner)?;
                let set = match text.as_str() {
                    "R" => "ℝ",
                    "E" => "𝔼",
                    "N" => "ℕ",
                    "Z" => "ℤ",
                    "Q" => "ℚ",
                    "C" => "ℂ",
                    "P" => "ℙ",
                    other => other,
                };
                (set.to_string(), true)
            }
            Node::Accent(kind, inner) => {
                let text = line_of(inner)?;
                if text.chars().count() != 1 {
                    return None;
                }
                let mark = match *kind {
                    "hat" => '\u{302}',
                    "bar" => '\u{304}',
                    "tilde" => '\u{303}',
                    "vector" => '\u{20d7}',
                    _ => '\u{307}',
                };
                (format!("{text}{mark}"), true)
            }
            Node::Script { base, sub, sup } => {
                let mut text = line_of(std::slice::from_ref(&**base))?;
                let text_end = text.trim_end().len();
                text.truncate(text_end);
                if let Some(sub) = sub {
                    let below = line_of(sub)?.replace(' ', "");
                    match lowered(&below) {
                        Some(low) => text.push_str(&low),
                        None => {
                            text.push('_');
                            text.push_str(&grouped(below));
                        }
                    }
                }
                if let Some(sup) = sup {
                    let above = line_of(sup)?.replace(' ', "");
                    match raised(&above) {
                        Some(high) => text.push_str(&high),
                        None if above == "∘" => text.push('°'),
                        None => {
                            text.push('^');
                            text.push_str(&grouped(above));
                        }
                    }
                }
                let big = matches!(&**base, Node::Command(c) if matches!(c.as_str(), "sum" | "prod" | "int"));
                let named = matches!(**base, Node::Function(_));
                if (big || named) && more {
                    text.push(' ');
                }
                (text, !(big || named))
            }
            Node::Environment(name, body) => (environment_line(name, body)?, true),
            Node::Break => {
                if !out.is_empty() && more {
                    out.push_str("; ");
                }
                operand = false;
                continue;
            }
            Node::Column => continue,
        };
        if between(&text) && text != "|" && operand && more {
            out.push(' ');
            out.push_str(&text);
            out.push(' ');
            operand = false;
            continue;
        }
        out.push_str(&text);
        operand = is_operand;
    }
    Some(out.trim().to_string())
}

/// A matrix as "[a b; c d]", aligned lines one after another; other environments in words.
fn environment_line(name: &str, body: &[Node]) -> Option<String> {
    let rows = body
        .split(|n| matches!(n, Node::Break))
        .filter(|row| !row.is_empty());
    let matrix = matches!(
        name,
        "matrix" | "pmatrix" | "bmatrix" | "Bmatrix" | "vmatrix" | "smallmatrix" | "array"
    );
    if matrix {
        let rows = rows
            .map(|row| {
                let cells = row.split(|n| matches!(n, Node::Column)).map(line_of);
                cells.collect::<Option<Vec<_>>>().map(|c| c.join(" "))
            })
            .collect::<Option<Vec<_>>>()?;
        return Some(format!("[{}]", rows.join("; ")));
    }
    if !matches!(
        name,
        "equation" | "align" | "aligned" | "gather" | "gathered" | "split"
    ) {
        return None;
    }
    let lines = rows.map(line_of).collect::<Option<Vec<_>>>()?;
    Some(lines.join("; "))
}

#[derive(Debug, Clone)]
enum Node {
    Number(String),
    Letter(char),
    /// A command with no argument of its own.
    Command(String),
    Symbol(char),
    Group(Vec<Node>),
    Fraction(Vec<Node>, Vec<Node>),
    Root(Option<Vec<Node>>, Vec<Node>),
    Choose(Vec<Node>, Vec<Node>),
    Blackboard(Vec<Node>),
    Accent(&'static str, Vec<Node>),
    Text(String),
    Function(String),
    Environment(String, Vec<Node>),
    Script {
        base: Box<Node>,
        sub: Option<Vec<Node>>,
        sup: Option<Vec<Node>>,
    },
    Break,
    Column,
}

struct Parser {
    chars: Vec<char>,
    at: usize,
    depth: usize,
    too_deep: bool,
}

impl Parser {
    fn peek(&self) -> Option<char> {
        self.chars.get(self.at).copied()
    }

    fn spaces(&mut self) {
        while self.peek().is_some_and(char::is_whitespace) {
            self.at += 1;
        }
    }

    /// The letters of the command at the cursor, which is on its backslash; else the one
    /// character after it.
    fn command_name(&mut self) -> String {
        self.at += 1;
        let mut name = String::new();
        while let Some(c) = self.peek().filter(char::is_ascii_alphabetic) {
            name.push(c);
            self.at += 1;
        }
        if name.is_empty() {
            if let Some(c) = self.peek() {
                name.push(c);
                self.at += 1;
            }
        }
        name
    }

    /// Whether `\end` is at the cursor.
    fn at_end(&self) -> bool {
        let rest = &self.chars[self.at..];
        rest.starts_with(&['\\', 'e', 'n', 'd'])
            && !rest.get(4).is_some_and(char::is_ascii_alphabetic)
    }

    fn stray(&mut self) {
        if self.at_end() {
            self.at += 4;
            self.raw_group();
        } else {
            self.at += 1;
        }
    }

    /// Nodes up to a `}`, an `\end` or the end.
    fn sequence(&mut self) -> Vec<Node> {
        let mut out: Vec<Node> = Vec::new();
        loop {
            self.spaces();
            match self.peek() {
                None | Some('}') => break,
                _ if self.at_end() || self.too_deep => break,
                Some(mark @ ('^' | '_' | '\'')) => {
                    self.at += 1;
                    let given = match mark {
                        '\'' => vec![Node::Command("prime".into())],
                        _ => self.argument(),
                    };
                    let base = out.pop().unwrap_or(Node::Group(Vec::new()));
                    let (base, mut sub, mut sup) = match base {
                        Node::Script { base, sub, sup } => (base, sub, sup),
                        other => (Box::new(other), None, None),
                    };
                    let slot = if mark == '_' { &mut sub } else { &mut sup };
                    slot.get_or_insert_with(Vec::new).extend(given);
                    out.push(Node::Script { base, sub, sup });
                }
                _ => {
                    if let Some(node) = self.node() {
                        out.push(node);
                    }
                }
            }
        }
        out
    }

    /// What `{ … }` at the cursor holds.
    fn braced(&mut self) -> Vec<Node> {
        self.depth += 1;
        if self.depth > DEPTH {
            self.too_deep = true;
            return Vec::new();
        }
        self.at += 1;
        let inner = self.sequence();
        if self.peek() == Some('}') {
            self.at += 1;
        }
        self.depth -= 1;
        inner
    }

    /// A braced group, or else one token.
    fn argument(&mut self) -> Vec<Node> {
        self.spaces();
        match self.peek() {
            None | Some('}') => Vec::new(),
            Some('{') => self.braced(),
            Some(c) if c.is_ascii_digit() => {
                self.at += 1;
                vec![Node::Number(c.to_string())]
            }
            _ => {
                self.depth += 1;
                if self.depth > DEPTH {
                    self.too_deep = true;
                    return Vec::new();
                }
                let node = self.node();
                self.depth -= 1;
                node.into_iter().collect()
            }
        }
    }

    /// The characters of a braced argument, as written.
    fn raw_group(&mut self) -> String {
        self.spaces();
        if self.peek() != Some('{') {
            return self.peek().map_or_else(String::new, |c| {
                self.at += 1;
                c.to_string()
            });
        }
        self.at += 1;
        let mut open = 1;
        let mut out = String::new();
        while let Some(c) = self.peek() {
            self.at += 1;
            match c {
                '\\' => {
                    if let Some(next) = self.peek() {
                        self.at += 1;
                        if !"{}$%&_#".contains(next) {
                            out.push(c);
                        }
                        out.push(next);
                    }
                    continue;
                }
                '{' => open += 1,
                '}' => {
                    open -= 1;
                    if open == 0 {
                        break;
                    }
                }
                _ => {}
            }
            if !matches!(c, '{' | '}' | '$') {
                out.push(if c == '~' { ' ' } else { c });
            }
        }
        out
    }

    fn node(&mut self) -> Option<Node> {
        let c = self.peek()?;
        if c == '{' {
            return Some(Node::Group(self.braced()));
        }
        if c.is_ascii_digit() {
            let mut number = String::new();
            while let Some(c) = self.peek() {
                let inside = c == '.'
                    && self
                        .chars
                        .get(self.at + 1)
                        .is_some_and(char::is_ascii_digit);
                if !c.is_ascii_digit() && !inside {
                    break;
                }
                number.push(c);
                self.at += 1;
            }
            return Some(Node::Number(number));
        }
        if c != '\\' {
            self.at += 1;
            return match c {
                '&' => Some(Node::Column),
                '~' => None,
                c if c.is_alphabetic() => Some(Node::Letter(c)),
                c => Some(Node::Symbol(c)),
            };
        }
        let name = self.command_name();
        Some(match name.as_str() {
            "\\" => {
                // The space a line break may ask for.
                if self.peek() == Some('[') {
                    while self.peek().is_some_and(|c| c != ']') {
                        self.at += 1;
                    }
                    self.at += 1;
                }
                Node::Break
            }
            "," | ";" | "!" | ":" | " " | ">" | "quad" | "qquad" | "left" | "right" | "big"
            | "Big" | "bigg" | "Bigg" | "bigl" | "bigr" | "Bigl" | "Bigr" | "limits"
            | "nolimits" | "displaystyle" | "textstyle" | "nonumber" | "notag" => {
                // `\left.` is no delimiter at all.
                if matches!(name.as_str(), "left" | "right") && self.peek() == Some('.') {
                    self.at += 1;
                }
                return None;
            }
            "{" => Node::Command("openbrace".into()),
            "}" => Node::Command("closebrace".into()),
            "|" | "Vert" | "lVert" | "rVert" => Node::Symbol('‖'),
            "vert" | "lvert" | "rvert" => Node::Symbol('|'),
            "$" | "%" | "#" | "&" | "_" => Node::Symbol(name.chars().next()?),
            "frac" | "dfrac" | "tfrac" => {
                let over = self.argument();
                Node::Fraction(over, self.argument())
            }
            "binom" | "dbinom" | "tbinom" => {
                let n = self.argument();
                Node::Choose(n, self.argument())
            }
            "sqrt" => {
                self.spaces();
                let mut index = None;
                if self.peek() == Some('[') {
                    let from = self.at + 1;
                    while self.peek().is_some_and(|c| c != ']') {
                        self.at += 1;
                    }
                    let inner: String = self.chars[from..self.at].iter().collect();
                    self.at = (self.at + 1).min(self.chars.len());
                    index = Some(vec![Node::Text(math_to_speech(&inner))]);
                }
                Node::Root(index, self.argument())
            }
            "mathbb" => Node::Blackboard(self.argument()),
            "mathbf" | "mathcal" | "mathrm" | "mathit" | "mathsf" | "mathtt" | "mathfrak"
            | "boldsymbol" | "bm" | "pmb" => Node::Group(self.argument()),
            "text" | "textrm" | "textbf" | "textit" | "texttt" | "textsf" | "mbox" => {
                Node::Text(self.raw_group())
            }
            "hat" | "widehat" => Node::Accent("hat", self.argument()),
            "bar" | "overline" => Node::Accent("bar", self.argument()),
            "tilde" | "widetilde" => Node::Accent("tilde", self.argument()),
            "vec" => Node::Accent("vector", self.argument()),
            "dot" => Node::Accent("dot", self.argument()),
            "operatorname" => {
                if self.peek() == Some('*') {
                    self.at += 1;
                }
                Node::Function(self.raw_group().split_whitespace().collect())
            }
            "begin" => {
                let env = self.raw_group();
                let env = env.trim_end_matches('*').to_string();
                // An array's columns are not read.
                if env == "array" {
                    self.raw_group();
                }
                self.depth += 1;
                if self.depth > DEPTH {
                    self.too_deep = true;
                    return None;
                }
                let mut body = self.sequence();
                while self.peek() == Some('}') {
                    self.at += 1;
                    body.extend(self.sequence());
                }
                self.depth -= 1;
                if self.at_end() {
                    self.at += 4;
                    self.raw_group();
                }
                Node::Environment(env, body)
            }
            "log" | "ln" | "exp" | "sin" | "cos" | "tan" | "sinh" | "cosh" | "tanh" | "max"
            | "min" | "arg" | "det" | "sup" | "inf" => Node::Function(name),
            _ => Node::Command(name),
        })
    }
}

const GREEK: [&str; 24] = [
    "alpha", "beta", "gamma", "delta", "epsilon", "zeta", "eta", "theta", "iota", "kappa",
    "lambda", "mu", "nu", "xi", "omicron", "pi", "rho", "sigma", "tau", "upsilon", "phi", "chi",
    "psi", "omega",
];

/// The words of a command that takes no argument; `None` for one read by its name.
fn command_words(name: &str) -> Option<&'static str> {
    Some(match name {
        "neq" | "ne" => "is not equal to",
        "lt" => "is less than",
        "gt" => "is greater than",
        "le" | "leq" => "is less than or equal to",
        "ge" | "geq" => "is greater than or equal to",
        "approx" => "is approximately",
        "equiv" => "is defined as",
        "propto" => "is proportional to",
        "sim" => "is distributed as",
        "in" => "in",
        "notin" => "not in",
        "to" | "rightarrow" => "goes to",
        "Rightarrow" | "implies" => "implies",
        "mapsto" => "maps to",
        "cdot" | "times" => "times",
        "pm" => "plus or minus",
        "mid" => "given",
        "forall" => "for all",
        "exists" => "there exists",
        "infty" => "infinity",
        "partial" => "partial",
        "nabla" => "the gradient of",
        "ldots" | "cdots" | "dots" | "vdots" | "ddots" => "and so on",
        "varepsilon" => "epsilon",
        "vartheta" => "theta",
        "varphi" => "phi",
        "openbrace" => "open brace",
        "closebrace" => "close brace",
        _ => return None,
    })
}

fn symbol_words(c: char) -> Option<&'static str> {
    Some(match c {
        '=' => "equals",
        '<' => "is less than",
        '>' => "is greater than",
        '+' => "plus",
        '-' | '−' => "minus",
        '/' => "over",
        '*' => "star",
        '!' => "factorial",
        '|' => "given",
        '‖' => "norm bar",
        '%' => "percent",
        '$' => "dollars",
        '#' => "number",
        '&' => "and",
        _ => return None,
    })
}

/// The character a node is or is built on.
fn symbol_of(node: &Node) -> Option<char> {
    match node {
        Node::Symbol(c) => Some(*c),
        Node::Script { base, .. } => symbol_of(base),
        _ => None,
    }
}

/// Where the bracket opened at `from` closes.
fn closing(nodes: &[Node], from: usize, open: char, close: char) -> Option<usize> {
    let mut depth = 0;
    for (i, node) in nodes.iter().enumerate().skip(from) {
        match symbol_of(node) {
            Some(c) if c == open => depth += 1,
            Some(c) if c == close => {
                depth -= 1;
                if depth == 0 {
                    return Some(i);
                }
            }
            _ => {}
        }
    }
    None
}

/// The other bar of a pair, not past the end of the brackets the first one is in.
fn other_bar(nodes: &[Node], from: usize, bar: char) -> Option<usize> {
    let mut depth = 0;
    for (i, node) in nodes.iter().enumerate().skip(from + 1) {
        match symbol_of(node) {
            Some(c) if c == bar && depth == 0 => return (i > from + 1).then_some(i),
            Some('(' | '[') => depth += 1,
            Some(')' | ']') if depth == 0 => return None,
            Some(')' | ']') => depth -= 1,
            _ => {}
        }
    }
    None
}

fn punctuation(node: &Node) -> bool {
    matches!(node, Node::Symbol(',' | '.' | ';' | ':') | Node::Column)
}

/// `nodes` in words. `more` says that the formula goes on after them.
fn say(nodes: &[Node], more: bool) -> String {
    let mut words: Vec<String> = Vec::new();
    let mut at = 0;
    while at < nodes.len() {
        let node = &nodes[at];
        let followed = more || nodes[at + 1..].iter().any(|n| !punctuation(n));
        match node {
            Node::Symbol(c @ (',' | ';' | ':')) => {
                if followed {
                    match words.last_mut() {
                        Some(last) => last.push(*c),
                        None => words.push(c.to_string()),
                    }
                }
            }
            Node::Symbol('.') | Node::Column => {}
            Node::Symbol('(') => match closing(nodes, at, '(', ')') {
                Some(end) => {
                    let after = more || nodes[end + 1..].iter().any(|n| !punctuation(n));
                    let scripted = matches!(nodes[end], Node::Script { .. });
                    let inner = say(&nodes[at + 1..end], false);
                    if after || scripted {
                        words.push(format!("open bracket {inner} close bracket"));
                    } else {
                        words.push(inner);
                    }
                    words.extend(scripts_of(&nodes[end]));
                    at = end;
                }
                None => words.push("open bracket".into()),
            },
            Node::Symbol(')') => words.push("close bracket".into()),
            Node::Symbol('[' | ']') => {}
            Node::Script { base, .. } if matches!(**base, Node::Symbol('[' | ']' | ')')) => {
                words.extend(scripts_of(node));
            }
            Node::Symbol(bar @ ('|' | '‖')) => match other_bar(nodes, at, *bar) {
                Some(end) => {
                    let what = if *bar == '|' {
                        "the absolute value of"
                    } else {
                        "the norm of"
                    };
                    words.push(format!("{what} {}", say(&nodes[at + 1..end], false)));
                    words.extend(scripts_of(&nodes[end]));
                    at = end;
                }
                None => words.extend(symbol_words(*bar).map(str::to_string)),
            },
            _ => {
                let (said, used) = say_one(&nodes[at..], more);
                words.push(said);
                at += used - 1;
            }
        }
        at += 1;
    }
    words.retain(|w| !w.is_empty());
    words.join(" ")
}

/// The words for the sub- and superscript of `node`, if it has any.
fn scripts_of(node: &Node) -> Vec<String> {
    let Node::Script { sub, sup, .. } = node else {
        return Vec::new();
    };
    let mut out = Vec::new();
    if let Some(sub) = sub {
        out.push(format!("sub {}", say(sub, false)));
    }
    if let Some(sup) = sup {
        out.push(power(sup));
    }
    out
}

fn single(nodes: &[Node]) -> Option<&Node> {
    match nodes {
        [Node::Group(inner)] => single(inner),
        [node] => Some(node),
        _ => None,
    }
}

fn power(sup: &[Node]) -> String {
    match single(sup) {
        Some(Node::Number(n)) if n == "2" => "squared".into(),
        Some(Node::Number(n)) if n == "3" => "cubed".into(),
        Some(Node::Letter('T')) => "transpose".into(),
        Some(Node::Command(name)) if name == "top" => "transpose".into(),
        Some(Node::Command(name)) if name == "prime" => "prime".into(),
        Some(Node::Command(name)) if name == "circ" => "degrees".into(),
        _ => format!("to the power {}", say(sup, false)),
    }
}

/// A single symbol or number, which a fraction says without "the fraction".
fn plain(nodes: &[Node]) -> bool {
    match single(nodes) {
        Some(Node::Number(_) | Node::Letter(_)) => true,
        Some(Node::Command(name)) => {
            name == "infty" || GREEK.contains(&name.to_lowercase().as_str())
        }
        _ => false,
    }
}

/// `\frac{∂A}{∂B}` or `\frac{dA}{dB}`.
fn derivative(over: &[Node], under: &[Node]) -> Option<String> {
    let partial = |n: &Node| matches!(n, Node::Command(c) if c == "partial");
    let d = |n: &Node| matches!(n, Node::Letter('d'));
    let (top, bottom) = (over.first()?, under.first()?);
    let what = if partial(top) && partial(bottom) {
        "the partial derivative"
    } else if d(top) && d(bottom) {
        "the derivative"
    } else {
        return None;
    };
    if under.len() < 2 {
        return None;
    }
    let of = say(&over[1..], false);
    let of = if of.is_empty() {
        of
    } else {
        format!(" of {of}")
    };
    Some(format!(
        "{what}{of} with respect to {}",
        say(&under[1..], false)
    ))
}

/// A sum, product, integral or the like, with what is under and over it.
fn big(name: &str, sub: Option<&[Node]>, sup: Option<&[Node]>, followed: bool) -> String {
    let (said, ranged) = match name {
        "sum" => ("the sum", true),
        "prod" => ("the product", true),
        "int" => ("the integral", true),
        "lim" => ("the limit", false),
        other => (other, false),
    };
    let mut out = said.to_string();
    if name == "lim" {
        if let Some(sub) = sub {
            out.push_str(&format!(" as {}", say(sub, false)));
        }
    } else {
        match (sub, sup) {
            (Some(from), Some(to)) => {
                out.push_str(&format!(" from {} to {}", say(from, false), say(to, false)));
            }
            (Some(over), None) => out.push_str(&format!(" over {}", say(over, false))),
            (None, Some(to)) => out.push_str(&format!(" up to {}", say(to, false))),
            (None, None) => {}
        }
    }
    let takes = ranged || name == "lim" || sub.is_some();
    if takes && followed {
        out.push_str(" of");
    }
    out
}

/// The words of the node at the start of `nodes`, and how many nodes they took.
fn say_one(nodes: &[Node], more: bool) -> (String, usize) {
    let followed = more || nodes[1..].iter().any(|n| !punctuation(n));
    let (base, sub, sup) = match &nodes[0] {
        Node::Script { base, sub, sup } => (&**base, sub.as_deref(), sup.as_deref()),
        node => (node, None, None),
    };
    // Operators with limits.
    let operator = match base {
        Node::Command(name) if matches!(name.as_str(), "sum" | "prod" | "int" | "lim") => {
            Some(name.as_str())
        }
        Node::Function(name) if sub.is_some() && !matches!(name.as_str(), "log") => {
            Some(name.as_str())
        }
        _ => None,
    };
    if let Some(name) = operator {
        return (big(name, sub, sup, followed), 1);
    }

    let mut used = 1;
    let mut said = match base {
        Node::Number(n) => n.clone(),
        Node::Letter(c) => c.to_string(),
        Node::Text(text) => text.split_whitespace().collect::<Vec<_>>().join(" "),
        Node::Symbol(c) => symbol_words(*c).map_or_else(|| c.to_string(), str::to_string),
        Node::Command(name) => match command_words(name) {
            Some(words) => words.to_string(),
            None => {
                let lower = name.to_lowercase();
                let capital = name.starts_with(|c: char| c.is_ascii_uppercase());
                if capital && GREEK.contains(&lower.as_str()) {
                    format!("capital {lower}")
                } else {
                    name.clone()
                }
            }
        },
        Node::Group(inner) => say(inner, followed || sub.is_some() || sup.is_some()),
        Node::Fraction(over, under) => derivative(over, under).unwrap_or_else(|| {
            let (a, b) = (say(over, false), say(under, false));
            if plain(over) && plain(under) {
                format!("{a} over {b}")
            } else {
                format!("the fraction {a} over {b} end fraction")
            }
        }),
        Node::Root(index, inner) => {
            let of = say(inner, false);
            match index {
                None => format!("the square root of {of}"),
                Some(index) => {
                    let n = say(index, false);
                    let nth = match n.as_str() {
                        "2" => "square".to_string(),
                        "3" => "cube".to_string(),
                        _ => format!("{n}-th"),
                    };
                    format!("the {nth} root of {of}")
                }
            }
        }
        Node::Choose(n, k) => format!("{} choose {}", say(n, false), say(k, false)),
        Node::Blackboard(inner) => match single(inner) {
            Some(Node::Letter('R')) => "the real numbers".into(),
            Some(Node::Letter('N')) => "the natural numbers".into(),
            Some(Node::Letter('Z')) => "the integers".into(),
            Some(Node::Letter('E')) => {
                let mut out = "the expected value".to_string();
                if let Some(sub) = sub {
                    out.push_str(&format!(" over {}", say(sub, false)));
                }
                if followed {
                    out.push_str(" of");
                }
                let sup = sup.map(power).unwrap_or_default();
                return (format!("{out} {sup}").trim_end().to_string(), 1);
            }
            _ => say(inner, followed),
        },
        Node::Accent(accent, inner) => {
            let what = say(inner, false);
            if *accent == "vector" {
                format!("vector {what}")
            } else {
                format!("{what} {accent}")
            }
        }
        Node::Function(name) => name.clone(),
        Node::Environment(env, body) => environment(env, body),
        Node::Break => String::new(),
        Node::Column | Node::Script { .. } => say(std::slice::from_ref(base), followed),
    };
    for (given, is_sub) in [(sub, true), (sup, false)] {
        let Some(given) = given else {
            continue;
        };
        let words = if is_sub {
            format!("sub {}", say(given, false))
        } else {
            power(given)
        };
        if !said.is_empty() {
            said.push(' ');
        }
        said.push_str(&words);
    }
    // A named function says "of" for its bracket.
    if matches!(base, Node::Function(_)) {
        if let Some(Node::Symbol(open @ ('(' | '['))) = nodes.get(1) {
            let close = if *open == '(' { ')' } else { ']' };
            if let Some(end) = closing(nodes, 1, *open, close) {
                said.push_str(&format!(" of {}", say(&nodes[2..end], false)));
                for words in scripts_of(&nodes[end]) {
                    said.push(' ');
                    said.push_str(&words);
                }
                used = end + 1;
            }
        }
    }
    (said, used)
}

fn environment(env: &str, body: &[Node]) -> String {
    let rows: Vec<&[Node]> = body
        .split(|n| matches!(n, Node::Break))
        .filter(|row| !row.is_empty())
        .collect();
    let cells = |row: &[Node]| -> Vec<String> {
        row.split(|n| matches!(n, Node::Column))
            .map(|cell| say(cell, false))
            .collect()
    };
    if env.ends_with("matrix") || env == "array" {
        let table: Vec<Vec<String>> = rows.iter().map(|r| cells(r)).collect();
        let columns = table.iter().map(Vec::len).max().unwrap_or(0);
        let mut out = format!("a {} by {columns} matrix.", table.len());
        for (i, row) in table.iter().enumerate() {
            out.push_str(&format!(" Row {}: {}.", i + 1, row.join(", ")));
        }
        return out;
    }
    if env == "cases" {
        let count = rows.len();
        let plural = if count == 1 { "case" } else { "cases" };
        let mut out = format!("one of {count} {plural}.");
        for row in rows {
            let mut parts = cells(row).into_iter();
            let value = parts.next().unwrap_or_default();
            let value = value.trim_end_matches(',');
            let when = parts.collect::<Vec<_>>().join(" ");
            let first = when.split_whitespace().next().unwrap_or_default();
            let first = first.trim_end_matches(',').to_lowercase();
            let joined = match first.as_str() {
                "" => value.to_string(),
                "if" | "otherwise" | "else" | "when" | "for" => format!("{value} {when}"),
                _ => format!("{value} if {when}"),
            };
            out.push_str(&format!(" {joined}."));
        }
        return out;
    }
    let lines: Vec<String> = rows
        .iter()
        .map(|row| {
            let whole: Vec<Node> = row
                .iter()
                .filter(|n| !matches!(n, Node::Column))
                .cloned()
                .collect();
            say(&whole, false)
        })
        .filter(|line| !line.is_empty())
        .collect();
    lines.join(". Then ")
}

#[cfg(test)]
mod tests {
    use super::math_to_speech;

    #[test]
    fn the_spec_strings_are_said_exactly() {
        for (latex, said) in [
            ("x^2", "x squared"),
            ("x^3", "x cubed"),
            ("x^{n+1}", "x to the power n plus 1"),
            ("x^T", "x transpose"),
            ("x^\\top", "x transpose"),
            ("x_i", "x sub i"),
            ("x_i^2", "x sub i squared"),
            ("\\frac{a}{b}", "a over b"),
            ("\\frac{a+b}{c}", "the fraction a plus b over c end fraction"),
            (
                "\\frac{\\partial L}{\\partial w}",
                "the partial derivative of L with respect to w",
            ),
            ("\\frac{dA}{dB}", "the derivative of A with respect to B"),
            ("\\binom{n}{k}", "n choose k"),
            (
                "\\sum_{i=1}^{n} x_i",
                "the sum from i equals 1 to n of x sub i",
            ),
            ("\\sum_{i} x_i", "the sum over i of x sub i"),
            ("\\prod_{i=1}^{n} p_i", "the product from i equals 1 to n of p sub i"),
            ("\\int_a^b f", "the integral from a to b of f"),
            ("\\lim_{x \\to 0} f", "the limit as x goes to 0 of f"),
            ("\\sqrt{x}", "the square root of x"),
            ("\\sqrt[n]{x}", "the n-th root of x"),
            ("\\mathbb{E}[x]", "the expected value of x"),
            ("\\mathbb{R}", "the real numbers"),
            (
                "\\hat{y} = \\operatorname{softmax}(z)",
                "y hat equals softmax of z",
            ),
            (
                "\\alpha \\le \\Delta",
                "alpha is less than or equal to capital delta",
            ),
            ("\\foo{x}", "foo x"),
            (
                "\\begin{pmatrix} a & b \\\\ c & d \\end{pmatrix}",
                "a 2 by 2 matrix. Row 1: a, b. Row 2: c, d.",
            ),
            ("\\log(x) + 1", "log of x plus 1"),
            ("f(x)", "f x"),
            ("(a+b) c", "open bracket a plus b close bracket c"),
            ("(a+b)^2", "open bracket a plus b close bracket squared"),
            ("|x|", "the absolute value of x"),
            ("\\|x\\|_2", "the norm of x sub 2"),
            ("p(y \\mid x)", "p y given x"),
            ("p(y|x)", "p y given x"),
            ("\\bar{x} + \\tilde{x} + \\vec{x} + \\dot{x}", "x bar plus x tilde plus vector x plus x dot"),
            ("\\mathbf{W} \\cdot x, \\ldots", "W times x, and so on"),
            (
                "\\begin{cases} 1 & x > 0 \\\\ 0 & \\text{otherwise} \\end{cases}",
                "one of 2 cases. 1 if x is greater than 0. 0 otherwise.",
            ),
            (
                "\\begin{aligned} a &= b \\\\ c &= d \\end{aligned}",
                "a equals b. Then c equals d",
            ),
            ("\\frac{1}{\\sqrt{d_k}}", "the fraction 1 over the square root of d sub k end fraction"),
            ("x \\neq y \\approx z \\equiv w \\propto v \\sim u", "x is not equal to y is approximately z is defined as w is proportional to v is distributed as u"),
            ("\\forall x \\in S \\exists y \\notin T \\Rightarrow x \\mapsto y \\pm \\infty", "for all x in S there exists y not in T implies x maps to y plus or minus infinity"),
            ("\\nabla L", "the gradient of L"),
            ("\\left( x \\right)", "x"),
        ] {
            assert_eq!(math_to_speech(latex), said, "{latex}");
        }
    }

    #[test]
    fn nothing_makes_it_fail() {
        for odd in [
            "",
            "{",
            "}",
            "^",
            "_",
            "\\",
            "\\frac",
            "\\sqrt[",
            "\\end{x}",
            "\\begin{pmatrix}",
            "a}b",
            "\\left.",
            "||",
        ] {
            math_to_speech(odd);
        }
        let deep = "{".repeat(1_900);
        assert_eq!(math_to_speech(&deep), deep);
        let frac = "\\frac".repeat(400);
        math_to_speech(&frac);
        let envs = "\\begin{a}".repeat(200);
        math_to_speech(&envs);
        math_to_speech(&"\\sqrt[".repeat(300));
    }
}
