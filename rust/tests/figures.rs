//! Figures (R33.2, R33.4): the formula language, each limit of each card, what is worked out
//! for drawing, and figures that a course puts on a step.

mod common;

use std::time::{Duration, Instant};

use common::*;
use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::app::Core;
use rust_lib_learning_studio::cards::{self, Offered};
use rust_lib_learning_studio::figures;
use rust_lib_learning_studio::formula::{Formula, MAX_DEPTH, MAX_SOURCE};
use serde_json::{json, Value};

fn value(expr: &str, x: f64) -> f64 {
    Formula::parse(expr, &[])
        .unwrap_or_else(|| panic!("{expr}"))
        .eval(x, &[])
}

#[test]
fn formulas_mean_what_they_say() {
    for (expr, x, is) in [
        ("1 + 2 * 3", 0.0, 7.0),
        ("(1 + 2) * 3", 0.0, 9.0),
        ("8 - 3 - 2", 0.0, 3.0),
        ("8 / 4 / 2", 0.0, 1.0),
        ("-x^2", 3.0, -9.0),
        ("(-x)^2", 3.0, 9.0),
        ("2^3^2", 0.0, 512.0),
        ("2^-1", 0.0, 0.5),
        ("\u{2212}x × 2 · 1", 2.0, -4.0),
        ("1.5e2 + .5", 0.0, 150.5),
        ("max(0, x) + min(x, 0)", -2.0, -2.0),
        ("relu(x) + abs(x)", -2.0, 2.0),
        ("sqrt(x) + log(exp(x))", 4.0, 6.0),
        ("sigmoid(0) + tanh(0) + sin(0) + cos(0) + tan(0)", 0.0, 1.5),
    ] {
        assert!((value(expr, x) - is).abs() < 1e-12, "{expr}");
    }
    let with = Formula::parse("w * x + b_0", &["w", "b_0"]).unwrap();
    assert_eq!(with.eval(2.0, &[3.0, 1.0]), 7.0);
    assert!(with.eval(2.0, &[3.0]).is_nan());
    assert!(value("max(log(x), 0)", -1.0).is_nan());
    assert!(value("relu(log(x))", -1.0).is_nan());
}

#[test]
fn what_is_outside_the_language_is_not_read() {
    for expr in [
        "",
        "y",
        "pi",
        "2x",
        "2(x)",
        "x x",
        "x +",
        "(x",
        "x)",
        "sin x",
        "sin()",
        "sin(x, 1)",
        "max(x)",
        "floor(x)",
        "x = 1",
        "x; x",
        "[x]",
        "x ** 2",
        "x^",
        ".",
        "1..2",
        "1e999",
        "é",
        "x²",
    ] {
        assert!(Formula::parse(expr, &[]).is_none(), "{expr}");
    }
    for name in ["x", "sin", "K", "2a", "", "a b", &"k".repeat(17)] {
        assert!(Formula::parse("1", &[name]).is_none(), "{name}");
    }
    assert!(Formula::parse("1", &["k"; 9]).is_none());
}

#[test]
fn length_depth_and_steps_are_bounded() {
    let deep = |n: usize| format!("{}x{}", "(".repeat(n), ")".repeat(n));
    assert!(Formula::parse(&deep(MAX_DEPTH), &[]).is_some());
    assert!(Formula::parse(&deep(MAX_DEPTH + 1), &[]).is_none());
    assert!(Formula::parse(&format!("{}x", "-".repeat(MAX_DEPTH + 1)), &[]).is_none());
    assert!(Formula::parse(&format!("x{}", "^x".repeat(MAX_DEPTH + 1)), &[]).is_none());
    let long = format!("{}x", "x+".repeat(MAX_SOURCE / 2));
    assert!(Formula::parse(&long, &[]).is_none());
    let sum = format!("{}x", "x+".repeat(63));
    assert_eq!(value(&sum, 1.0), 64.0);
    assert!(Formula::parse(&format!("{sum}+x"), &[]).is_none());
}

