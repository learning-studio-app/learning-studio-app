//! The figures a reply or a lesson may hold (R33.2): `Plot`, `Diagram` and `Grid`, as data.
//! A figure that fails any check is none. What is drawn is worked out here, so that every
//! platform draws the same: a line's points and range, the numbers behind it, the words a
//! screen reader hears, and where a diagram's boxes go.

use std::collections::BTreeSet;

use serde_json::{json, Map, Value};

use crate::api::types::*;
use crate::demos;
use crate::formula::Formula;
use crate::math;
use crate::util::{list, s};

pub(crate) const MAX_LABEL: usize = 40;
pub(crate) const MAX_TITLE: usize = 80;
pub(crate) const MAX_ALT: usize = 200;
const MAX_SERIES: usize = 4;
const MAX_POINTS: usize = 200;
const MAX_MARKS: usize = 6;
const MAX_NODES: usize = 12;
const MAX_EDGES: usize = 20;
pub(crate) const MAX_COLUMNS: usize = 8;
pub(crate) const MAX_ROWS: usize = 12;
/// The points a formula is drawn with.
const SAMPLES: usize = 200;
/// The rows of a plot's numbers, before its marks: data's own x values up to the most, else
/// about this many round ones.
const TABLE_ROWS: i64 = 11;
const FEWEST_ROWS: i64 = 9;
const MOST_ROWS: i64 = 13;
pub(crate) const MAX_X: f64 = 1e9;
const MIN_SPAN: f64 = 1e-6;
pub(crate) const MAX_Y: f64 = 1e12;

/// The names of the figure cards.
pub const NAMES: [&str; 3] = ["Plot", "Diagram", "Grid"];

