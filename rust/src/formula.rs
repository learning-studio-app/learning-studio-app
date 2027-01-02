//! The small language of a plotted line (R33.2, R33.4): numbers, `x`, named parameters,
//! `+ - * / ^`, brackets and a dozen functions. It is parsed into a flat program with limits
//! on length and nesting; running it allocates nothing and takes as long as the program is,
//! so a demo can run it again for every frame.

/// The longest formula read, in characters.
pub const MAX_SOURCE: usize = 200;
/// The deepest nesting of brackets, functions, signs and powers.
pub const MAX_DEPTH: usize = 32;
/// The most numbers, names and operations in one formula.
const MAX_OPS: usize = 128;
pub const MAX_PARAMS: usize = 8;
/// The most interval evaluations spent looking for a pole.
const POLE_BUDGET: u32 = 20_000;
const POLE_DEPTH: u32 = 40;

const FUNCTIONS: [(&str, Op); 12] = [
    ("sin", Op::Sin),
    ("cos", Op::Cos),
    ("tan", Op::Tan),
    ("exp", Op::Exp),
    ("log", Op::Log),
    ("sqrt", Op::Sqrt),
    ("abs", Op::Abs),
    ("tanh", Op::Tanh),
    ("sigmoid", Op::Sigmoid),
    ("relu", Op::Relu),
    ("min", Op::Min),
    ("max", Op::Max),
];

#[derive(Debug, Clone, Copy, PartialEq)]
enum Op {
    Const(f64),
    X,
    Param(u8),
    Neg,
    Add,
    Sub,
    Mul,
    Div,
    Pow,
    Sin,
    Cos,
    Tan,
    Exp,
    Log,
    Sqrt,
    Abs,
    Tanh,
    Sigmoid,
    Relu,
    Min,
    Max,
}

impl Op {
    fn takes(self) -> usize {
        use Op::*;
        match self {
            Const(_) | X | Param(_) => 0,
            Add | Sub | Mul | Div | Pow | Min | Max => 2,
            _ => 1,
        }
    }
}

#[derive(Debug, Clone)]
pub struct Formula {
    ops: Vec<Op>,
}

/// A name a formula may use beside `x`.
pub fn is_param_name(name: &str) -> bool {
    (1..=16).contains(&name.len())
        && name != "x"
        && FUNCTIONS.iter().all(|(f, _)| *f != name)
        && name.bytes().next().is_some_and(|b| b.is_ascii_lowercase())
        && name
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_')
}

struct Parser<'a> {
    rest: &'a str,
    params: &'a [&'a str],
    ops: Vec<Op>,
    depth: usize,
}

impl<'a> Parser<'a> {
    fn peek(&mut self) -> Option<char> {
        self.rest = self.rest.trim_start();
        self.rest.chars().next()
    }

    /// Takes `c` if it is next; `−`, `×` and `·` count as `-` and `*`.
    fn eat(&mut self, c: char) -> bool {
        let next = self.peek();
        let is = next.is_some_and(|n| {
            n == c || (c == '-' && n == '\u{2212}') || (c == '*' && matches!(n, '×' | '·'))
        });
        if is {
            self.rest = &self.rest[next.map_or(0, char::len_utf8)..];
        }
        is
    }

    fn push(&mut self, op: Op) -> Option<()> {
        self.ops.push(op);
        (self.ops.len() <= MAX_OPS).then_some(())
    }

    fn deeper<T>(&mut self, inner: impl FnOnce(&mut Self) -> Option<T>) -> Option<T> {
        self.depth += 1;
        if self.depth > MAX_DEPTH {
            return None;
        }
        let out = inner(self);
        self.depth -= 1;
        out
    }

    fn sum(&mut self) -> Option<()> {
        self.product()?;
        loop {
            let op = if self.eat('+') {
                Op::Add
            } else if self.eat('-') {
                Op::Sub
            } else {
                return Some(());
            };
            self.product()?;
            self.push(op)?;
        }
    }

    fn product(&mut self) -> Option<()> {
        self.signed()?;
        loop {
            let op = if self.eat('*') {
                Op::Mul
            } else if self.eat('/') {
                Op::Div
            } else {
                return Some(());
            };
            self.signed()?;
            self.push(op)?;
        }
    }

