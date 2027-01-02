//! Demos (R33.3): a figure with up to three sliders. Either a `Plot` or a table whose formula
//! uses named numbers, or one of the four built in here. A setting is worked out on the
//! device each time a slider moves; nothing of it is kept or sent.

use serde_json::{json, Map, Value};

use crate::api::types::*;
use crate::figures::{
    self, line, number, number_words, object, range, some, ticks, Sliders, MAX_ALT, MAX_COLUMNS,
    MAX_LABEL, MAX_ROWS, MAX_TITLE, MAX_X, MAX_Y,
};
use crate::formula::{is_param_name, Formula};
use crate::math;
use crate::util::s;

const MAX_PARAMS: usize = 3;
/// The most positions of one slider.
const MAX_STEPS: f64 = 1_000.0;
/// The points of each line looked at to settle a demo's y axis.
const SPAN_SAMPLES: usize = 41;
/// Looking for poles there: there are up to 108 lines to look at for one setting.
const SPAN_BUDGET: u32 = 400;

pub const SOFTMAX: &str = "softmax_temperature";
pub const ATTENTION: &str = "attention_weights";
pub const DESCENT: &str = "gradient_descent";
pub const SCHEDULE: &str = "learning_rate_schedule";

/// Each built-in demo, the course topics it fits, and its sliders as a model is told them.
const BUILT_IN: [(&str, &[&str], &str); 4] = [
    (
        SOFTMAX,
        &["math.softmax_logsumexp", "tfm.lm_objective"],
        "temperature 0.1 to 5",
    ),
    (
        ATTENTION,
        &[
            "tfm.self_attention",
            "tfm.transformer_block",
            "sys.flash_attention",
        ],
        "word 1 to 5, temperature 0.2 to 3",
    ),
    (
        DESCENT,
        &["math.gradient", "train.training_loop"],
        "learning_rate 0.05 to 1.1, start -4 to 4, steps 0 to 20",
    ),
    (
        SCHEDULE,
        &["train.training_loop", "train.adamw", "train.muon_shampoo"],
        "peak 0.0001 to 0.001, warmup 0 to 500, step 0 to 1000",
    ),
];

/// The built-in demos that fit any of these topics.
pub fn offered(concepts: &[String]) -> Vec<String> {
    let fits = |topics: &[&str]| concepts.iter().any(|c| topics.contains(&c.as_str()));
    let found = BUILT_IN.iter().filter(|(_, topics, _)| fits(topics));
    found.map(|(id, _, _)| id.to_string()).collect()
}

/// What a turn's request says of them; nothing when none fits.
pub(crate) fn offer_lines(ids: &[String]) -> Option<String> {
    let lines: Vec<String> = BUILT_IN
        .iter()
        .filter(|(id, _, _)| ids.iter().any(|i| i == id))
        .map(|(id, _, sliders)| format!("{id} \u{2014} {sliders}"))
        .collect();
    (!lines.is_empty()).then(|| format!("Demos you may show:\n{}", lines.join("\n")))
}

/// A model's card: a built-in demo must be one that was listed.
pub(crate) fn checked(card: &Value, listed: &[String]) -> Option<Value> {
    if let Some(id) = s(card, "demo_id") {
        if !listed.iter().any(|l| l == id) {
            return None;
        }
    }
    figures::checked(card)
}

// ---------------------------------------------------------------- reading a card

struct Demo {
    demo_id: Option<String>,
    title: String,
    alt: String,
    params: Vec<DemoParam>,
    kind: Kind,
}

enum Kind {
    Softmax,
    Attention,
    Descent,
    Schedule,
    /// The card of a plot whose formulas use the sliders, and what its y axis always holds.
    Plot(Value, Option<(f64, f64)>),
    Grid {
        columns: Vec<String>,
        rows: Vec<String>,
        formula: Formula,
    },
}

fn slider(name: &str, label: &str, min: f64, max: f64, step: f64, value: f64) -> DemoParam {
    DemoParam {
        name: name.into(),
        label: label.into(),
        min,
        max,
        step,
        value,
        choices: Vec::new(),
    }
}