#[test]
fn a_line_that_is_not_finite_or_has_a_pole_is_not_drawn() {
    let sample = |expr: &str, from: f64, to: f64| {
        Formula::parse(expr, &[])
            .unwrap()
            .sample(from, to, 200, &[])
    };
    for (expr, from, to) in [
        ("1/x", -1.0, 1.0),
        ("1/x", -1.0, 2.0),
        ("x^-1", -1.0, 1.0),
        ("x^-2", -3.0, 1.0),
        ("x^(-0.5)", -1.0, 1.0),
        ("1/(x^2 - 2)", 0.0, 3.0),
        ("1/(x - 0.1)^2", 0.0, 1.0),
        ("tan(x)", 0.0, 3.0),
        ("log(x)", 0.0, 1.0),
        ("log(x)", -1.0, 1.0),
        ("log(abs(x))", -1.0, 2.0),
        ("sqrt(x)", -1.0, 1.0),
        ("exp(x)", 0.0, 1000.0),
        ("0/x", -1.0, 1.0),
    ] {
        assert!(sample(expr, from, to).is_none(), "{expr} on {from}..{to}");
    }
    for (expr, from, to) in [
        ("tanh(x)", -4.0, 4.0),
        ("sigmoid(x)", -4.0, 4.0),
        ("1/x", 0.5, 4.0),
        ("1/(1 + exp(-x))", -40.0, 40.0),
        ("1/(x^2 + 1)", -10.0, 10.0),
        ("1/(x*x - x + 1)", -10.0, 10.0),
        ("x/(abs(x) + 1)", -5.0, 5.0),
        ("1/(2 + sin(x))", -20.0, 20.0),
        ("1/(1.5 + cos(x))", -20.0, 20.0),
        ("tan(x)", -1.4, 1.4),
        ("log(x^2 + 1)", -3.0, 3.0),
        ("sqrt(x)", 0.0, 4.0),
        ("x^3 - 2^x", -3.0, 3.0),
    ] {
        let found = sample(expr, from, to).unwrap_or_else(|| panic!("{expr}"));
        assert_eq!(found.len(), 200, "{expr}");
    }
    let line = Formula::parse("x", &[]).unwrap();
    assert_eq!(
        line.sample(0.0, 1.0, 3, &[]).unwrap(),
        [0.0, 0.5, 1.0].to_vec()
    );
    for (from, to, count) in [(1.0, 0.0, 3), (0.0, 1.0, 1), (0.0, 1.0, 1001)] {
        assert!(line.sample(from, to, count, &[]).is_none());
    }
}

/// A few seconds of noise: nothing panics, and each formula takes a bounded time.
#[test]
fn fuzzed_formulas_never_panic_or_run_long() {
    const PIECES: [&str; 40] = [
        "x", "k", "1", "0", "2.5", "1e9", "1e-9", ".", "e", "+", "-", "\u{2212}", "*", "/", "^",
        "(", ")", ",", " ", "sin(", "cos(", "tan(", "exp(", "log(", "sqrt(", "abs(", "tanh(",
        "sigmoid(", "relu(", "min(", "max(", "y", "é", "×", "9999999", "x)", "(x", "/x", "^-", "[",
    ];
    let mut seed = 0x9e37_79b9_7f4a_7c15u64;
    let mut next = move |n: usize| {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        (seed % n as u64) as usize
    };
    let ends = [-1e9, -100.0, -1.0, 0.0, 1e-9, 1.0, 100.0, 1e9];
    // Well-formed ones too, which noise rarely is.
    fn grown(next: &mut impl FnMut(usize) -> usize, depth: usize) -> String {
        if depth == 0 || next(4) == 0 {
            return ["x", "k", "0", "1", "3.5", "1e9"][next(6)].into();
        }
        let a = grown(next, depth - 1);
        match next(8) {
            0 => format!("-{a}"),
            1 => format!(
                "({a}){}({})",
                ["+", "-", "*", "/", "^"][next(5)],
                grown(next, depth - 1)
            ),
            2 => format!(
                "{}({a},{})",
                ["min", "max"][next(2)],
                grown(next, depth - 1)
            ),
            3 => format!("1/({a})"),
            _ => format!(
                "{}({a})",
                ["sin", "cos", "tan", "exp", "log", "sqrt", "abs", "tanh", "sigmoid", "relu"]
                    [next(10)]
            ),
        }
    }
    let started = Instant::now();
    let (mut read, mut drawn, mut slowest) = (0, 0, Duration::ZERO);
    for round in 0..200_000 {
        if started.elapsed() > Duration::from_secs(3) {
            break;
        }
        let expr = if round % 2 == 0 {
            (0..1 + next(40))
                .map(|_| PIECES[next(PIECES.len())])
                .collect()
        } else {
            grown(&mut next, 6)
        };
        let Some(formula) = Formula::parse(&expr, &["k"]) else {
            continue;
        };
        read += 1;
        let (a, b) = (ends[next(ends.len())], ends[next(ends.len())]);
        let k = [ends[next(ends.len())]];
        formula.eval(a, &k);
        let at = Instant::now();
        if let Some(ys) = formula.sample(a.min(b), a.max(b), 200, &k) {
            drawn += 1;
            assert!(
                ys.len() == 200 && ys.iter().all(|y| y.is_finite()),
                "{expr}"
            );
        }
        slowest = slowest.max(at.elapsed());
    }
    assert!(read > 500 && drawn > 100, "{read} {drawn}");
    assert!(slowest < Duration::from_millis(500), "{slowest:?}");
}