    /// A sign binds looser than a power: `-x^2` is `-(x^2)`.
    fn signed(&mut self) -> Option<()> {
        if self.eat('-') {
            self.deeper(Self::signed)?;
            return self.push(Op::Neg);
        }
        if self.eat('+') {
            return self.deeper(Self::signed);
        }
        self.atom()?;
        if self.eat('^') {
            self.deeper(Self::signed)?;
            self.push(Op::Pow)?;
        }
        Some(())
    }

    fn closed(&mut self) -> Option<()> {
        self.deeper(Self::sum)?;
        self.eat(')').then_some(())
    }

    fn atom(&mut self) -> Option<()> {
        let next = self.peek()?;
        if self.eat('(') {
            return self.closed();
        }
        if next.is_ascii_digit() || next == '.' {
            return self.number();
        }
        let end = self
            .rest
            .find(|c: char| !(c.is_ascii_alphanumeric() || c == '_'))
            .unwrap_or(self.rest.len());
        let (name, rest) = self.rest.split_at(end);
        self.rest = rest;
        if name == "x" {
            return self.push(Op::X);
        }
        if let Some(i) = self.params.iter().position(|p| *p == name) {
            return self.push(Op::Param(i as u8));
        }
        let op = FUNCTIONS.iter().find(|(f, _)| *f == name)?.1;
        if !self.eat('(') {
            return None;
        }
        self.deeper(|p| {
            p.sum()?;
            if op.takes() == 2 {
                if !p.eat(',') {
                    return None;
                }
                p.sum()?;
            }
            p.eat(')').then_some(())
        })?;
        self.push(op)
    }

    fn number(&mut self) -> Option<()> {
        let bytes = self.rest.as_bytes();
        let digits = |mut at: usize| {
            while bytes.get(at).is_some_and(u8::is_ascii_digit) {
                at += 1;
            }
            at
        };
        let mut end = digits(0);
        if bytes.get(end) == Some(&b'.') {
            end = digits(end + 1);
        }
        if matches!(bytes.get(end), Some(b'e' | b'E')) {
            let sign = usize::from(matches!(bytes.get(end + 1), Some(b'+' | b'-')));
            let after = digits(end + 1 + sign);
            if after > end + 1 + sign {
                end = after;
            }
        }
        let (number, rest) = self.rest.split_at(end);
        self.rest = rest;
        let value: f64 = number.parse().ok()?;
        if !value.is_finite() {
            return None;
        }
        self.push(Op::Const(value))
    }
}

impl Formula {
    /// `None` for anything outside the language or over its limits.
    pub fn parse(source: &str, params: &[&str]) -> Option<Formula> {
        if source.chars().count() > MAX_SOURCE
            || params.len() > MAX_PARAMS
            || !params.iter().all(|p| is_param_name(p))
        {
            return None;
        }
        let mut parser = Parser {
            rest: source,
            params,
            ops: Vec::new(),
            depth: 0,
        };
        parser.sum()?;
        parser
            .peek()
            .is_none()
            .then_some(Formula { ops: parser.ops })
    }

    pub fn uses_x(&self) -> bool {
        self.ops.contains(&Op::X)
    }

    /// Whether the parameter named `i`th is in the formula.
    pub fn uses_param(&self, i: usize) -> bool {
        self.ops.contains(&Op::Param(i as u8))
    }

    /// The value at `x`; `values` are the parameters', in the order they were named.
    pub fn eval(&self, x: f64, values: &[f64]) -> f64 {
        let mut stack = [0.0f64; MAX_OPS];
        let mut top = 0;
        for &op in &self.ops {
            let takes = op.takes();
            let a = if takes > 0 { stack[top - takes] } else { 0.0 };
            let b = if takes == 2 { stack[top - 1] } else { 0.0 };
            top -= takes;
            stack[top] = match op {
                Op::Const(c) => c,
                Op::X => x,
                Op::Param(i) => values.get(usize::from(i)).copied().unwrap_or(f64::NAN),
                Op::Neg => -a,
                Op::Add => a + b,
                Op::Sub => a - b,
                Op::Mul => a * b,
                Op::Div => a / b,
                Op::Pow => a.powf(b),
                // `min` and `max` keep a NaN, which `f64`'s own drop.
                Op::Min | Op::Max if a.is_nan() || b.is_nan() => f64::NAN,
                Op::Min => a.min(b),
                Op::Max => a.max(b),
                _ => one(op, a),
            };
            top += 1;
        }
        stack[0]
    }

