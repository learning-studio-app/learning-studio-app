//! Demos (R33.3): the four built in, checked against values worked out apart from the app;
//! demos written as formulas; and what is kept of one.
//!
//! The expected numbers were computed with Python's `math` module straight from each
//! definition: softmax `exp(z/T) / Σ exp(z/T)`; attention `softmax(q·k / (√3 T))`; gradient
//! descent on w² by its closed form `w₀ (1 − 2η)ⁿ`; and the schedule `peak·s/warmup`, then
//! `peak/2 · (1 + cos(π (s − warmup) / (1000 − warmup)))`.

use std::time::Instant;

use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::cards::{self, Offered};
use rust_lib_learning_studio::{demos, figures};
use serde_json::{json, Value};

fn demo(card: Value) -> DemoFigure {
    match figures::drawn(&card) {
        Some(Card::Demo { figure }) => figure,
        other => panic!("{card}: {other:?}"),
    }
}

fn built_in(id: &str) -> DemoFigure {
    demo(json!({ "card": "Demo", "demo_id": id }))
}

fn at(figure: &DemoFigure, values: &[(&str, f64)]) -> DemoSetting {
    let values: Vec<FormulaParam> = values
        .iter()
        .map(|(name, value)| FormulaParam {
            name: name.to_string(),
            value: *value,
        })
        .collect();
    demos::at(&figure.source, &values).expect("a setting")
}

fn close(found: f64, is: f64) {
    assert!((found - is).abs() < 1e-6, "{found} is not {is}");
}

#[test]
fn softmax_temperature() {
    let figure = built_in(demos::SOFTMAX);
    assert_eq!(figure.params.len(), 1);
    for (t, weights) in [
        (1.0, [0.564060, 0.253449, 0.125859, 0.046301, 0.010331]),
        (0.5, [0.794435, 0.160394, 0.039553, 0.005353, 0.000267]),
        (5.0, [0.274061, 0.233539, 0.203029, 0.166226, 0.123144]),
        (0.1, [0.999664, 0.000335, 0.0, 0.0, 0.0]),
    ] {
        let setting = at(&figure, &[("temperature", t)]);
        let DemoView::Bars { figure: bars } = setting.view else {
            panic!("bars")
        };
        for (found, is) in bars.values.iter().zip(weights) {
            close(*found, is);
        }
        assert_eq!(bars.labels[0], "mat");
    }
    let half = at(&figure, &[("temperature", 0.5)]);
    assert_eq!(
        half.sentence,
        "At temperature 0.5 the largest weight is 0.79, on \u{201c}mat\u{201d}."
    );
    assert_eq!(
        half.about,
        "Softmax temperature demo \u{b7} temperature 0.5"
    );
    assert_eq!(half.words, ["0.5"]);
}

#[test]
fn attention_weights() {
    let figure = built_in(demos::ATTENTION);
    assert_eq!(
        figure.params[0].choices,
        ["The", "tired", "cat", "sat", "down"]
    );
    // What "cat" (the third word) and "down" (the fifth) attend to.
    for (word, t, row, sentence) in [
        (
            3.0,
            1.0,
            [0.024818, 0.792868, 0.024818, 0.078748, 0.078748],
            "At temperature 1, \u{201c}cat\u{201d} attends most to \u{201c}tired\u{201d}: 0.79.",
        ),
        (
            5.0,
            0.5,
            [0.000972, 0.000972, 0.000972, 0.991594, 0.005491],
            "At temperature 0.5, \u{201c}down\u{201d} attends most to \u{201c}sat\u{201d}: 0.99.",
        ),
    ] {
        let setting = at(&figure, &[("word", word), ("temperature", t)]);
        assert_eq!(setting.sentence, sentence);
        let DemoView::Grid {
            figure: grid,
            shades,
        } = setting.view
        else {
            panic!("a grid")
        };
        let lit = word as usize - 1;
        assert!(grid.highlight.iter().all(|c| c.row == lit as u32));
        assert_eq!(grid.highlight.len(), 5);
        assert_eq!((grid.columns.len(), grid.rows[0].len()), (6, 6));
        // Shades run from the smallest weight to the largest; recover the row from them.
        let all: Vec<f64> = shades.iter().flatten().copied().collect();
        assert!(all.iter().all(|v| (0.0..=1.0).contains(v)));
        let words: Vec<String> = row
            .iter()
            .map(|v: &f64| match *v < 0.005 {
                true => "under 0.01".into(),
                false => format!("{v:.2}"),
            })
            .collect();
        assert_eq!(grid.rows[lit][1..], words);
    }
    assert_eq!(
        at(&figure, &[]).about,
        "Attention weights demo \u{b7} word cat, temperature 1"
    );
}

