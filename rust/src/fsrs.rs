//! Port of `fsrs.mjs` with `DEFAULT_FSRS_PARAMS`. Cards stay JSON values so keys written by
//! other tools survive.

use serde_json::{json, Value};

use crate::util::{f, iso, num, parse_iso, round4, s};

const MS_PER_MIN: i64 = 60_000;
const MS_PER_DAY: i64 = 86_400_000;
const MIN_STABILITY: f64 = 0.1;
const FACTOR: f64 = 19.0 / 81.0;
const DECAY: f64 = -0.5;
const RETENTION: f64 = 0.9;
const MAX_INTERVAL: f64 = 36500.0;
const W: [f64; 19] = [
    0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604, 0.0046, 1.54575, 0.1192, 1.01925,
    1.9395, 0.11, 0.29605, 2.2698, 0.2315, 2.9898, 0.51655, 0.6621,
];

pub const AGAIN: u8 = 1;
pub const HARD: u8 = 2;
pub const GOOD: u8 = 3;
pub const EASY: u8 = 4;

// `Math.round`
fn js_round(x: f64) -> f64 {
    (x + 0.5).floor()
}

fn init_stability(rating: u8) -> f64 {
    W[usize::from(rating - 1)].max(MIN_STABILITY)
}

fn init_difficulty(rating: u8) -> f64 {
    (W[4] - (W[5] * f64::from(rating - 1)).exp() + 1.0).clamp(1.0, 10.0)
}

fn next_difficulty(d: f64, rating: u8) -> f64 {
    let delta = -W[6] * (f64::from(rating) - 3.0);
    let next = d + ((10.0 - d) * delta) / 9.0;
    (W[7] * init_difficulty(EASY) + (1.0 - W[7]) * next).clamp(1.0, 10.0)
}

fn short_term(stability: f64, rating: u8) -> f64 {
    let mut inc = (W[17] * (f64::from(rating) - 3.0 + W[18])).exp();
    if rating >= GOOD {
        inc = inc.max(1.0);
    }
    (stability * inc).max(MIN_STABILITY)
}

fn recall(d: f64, stability: f64, r: f64, rating: u8) -> f64 {
    let hard = if rating == HARD { W[15] } else { 1.0 };
    let easy = if rating == EASY { W[16] } else { 1.0 };
    let inc = W[8].exp()
        * (11.0 - d)
        * stability.powf(-W[9])
        * (((1.0 - r) * W[10]).exp() - 1.0)
        * hard
        * easy;
    let next = stability * (inc + 1.0);
    if next.is_finite() {
        next.max(MIN_STABILITY)
    } else {
        stability
    }
}

fn forget(d: f64, stability: f64, r: f64) -> f64 {
    let min = stability / (W[17] * W[18]).exp();
    let next =
        W[11] * d.powf(-W[12]) * ((stability + 1.0).powf(W[13]) - 1.0) * ((1.0 - r) * W[14]).exp();
    let bounded = if next.is_finite() {
        next.min(stability).min(min)
    } else {
        MIN_STABILITY
    };
    bounded.max(MIN_STABILITY)
}

pub fn retrievability(elapsed_days: f64, stability: f64) -> f64 {
    if !stability.is_finite() || stability <= 0.0 {
        return 0.0;
    }
    if !elapsed_days.is_finite() || elapsed_days <= 0.0 {
        return 1.0;
    }
    (1.0 + (FACTOR * elapsed_days) / stability)
        .powf(DECAY)
        .clamp(0.0, 1.0)
}

fn interval_days(stability: f64) -> f64 {
    let s = stability.max(MIN_STABILITY);
    let raw = (s / FACTOR) * (RETENTION.powf(1.0 / DECAY) - 1.0);
    js_round(raw).clamp(1.0, MAX_INTERVAL)
}

pub fn rating_from_outcome(correct: bool, confidence: Option<&str>) -> u8 {
    match (correct, confidence.map(str::trim)) {
        (false, _) => AGAIN,
        (true, Some(c)) if c.eq_ignore_ascii_case("low") => HARD,
        (true, Some(c)) if c.eq_ignore_ascii_case("high") => EASY,
        _ => GOOD,
    }
}