    /// `count` values from `from` to `to`, evenly spaced. `None` when any is not finite, or
    /// when the line has a pole between two of them, such as `1/x` across 0.
    pub fn sample(&self, from: f64, to: f64, count: usize, values: &[f64]) -> Option<Vec<f64>> {
        self.sample_within(from, to, count, values, POLE_BUDGET)
    }

    /// `sample` with this much looking for poles; a line that needs more is not given.
    pub(crate) fn sample_within(
        &self,
        from: f64,
        to: f64,
        count: usize,
        values: &[f64],
        mut budget: u32,
    ) -> Option<Vec<f64>> {
        if !(from.is_finite() && to.is_finite() && from < to && (2..=1_000).contains(&count)) {
            return None;
        }
        let step = (to - from) / (count - 1) as f64;
        let at = |i: usize| {
            if i == count - 1 {
                to
            } else {
                from + step * i as f64
            }
        };
        let mut out = Vec::with_capacity(count);
        for i in 0..count {
            let y = self.eval(at(i), values);
            if !y.is_finite() {
                return None;
            }
            out.push(y);
        }
        for i in 1..count {
            if self.pole(at(i - 1), at(i), values, POLE_DEPTH, &mut budget) {
                return None;
            }
        }
        Some(out)
    }

    /// Whether the line grows without end somewhere in `from..=to`. Bounds over an interval
    /// can be too wide, so a suspect one is halved until it is clear or too small to be.
    fn pole(&self, from: f64, to: f64, values: &[f64], depth: u32, budget: &mut u32) -> bool {
        if *budget == 0 {
            return true;
        }
        *budget -= 1;
        if !self.may_have_pole(Range(from, to), values) {
            return false;
        }
        let middle = from + (to - from) / 2.0;
        if depth == 0 || middle <= from || middle >= to {
            return true;
        }
        self.pole(from, middle, values, depth - 1, budget)
            || self.pole(middle, to, values, depth - 1, budget)
    }

    fn may_have_pole(&self, x: Range, values: &[f64]) -> bool {
        let mut stack = [Range(0.0, 0.0); MAX_OPS];
        let mut top = 0;
        let mut pole = false;
        for &op in &self.ops {
            let takes = op.takes();
            let a = if takes > 0 {
                stack[top - takes]
            } else {
                Range(0.0, 0.0)
            };
            let b = if takes == 2 {
                stack[top - 1]
            } else {
                Range(0.0, 0.0)
            };
            top -= takes;
            stack[top] = match op {
                Op::Const(c) => Range(c, c),
                Op::X => x,
                Op::Param(i) => {
                    let v = values.get(usize::from(i)).copied().unwrap_or(f64::NAN);
                    Range(v, v)
                }
                Op::Neg => Range(-a.1, -a.0),
                Op::Add => Range(a.0 + b.0, a.1 + b.1).known(),
                Op::Sub => Range(a.0 - b.1, a.1 - b.0).known(),
                Op::Mul => a.times(b),
                Op::Div if b.holds_zero() => {
                    pole = true;
                    Range::ALL
                }
                Op::Div => a.times(Range(1.0 / b.1, 1.0 / b.0)),
                Op::Pow => a.power(b, &mut pole),
                Op::Min => Range(a.0.min(b.0), a.1.min(b.1)),
                Op::Max => Range(a.0.max(b.0), a.1.max(b.1)),
                Op::Sin => a.wave(f64::sin, std::f64::consts::FRAC_PI_2),
                Op::Cos => a.wave(f64::cos, 0.0),
                Op::Tan => {
                    use std::f64::consts::{FRAC_PI_2, PI};
                    if a.holds_every(FRAC_PI_2, PI) {
                        pole = true;
                        Range::ALL
                    } else {
                        Range(a.0.tan(), a.1.tan()).known()
                    }
                }
                Op::Log => {
                    pole |= a.0 <= 0.0;
                    Range(a.0.max(0.0).ln(), a.1.ln()).known()
                }
                Op::Sqrt => Range(a.0.max(0.0).sqrt(), a.1.max(0.0).sqrt()),
                Op::Abs if a.holds_zero() => Range(0.0, a.1.max(-a.0)),
                Op::Abs => Range(a.0.abs().min(a.1.abs()), a.0.abs().max(a.1.abs())),
                // The rest only rise.
                _ => Range(one(op, a.0), one(op, a.1)).known(),
            };
            top += 1;
        }
        pole
    }
}