// ------------------------------------------------------------------ the cards

fn plot() -> Value {
    json!({
        "card": "Plot",
        "title": "Two squashing functions",
        "x_label": "x",
        "x": [-4, 4],
        "series": [
            {"label": "tanh", "expr": "tanh(x)"},
            {"label": "sigmoid", "expr": "sigmoid(x)"},
        ],
        "marks": [{"x": 0, "label": "middle"}],
        "alt": "Both rise from a floor to 1.",
    })
}

fn diagram() -> Value {
    json!({
        "card": "Diagram",
        "title": "Reading text",
        "layout": "flow",
        "nodes": [{"id": "t", "label": "Tokens"}, {"id": "e", "label": "Embedding"}],
        "edges": [{"from": "t", "to": "e"}],
        "alt": "Tokens are looked up.",
    })
}

fn grid() -> Value {
    json!({
        "card": "Grid",
        "title": "Attention",
        "columns": ["the", "cat"],
        "rows": [[0.9, 0.1], [0.4, 0.6]],
        "highlight": [[1, 1]],
        "alt": "Each word mostly looks at itself.",
    })
}

/// `card` with the value at `pointer` replaced; `null` removes a key.
fn with(mut card: Value, pointer: &str, value: Value) -> Value {
    let (parent, key) = pointer.rsplit_once('/').unwrap();
    match card.pointer_mut(parent).unwrap() {
        Value::Object(map) if value.is_null() => {
            map.remove(key);
        }
        Value::Object(map) => {
            map.insert(key.into(), value);
        }
        Value::Array(all) => all[key.parse::<usize>().unwrap()] = value,
        other => panic!("{other}"),
    }
    card
}

fn words(n: usize) -> Value {
    json!("w".repeat(n))
}

fn many(n: usize, item: impl Fn(usize) -> Value) -> Value {
    (0..n).map(item).collect()
}

fn nodes(n: usize) -> Value {
    many(n, |i| match i {
        0 => json!({"id": "t", "label": "T"}),
        1 => json!({"id": "e", "label": "E"}),
        _ => json!({"id": format!("n{i}"), "label": "N"}),
    })
}