pub fn card_id(
    concept_id: Option<&str>,
    quiz_id: Option<&str>,
    lecture_id: Option<&str>,
) -> String {
    let q = quiz_id.filter(|q| !q.is_empty()).unwrap_or("item");
    let base = lecture_id.filter(|l| crate::course::is_lecture_id(l));
    if let Some(sup) = lecture_id.filter(|l| l.starts_with("SUP-")) {
        return format!("{sup}:{q}");
    }
    match (concept_id.filter(|c| !c.is_empty()), base) {
        (Some(c), Some(l)) => format!("{l}:{c}:{q}"),
        (Some(c), None) => format!("{c}:{q}"),
        (None, Some(l)) => format!("{l}:quiz:{q}"),
        (None, None) => format!("quiz:{q}"),
    }
}

pub fn new_card(
    card_id: &str,
    concept_id: Option<&str>,
    quiz_id: Option<&str>,
    lecture_id: Option<&str>,
) -> Value {
    let some = |v: Option<&str>| v.filter(|x| !x.is_empty()).map(str::to_string);
    let mut card = json!({
        "card_id": card_id,
        "concept_id": some(concept_id),
        "quiz_id": some(quiz_id),
        "stability": 0,
        "difficulty": 0,
        "due_at": null,
        "last_reviewed_at": null,
        "reps": 0,
        "lapses": 0,
        "state": "new",
    });
    if let Some(l) = some(lecture_id) {
        crate::util::set(&mut card, "lecture_id", l);
    }
    card
}

/// A timestamp stored as ISO text or epoch milliseconds.
fn to_ms(v: Option<&Value>) -> Option<i64> {
    match v? {
        Value::Number(n) => n.as_f64().filter(|x| x.is_finite()).map(|x| x as i64),
        Value::String(s) => parse_iso(s),
        _ => None,
    }
}