/// Kept to the slider's range and steps.
fn snapped(p: &DemoParam, value: f64) -> f64 {
    if !value.is_finite() {
        return p.value;
    }
    let steps = ((value.clamp(p.min, p.max) - p.min) / p.step).round();
    let at = (p.min + steps * p.step).min(p.max);
    // 0.1 × 3 is 0.30000000000000004.
    format!("{at:.12e}").parse().unwrap_or(at)
}

fn built_in(id: &str) -> Option<(&'static str, &'static str, Vec<DemoParam>, Kind)> {
    Some(match id {
        SOFTMAX => (
            "Softmax temperature",
            "Scores for the word after \u{201c}The cat sat on the\u{201d}, turned into weights.",
            vec![slider("temperature", "temperature", 0.1, 5.0, 0.1, 1.0)],
            Kind::Softmax,
        ),
        ATTENTION => {
            let mut word = slider("word", "word", 1.0, 5.0, 1.0, 3.0);
            word.choices = WORDS.map(String::from).to_vec();
            (
                "Attention weights",
                "How much each word of a short sentence attends to each of the others.",
                vec![
                    word,
                    slider("temperature", "temperature", 0.2, 3.0, 0.1, 1.0),
                ],
                Kind::Attention,
            )
        }
        DESCENT => (
            "Gradient descent",
            "Steps downhill on the curve loss = w squared.",
            vec![
                slider("learning_rate", "learning rate", 0.05, 1.1, 0.05, 0.3),
                slider("start", "start", -4.0, 4.0, 0.5, 3.0),
                slider("steps", "steps", 0.0, 20.0, 1.0, 5.0),
            ],
            Kind::Descent,
        ),
        SCHEDULE => (
            "Learning-rate schedule",
            "A learning rate that warms up in a straight line and then falls along a cosine.",
            vec![
                slider("peak", "peak", 0.0001, 0.001, 0.0001, 0.0003),
                slider("warmup", "warmup steps", 0.0, 500.0, 50.0, 100.0),
                slider("step", "at step", 0.0, 1000.0, 10.0, 500.0),
            ],
            Kind::Schedule,
        ),
        _ => return None,
    })
}

fn params(card: &Value) -> Option<Vec<DemoParam>> {
    let asked = card["params"].as_array()?;
    if !(1..=MAX_PARAMS).contains(&asked.len()) {
        return None;
    }
    let mut out: Vec<DemoParam> = Vec::new();
    for p in asked {
        let name = line(&p["name"], MAX_LABEL)?;
        if !is_param_name(&name)
            || name == "row"
            || name == "col"
            || out.iter().any(|o| o.name == name)
        {
            return None;
        }
        let min = number(&p["min"], MAX_X)?;
        let max = number(&p["max"], MAX_X)?;
        let step = number(&p["step"], MAX_X)?;
        let value = number(&p["value"], MAX_X)?;
        let steps = (max - min) / step;
        let fits = min < max && step > 0.0 && (1.0..=MAX_STEPS).contains(&steps);
        if !fits || !(min..=max).contains(&value) {
            return None;
        }
        out.push(slider(
            &name,
            &line(&p["label"], MAX_LABEL)?,
            min,
            max,
            step,
            value,
        ));
    }
    Some(out)
}

/// What the lines reach with the sliders at their ends and starts.
fn span(card: &Value, params: &[DemoParam]) -> Option<(f64, f64)> {
    let names: Vec<&str> = params.iter().map(|p| p.name.as_str()).collect();
    let [from, to] = card["x"].as_array()?.as_slice() else {
        return None;
    };
    let (from, to) = (from.as_f64()?, to.as_f64()?);
    let formulas: Vec<Formula> = card["series"]
        .as_array()?
        .iter()
        .filter_map(|one| Formula::parse(s(one, "expr")?, &names))
        .collect();
    let mut found: Option<(f64, f64)> = None;
    for corner in 0..3usize.pow(params.len() as u32) {
        let values: Vec<f64> = params
            .iter()
            .enumerate()
            .map(|(i, p)| [p.min, p.value, p.max][corner / 3usize.pow(i as u32) % 3])
            .collect();
        for formula in &formulas {
            // A line with a pole there would stretch the axis out of all use.
            let Some(ys) = formula.sample_within(from, to, SPAN_SAMPLES, &values, SPAN_BUDGET)
            else {
                continue;
            };
            for y in ys.into_iter().filter(|y| y.abs() <= MAX_Y) {
                let (low, high) = found.unwrap_or((y, y));
                found = Some((low.min(y), high.max(y)));
            }
        }
    }
    found
}