#[test]
fn each_limit_of_each_card() {
    let points =
        |n: usize| json!({"label": "data", "points": many(n, |i| json!([i as f64 / 100.0, 1]))});
    let passes = [
        plot(),
        with(plot(), "/title", words(80)),
        with(plot(), "/alt", words(200)),
        with(plot(), "/series/0/label", words(40)),
        with(
            plot(),
            "/series",
            many(4, |_| json!({"label": "a", "expr": "x"})),
        ),
        with(plot(), "/series/0", points(200)),
        with(plot(), "/marks", many(6, |_| json!({"x": 1, "label": "m"}))),
        with(plot(), "/marks", Value::Null),
        with(plot(), "/x_label", Value::Null),
        diagram(),
        with(diagram(), "/nodes", nodes(12)),
        with(
            diagram(),
            "/edges",
            many(20, |_| json!({"from": "t", "to": "e"})),
        ),
        with(diagram(), "/edges", Value::Null),
        with(diagram(), "/layout", Value::Null),
        grid(),
        with(
            with(grid(), "/columns", many(8, |_| json!("c"))),
            "/rows",
            many(12, |_| many(8, |_| json!(""))),
        ),
        with(grid(), "/highlight", Value::Null),
    ];
    for card in passes {
        // A highlight may fall outside a grid that a case reshaped.
        let card = match card["rows"].as_array() {
            Some(rows) if rows.len() == 12 => with(card, "/highlight", Value::Null),
            _ => card,
        };
        assert!(figures::checked(&card).is_some(), "{card}");
    }
    let fails = [
        with(plot(), "/title", Value::Null),
        with(plot(), "/title", words(81)),
        with(plot(), "/alt", Value::Null),
        with(plot(), "/alt", words(201)),
        with(plot(), "/alt", json!("two\nlines")),
        with(plot(), "/x_label", words(41)),
        with(plot(), "/x", json!([1, 1])),
        with(plot(), "/x", json!([2, 1])),
        with(plot(), "/x", json!([0, 1e10])),
        with(plot(), "/x", json!([0, "1"])),
        with(plot(), "/series", json!([])),
        with(
            plot(),
            "/series",
            many(5, |_| json!({"label": "a", "expr": "x"})),
        ),
        with(plot(), "/series/0/label", words(41)),
        with(plot(), "/series/0", points(201)),
        with(plot(), "/series/0", json!({"label": "a"})),
        with(plot(), "/series/0", json!({"label": "a", "points": []})),
        with(plot(), "/series/0", json!({"label": "a", "points": [[1]]})),
        with(
            plot(),
            "/series/0",
            json!({"label": "a", "points": [[1, 1e13]]}),
        ),
        with(
            plot(),
            "/series/0",
            json!({"label": "a", "expr": "x", "points": [[1, 1]]}),
        ),
        with(plot(), "/marks", many(7, |_| json!({"x": 1, "label": "m"}))),
        with(plot(), "/marks", json!([{"x": 5, "label": "outside"}])),
        with(plot(), "/marks", json!([{"x": 0, "label": words(41)}])),
        with(diagram(), "/nodes", nodes(1)),
        with(diagram(), "/nodes", nodes(13)),
        with(diagram(), "/nodes/1/id", json!("t")),
        with(diagram(), "/nodes/0/label", words(41)),
        with(
            diagram(),
            "/edges",
            many(21, |_| json!({"from": "t", "to": "e"})),
        ),
        with(diagram(), "/edges/0/to", json!("nowhere")),
        with(diagram(), "/edges/0/to", json!("t")),
        with(diagram(), "/edges/0/label", words(41)),
        with(diagram(), "/layout", json!("ring")),
        with(diagram(), "/alt", Value::Null),
        with(grid(), "/columns", json!([])),
        with(grid(), "/columns", many(9, |_| json!("c"))),
        with(grid(), "/rows", json!([])),
        with(grid(), "/rows", many(13, |_| json!([1, 2]))),
        with(grid(), "/rows/0", json!([1])),
        with(grid(), "/rows/0/0", words(41)),
        with(grid(), "/rows/0/0", json!({"a": 1})),
        with(grid(), "/highlight", json!([[2, 0]])),
        with(grid(), "/highlight", json!([[0, 2]])),
        with(grid(), "/highlight", json!([[0]])),
        with(grid(), "/alt", Value::Null),
    ];
    for card in fails {
        assert!(figures::checked(&card).is_none(), "{card}");
    }
}