/// One FSRS review; returns the new card snapshot. `rating` is clamped to 1..=4.
pub fn review_card(card: &Value, rating: u8, now_ms: i64) -> Value {
    let rating = rating.clamp(AGAIN, EASY);
    let prev_state = s(card, "state")
        .filter(|state| ["learning", "review", "relearning"].contains(state))
        .unwrap_or("new");
    let count = |key: &str| f(card, key).filter(|x| x.fract() == 0.0 && *x >= 0.0);
    let prev_reps = count("reps").unwrap_or(0.0);
    let mut lapses = count("lapses").unwrap_or(0.0);
    let prev_s = f(card, "stability").filter(|x| *x > 0.0).unwrap_or(0.0);
    let prev_d = f(card, "difficulty")
        .filter(|x| *x >= 1.0)
        .map_or(0.0, |d| d.clamp(1.0, 10.0));
    let elapsed = to_ms(card.get("last_reviewed_at")).map_or(0.0, |last| {
        ((now_ms - last) as f64 / MS_PER_DAY as f64).max(0.0)
    });

    let days = |d: f64| (d * MS_PER_DAY as f64) as i64;
    let (stability, difficulty, state, delay) =
        if prev_state == "new" || prev_reps == 0.0 || prev_s <= 0.0 || prev_d <= 0.0 {
            let good = interval_days(init_stability(GOOD));
            let easy = (good + 1.0).max(interval_days(init_stability(EASY)));
            let (state, delay) = match rating {
                AGAIN => ("learning", MS_PER_MIN),
                HARD => ("learning", 10 * MS_PER_MIN),
                GOOD => ("review", days(good)),
                _ => ("review", days(easy.min(MAX_INTERVAL))),
            };
            (
                init_stability(rating),
                init_difficulty(rating),
                state,
                delay,
            )
        } else if prev_state == "learning" || prev_state == "relearning" {
            let next = |rating: u8| {
                if elapsed < 1.0 {
                    short_term(prev_s, rating)
                } else if rating == AGAIN {
                    forget(prev_d, prev_s, retrievability(elapsed, prev_s))
                } else {
                    recall(prev_d, prev_s, retrievability(elapsed, prev_s), rating)
                }
            };
            let stability = next(rating).clamp(MIN_STABILITY, MAX_INTERVAL);
            let good = interval_days(next(GOOD));
            let relearning = prev_state == "relearning";
            let (state, delay) = match rating {
                AGAIN => (prev_state, if relearning { 10 } else { 1 } * MS_PER_MIN),
                HARD => (prev_state, if relearning { 15 } else { 10 } * MS_PER_MIN),
                GOOD => ("review", days(good)),
                _ => {
                    let easy = (good + 1.0).max(interval_days(stability)).min(MAX_INTERVAL);
                    ("review", days(easy))
                }
            };
            (stability, next_difficulty(prev_d, rating), state, delay)
        } else {
            let r = retrievability(elapsed, prev_s);
            let difficulty = next_difficulty(prev_d, rating);
            if rating == AGAIN {
                let next = if elapsed < 1.0 {
                    prev_s.min(short_term(prev_s, rating))
                } else {
                    forget(prev_d, prev_s, r)
                };
                lapses += 1.0;
                (
                    next.clamp(MIN_STABILITY, MAX_INTERVAL),
                    difficulty,
                    "relearning",
                    10 * MS_PER_MIN,
                )
            } else {
                let next = |rating: u8| {
                    if elapsed < 1.0 {
                        short_term(prev_s, rating)
                    } else {
                        recall(prev_d, prev_s, r, rating)
                    }
                };
                let (s_hard, s_good, s_easy) = (next(HARD), next(GOOD), next(EASY));
                let hard = interval_days(s_hard);
                let mut good = interval_days(s_good);
                let mut easy = interval_days(s_easy);
                if hard >= good && good < MAX_INTERVAL {
                    good = MAX_INTERVAL.min(hard + 1.0);
                }
                if easy <= good && good < MAX_INTERVAL {
                    easy = MAX_INTERVAL.min(good + 1.0);
                }
                let (stability, delay) = match rating {
                    HARD => (s_hard, hard),
                    GOOD => (s_good, good),
                    _ => (s_easy, easy),
                };
                (
                    stability.clamp(MIN_STABILITY, MAX_INTERVAL),
                    difficulty,
                    "review",
                    days(delay),
                )
            }
        };

    let text = |key: &str| s(card, key).filter(|x| !x.is_empty()).map(str::to_string);
    let mut out = json!({
        "card_id": s(card, "card_id").unwrap_or_default(),
        "concept_id": text("concept_id"),
        "quiz_id": text("quiz_id"),
        "stability": num(round4(stability.clamp(MIN_STABILITY, MAX_INTERVAL))),
        "difficulty": num(round4(difficulty.clamp(1.0, 10.0))),
        "due_at": iso(now_ms + delay),
        "last_reviewed_at": iso(now_ms),
        "reps": num(prev_reps + 1.0),
        "lapses": num(lapses),
        "state": state,
    });
    for key in ["proposition_id", "lecture_id"] {
        if let Some(v) = text(key) {
            crate::util::set(&mut out, key, v);
        }
    }
    out
}

pub fn is_due(card: &Value, now_ms: i64) -> bool {
    if !card.is_object() {
        return false;
    }
    match card.get("due_at") {
        None | Some(Value::Null) => true,
        due => to_ms(due).is_some_and(|d| d <= now_ms),
    }
}

pub fn due_ms(card: &Value) -> Option<i64> {
    to_ms(card.get("due_at"))
}

/// Due cards, earliest first, then lower stability, then id.
pub fn due_cards<'a>(cards: impl Iterator<Item = &'a Value>, now_ms: i64) -> Vec<&'a Value> {
    let mut due: Vec<&Value> = cards.filter(|c| is_due(c, now_ms)).collect();
    due.sort_by(|a, b| {
        due_ms(a)
            .unwrap_or(0)
            .cmp(&due_ms(b).unwrap_or(0))
            .then(
                f(a, "stability")
                    .unwrap_or(0.0)
                    .total_cmp(&f(b, "stability").unwrap_or(0.0)),
            )
            .then_with(|| s(a, "card_id").cmp(&s(b, "card_id")))
    });
    due
}