#[test]
fn gradient_descent() {
    let figure = built_in(demos::DESCENT);
    for (rate, steps, start, w, loss, how) in [
        (0.3, 5.0, 3.0, 0.03072, 0.0009437184, ""),
        (1.1, 3.0, 3.0, -5.184, 26.873856, "overshoots further"),
        (1.0, 3.0, 2.0, -2.0, 4.0, "gets nowhere"),
        (0.75, 2.0, 4.0, 1.0, 1.0, "by less each time"),
    ] {
        let values = [("learning_rate", rate), ("steps", steps), ("start", start)];
        let setting = at(&figure, &values);
        assert!(setting.sentence.contains(how), "{}", setting.sentence);
        let DemoView::Plot { figure: plot } = setting.view else {
            panic!("a plot")
        };
        let last = plot.table.rows.last().unwrap();
        assert_eq!(
            *last,
            [
                format!("{steps}"),
                figures::number_words(w),
                figures::number_words(loss)
            ]
        );
        assert_eq!(plot.table.rows.len(), steps as usize + 1);
        match w.abs() <= 5.0 {
            true => close(plot.marks.last().unwrap().x, w),
            // Off the picture: in the numbers only.
            false => assert_eq!(plot.marks.len(), steps as usize),
        }
    }
    assert_eq!(
        at(&figure, &[]).sentence,
        "After 5 steps at learning rate 0.3, w is 0.03072 and the loss 0.0009437."
    );
    assert_eq!(
        at(&figure, &[("steps", 0.0)]).sentence,
        "Before any step, w is 3 and the loss 9."
    );
}

#[test]
fn learning_rate_schedule() {
    let figure = built_in(demos::SCHEDULE);
    for (peak, warmup, step, rate, phase) in [
        (0.0003, 100.0, 500.0, 0.000176047227, "falling"),
        (0.0003, 100.0, 50.0, 0.00015, "warming up"),
        (0.0003, 100.0, 100.0, 0.0003, "at its highest"),
        (0.0003, 100.0, 1000.0, 0.0, "at the end"),
        (0.001, 0.0, 500.0, 0.0005, "falling"),
        (0.001, 500.0, 750.0, 0.0005, "falling"),
    ] {
        let setting = at(
            &figure,
            &[("peak", peak), ("warmup", warmup), ("step", step)],
        );
        assert!(setting.sentence.ends_with(&format!("{phase}.")));
        let DemoView::Plot { figure: plot } = setting.view else {
            panic!("a plot")
        };
        let mark = &plot.marks[0];
        assert_eq!(mark.x, step);
        assert!(
            (mark.y.unwrap() - rate).abs() < 1e-12,
            "{}",
            setting.sentence
        );
        assert_eq!((plot.y_min, plot.y_max), (0.0, 0.001));
    }
    assert_eq!(
        at(&figure, &[]).sentence,
        "At step 500 the learning rate is 0.000176, 59% of the peak, falling."
    );
}