/// The card with only its fields, and what it says. A formula demo must draw as it starts.
fn formula_demo(card: &Value) -> Option<(Value, Demo)> {
    let params = params(card)?;
    let names: Vec<&str> = params.iter().map(|p| p.name.as_str()).collect();
    let values: Vec<f64> = params.iter().map(|p| snapped(p, p.value)).collect();
    let (mut stored, title, alt, kind, used) = if card["columns"].is_null() {
        let with = Sliders {
            names: &names,
            values: &values,
            ..Sliders::default()
        };
        let (stored, figure) = figures::plot_with(card, &with)?;
        let formulas: Vec<Formula> = figure
            .series
            .iter()
            .filter_map(|line| Formula::parse(line.expr.as_deref()?, &names))
            .collect();
        let used = (0..names.len()).all(|i| formulas.iter().any(|f| f.uses_param(i)));
        let kind = Kind::Plot(stored.clone(), span(&stored, &params));
        (stored, figure.title, figure.alt, kind, used)
    } else {
        let title = line(&card["title"], MAX_TITLE)?;
        let alt = line(&card["alt"], MAX_ALT)?;
        let heads = |key: &str, max: usize| {
            let all = some(card, key, max).filter(|all| !all.is_empty())?;
            let words = all.iter().map(|v| line(v, MAX_LABEL));
            words.collect::<Option<Vec<_>>>()
        };
        let columns = heads("columns", MAX_COLUMNS)?;
        let rows = heads("rows", MAX_ROWS)?;
        let source = s(card, "expr")?.trim();
        let all: Vec<&str> = ["row", "col"].into_iter().chain(names.clone()).collect();
        let formula = Formula::parse(source, &all).filter(|f| !f.uses_x())?;
        let finite = cells(&formula, rows.len(), columns.len(), &values)
            .iter()
            .flatten()
            .all(|v| v.is_some());
        if !finite {
            return None;
        }
        let used = (0..names.len()).all(|i| formula.uses_param(i + 2));
        let stored = object(vec![
            ("title", json!(title)),
            ("columns", json!(columns)),
            ("rows", json!(rows)),
            ("expr", json!(source)),
            ("alt", json!(alt)),
        ]);
        let kind = Kind::Grid {
            columns,
            rows,
            formula,
        };
        (stored, title, alt, kind, used)
    };
    // A slider that moves nothing is a mistake.
    if !used {
        return None;
    }
    stored["card"] = json!("Demo");
    stored["params"] = params
        .iter()
        .map(|p| {
            json!({ "name": p.name, "label": p.label, "min": p.min, "max": p.max,
                    "step": p.step, "value": p.value })
        })
        .collect();
    let demo = Demo {
        demo_id: None,
        title,
        alt,
        params,
        kind,
    };
    Some((stored, demo))
}

fn parse(card: &Value) -> Option<(Value, Demo)> {
    if card["demo_id"].is_null() {
        return formula_demo(card);
    }
    let id = s(card, "demo_id")?;
    let (title, alt, mut params, kind) = built_in(id)?;
    // A starting value the card asks for; one it has no slider for is not kept.
    let mut asked = Map::new();
    let wanted = optional_params(card)?;
    for p in &mut params {
        if let Some(value) = wanted.get(&p.name).and_then(Value::as_f64) {
            p.value = snapped(p, value);
            asked.insert(p.name.clone(), json!(p.value));
        }
    }
    let mut stored = json!({ "card": "Demo", "demo_id": id });
    if !asked.is_empty() {
        stored["params"] = Value::Object(asked);
    }
    let demo = Demo {
        demo_id: Some(id.to_string()),
        title: title.to_string(),
        alt: alt.to_string(),
        params,
        kind,
    };
    Some((stored, demo))
}