/// What the teacher's rules say of figures.
pub(crate) const RULES: &str = "\
Figure cards, only where a picture says it better than words:
{\"card\":\"Plot\",\"title\":\"\u{2026}\",\"x\":[min,max],\"series\":[1 to 4 of {\"label\",\"expr\":\"tanh(x)\"} \
or {\"label\",\"points\":[[x,y],\u{2026}]}],\"alt\":\"one sentence\"}
{\"card\":\"Diagram\",\"title\",\"layout\":\"flow\"|\"tree\"|\"layers\",\"nodes\":[2 to 12 of {\"id\",\"label\"}],\
\"edges\":[{\"from\",\"to\"}],\"alt\"}
{\"card\":\"Grid\",\"title\",\"columns\":[\u{2026}],\"rows\":[[\u{2026}]],\"alt\"}
{\"card\":\"Demo\", the Plot fields, and \"params\":[1 to 3 of {\"name\",\"label\",\"min\",\"max\",\"step\",\"value\"}] \
used in expr} for sliders; or \"columns\",\"rows\":[labels] and one \"expr\" of row and col
{\"card\":\"Demo\",\"demo_id\":\"\u{2026}\"} only for a demo listed this turn
expr may use x, numbers, + - * / ^, brackets, sin cos tan exp log sqrt abs tanh sigmoid relu \
min max. Labels have at most 40 characters.";

/// The figure as it is kept: only what it is drawn from. `None` when it fails a check.
pub fn checked(card: &Value) -> Option<Value> {
    let (kept, _) = read(card)?;
    Some(kept)
}

/// The figure as it is drawn.
pub fn drawn(card: &Value) -> Option<Card> {
    let (_, card) = read(card)?;
    Some(card)
}

fn read(card: &Value) -> Option<(Value, Card)> {
    let read = match s(card, "card")? {
        "Plot" => plot(card),
        "Diagram" => diagram(card),
        "Grid" => grid(card),
        "Demo" => demos::read(card),
        _ => return None,
    };
    if read.is_none() {
        // Dropped in silence for the learner (UX 7.13).
        log::warn!("a figure failed its checks and was left out");
    }
    read
}

pub(crate) fn line(v: &Value, max: usize) -> Option<String> {
    let text = v.as_str()?.trim();
    let fits = !text.is_empty() && text.chars().count() <= max;
    (fits && !text.chars().any(char::is_control)).then(|| text.to_string())
}

/// Absent or empty is fine; anything else must fit.
pub(crate) fn optional(v: &Value, max: usize) -> Option<Option<String>> {
    if v.is_null() || v.as_str() == Some("") {
        Some(None)
    } else {
        line(v, max).map(Some)
    }
}

pub(crate) fn number(v: &Value, max: f64) -> Option<f64> {
    v.as_f64().filter(|n| n.is_finite() && n.abs() <= max)
}

fn pair(v: &Value, max: f64) -> Option<(f64, f64)> {
    match v.as_array()?.as_slice() {
        [a, b] => Some((number(a, max)?, number(b, max)?)),
        _ => None,
    }
}

/// An array, absent counting as empty, of at most `max`.
pub(crate) fn some(card: &Value, key: &str, max: usize) -> Option<Vec<Value>> {
    let v = &card[key];
    let all = if v.is_null() {
        Vec::new()
    } else {
        v.as_array()?.clone()
    };
    (all.len() <= max).then_some(all)
}

pub(crate) fn object(pairs: Vec<(&str, Value)>) -> Value {
    let kept = pairs.into_iter().filter(|(_, v)| !v.is_null());
    Value::Object(kept.map(|(k, v)| (k.to_string(), v)).collect::<Map<_, _>>())
}

// ---------------------------------------------------------------- numbers in words

/// Four figures at most, with a true minus sign.
pub fn number_words(v: f64) -> String {
    if v == 0.0 || !v.is_finite() {
        return "0".to_string();
    }
    let size = v.abs();
    let text = if !(1e-4..1e7).contains(&size) {
        let text = format!("{v:.3e}");
        let (digits, power) = text.split_once('e').unwrap_or((&text, "0"));
        let digits = digits.trim_end_matches('0').trim_end_matches('.');
        format!("{digits}e{power}")
    } else {
        let decimals = (3 - size.log10().floor() as i32).max(0) as usize;
        let text = format!("{v:.decimals$}");
        match text.contains('.') {
            true => text.trim_end_matches('0').trim_end_matches('.').to_string(),
            false => text,
        }
    };
    match text.as_str() {
        "-0" => "0".to_string(),
        _ => text.replace('-', "\u{2212}"),
    }
}

pub(crate) fn counted(n: usize, one: &str, many: &str) -> String {
    format!("{n} {}", if n == 1 { one } else { many })
}

// ---------------------------------------------------------------- plot

/// A step of 1, 2, 2.5 or 5 times a power of ten, at least `at_least`.
fn nice(at_least: f64) -> f64 {
    let power = 10f64.powf(at_least.log10().floor());
    let found = [1.0, 2.0, 2.5, 5.0, 10.0]
        .into_iter()
        .map(|m| m * power)
        .find(|s| *s >= at_least * (1.0 - 1e-9));
    found.unwrap_or(10.0 * power)
}

/// The multiples of `step` from `from` to `to`, which it allows to be a hair off.
fn multiples(from: f64, to: f64, step: f64) -> Vec<f64> {
    let first = (from / step - 1e-6).ceil();
    let last = (to / step + 1e-6).floor();
    let count = (last - first).clamp(-1.0, 100.0) as i64;
    (0..=count).map(|i| (first + i as f64) * step).collect()
}

/// At most five ticks inside a range that is shown as it is.
pub(crate) fn ticks(from: f64, to: f64) -> Vec<f64> {
    let mut step = nice((to - from) / 5.0);
    loop {
        let found = multiples(from, to, step);
        if found.len() <= 5 {
            return found;
        }
        step = nice(step * 1.5);
    }
}

/// A range around `low..high` that ends on ticks, and at most five of them.
pub(crate) fn range(low: f64, high: f64) -> (f64, f64, Vec<f64>) {
    let (low, high) = if high - low > (low.abs().max(high.abs()) * 1e-9).max(1e-12) {
        (low, high)
    } else {
        let pad = (low.abs() * 0.5).max(1.0);
        (low - pad, high + pad)
    };
    let mut step = nice((high - low) / 4.0);
    loop {
        let from = (low / step + 1e-9).floor() * step;
        let to = (high / step - 1e-9).ceil() * step;
        let found = multiples(from, to, step);
        if found.len() <= 5 {
            return (from, to, found);
        }
        step = nice(step * 1.5);
    }
}

struct Series {
    label: String,
    /// The formula as written; not read when it can't be drawn at this setting.
    expr: Option<(String, Option<Formula>)>,
    points: Vec<PlotPoint>,
}

/// What a demo's formulas are read with. A figure has none of it.
#[derive(Default)]
pub(crate) struct Sliders<'a> {
    pub names: &'a [&'a str],
    pub values: &'a [f64],
    /// A line that can't be drawn at this setting stays, without points; else it is left out.
    pub keep_lines: bool,
    /// What the y range holds at least, so that the axis stays while a slider moves.
    pub y_span: Option<(f64, f64)>,
}

impl Series {
    fn at(&self, x: f64, values: &[f64]) -> Option<f64> {
        if let Some((_, formula)) = &self.expr {
            let y = formula.as_ref()?.eval(x, values);
            return (y.is_finite() && y.abs() <= MAX_Y).then_some(y);
        }
        let near = 1e-9 * x.abs().max(1.0);
        if let Some(p) = self.points.iter().find(|p| (p.x - x).abs() <= near) {
            return Some(p.y);
        }
        let after = self.points.iter().position(|p| p.x > x)?;
        let (a, b) = (self.points.get(after.checked_sub(1)?)?, &self.points[after]);
        Some(a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x))
    }
}

/// The points a formula is drawn with, when it can be drawn.
fn sampled(formula: &Formula, from: f64, to: f64, values: &[f64]) -> Option<Vec<PlotPoint>> {
    let ys = formula.sample(from, to, SAMPLES, values)?;
    if ys.iter().any(|y| y.abs() > MAX_Y) {
        return None;
    }
    let step = (to - from) / (SAMPLES - 1) as f64;
    let at = |i: usize| {
        if i == SAMPLES - 1 {
            to
        } else {
            from + step * i as f64
        }
    };
    let points = ys.into_iter().enumerate();
    Some(points.map(|(i, y)| PlotPoint { x: at(i), y }).collect())
}

/// `None` fails the whole card; `Some(None)` leaves this line out.
fn series(v: &Value, from: f64, to: f64, with: &Sliders) -> Option<Option<Series>> {
    let label = line(&v["label"], MAX_LABEL)?;
    let (expr, points) = (&v["expr"], &v["points"]);
    match (expr.as_str(), points.as_array()) {
        (Some(source), None) if points.is_null() => {
            let read = Formula::parse(source, with.names);
            let drawn = read.and_then(|formula| {
                let points = sampled(&formula, from, to, with.values)?;
                Some((Some(formula), points))
            });
            let found = drawn.or_else(|| with.keep_lines.then(|| (None, Vec::new())));
            Some(found.map(|(formula, points)| Series {
                label,
                expr: Some((source.trim().to_string(), formula)),
                points,
            }))
        }
        (None, Some(all)) if expr.is_null() => {
            if all.is_empty() || all.len() > MAX_POINTS {
                return None;
            }
            let mut points = Vec::with_capacity(all.len());
            for point in all {
                let (x, y) = pair(point, MAX_Y)?;
                if (from..=to).contains(&x) {
                    points.push(PlotPoint { x, y });
                }
            }
            points.sort_by(|a, b| a.x.total_cmp(&b.x));
            Some((!points.is_empty()).then_some(Series {
                label,
                expr: None,
                points,
            }))
        }
        _ => None,
    }
}

/// A round step that gives 9 to 13 values from `from` to `to`; 1, 2, 2.5 and 5 first.
fn row_step(from: f64, to: f64) -> f64 {
    let power = 10f64.powf(((to - from) / TABLE_ROWS as f64).log10().floor());
    let count =
        |step: f64| (to / step + 1e-6).floor() as i64 - (from / step - 1e-6).ceil() as i64 + 1;
    let tiers: [&[f64]; 2] = [&[1.0, 2.0, 2.5, 5.0], &[1.25, 1.5, 3.0, 4.0, 6.0, 7.5, 8.0]];
    let steps = |tier: &'static [f64]| {
        let scales = [power / 10.0, power, power * 10.0];
        scales
            .into_iter()
            .flat_map(move |p| tier.iter().map(move |m| m * p))
    };
    let closest =
        |found: &mut dyn Iterator<Item = f64>| found.min_by_key(|s| (count(*s) - TABLE_ROWS).abs());
    let fits = |s: &f64| (FEWEST_ROWS..=MOST_ROWS).contains(&count(*s));
    closest(&mut steps(tiers[0]).filter(fits))
        .or_else(|| closest(&mut steps(tiers[1]).filter(fits)))
        .or_else(|| closest(&mut steps(tiers[0]).chain(steps(tiers[1]))))
        .unwrap_or(power)
}

/// The x values of the numbers: the data's own when they are few, else round ones; and
/// where the marks are.
fn rows_at(series: &[Series], marks: &[(f64, String)], from: f64, to: f64) -> Vec<f64> {
    let mut own: Vec<f64> = series
        .iter()
        .filter(|s| s.expr.is_none())
        .flat_map(|s| s.points.iter().map(|p| p.x))
        .collect();
    own.sort_by(f64::total_cmp);
    own.dedup();
    let mut rows = if !own.is_empty() && own.len() as i64 <= MOST_ROWS {
        own
    } else {
        multiples(from, to, row_step(from, to))
    };
    rows.extend(marks.iter().map(|(x, _)| *x));
    rows.sort_by(f64::total_cmp);
    // A mark on a row is that row.
    rows.dedup_by(|a, b| number_words(*a) == number_words(*b));
    rows
}

fn plot(card: &Value) -> Option<(Value, Card)> {
    let (stored, figure) = plot_with(card, &Sliders::default())?;
    Some((stored, Card::Plot { figure }))
}

pub(crate) fn plot_with(card: &Value, with: &Sliders) -> Option<(Value, PlotFigure)> {
    let title = line(&card["title"], MAX_TITLE)?;
    let alt = line(&card["alt"], MAX_ALT)?;
    let x_label = optional(&card["x_label"], MAX_LABEL)?;
    let y_label = optional(&card["y_label"], MAX_LABEL)?;
    let (from, to) = pair(&card["x"], MAX_X)?;
    if to - from < MIN_SPAN {
        return None;
    }
    let asked = card["series"].as_array()?;
    if asked.is_empty() || asked.len() > MAX_SERIES {
        return None;
    }
    let mut kept = Vec::new();
    for one in asked {
        if let Some(found) = series(one, from, to, with)? {
            kept.push(found);
        }
    }
    if kept.is_empty() {
        return None;
    }
    let mut marks = Vec::new();
    for mark in some(card, "marks", MAX_MARKS)? {
        let x = number(&mark["x"], MAX_X).filter(|x| (from..=to).contains(x))?;
        marks.push((x, line(&mark["label"], MAX_LABEL)?));
    }

    let ys = kept.iter().flat_map(|s| s.points.iter().map(|p| p.y));
    let span = with.y_span.unwrap_or((f64::INFINITY, f64::NEG_INFINITY));
    let (low, high) = ys.fold(span, |(a, b), y| (a.min(y), b.max(y)));
    // Nothing to draw at this setting.
    let (low, high) = if low <= high { (low, high) } else { (0.0, 1.0) };
    let (y_min, y_max, y_ticks) = range(low, high);

    let mut columns = vec![x_label.as_deref().map_or_else(|| "x".into(), math::plain)];
    columns.extend(kept.iter().map(|s| math::plain(&s.label)));
    let rows = rows_at(&kept, &marks, from, to)
        .into_iter()
        .map(|x| {
            let mut row = vec![number_words(x)];
            row.extend(
                kept.iter()
                    .map(|s| s.at(x, with.values).map_or_else(String::new, number_words)),
            );
            row
        })
        .collect();
    let summary = format!(
        "Line chart, {}, x from {} to {}",
        counted(kept.len(), "line", "lines"),
        number_words(from),
        number_words(to)
    );

    let stored = object(vec![
        ("card", json!("Plot")),
        ("title", json!(title)),
        ("x_label", json!(x_label)),
        ("y_label", json!(y_label)),
        ("x", json!([from, to])),
        (
            "series",
            Value::Array(
                kept.iter()
                    .map(|s| match &s.expr {
                        Some((source, _)) => json!({ "label": s.label, "expr": source }),
                        None => {
                            let points: Vec<[f64; 2]> =
                                s.points.iter().map(|p| [p.x, p.y]).collect();
                            json!({ "label": s.label, "points": points })
                        }
                    })
                    .collect(),
            ),
        ),
        (
            "marks",
            if marks.is_empty() {
                Value::Null
            } else {
                marks
                    .iter()
                    .map(|(x, label)| json!({ "x": x, "label": label }))
                    .collect()
            },
        ),
        ("alt", json!(alt)),
    ]);
    let marks = marks
        .into_iter()
        .map(|(x, label)| PlotMark {
            x,
            y: kept[0].at(x, with.values),
            label,
        })
        .collect();
    let figure = PlotFigure {
        about: math::plain(&title),
        title,
        x_label: x_label.unwrap_or_default(),
        y_label: y_label.unwrap_or_default(),
        x_min: from,
        x_max: to,
        y_min,
        y_max,
        x_ticks: ticks(from, to),
        y_ticks,
        series: kept
            .into_iter()
            .map(|s| PlotSeries {
                label: s.label,
                expr: s.expr.map(|(source, _)| source),
                points: s.points,
            })
            .collect(),
        marks,
        alt: math::plain(&alt),
        summary,
        table: FigureTable { columns, rows },
    };
    Some((stored, figure))
}

// ---------------------------------------------------------------- diagram

/// Places boxes in layers along the arrows (longest path), and orders each layer to cross
/// few lines (the mean place of each box's neighbours). An arrow that closes a loop is
/// marked and does not count. The same input always gives the same places.
fn layered(count: usize, edges: &[(usize, usize)]) -> (Vec<(u32, u32)>, Vec<bool>) {
    let mut back = vec![false; edges.len()];
    // 0 not seen, 1 on the way from a root, 2 done.
    let mut seen = vec![0u8; count];
    fn visit(at: usize, edges: &[(usize, usize)], seen: &mut [u8], back: &mut [bool]) {
        seen[at] = 1;
        for (i, &(from, to)) in edges.iter().enumerate() {
            if from != at {
                continue;
            }
            match seen[to] {
                0 => visit(to, edges, seen, back),
                1 => back[i] = true,
                _ => {}
            }
        }
        seen[at] = 2;
    }
    // Boxes nothing points at start first.
    let mut order: Vec<usize> = (0..count).collect();
    order.sort_by_key(|&n| edges.iter().any(|&(_, to)| to == n));
    for n in order {
        if seen[n] == 0 {
            visit(n, edges, &mut seen, &mut back);
        }
    }
    let forward: Vec<(usize, usize)> = edges
        .iter()
        .zip(&back)
        .filter(|(_, back)| !**back)
        .map(|(e, _)| *e)
        .collect();
    let mut layer = vec![0u32; count];
    for _ in 0..count {
        for &(from, to) in &forward {
            layer[to] = layer[to].max(layer[from] + 1);
        }
    }
    let depth = layer.iter().max().map_or(0, |d| d + 1);
    let mut layers: Vec<Vec<usize>> = (0..depth)
        .map(|d| (0..count).filter(|&n| layer[n] == d).collect())
        .collect();
    let mut place = vec![0usize; count];
    for members in &layers {
        for (i, &n) in members.iter().enumerate() {
            place[n] = i;
        }
    }
    for sweep in 0..4 {
        let down = sweep % 2 == 0;
        let mut indices: Vec<usize> = (0..layers.len()).collect();
        if !down {
            indices.reverse();
        }
        for d in indices {
            let mean = |n: usize| {
                let near: Vec<usize> = forward
                    .iter()
                    .filter_map(|&(from, to)| match down {
                        true => (to == n).then(|| place[from]),
                        false => (from == n).then(|| place[to]),
                    })
                    .collect();
                if near.is_empty() {
                    place[n] as f64
                } else {
                    near.iter().sum::<usize>() as f64 / near.len() as f64
                }
            };
            let mut sorted: Vec<(f64, usize, usize)> =
                layers[d].iter().map(|&n| (mean(n), place[n], n)).collect();
            sorted.sort_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)));
            layers[d] = sorted.into_iter().map(|(_, _, n)| n).collect();
            for (i, &n) in layers[d].iter().enumerate() {
                place[n] = i;
            }
        }
    }
    let places = (0..count).map(|n| (layer[n], place[n] as u32)).collect();
    (places, back)
}