#[test]
fn sliders_keep_to_their_range_and_steps() {
    let figure = built_in(demos::SOFTMAX);
    for (asked, used) in [
        (0.0, 0.1),
        (99.0, 5.0),
        (0.34, 0.3),
        (0.30000001, 0.3),
        (f64::NAN, 1.0),
    ] {
        assert_eq!(at(&figure, &[("temperature", asked)]).values[0].value, used);
    }
    // A name it has no slider for changes nothing.
    assert_eq!(at(&figure, &[("heat", 3.0)]).values[0].value, 1.0);
    // A card may start a built-in demo elsewhere.
    let warm = demo(json!({"card": "Demo", "demo_id": demos::SOFTMAX,
                           "params": {"temperature": 2, "heat": 1}}));
    assert_eq!(warm.params[0].value, 2.0);
    assert!(!warm.source.contains("heat"));
    assert_eq!(at(&warm, &[]).words, ["2"]);
    assert!(demos::at("{", &[]).is_none());
    assert!(demos::at(r#"{"card":"Demo","demo_id":"other"}"#, &[]).is_none());
}

fn line_demo() -> Value {
    json!({
        "card": "Demo", "title": "A straight line", "x": [-2, 2],
        "series": [{"label": "y", "expr": "w*x + b"}],
        "params": [
            {"name": "w", "label": "slope", "min": -3, "max": 3, "step": 0.5, "value": 1},
            {"name": "b", "label": "shift", "min": -1, "max": 1, "step": 0.5, "value": 0},
        ],
        "alt": "A line you can tilt and lift.",
    })
}

fn table_demo() -> Value {
    json!({
        "card": "Demo", "title": "How far apart", "columns": ["a", "b"], "rows": ["c", "d"],
        "expr": "exp(-abs(row - col) / width)",
        "params": [{"name": "width", "label": "width", "min": 0.5, "max": 4, "step": 0.5, "value": 1}],
        "alt": "Near pairs weigh more.",
    })
}

#[test]
fn a_formula_demo_is_worked_out_at_each_setting() {
    let figure = demo(line_demo());
    assert!(figure.demo_id.is_none());
    let setting = at(&figure, &[("w", 2.0), ("b", 1.0)]);
    assert_eq!(
        setting.about,
        "A straight line demo \u{b7} slope 2, shift 1"
    );
    assert_eq!(
        setting.sentence,
        "At slope 2, shift 1, the highest value is 5, on y at x 2."
    );
    let DemoView::Plot { figure: steep } = setting.view else {
        panic!("a plot")
    };
    let DemoView::Plot { figure: flat } = at(&figure, &[("w", 0.0)]).view else {
        panic!("a plot")
    };
    // The axis holds what the sliders can reach, so it stays while they move.
    assert_eq!((steep.y_min, steep.y_max), (flat.y_min, flat.y_max));
    assert!(steep.y_min <= -7.0 && steep.y_max >= 7.0);

    // A setting that cannot be drawn keeps the line's name and says so.
    let mut card = line_demo();
    card["series"][0]["expr"] = json!("b / (w - x*0)");
    let setting = at(&demo(card), &[("w", 0.0)]);
    assert_eq!(
        setting.sentence,
        "At slope 0, shift 0, no line can be drawn."
    );
    let DemoView::Plot { figure: none } = setting.view else {
        panic!("a plot")
    };
    assert!(none.series[0].points.is_empty());
    assert!(none.table.rows.iter().all(|r| r[1].is_empty()));

    let table = demo(table_demo());
    let setting = at(&table, &[("width", 2.0)]);
    assert_eq!(
        setting.sentence,
        "At width 2, the largest cell is 1, at c and a."
    );
    let DemoView::Grid {
        figure: grid,
        shades,
    } = setting.view
    else {
        panic!("a grid")
    };
    // e^(-1/2).
    assert_eq!(grid.rows, [["c", "1", "0.6065"], ["d", "0.6065", "1"]]);
    assert_eq!(shades, [[0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]);
}

#[test]
fn what_a_demo_may_not_be() {
    let with = |base: Value, pointer: &str, value: Value| {
        let mut card = base;
        *card.pointer_mut(pointer).unwrap() = value;
        card
    };
    let one = |name: &str| json!({"name": name, "label": name, "min": 0, "max": 1, "step": 0.1, "value": 0});
    let mut four = line_demo();
    four["series"][0]["expr"] = json!("a+b+c+d+x");
    four["params"] = json!([one("a"), one("b"), one("c"), one("d")]);
    for card in [
        four,
        with(line_demo(), "/params", json!([])),
        with(line_demo(), "/params/0/name", json!("x")),
        with(line_demo(), "/params/0/name", json!("b")),
        with(line_demo(), "/params/0/min", json!(3)),
        with(line_demo(), "/params/0/step", json!(0)),
        with(line_demo(), "/params/0/step", json!(0.001)),
        with(line_demo(), "/params/0/value", json!(4)),
        with(line_demo(), "/params/0/label", json!("w".repeat(41))),
        // A slider that moves nothing.
        with(line_demo(), "/series/0/expr", json!("w*x")),
        with(line_demo(), "/series/0/expr", json!("w*x + b + q")),
        with(line_demo(), "/series/0/expr", json!("w/x + b")),
        with(table_demo(), "/expr", json!("width * x")),
        with(table_demo(), "/expr", json!("width / (row - col)")),
        with(table_demo(), "/expr", json!("row")),
        with(table_demo(), "/columns", json!([])),
        with(table_demo(), "/columns", json!(vec!["c"; 9])),
        with(table_demo(), "/rows", json!(vec!["r"; 13])),
        with(table_demo(), "/params/0/name", json!("row")),
        json!({"card": "Demo", "demo_id": "fourier"}),
        json!({"card": "Demo", "demo_id": demos::SOFTMAX, "params": [1]}),
    ] {
        assert!(figures::checked(&card).is_none(), "{card}");
    }
    for card in [line_demo(), table_demo()] {
        let kept = figures::checked(&card).expect("kept");
        assert_eq!(figures::checked(&kept), Some(kept.clone()));
    }
}

#[test]
fn a_model_gets_only_the_demos_listed_for_it() {
    let topics = |ids: &[&str]| ids.iter().map(|s| s.to_string()).collect::<Vec<_>>();
    assert!(demos::offered(&topics(&["math.jacobian"])).is_empty());
    let listed = demos::offered(&topics(&["math.softmax_logsumexp"]));
    assert_eq!(listed, [demos::SOFTMAX]);
    assert_eq!(
        demos::offered(&topics(&["train.training_loop"])),
        [demos::DESCENT, demos::SCHEDULE]
    );
    let offered = Offered {
        demos: &listed,
        ..Offered::default()
    };
    let block = json!({"cards": [
        {"card": "Demo", "demo_id": demos::DESCENT},
        {"card": "Demo", "demo_id": demos::SOFTMAX},
        line_demo(),
    ]});
    let out = cards::check(&block.to_string(), &offered);
    assert_eq!(out.cards.len(), 2);
    assert_eq!(out.cards[0]["demo_id"], demos::SOFTMAX);
    assert!(out.fallback.is_empty());
}

/// `cargo test --release --test demos -- --ignored --nocapture`
#[test]
#[ignore = "a measurement, for a release build"]
fn how_long_a_setting_takes() {
    let mut heavy = line_demo();
    heavy["series"] = (0..4)
        .map(|i| json!({"label": format!("l{i}"), "expr": "sigmoid(w*x + b) / (2 + sin(w*x*3))"}))
        .collect();
    let all = [
        built_in(demos::SOFTMAX),
        built_in(demos::ATTENTION),
        built_in(demos::DESCENT),
        built_in(demos::SCHEDULE),
        demo(line_demo()),
        demo(table_demo()),
        demo(heavy),
    ];
    for figure in all {
        let name = figure.demo_id.clone().unwrap_or(figure.title.clone());
        let p = &figure.params[0];
        let rounds = 500;
        let mut slowest = std::time::Duration::ZERO;
        let started = Instant::now();
        for i in 0..rounds {
            let value = p.min + (p.max - p.min) * f64::from(i % 50) / 49.0;
            let at_once = Instant::now();
            std::hint::black_box(at(&figure, &[(p.name.as_str(), value)]));
            slowest = slowest.max(at_once.elapsed());
        }
        println!(
            "{name}: mean {:?}, slowest {slowest:?}",
            started.elapsed() / rounds
        );
    }
}