fn optional_params(card: &Value) -> Option<Map<String, Value>> {
    match &card["params"] {
        Value::Null => Some(Map::new()),
        Value::Object(map) => Some(map.clone()),
        _ => None,
    }
}

pub(crate) fn read(card: &Value) -> Option<(Value, Card)> {
    let (stored, demo) = parse(card)?;
    let source = stored.to_string();
    let setting = setting(&demo, &[])?;
    let figure = DemoFigure {
        source,
        demo_id: demo.demo_id,
        title: demo.title,
        alt: math::plain(&demo.alt),
        params: demo.params,
        setting,
    };
    Some((stored, Card::Demo { figure }))
}

/// The demo of `source` at these values.
pub fn at(source: &str, values: &[FormulaParam]) -> Option<DemoSetting> {
    let card: Value = serde_json::from_str(source).ok()?;
    let (_, demo) = parse(&card)?;
    setting(&demo, values)
}

// ---------------------------------------------------------------- a setting

fn setting(demo: &Demo, asked: &[FormulaParam]) -> Option<DemoSetting> {
    let values: Vec<f64> = demo
        .params
        .iter()
        .map(|p| {
            let found = asked.iter().find(|a| a.name == p.name);
            snapped(p, found.map_or(p.value, |a| a.value))
        })
        .collect();
    let words: Vec<String> = demo
        .params
        .iter()
        .zip(&values)
        .map(|(p, v)| {
            let choice = p.choices.get((v - p.min).round() as usize);
            choice.cloned().unwrap_or_else(|| number_words(*v))
        })
        .collect();
    let settings: Vec<String> = demo
        .params
        .iter()
        .zip(&words)
        .map(|(p, w)| format!("{} {w}", math::plain(&p.label)))
        .collect();
    let settings = settings.join(", ");
    let title = math::plain(&demo.title);
    let (view, sentence) = match &demo.kind {
        Kind::Softmax => softmax_view(values[0]),
        Kind::Attention => attention_view(values[0], values[1]),
        Kind::Descent => descent_view(values[0], values[1], values[2] as usize),
        Kind::Schedule => schedule_view(values[0], values[1], values[2]),
        Kind::Plot(card, y_span) => plot_view(card, &demo.params, &values, *y_span, &settings)?,
        Kind::Grid {
            columns,
            rows,
            formula,
        } => grid_view(demo, columns, rows, formula, &values, &settings),
    };
    Some(DemoSetting {
        values: demo
            .params
            .iter()
            .zip(values)
            .map(|(p, value)| FormulaParam {
                name: p.name.clone(),
                value,
            })
            .collect(),
        words,
        sentence,
        about: format!("{title} demo \u{b7} {settings}"),
        view,
    })
}

fn plot_view(
    card: &Value,
    params: &[DemoParam],
    values: &[f64],
    y_span: Option<(f64, f64)>,
    settings: &str,
) -> Option<(DemoView, String)> {
    let names: Vec<&str> = params.iter().map(|p| p.name.as_str()).collect();
    let with = Sliders {
        names: &names,
        values,
        keep_lines: true,
        y_span,
    };
    let (_, figure) = figures::plot_with(card, &with)?;
    let highest = figure
        .series
        .iter()
        .flat_map(|line| line.points.iter().map(move |p| (line, p)))
        .reduce(|best, next| if next.1.y > best.1.y { next } else { best });
    let sentence = match highest {
        Some((line, point)) => format!(
            "At {settings}, the highest value is {}, on {} at x {}.",
            number_words(point.y),
            math::plain(&line.label),
            number_words(point.x)
        ),
        None => format!("At {settings}, no line can be drawn."),
    };
    Some((DemoView::Plot { figure }, sentence))
}

/// Each cell of a formula table; `None` where it is not a number to show.
fn cells(formula: &Formula, rows: usize, columns: usize, values: &[f64]) -> Vec<Vec<Option<f64>>> {
    let mut all = vec![0.0; 2];
    all.extend_from_slice(values);
    (0..rows)
        .map(|row| {
            (0..columns)
                .map(|col| {
                    all[0] = row as f64;
                    all[1] = col as f64;
                    let v = formula.eval(0.0, &all);
                    (v.is_finite() && v.abs() <= MAX_Y).then_some(v)
                })
                .collect()
        })
        .collect()
}

