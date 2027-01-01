//! `resolvePolicy` from `gap_engine.mjs`: the course's `gap_policy` over the defaults.

use serde_json::Value;

use crate::util::{f, list, s};

pub const PROBES: [&str; 4] = ["definitional", "procedural", "conceptual", "analytical"];
pub const OP_TYPES: [&str; 9] = [
    "insert_bridge_card",
    "insert_pop_question",
    "insert_resource",
    "add_warmup_review",
    "add_prereq_gate",
    "annotate_segment",
    "insert_stretch_card",
    "suggest_skip",
    "insert_lesson",
];
const DEFAULT_EST: [f64; 9] = [4.0, 1.0, 0.0, 3.0, 3.0, 0.0, 2.0, 0.0, 20.0];
const DEFAULT_WEIGHTS: [f64; 4] = [1.0, 0.75, 0.5, 0.25];

#[derive(Debug, Clone)]
pub struct Policy {
    pub mastery_prior: f64,
    probe_weights: [f64; 4],
    pub default_probe: &'static str,
    pub probe_heuristics: Vec<(&'static str, Vec<String>)>,
    pub same_tier_prerequisite_depth: f64,
    pub severity_minor: f64,
    pub severity_moderate: f64,
    pub severity_severe: f64,
    pub overlay_cap_min: f64,
    op_est_min: [i64; 9],
    pub future_moderate: usize,
    pub future_severe: usize,
    pub frontier_max_depth: usize,
    pub frontier_max_questions: usize,
    pub frontier_mastery_below: f64,
    pub alpha: f64,
    pub consecutive_correct: f64,
    pub min_mastery: f64,
    pub proficient: f64,
    pub mastered: f64,
    pub local_confidence_min: f64,
}

fn default_heuristics() -> Vec<(&'static str, Vec<String>)> {
    let owned = |p: &[&str]| p.iter().map(|x| x.to_string()).collect();
    vec![
        (
            "definitional",
            owned(&[
                "what is ",
                "what's ",
                "what are ",
                "whats ",
                "what does ",
                "define ",
                "definition of",
                "meaning of",
                "never heard of",
                "never seen ",
                "remind me what",
                "eli5",
                "what do you mean by",
                "i don't know what",
                "i dont know what",
                "no idea what",
                "explain what ",
            ]),
        ),
        (
            "procedural",
            owned(&[
                "how do i ",
                "how do you ",
                "how do we ",
                "how to ",
                "how can i ",
                "how is it computed",
                "how would i ",
                "steps to ",
                "how does one ",
            ]),
        ),
        (
            "conceptual",
            owned(&[
                "why ",
                "how come",
                "intuition",
                "what happens if",
                "difference between",
                "how does ",
                "how is ",
                "when should",
                "when would",
            ]),
        ),
    ]
}

pub fn probe_name(name: &str) -> Option<&'static str> {
    PROBES.into_iter().find(|p| *p == name)
}

impl Policy {
    pub fn probe_weight(&self, probe: &str) -> f64 {
        let index = PROBES
            .iter()
            .position(|p| *p == probe)
            .or_else(|| PROBES.iter().position(|p| *p == self.default_probe));
        index.map_or(0.25, |i| self.probe_weights[i])
    }

    pub fn est_min(&self, op_type: &str) -> i64 {
        OP_TYPES
            .iter()
            .position(|t| *t == op_type)
            .map_or(0, |i| self.op_est_min[i])
    }

    pub fn resolve(raw: &Value) -> Policy {
        let null = Value::Null;
        let sub = |key: &str| raw.get(key).filter(|v| v.is_object()).unwrap_or(&null);
        let num = |v: &Value, key: &str, d: f64| f(v, key).unwrap_or(d);
        // `Math.round`
        let rounded = |x: f64| (x + 0.5).floor();

        let mut probe_weights = DEFAULT_WEIGHTS;
        for (i, probe) in PROBES.iter().enumerate() {
            probe_weights[i] = num(sub("probe_weights"), probe, DEFAULT_WEIGHTS[i]);
        }
        let mut op_est_min = [0i64; 9];
        for (i, t) in OP_TYPES.iter().enumerate() {
            op_est_min[i] = rounded(num(sub("op_est_min"), t, DEFAULT_EST[i])).max(0.0) as i64;
        }
        let rules: Vec<(&'static str, Vec<String>)> = list(raw, "probe_heuristics")
            .iter()
            .filter_map(|r| {
                let probe = probe_name(s(r, "probe")?)?;
                let patterns = r.get("patterns")?.as_array()?;
                let patterns = patterns
                    .iter()
                    .filter_map(Value::as_str)
                    .filter(|x| !x.trim().is_empty())
                    .map(str::to_lowercase)
                    .collect();
                Some((probe, patterns))
            })
            .collect();
        let th = sub("severity_thresholds");
        let fw = sub("frontier_walk");
        let future = sub("future_lectures");
        let resolution = sub("gap_resolution");
        let status = sub("status_thresholds");
        Policy {
            mastery_prior: num(raw, "mastery_prior", 0.3).clamp(0.0, 1.0),
            probe_weights,
            default_probe: s(raw, "default_probe")
                .and_then(probe_name)
                .unwrap_or("analytical"),
            probe_heuristics: if rules.is_empty() {
                default_heuristics()
            } else {
                rules
            },
            same_tier_prerequisite_depth: num(raw, "same_tier_prerequisite_depth", 0.5).max(0.0),
            severity_minor: num(th, "minor", 0.25),
            severity_moderate: num(th, "moderate", 0.6),
            severity_severe: num(th, "severe", 1.2),
            overlay_cap_min: num(raw, "overlay_cap_min", 30.0).max(0.0),
            op_est_min,
            future_moderate: rounded(num(future, "moderate", 1.0)).max(0.0) as usize,
            future_severe: rounded(num(future, "severe", 2.0)).max(0.0) as usize,
            frontier_max_depth: rounded(num(fw, "max_depth", 2.0)).clamp(0.0, 12.0) as usize,
            frontier_max_questions: rounded(num(fw, "max_questions", 3.0)).clamp(0.0, 20.0)
                as usize,
            frontier_mastery_below: num(fw, "mastery_below", 0.6).clamp(0.0, 1.0),
            alpha: num(sub("mastery_update"), "alpha", 0.3).clamp(0.0, 1.0),
            consecutive_correct: rounded(num(resolution, "consecutive_correct", 2.0)).max(1.0),
            min_mastery: num(resolution, "min_mastery", 0.6),
            proficient: num(status, "proficient", 0.6),
            mastered: num(status, "mastered", 0.8),
            local_confidence_min: num(raw, "local_confidence_min", 0.7),
        }
    }
}