fn diagram(card: &Value) -> Option<(Value, Card)> {
    let title = line(&card["title"], MAX_TITLE)?;
    let alt = line(&card["alt"], MAX_ALT)?;
    let (layout, name) = match s(card, "layout").unwrap_or("flow") {
        "flow" => (DiagramLayout::Flow, "flow"),
        "tree" => (DiagramLayout::Tree, "tree"),
        "layers" => (DiagramLayout::Layers, "layers"),
        _ => return None,
    };
    let asked = card["nodes"].as_array()?;
    if !(2..=MAX_NODES).contains(&asked.len()) {
        return None;
    }
    let mut nodes: Vec<(String, String)> = Vec::new();
    for node in asked {
        let id = line(&node["id"], MAX_LABEL)?;
        if nodes.iter().any(|(other, _)| *other == id) {
            return None;
        }
        nodes.push((id, line(&node["label"], MAX_LABEL)?));
    }
    let mut edges: Vec<(usize, usize, Option<String>)> = Vec::new();
    for edge in some(card, "edges", MAX_EDGES)? {
        let end = |key: &str| {
            let id = line(&edge[key], MAX_LABEL)?;
            nodes.iter().position(|(n, _)| *n == id)
        };
        let (from, to) = (end("from")?, end("to")?);
        if from == to {
            return None;
        }
        edges.push((from, to, optional(&edge["label"], MAX_LABEL)?));
    }
    let pairs: Vec<(usize, usize)> = edges.iter().map(|e| (e.0, e.1)).collect();
    let (places, back) = layered(nodes.len(), &pairs);

    let said: Vec<String> = nodes.iter().map(|(_, l)| math::speakable(l)).collect();
    let sentences = edges
        .iter()
        .map(|(from, to, label)| {
            let what = format!("{} goes to {}", said[*from], said[*to]);
            match label {
                Some(label) => format!("{what}: {}", math::speakable(label)),
                None => what,
            }
        })
        .collect();
    let stored = json!({
        "card": "Diagram",
        "title": title,
        "layout": name,
        "nodes": nodes.iter().map(|(id, label)| json!({ "id": id, "label": label }))
            .collect::<Vec<_>>(),
        "edges": edges.iter().map(|(from, to, label)| {
            object(vec![
                ("from", json!(nodes[*from].0)),
                ("to", json!(nodes[*to].0)),
                ("label", json!(label)),
            ])
        }).collect::<Vec<_>>(),
        "alt": alt,
    });
    let figure = DiagramFigure {
        about: math::plain(&title),
        title,
        layout,
        edges: edges
            .iter()
            .zip(back)
            .map(|((from, to, label), back)| DiagramEdge {
                from: nodes[*from].0.clone(),
                to: nodes[*to].0.clone(),
                label: label.clone(),
                back,
            })
            .collect(),
        summary: counted(nodes.len(), "part", "parts"),
        sentences,
        nodes: nodes
            .into_iter()
            .zip(places)
            .map(|((id, label), (layer, order))| DiagramNode {
                id,
                label,
                layer,
                order,
            })
            .collect(),
        alt: math::plain(&alt),
    };
    Some((stored, Card::Diagram { figure }))
}