fn grid_figure(
    title: &str,
    alt: &str,
    columns: &[String],
    names: &[String],
    values: &[Vec<Option<f64>>],
    highlight: Vec<GridCell>,
) -> GridFigure {
    // The first column names the row.
    let mut heads = vec![String::new()];
    heads.extend_from_slice(columns);
    let rows = names.iter().zip(values).map(|(name, row)| {
        let mut out = vec![name.clone()];
        out.extend(row.iter().map(|v| v.map_or_else(String::new, number_words)));
        out
    });
    GridFigure {
        title: title.to_string(),
        rows: rows.collect(),
        highlight: highlight
            .into_iter()
            .map(|c| GridCell {
                row: c.row,
                col: c.col + 1,
            })
            .collect(),
        alt: math::plain(alt),
        summary: format!("Table, {} rows, {} columns", names.len(), columns.len() + 1),
        columns: heads,
        about: math::plain(title),
    }
}

/// 0 for the smallest cell, 1 for the largest; the first column, of names, has none.
fn shades(values: &[Vec<Option<f64>>]) -> Vec<Vec<f64>> {
    let all = values.iter().flatten().flatten();
    let (low, high) = all.fold((f64::INFINITY, f64::NEG_INFINITY), |(a, b), &v| {
        (a.min(v), b.max(v))
    });
    let shade = |v: &Option<f64>| match v {
        Some(v) if high > low => (v - low) / (high - low),
        _ => 0.0,
    };
    values
        .iter()
        .map(|row| std::iter::once(0.0).chain(row.iter().map(shade)).collect())
        .collect()
}

fn grid_view(
    demo: &Demo,
    columns: &[String],
    rows: &[String],
    formula: &Formula,
    values: &[f64],
    settings: &str,
) -> (DemoView, String) {
    let found = cells(formula, rows.len(), columns.len(), values);
    let largest = found
        .iter()
        .enumerate()
        .flat_map(|(r, row)| {
            row.iter()
                .enumerate()
                .filter_map(move |(c, v)| v.map(|v| (r, c, v)))
        })
        .reduce(|best, next| if next.2 > best.2 { next } else { best });
    let sentence = match largest {
        Some((row, col, value)) => format!(
            "At {settings}, the largest cell is {}, at {} and {}.",
            number_words(value),
            math::plain(&rows[row]),
            math::plain(&columns[col])
        ),
        None => format!("At {settings}, no cell has a value."),
    };
    let figure = grid_figure(&demo.title, &demo.alt, columns, rows, &found, Vec::new());
    let shades = shades(&found);
    (DemoView::Grid { figure, shades }, sentence)
}

// ---------------------------------------------------------------- built in

/// `exp(z / t)` over their sum.
fn softmax(scores: &[f64], temperature: f64) -> Vec<f64> {
    let top = scores.iter().copied().fold(f64::NEG_INFINITY, f64::max);
    let raised: Vec<f64> = scores
        .iter()
        .map(|z| ((z - top) / temperature).exp())
        .collect();
    let sum: f64 = raised.iter().sum();
    raised.into_iter().map(|v| v / sum).collect()
}

/// Two places, which is what a weight is read to.
fn weight_words(v: f64) -> String {
    if v > 0.0 && v < 0.005 {
        "under 0.01".to_string()
    } else {
        format!("{v:.2}")
    }
}

const NEXT_WORDS: [&str; 5] = ["mat", "floor", "sofa", "roof", "moon"];
const SCORES: [f64; 5] = [3.0, 2.2, 1.5, 0.5, -1.0];