#[test]
fn a_formula_that_cannot_be_drawn_takes_its_line_and_the_last_line_takes_the_card() {
    for expr in [
        "y",
        "1/x",
        &format!("{}x{}", "(".repeat(33), ")".repeat(33)),
    ] {
        let card = with(plot(), "/series/0/expr", json!(expr));
        let kept = figures::checked(&card).expect("one line is left");
        assert_eq!(kept["series"].as_array().unwrap().len(), 1, "{expr}");
        let card = with(card, "/series/1/expr", json!(expr));
        assert!(figures::checked(&card).is_none(), "{expr}");
        // The words of the reply stand alone: a figure that fails says nothing itself.
        let block = cards::check(&json!({ "cards": [card] }).to_string(), &Offered::default());
        assert!(block.cards.is_empty() && block.fallback.is_empty());
    }
}

#[test]
fn what_is_kept_is_what_is_drawn_from_and_reads_back_the_same() {
    for card in [plot(), diagram(), grid()] {
        let mut noisy = card.clone();
        noisy["onload"] = json!("alert(1)");
        let kept = figures::checked(&noisy).unwrap();
        assert!(kept.get("onload").is_none());
        assert_eq!(figures::checked(&kept), Some(kept.clone()));
        assert_eq!(
            format!("{:?}", figures::drawn(&kept)),
            format!("{:?}", figures::drawn(&card))
        );
    }
}

#[test]
fn a_plot_comes_with_its_points_ticks_numbers_and_words() {
    let Some(Card::Plot { figure }) = figures::drawn(&plot()) else {
        panic!("a plot")
    };
    assert_eq!(figure.series.len(), 2);
    assert!(figure.series.iter().all(|s| s.points.len() == 200));
    assert_eq!(figure.series[0].expr.as_deref(), Some("tanh(x)"));
    assert_eq!((figure.x_min, figure.x_max), (-4.0, 4.0));
    assert_eq!((figure.y_min, figure.y_max), (-1.0, 1.0));
    assert_eq!(figure.x_ticks, [-4.0, -2.0, 0.0, 2.0, 4.0]);
    assert_eq!(figure.y_ticks, [-1.0, -0.5, 0.0, 0.5, 1.0]);
    assert_eq!(figure.summary, "Line chart, 2 lines, x from \u{2212}4 to 4");
    assert_eq!(figure.table.columns, ["x", "tanh", "sigmoid"]);
    assert_eq!(figure.table.rows.len(), 9);
    assert_eq!(
        figure.table.rows[0],
        ["\u{2212}4", "\u{2212}0.9993", "0.01799"]
    );
    assert_eq!(figure.marks[0].y, Some(0.0));

    // Data keeps its own x values while there are few, and says nothing past a line's ends.
    let card = with(
        plot(),
        "/series",
        json!([
            {"label": "loss", "points": [[2, 0.5], [0, 2], [1, 1], [9, 9]]},
            {"label": "other", "points": [[1, 3], [2, 3]]},
        ]),
    );
    let card = with(with(card, "/x", json!([0, 2])), "/marks", Value::Null);
    let Some(Card::Plot { figure }) = figures::drawn(&card) else {
        panic!("a plot")
    };
    assert_eq!(figure.series[0].points.len(), 3);
    assert_eq!(
        figure.table.rows,
        [["0", "2", ""], ["1", "1", "3"], ["2", "0.5", "3"]]
    );

    // A level line still has a range, and every tick is inside it.
    for (expr, from, to) in [("3", 0.0, 1.0), ("0", -1e9, 1e9), ("x*1e6", 0.001, 0.0011)] {
        let card = with(
            with(plot(), "/series", json!([{"label": "a", "expr": expr}])),
            "/x",
            json!([from, to]),
        );
        let card = with(card, "/marks", Value::Null);
        let Some(Card::Plot { figure: f }) = figures::drawn(&card) else {
            panic!("{expr}")
        };
        assert!(f.y_min < f.y_max, "{expr}");
        for (ticks, low, high) in [
            (&f.x_ticks, f.x_min, f.x_max),
            (&f.y_ticks, f.y_min, f.y_max),
        ] {
            assert!((1..=5).contains(&ticks.len()), "{expr} {ticks:?}");
            let slack = (high - low) * 1e-5;
            assert!(
                ticks
                    .iter()
                    .all(|t| (low - slack..=high + slack).contains(t)),
                "{expr} {ticks:?}"
            );
        }
        assert_eq!(f.summary.split(',').nth(1), Some(" 1 line"));
    }
}