// ---------------------------------------------------------------- grid

pub(crate) fn cell(v: &Value) -> Option<String> {
    match v {
        Value::Number(n) => Some(n.to_string()).filter(|t| t.len() <= MAX_LABEL),
        Value::String(t) if t.trim().is_empty() => Some(String::new()),
        _ => line(v, MAX_LABEL),
    }
}

fn grid(card: &Value) -> Option<(Value, Card)> {
    let title = line(&card["title"], MAX_TITLE)?;
    let alt = line(&card["alt"], MAX_ALT)?;
    let columns = list(card, "columns");
    if !(1..=MAX_COLUMNS).contains(&columns.len()) {
        return None;
    }
    let columns = columns.iter().map(cell).collect::<Option<Vec<_>>>()?;
    let rows = list(card, "rows");
    if !(1..=MAX_ROWS).contains(&rows.len()) {
        return None;
    }
    let rows = rows
        .iter()
        .map(|row| {
            let row = row.as_array().filter(|r| r.len() == columns.len())?;
            row.iter().map(cell).collect::<Option<Vec<_>>>()
        })
        .collect::<Option<Vec<_>>>()?;
    let mut highlight = BTreeSet::new();
    for at in some(card, "highlight", MAX_COLUMNS * MAX_ROWS)? {
        let (row, col) = match at.as_array()?.as_slice() {
            [r, c] => (r.as_u64()?, c.as_u64()?),
            _ => return None,
        };
        if row >= rows.len() as u64 || col >= columns.len() as u64 {
            return None;
        }
        highlight.insert((row as u32, col as u32));
    }
    let stored = object(vec![
        ("card", json!("Grid")),
        ("title", json!(title)),
        ("columns", json!(columns)),
        ("rows", json!(rows)),
        (
            "highlight",
            if highlight.is_empty() {
                Value::Null
            } else {
                highlight.iter().map(|(r, c)| json!([r, c])).collect()
            },
        ),
        ("alt", json!(alt)),
    ]);
    let summary = format!(
        "Table, {}, {}",
        counted(rows.len(), "row", "rows"),
        counted(columns.len(), "column", "columns")
    );
    let figure = GridFigure {
        about: math::plain(&title),
        title,
        columns,
        rows,
        highlight: highlight
            .into_iter()
            .map(|(row, col)| GridCell { row, col })
            .collect(),
        alt: math::plain(&alt),
        summary,
    };
    Some((stored, Card::Grid { figure }))
}