fn softmax_view(temperature: f64) -> (DemoView, String) {
    let weights = softmax(&SCORES, temperature);
    let words: Vec<String> = weights.iter().map(|v| weight_words(*v)).collect();
    let sentence = format!(
        "At temperature {} the largest weight is {}, on \u{201c}{}\u{201d}.",
        number_words(temperature),
        words[0],
        NEXT_WORDS[0]
    );
    let figure = BarsFigure {
        labels: NEXT_WORDS.map(String::from).to_vec(),
        table: FigureTable {
            columns: vec!["word".into(), "score".into(), "weight".into()],
            rows: NEXT_WORDS
                .iter()
                .zip(SCORES)
                .zip(&words)
                .map(|((w, z), p)| vec![w.to_string(), number_words(z), p.clone()])
                .collect(),
        },
        values: weights,
        value_words: words,
        y_max: 1.0,
        summary: "Bar chart, 5 bars".into(),
    };
    (DemoView::Bars { figure }, sentence)
}

const WORDS: [&str; 5] = ["The", "tired", "cat", "sat", "down"];
/// What each word looks for, and what it offers: (describes, names, acts).
const QUERIES: [[f64; 3]; 5] = [
    [0.0, 3.0, 0.0],
    [0.0, 3.0, 0.0],
    [3.0, 0.0, 1.0],
    [0.0, 3.0, 0.0],
    [0.0, 0.0, 3.0],
];
const KEYS: [[f64; 3]; 5] = [
    [0.0, 0.0, 0.0],
    [2.0, 0.0, 0.0],
    [0.0, 2.0, 0.0],
    [0.0, 0.0, 2.0],
    [0.5, 0.0, 0.5],
];

/// Softmax of `q·k / (√3 · temperature)`, row by row.
fn attention_view(word: f64, temperature: f64) -> (DemoView, String) {
    let asking = (word as usize).clamp(1, WORDS.len()) - 1;
    let weights: Vec<Vec<f64>> = QUERIES
        .iter()
        .map(|q| {
            let scores: Vec<f64> = KEYS
                .iter()
                .map(|k| (q[0] * k[0] + q[1] * k[1] + q[2] * k[2]) / 3f64.sqrt())
                .collect();
            softmax(&scores, temperature)
        })
        .collect();
    let row = &weights[asking];
    let most = (1..row.len()).fold(0, |best, i| if row[i] > row[best] { i } else { best });
    let sentence = format!(
        "At temperature {}, \u{201c}{}\u{201d} attends most to \u{201c}{}\u{201d}: {}.",
        number_words(temperature),
        WORDS[asking],
        WORDS[most],
        weight_words(row[most])
    );
    let names = WORDS.map(String::from).to_vec();
    let found: Vec<Vec<Option<f64>>> = weights
        .iter()
        .map(|row| row.iter().map(|v| Some(*v)).collect())
        .collect();
    let lit = (0..WORDS.len() as u32)
        .map(|col| GridCell {
            row: asking as u32,
            col,
        })
        .collect();
    let mut figure = grid_figure(
        "Attention weights",
        "Each row is one word and how much it attends to each word.",
        &names,
        &names,
        &found,
        lit,
    );
    // Weights are read to two places.
    for (cells, row) in figure.rows.iter_mut().zip(&weights) {
        for (cell, v) in cells.iter_mut().skip(1).zip(row) {
            *cell = weight_words(*v);
        }
    }
    let shades = shades(&found);
    (DemoView::Grid { figure, shades }, sentence)
}