fn one(op: Op, a: f64) -> f64 {
    match op {
        Op::Sin => a.sin(),
        Op::Cos => a.cos(),
        Op::Tan => a.tan(),
        Op::Exp => a.exp(),
        Op::Log => a.ln(),
        Op::Sqrt => a.sqrt(),
        Op::Abs => a.abs(),
        Op::Tanh => a.tanh(),
        Op::Sigmoid => 1.0 / (1.0 + (-a).exp()),
        Op::Relu if a.is_nan() => a,
        Op::Relu => a.max(0.0),
        _ => f64::NAN,
    }
}

/// Bounds of a value.
#[derive(Debug, Clone, Copy)]
struct Range(f64, f64);

impl Range {
    const ALL: Range = Range(f64::NEG_INFINITY, f64::INFINITY);

    fn known(self) -> Range {
        if self.0.is_nan() || self.1.is_nan() {
            Range::ALL
        } else {
            self
        }
    }

    fn holds_zero(self) -> bool {
        self.0 <= 0.0 && self.1 >= 0.0
    }

    /// Whether `first + k * period` falls inside for a whole `k`.
    fn holds_every(self, first: f64, period: f64) -> bool {
        let at = first + ((self.0 - first) / period).ceil() * period;
        at.partial_cmp(&self.1) != Some(std::cmp::Ordering::Greater)
    }

    fn of(corners: &[f64]) -> Range {
        corners
            .iter()
            .fold(Range(f64::INFINITY, f64::NEG_INFINITY), |r, &v| {
                Range(r.0.min(v), r.1.max(v))
            })
    }

    fn times(self, other: Range) -> Range {
        // Nothing times without end is nothing.
        let mul = |a: f64, b: f64| {
            if a == 0.0 || b == 0.0 {
                0.0
            } else {
                a * b
            }
        };
        Range::of(&[
            mul(self.0, other.0),
            mul(self.0, other.1),
            mul(self.1, other.0),
            mul(self.1, other.1),
        ])
    }

    fn power(self, by: Range, pole: &mut bool) -> Range {
        let whole = by.0 == by.1 && by.0.fract() == 0.0 && by.0.abs() < 1e9;
        if whole {
            let n = by.0 as i32;
            if n < 0 && self.holds_zero() {
                *pole = true;
                return Range::ALL;
            }
            let mut out = Range::of(&[self.0.powi(n), self.1.powi(n)]);
            if n > 0 && n % 2 == 0 && self.holds_zero() {
                out.0 = 0.0;
            }
            return out;
        }
        if by.0 < 0.0 && self.0 <= 0.0 {
            *pole = true;
        }
        let low = self.0.max(0.0);
        let high = self.1.max(0.0);
        Range::of(&[
            low.powf(by.0),
            low.powf(by.1),
            high.powf(by.0),
            high.powf(by.1),
        ])
    }

    /// `sin` or `cos`, whose first peak is at `peak`.
    fn wave(self, f: fn(f64) -> f64, peak: f64) -> Range {
        use std::f64::consts::{PI, TAU};
        let width = self.1 - self.0;
        if !width.is_finite() || width >= TAU {
            return Range(-1.0, 1.0);
        }
        let mut out = Range::of(&[f(self.0), f(self.1)]);
        if self.holds_every(peak, TAU) {
            out.1 = 1.0;
        }
        if self.holds_every(peak + PI, TAU) {
            out.0 = -1.0;
        }
        out
    }
}