#[test]
fn numbers_are_written_short() {
    for (v, is) in [
        (0.0, "0"),
        (-0.0, "0"),
        (1.5, "1.5"),
        (-3.0, "\u{2212}3"),
        (0.01798620996, "0.01799"),
        (100.0, "100"),
        (1234567.0, "1234567"),
        (2.5e9, "2.5e9"),
        (1e-7, "1e\u{2212}7"),
    ] {
        assert_eq!(figures::number_words(v), is);
    }
}

#[test]
fn a_diagram_is_laid_out_in_layers_and_said_in_order() {
    let node = |id: &str| json!({"id": id, "label": id.to_uppercase()});
    let edge = |from: &str, to: &str| json!({"from": from, "to": to});
    let card = with(
        with(
            diagram(),
            "/nodes",
            json!([node("a"), node("b"), node("c"), node("d"), node("e")]),
        ),
        "/edges",
        // Two branches that would cross, a skip, and a loop back.
        json!([
            edge("a", "b"),
            edge("a", "c"),
            edge("c", "d"),
            edge("b", "e"),
            edge("a", "e"),
            edge("e", "a")
        ]),
    );
    let Some(Card::Diagram { figure }) = figures::drawn(&card) else {
        panic!("a diagram")
    };
    let places: Vec<(u32, u32)> = figure.nodes.iter().map(|n| (n.layer, n.order)).collect();
    assert_eq!(places, [(0, 0), (1, 0), (1, 1), (2, 1), (2, 0)]);
    let back: Vec<bool> = figure.edges.iter().map(|e| e.back).collect();
    assert_eq!(back, [false, false, false, false, false, true]);
    assert_eq!(figure.summary, "5 parts");
    assert_eq!(figure.sentences[0], "A goes to B");
    assert_eq!(figure.sentences.len(), 6);

    // A ring of all twelve still ends, one arrow back.
    let ring = many(12, |i| json!({"id": format!("n{i}"), "label": "N"}));
    let card = with(
        with(diagram(), "/nodes", ring),
        "/edges",
        many(12, |i| {
            edge(&format!("n{i}"), &format!("n{}", (i + 1) % 12))
        }),
    );
    let Some(Card::Diagram { figure }) = figures::drawn(&card) else {
        panic!("a diagram")
    };
    assert_eq!(figure.nodes.last().unwrap().layer, 11);
    assert_eq!(figure.edges.iter().filter(|e| e.back).count(), 1);
}

#[test]
fn a_grid_says_its_size() {
    let Some(Card::Grid { figure }) = figures::drawn(&grid()) else {
        panic!("a grid")
    };
    assert_eq!(figure.summary, "Table, 2 rows, 2 columns");
    assert_eq!(figure.rows[0], ["0.9", "0.1"]);
    assert_eq!(figure.highlight, [GridCell { row: 1, col: 1 }]);
}

// ------------------------------------------------------------------ a course's own

fn steps(core: &Core) -> Vec<StepView> {
    let view = core.lecture_view(SERIES, "L01").unwrap();
    view.items
        .into_iter()
        .filter_map(|item| match item {
            TimelineItem::Step(step) => Some(step),
            TimelineItem::Stop(_) => None,
        })
        .collect()
}

#[test]
fn a_step_shows_the_figures_its_course_wrote() {
    let (env, core) = Env::installed();
    assert!(steps(&core).iter().all(|s| s.figures.is_empty()));
    let file = find(env.dir.path(), "L01.json").expect("the installed lecture");
    let mut lecture = json_of(&file);
    lecture["segments"][0]["content"]["figures"] = json!([
        plot(),
        {"card": "Hologram"},
        {"card": "Code", "text": "x = 1"},
        with(grid(), "/alt", Value::Null),
        diagram(),
    ]);
    std::fs::write(&file, lecture.to_string()).unwrap();
    drop(core);
    let core = env.core();
    assert!(matches!(
        steps(&core)[0].figures.as_slice(),
        [Card::Plot { .. }, Card::Diagram { .. }]
    ));
}