/// Gradient descent on `w²` from `start`: `w − rate · 2w`, `steps` times.
fn descent_view(rate: f64, start: f64, steps: usize) -> (DemoView, String) {
    let mut path = vec![start];
    for i in 0..steps {
        path.push(path[i] - rate * 2.0 * path[i]);
    }
    let w = path[steps];
    let sentence = if steps == 0 {
        format!(
            "Before any step, w is {} and the loss {}.",
            number_words(w),
            number_words(w * w)
        )
    } else {
        let how = match (1.0 - 2.0 * rate).abs() {
            _ if start == 0.0 => " It starts at the bottom and stays there.",
            f if f > 1.0 + 1e-9 => " Each step overshoots further: the rate is too high.",
            f if f > 1.0 - 1e-9 => " It jumps between the same two sides and gets nowhere.",
            _ if rate > 0.5 + 1e-9 => " Each step overshoots, by less each time.",
            _ => "",
        };
        format!(
            "After {steps} {} at learning rate {}, w is {} and the loss {}.{how}",
            if steps == 1 { "step" } else { "steps" },
            number_words(rate),
            number_words(w),
            number_words(w * w)
        )
    };
    let curve: Vec<PlotPoint> = (0..=100)
        .map(|i| {
            let x = f64::from(i - 50) / 10.0;
            PlotPoint { x, y: x * x }
        })
        .collect();
    // A step that has left the picture is in the numbers only.
    let marks = path
        .iter()
        .enumerate()
        .filter(|(_, w)| w.abs() <= 5.0)
        .map(|(i, &w)| PlotMark {
            x: w,
            y: Some(w * w),
            label: match i {
                0 => "start".into(),
                _ if i == steps => "now".into(),
                _ => String::new(),
            },
        })
        .collect();
    let table = FigureTable {
        columns: vec!["step".into(), "w".into(), "loss".into()],
        rows: path
            .iter()
            .enumerate()
            .map(|(i, &w)| vec![i.to_string(), number_words(w), number_words(w * w)])
            .collect(),
    };
    let figure = PlotFigure {
        title: "Gradient descent".into(),
        x_label: "w".into(),
        y_label: "loss".into(),
        x_min: -5.0,
        x_max: 5.0,
        y_min: 0.0,
        y_max: 25.0,
        x_ticks: ticks(-5.0, 5.0),
        y_ticks: range(0.0, 25.0).2,
        series: vec![PlotSeries {
            label: "loss = w²".into(),
            expr: Some("x^2".into()),
            points: curve,
        }],
        marks,
        alt: "Steps downhill on the curve loss = w squared.".into(),
        summary: format!("Line chart, 1 line, x from {} to 5", number_words(-5.0)),
        table,
        about: "Gradient descent".into(),
    };
    (DemoView::Plot { figure }, sentence)
}

const TOTAL_STEPS: f64 = 1_000.0;

/// A straight line up to `peak` at step `warmup`, then half a cosine down to 0.
fn rate_at(peak: f64, warmup: f64, step: f64) -> f64 {
    if step < warmup {
        peak * step / warmup
    } else {
        let done = (step - warmup) / (TOTAL_STEPS - warmup);
        peak * 0.5 * (1.0 + (std::f64::consts::PI * done).cos())
    }
}

fn schedule_view(peak: f64, warmup: f64, step: f64) -> (DemoView, String) {
    let now = rate_at(peak, warmup, step);
    let phase = match () {
        _ if step < warmup => "warming up",
        _ if step >= TOTAL_STEPS => "at the end",
        _ if step == warmup => "at its highest",
        _ => "falling",
    };
    let sentence = format!(
        "At step {} the learning rate is {}, {:.0}% of the peak, {phase}.",
        number_words(step),
        number_words(now),
        now / peak * 100.0
    );
    let points: Vec<PlotPoint> = (0..=200)
        .map(|i| {
            let x = f64::from(i) * TOTAL_STEPS / 200.0;
            PlotPoint {
                x,
                y: rate_at(peak, warmup, x),
            }
        })
        .collect();
    let table = FigureTable {
        columns: vec!["step".into(), "learning rate".into()],
        rows: (0..=10)
            .map(|i| f64::from(i) * 100.0)
            .map(|x| vec![number_words(x), number_words(rate_at(peak, warmup, x))])
            .collect(),
    };
    // The axis holds the highest peak the slider has, so a change of peak is seen.
    let figure = PlotFigure {
        title: "Learning-rate schedule".into(),
        x_label: "step".into(),
        y_label: "learning rate".into(),
        x_min: 0.0,
        x_max: TOTAL_STEPS,
        y_min: 0.0,
        y_max: 0.001,
        x_ticks: ticks(0.0, TOTAL_STEPS),
        y_ticks: range(0.0, 0.001).2,
        series: vec![PlotSeries {
            label: "learning rate".into(),
            expr: None,
            points,
        }],
        marks: vec![PlotMark {
            x: step,
            y: Some(now),
            label: "now".into(),
        }],
        alt: "The learning rate over 1000 steps of training.".into(),
        summary: "Line chart, 1 line, x from 0 to 1000".into(),
        table,
        about: "Learning-rate schedule".into(),
    };
    (DemoView::Plot { figure }, sentence)
}