fn find(dir: &std::path::Path, name: &str) -> Option<std::path::PathBuf> {
    for entry in std::fs::read_dir(dir).ok()?.flatten() {
        let path = entry.path();
        if path.is_dir() {
            if let Some(found) = find(&path, name) {
                return Some(found);
            }
        } else if entry.file_name() == name {
            return Some(path);
        }
    }
    None
}

#[test]
fn the_numbers_are_taken_at_round_places_and_at_the_marks() {
    let rows = |x: Value, marks: Value| {
        let card = with(
            with(plot(), "/x", x),
            "/series",
            json!([{"label": "a", "expr": "x"}]),
        );
        let card = with(card, "/marks", marks);
        let Some(Card::Plot { figure }) = figures::drawn(&card) else {
            panic!("a plot")
        };
        let column: Vec<String> = figure.table.rows.iter().map(|r| r[0].clone()).collect();
        column
    };
    let words = |all: &[f64]| {
        all.iter()
            .map(|v| figures::number_words(*v))
            .collect::<Vec<_>>()
    };
    let none = json!([]);
    assert_eq!(
        rows(json!([-5, 5]), none.clone()),
        words(&[-5., -4., -3., -2., -1., 0., 1., 2., 3., 4., 5.])
    );
    assert_eq!(rows(json!([-3, 3]), none.clone()).len(), 13);
    assert_eq!(rows(json!([0, 1000]), none.clone())[1], "100");
    // The ends need not be round; the rows are.
    let pi = rows(json!([-3.3, 3.3]), none.clone());
    assert_eq!(
        (pi[0].as_str(), pi.last().unwrap().as_str()),
        ("\u{2212}3", "3")
    );
    // Every range has a round step with 9 to 13 rows, or close to it.
    for span in 1..200 {
        let span = f64::from(span) / 7.0;
        let n = rows(json!([-span / 3.0, span * 2.0 / 3.0]), none.clone()).len();
        assert!((8..=14).contains(&n), "{span}: {n}");
    }
    // A mark has its row; one on a round place is that row.
    let marked = rows(
        json!([-5, 5]),
        json!([{"x": 0.5, "label": "m"}, {"x": 2, "label": "n"}]),
    );
    assert_eq!(marked.len(), 12);
    assert_eq!(marked[6], "0.5");
}

#[test]
fn single_lines_show_maths_in_characters() {
    use rust_lib_learning_studio::math::plain;
    for (source, is) in [
        (
            r"Jacobian $J_{ij}=\frac{\partial f_i}{\partial x_j}$",
            "Jacobian J_ij = ∂f_i/∂x_j",
        ),
        (r"$x^2 + y_1$", "x² + y₁"),
        (r"$\alpha \le \beta_{t-1}$", "α ≤ β_(t−1)"),
        (r"$e^{-x}$ and $u^\top J$", "e^(−x) and uᵀJ"),
        (r"$\frac{a+b}{2n}$", "(a + b)/(2n)"),
        (r"$\sqrt{d_k}$", "√(d_k)"),
        (r"$\sum_{i=1}^{n} x_i$", "∑_(i=1)ⁿ x_i"),
        (r"$\log x$, $\tanh(x)$", "log x, tanh(x)"),
        (r"$\mathbb{R}^{n \times m}$", "ℝ^(n×m)"),
        (r"$\hat{y} = -x$", "y\u{302} = −x"),
        (r"$\begin{pmatrix}a & b\\c & d\end{pmatrix}$", "[a b; c d]"),
    ] {
        assert_eq!(plain(source), is, "{source}");
    }
    // What a line can't show is said in words.
    assert_eq!(plain(r"$\sqrt[3]{x}$"), {
        use rust_lib_learning_studio::math_speech::math_to_speech;
        math_to_speech(r"\sqrt[3]{x}")
    });
    // And an alt, which is read aloud, comes the same way.
    let card = with(plot(), "/alt", json!(r"The curve $x^2$."));
    let Some(Card::Plot { figure }) = figures::drawn(&card) else {
        panic!("a plot")
    };
    assert_eq!(figure.alt, "The curve x².");
    assert_eq!(figures::checked(&card).unwrap()["alt"], r"The curve $x^2$.");
}
