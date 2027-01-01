//! Port of `gap_engine.mjs`: probe and concept detection, classification, op planning,
//! timeline composition and the mastery arithmetic. Pure: no clock, files or randomness.

use std::sync::LazyLock;

use regex::Regex;
use serde_json::{json, Value};

use crate::course::{Concept, Course, Lecture};
use crate::policy::{probe_name, Policy};
use crate::util::{f, list, num, opt_num, round4, s};

pub const SEVERITIES: [&str; 6] = [
    "tangent", "stretch", "on_level", "minor", "moderate", "severe",
];
pub const REMEDIAL_TYPES: [&str; 4] = [
    "insert_bridge_card",
    "insert_pop_question",
    "add_warmup_review",
    "add_prereq_gate",
];

pub fn is_gap_severity(sev: &str) -> bool {
    matches!(sev, "minor" | "moderate" | "severe")
}

pub fn severity_rank(sev: &str) -> usize {
    SEVERITIES.iter().position(|s| *s == sev).unwrap_or(0)
}

pub fn lower(text: &str) -> String {
    text.to_lowercase()
        .replace(['\u{2018}', '\u{2019}', '\u{2bc}'], "'")
}

fn is_word(b: Option<&u8>) -> bool {
    b.is_some_and(|&b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_')
}

fn re(pattern: &str) -> Regex {
    // The patterns are literals in this file; tests exercise each one.
    Regex::new(pattern).unwrap_or_else(|e| unreachable!("bad built-in pattern: {e}"))
}

// JS lookarounds are checked by hand around these.
static ANALYTICAL: LazyLock<Regex> = LazyLock::new(|| {
    re(
        r"^(?:prove|proof|derive|derivation|deriving|asymptotic(?-u:\w)*|big-?o|trade-?offs?|critique|lower bound|upper bound|formally|rigorous(?-u:\w)*)",
    )
});
static COMPARATIVE: LazyLock<Regex> = LazyLock::new(|| {
    re(
        r"^(?:what(?:'s| is| are)? the (?:difference|intuition|reason|point|relationship|connection|purpose|advantage|benefit|motivation)|difference between)",
    )
});
static FOCUS_LEAD: LazyLock<Regex> = LazyLock::new(|| {
    re(
        r"(?:what(?:'s| exactly is| is| are| was| were| does| do)|whats|define|definition of|meaning of|explain what|explain|remind me what|never heard of|never seen|i don'?t know what|no idea what|what do you mean by|eli5)\s+(?:(?:is|are)\s+)?(?:(?:a|an|the|this|that|these|those|some)\s+)?",
    )
});

/// `pattern` (anchored) matching somewhere between non-word characters. Alternatives that
/// are prefixes of longer ones are retried at shorter lengths, as a backtracking engine would.
fn bounded_match(pattern: &Regex, q: &str) -> bool {
    let b = q.as_bytes();
    (0..b.len()).filter(|&i| q.is_char_boundary(i)).any(|i| {
        if i > 0 && is_word(b.get(i - 1)) {
            return false;
        }
        if !pattern.is_match(&q[i..]) {
            return false;
        }
        (i + 1..=b.len())
            .filter(|&end| q.is_char_boundary(end) && !is_word(b.get(end)))
            .any(|end| pattern.find(&q[i..end]).is_some_and(|m| m.end() == end - i))
    })
}

pub fn detect_probe(policy: &Policy, question: &str) -> &'static str {
    let q = format!(" {} ", lower(question).trim());
    if bounded_match(&ANALYTICAL, &q) {
        return "analytical";
    }
    if bounded_match(&COMPARATIVE, &q) {
        return "conceptual";
    }
    policy
        .probe_heuristics
        .iter()
        .find(|(_, patterns)| patterns.iter().any(|p| q.contains(p.as_str())))
        .map_or(policy.default_probe, |(probe, _)| probe)
}

struct Span<'a> {
    start: usize,
    end: usize,
    concept_id: &'a str,
    keyword: &'a str,
}

fn keyword_spans<'a>(course: &'a Course, q: &str, plurals: bool) -> Vec<Span<'a>> {
    let b = q.as_bytes();
    let mut spans = Vec::new();
    for (concept_id, kw) in &course.graph.keyword_index {
        let mut from = 0;
        while let Some(found) = q.get(from..).and_then(|rest| rest.find(kw.as_str())) {
            let start = from + found;
            from = start + q[start..].chars().next().map_or(1, char::len_utf8);
            let mut end = start + kw.len();
            if start > 0 && is_word(b.get(start - 1)) {
                continue;
            }
            if is_word(b.get(end)) {
                // Simple plurals only, on the fallback pass.
                if !plurals {
                    continue;
                }
                if b.get(end) == Some(&b's') && !is_word(b.get(end + 1)) {
                    end += 1;
                } else if b.get(end) == Some(&b'e')
                    && b.get(end + 1) == Some(&b's')
                    && !is_word(b.get(end + 2))
                {
                    end += 2;
                } else {
                    continue;
                }
            }
            spans.push(Span {
                start,
                end,
                concept_id,
                keyword: kw,
            });
        }
    }
    spans
}

fn focus_leads(q: &str) -> Vec<usize> {
    let mut leads = Vec::new();
    let mut from = 0;
    while let Some(m) = (from <= q.len())
        .then(|| FOCUS_LEAD.find_at(q, from))
        .flatten()
    {
        if m.start() > 0 && is_word(q.as_bytes().get(m.start() - 1)) {
            from = m.start() + 1;
            while !q.is_char_boundary(from) {
                from += 1;
            }
            continue;
        }
        leads.push(m.end());
        from = m.end();
    }
    leads
}

#[derive(Debug, Clone)]
pub struct Hit {
    pub concept_id: String,
    pub matched: String,
    length: usize,
    pub focus: bool,
    tier: f64,
    pub confidence: f64,
}

/// JavaScript's `localeCompare` order for concept ids: `_ . -` sort before digits and letters.
fn collate_key(id: &str) -> Vec<(u8, u8)> {
    id.bytes()
        .map(|b| match b {
            b'_' => (0, 0),
            b'-' => (0, 1),
            b'.' => (0, 2),
            b if b.is_ascii_digit() => (1, b),
            b => (2, b.to_ascii_lowercase()),
        })
        .collect()
}

pub fn detect_concepts(course: &Course, question: &str) -> Vec<Hit> {
    let q = lower(question);
    if q.trim().is_empty() {
        return Vec::new();
    }
    let mut spans = keyword_spans(course, &q, false);
    if spans.is_empty() {
        spans = keyword_spans(course, &q, true);
    }
    let leads = focus_leads(&q);
    let words = q.split_whitespace().count();
    let mut best: Vec<Hit> = Vec::new();
    for span in &spans {
        let length = q[span.start..span.end].encode_utf16().count();
        let inside = spans.iter().any(|o| {
            o.concept_id != span.concept_id
                && o.start <= span.start
                && span.end <= o.end
                && q[o.start..o.end].encode_utf16().count() > length
        });
        if inside {
            continue;
        }
        let focus = words <= 3
            || leads.iter().any(|&lead| {
                span.start >= lead && q[lead..span.start].split_whitespace().count() <= 2
            });
        match best.iter_mut().find(|h| h.concept_id == span.concept_id) {
            Some(prev) => {
                if length > prev.length || (length == prev.length && focus && !prev.focus) {
                    prev.matched = span.keyword.to_string();
                    prev.length = length;
                    prev.focus |= focus;
                } else if focus {
                    prev.focus = true;
                }
            }
            None => best.push(Hit {
                concept_id: span.concept_id.to_string(),
                matched: span.keyword.to_string(),
                length,
                focus,
                tier: course.graph.get(span.concept_id).map_or(0.0, |c| c.tier),
                confidence: 0.0,
            }),
        }
    }
    for hit in &mut best {
        let multi = hit.matched.contains([' ', '-', '.', '_']);
        let base = if hit.length >= 6 || multi {
            1.0
        } else if hit.length >= 3 {
            0.8
        } else {
            0.5
        };
        hit.confidence = if hit.focus { f64::max(base, 0.9) } else { base };
    }
    best.sort_by(|a, b| {
        b.focus
            .cmp(&a.focus)
            .then(b.length.cmp(&a.length))
            .then(a.tier.total_cmp(&b.tier))
            .then_with(|| collate_key(&a.concept_id).cmp(&collate_key(&b.concept_id)))
    });
    // A question that spells out a concept's own title means that concept, whatever shorter
    // keyword of another concept it also contains. The plugin's vectors never do this.
    // Applied only when another concept would otherwise come first.
    let named = named_title(course, &q)
        .filter(|(c, _)| best.first().is_none_or(|h| h.concept_id != c.concept_id));
    if let Some((concept, length)) = named {
        let hit = Hit {
            concept_id: concept.concept_id.clone(),
            matched: concept.title.clone(),
            length,
            focus: true,
            tier: concept.tier,
            confidence: 1.0,
        };
        best.retain(|h| h.concept_id != hit.concept_id);
        best.insert(0, hit);
    }
    best.truncate(6);
    best
}

/// Words of a text for title matching: lower case, without plural or "-ing" endings.
fn stems(text: &str) -> Vec<String> {
    lower(text)
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .map(|w| {
            let w = w.strip_suffix("ing").filter(|s| s.len() >= 4).unwrap_or(w);
            let w = w.strip_suffix('s').filter(|s| s.len() >= 3).unwrap_or(w);
            w.to_string()
        })
        .collect()
}

/// The concept whose title, without its parenthesis or subtitle, the question quotes word
/// for word (two words or more); the longest such title wins.
fn named_title<'a>(course: &'a Course, question: &str) -> Option<(&'a Concept, usize)> {
    let words = stems(question);
    course
        .graph
        .list
        .iter()
        .filter_map(|c| {
            let core = c.title.split(['(', ':']).next().unwrap_or_default();
            let title = stems(core);
            let quoted = title.len() >= 2 && words.windows(title.len()).any(|w| w == title);
            quoted.then(|| (c, core.trim().encode_utf16().count()))
        })
        .max_by_key(|(_, length)| *length)
}

pub fn lecture_tier(lecture: Option<&Lecture>, segment_id: Option<&str>) -> f64 {
    let segment = lecture.zip(segment_id).and_then(|(l, id)| l.segment(id));
    segment
        .and_then(|s| s.tier)
        .unwrap_or_else(|| lecture.map_or(1.0, |l| l.expected_tier))
}

pub fn relation_of(course: &Course, lecture: Option<&Lecture>, concept_id: &str) -> &'static str {
    let Some(l) = lecture else {
        return "unrelated";
    };
    let has = |list: &[String]| list.iter().any(|c| c == concept_id);
    if has(&l.teaches) || has(&l.previews) {
        "taught"
    } else if has(&l.reviews) {
        "reviewed"
    } else if has(&l.assumes) {
        "assumed"
    } else if course.closure_has(&l.lecture_id, concept_id) {
        "ancestor"
    } else if course.first_taught(concept_id) > course.index_of(&l.lecture_id) {
        "future"
    } else {
        "unrelated"
    }
}

/// The contrast record of one (lecture segment, concept, probe).
#[derive(Debug, Clone)]
pub struct Record {
    pub concept_id: Option<String>,
    pub t_lec: f64,
    pub t_q: Option<f64>,
    pub contrast_delta: Option<f64>,
    pub relation: String,
    pub depth: f64,
    pub probe: String,
    pub probe_weight: f64,
    pub mastery_before: Option<f64>,
    pub gap_score: f64,
    pub severity: String,
}

impl Record {
    pub fn to_json(&self) -> Value {
        json!({
            "concept_id": self.concept_id,
            "t_lec": num(self.t_lec),
            "t_q": opt_num(self.t_q),
            "contrast_delta": opt_num(self.contrast_delta),
            "relation": self.relation,
            "depth": num(self.depth),
            "probe": self.probe,
            "probe_weight": num(self.probe_weight),
            "mastery_before": opt_num(self.mastery_before),
            "gap_score": num(self.gap_score),
            "severity": self.severity,
        })
    }

    pub fn from_json(v: &Value) -> Record {
        let text = |k: &str, d: &str| s(v, k).unwrap_or(d).to_string();
        Record {
            concept_id: s(v, "concept_id").map(str::to_string),
            t_lec: f(v, "t_lec").unwrap_or(1.0),
            t_q: f(v, "t_q"),
            contrast_delta: f(v, "contrast_delta"),
            relation: text("relation", "unrelated"),
            depth: f(v, "depth").unwrap_or(0.0),
            probe: probe_name(s(v, "probe").unwrap_or_default())
                .unwrap_or("analytical")
                .to_string(),
            probe_weight: f(v, "probe_weight").unwrap_or(0.0),
            mastery_before: f(v, "mastery_before"),
            gap_score: f(v, "gap_score").unwrap_or(0.0),
            severity: text("severity", "tangent"),
        }
    }
}

/// `mastery` of `None` means no evidence: the course prior is used.
pub fn classify(
    course: &Course,
    lecture_id: &str,
    segment_id: Option<&str>,
    concept_id: Option<&str>,
    probe: &str,
    mastery: Option<f64>,
) -> Record {
    let pol = &course.policy;
    let lecture = course.lecture(lecture_id);
    let t_lec = lecture_tier(lecture, segment_id);
    let probe_weight = pol.probe_weight(probe);
    let Some(concept) = concept_id.and_then(|id| course.graph.get(id)) else {
        return Record {
            concept_id: None,
            t_lec,
            t_q: None,
            contrast_delta: None,
            relation: "unrelated".into(),
            depth: 0.0,
            probe: probe.into(),
            probe_weight,
            mastery_before: None,
            gap_score: 0.0,
            severity: "tangent".into(),
        };
    };
    let m = mastery.map_or(pol.mastery_prior, |m| m.clamp(0.0, 1.0));
    let contrast_delta = t_lec - concept.tier;
    let relation = relation_of(course, lecture, &concept.concept_id);
    let (mut depth, mut gap_score) = (0.0, 0.0);
    let severity = match relation {
        "taught" => "on_level",
        "future" => "stretch",
        "unrelated" => "tangent",
        _ => {
            depth = if contrast_delta >= 1.0 {
                contrast_delta
            } else {
                pol.same_tier_prerequisite_depth
            };
            gap_score = round4(depth * probe_weight * (1.0 - m));
            if gap_score < pol.severity_minor {
                "on_level"
            } else if gap_score < pol.severity_moderate {
                "minor"
            } else if gap_score < pol.severity_severe {
                "moderate"
            } else {
                "severe"
            }
        }
    };
    Record {
        concept_id: Some(concept.concept_id.clone()),
        t_lec,
        t_q: Some(concept.tier),
        contrast_delta: Some(contrast_delta),
        relation: relation.into(),
        depth,
        probe: probe.into(),
        probe_weight,
        mastery_before: Some(round4(m)),
        gap_score,
        severity: severity.into(),
    }
}

pub fn confidence_adjusted_alpha(base: f64, correct: bool, confidence: Option<&str>) -> f64 {
    let base = base.clamp(0.0, 1.0);
    match (correct, confidence) {
        (false, Some("high")) => round4(f64::min(f64::max(base, 0.6), base * 1.6)),
        (false, Some("low")) => round4(base * 0.85),
        (true, Some("high")) => round4(f64::min(f64::max(base, 0.55), base * 1.35)),
        (true, Some("low")) => round4(base * 0.55),
        _ => base,
    }
}

pub fn update_mastery(
    policy: &Policy,
    before: Option<f64>,
    target: f64,
    weight: f64,
    alpha: Option<f64>,
) -> f64 {
    let m0 = before.unwrap_or(policy.mastery_prior);
    let alpha = alpha.map_or(policy.alpha, |a| a.clamp(0.0, 1.0));
    round4((m0 + alpha * weight * (target - m0)).clamp(0.0, 1.0))
}

fn next_dependents<'a>(
    course: &'a Course,
    lecture_id: &str,
    concept: &str,
    k: usize,
) -> Vec<&'a str> {
    let Some(start) = course.index_of(lecture_id) else {
        return Vec::new();
    };
    course.lecture_ids[start + 1..]
        .iter()
        .filter(|id| {
            course
                .lecture(id)
                .is_some_and(|l| l.assumes.iter().chain(&l.reviews).any(|c| c == concept))
        })
        .take(k)
        .map(String::as_str)
        .collect()
}

/// Unproven prerequisites, breadth-first with bounded depth.
pub fn frontier(
    course: &Course,
    concept_id: &str,
    mastery_of: &dyn Fn(&str) -> Option<f64>,
) -> Vec<String> {
    let pol = &course.policy;
    let mut out: Vec<String> = Vec::new();
    let mut level = vec![concept_id.to_string()];
    let mut depth = 0;
    while depth < pol.frontier_max_depth
        && !level.is_empty()
        && out.len() < pol.frontier_max_questions
    {
        let mut next = Vec::new();
        for c in &level {
            for p in course.graph.get(c).iter().flat_map(|c| &c.prerequisites) {
                if mastery_of(p).is_none_or(|m| m < pol.frontier_mastery_below) && !out.contains(p)
                {
                    out.push(p.clone());
                    next.push(p.clone());
                }
            }
        }
        level = next;
        depth += 1;
    }
    out.truncate(pol.frontier_max_questions);
    out
}

#[derive(Debug, Clone)]
pub struct PlanOp {
    pub lecture_id: String,
    pub op_type: &'static str,
    pub segment_id: Option<String>,
    pub position: &'static str,
    pub est_min: i64,
    pub payload: Value,
}

#[derive(Debug, Clone, Default)]
pub struct Plan {
    pub ops: Vec<PlanOp>,
    pub frontier: Vec<String>,
}

/// The ops a classification warrants, in the order `planOps` emits them.
pub fn plan_ops(
    course: &Course,
    lecture_id: &str,
    segment_id: Option<&str>,
    record: &Record,
    mastery_of: &dyn Fn(&str) -> Option<f64>,
) -> Plan {
    let pol = &course.policy;
    let mut plan = Plan::default();
    let Some(concept) = record
        .concept_id
        .as_deref()
        .and_then(|id| course.graph.get(id))
    else {
        return plan;
    };
    if course.index_of(lecture_id).is_none() {
        return plan;
    }
    let cid = concept.concept_id.as_str();
    let sev = record.severity.as_str();
    let segment = segment_id.filter(|id| {
        course
            .lecture(lecture_id)
            .is_some_and(|l| l.segment(id).is_some())
    });

    let op = |lecture: &str, op_type: &'static str, start: bool, payload: Value| PlanOp {
        lecture_id: lecture.to_string(),
        op_type,
        segment_id: segment.filter(|_| !start).map(str::to_string),
        position: match (start, segment) {
            (true, _) => "start",
            (false, Some(_)) => "after",
            (false, None) => "end",
        },
        est_min: pol.est_min(op_type),
        payload,
    };
    let pop = |cid: &str, i: usize, diagnostic: bool| {
        let rq = course.graph.get(cid)?.pops.get(i)?;
        let mut payload = json!({
            "concept_id": cid,
            "quiz_id": rq.quiz_id,
            "type": if rq.numeric { "numeric" } else { "mcq" },
            "prompt": rq.prompt,
            "explanation": rq.explanation,
        });
        if rq.numeric {
            crate::util::set(&mut payload, "answer", num(rq.answer));
            crate::util::set(&mut payload, "tolerance", num(rq.tolerance));
        } else {
            crate::util::set(&mut payload, "choices", rq.choices.clone());
            crate::util::set(&mut payload, "answer_index", rq.answer_index);
        }
        if diagnostic {
            crate::util::set(&mut payload, "diagnostic", true);
            crate::util::set(&mut payload, "on_incorrect", "open_gap");
        }
        Some(op(lecture_id, "insert_pop_question", false, payload))
    };
    let quiz_ids: Vec<&str> = concept.pops.iter().map(|q| q.quiz_id.as_str()).collect();
    let warmup = |lid: &str| {
        op(
            lid,
            "add_warmup_review",
            true,
            json!({
                "concept_id": cid,
                "title": format!("Warm-up: {}", concept.title),
                "body_md": format!("You asked about this in {lecture_id}. Two-minute refresher before it is used here:\n\n{}", concept.summary),
                "quiz_ids": quiz_ids,
                "resources": concept.resources,
            }),
        )
    };
    let gate = |lid: &str| {
        op(
            lid,
            "add_prereq_gate",
            true,
            json!({
                "concept_id": cid,
                "title": format!("Check before you start: {}", concept.title),
                "body_md": format!("This lecture leans on {}. Answer both questions; if either is missed, open the bridge first.", concept.title),
                "quiz_ids": quiz_ids,
                "pass_rule": { "min_correct": quiz_ids.len().min(2), "of": quiz_ids.len() },
                "on_fail": "open_bridge",
            }),
        )
    };

    match sev {
        "minor" => plan.ops.extend(pop(cid, 0, false)),
        "moderate" | "severe" => {
            if sev == "severe" {
                plan.frontier = frontier(course, cid, mastery_of);
                for p in plan.frontier.iter().rev() {
                    plan.ops.extend(pop(p, 0, true));
                }
            }
            plan.ops.push(op(
                lecture_id,
                "insert_bridge_card",
                false,
                json!({
                    "concept_id": cid,
                    "title": format!("Bridge: {}", concept.title),
                    "body_md": concept.summary,
                    "resources": concept.resources,
                }),
            ));
            plan.ops.extend(pop(cid, 0, false));
            plan.ops.extend(pop(cid, 1, false));
            let k = if sev == "severe" {
                pol.future_severe
            } else {
                pol.future_moderate
            };
            for (i, lid) in next_dependents(course, lecture_id, cid, k)
                .into_iter()
                .enumerate()
            {
                plan.ops.push(if sev == "severe" && i == 0 {
                    gate(lid)
                } else {
                    warmup(lid)
                });
            }
        }
        "stretch" => {
            let home = course.first_taught(cid).map(|i| &course.lecture_ids[i]);
            let covered = home.map_or(String::new(), |h| format!("\n\nCovered in full in {h}."));
            plan.ops.push(op(
                lecture_id,
                "insert_stretch_card",
                false,
                json!({
                    "concept_id": cid,
                    "title": format!("Ahead of the curve: {}", concept.title),
                    "body_md": format!("{}{covered}", concept.summary),
                    "resources": concept.resources,
                }),
            ));
        }
        "tangent" => {
            for lid in next_dependents(course, lecture_id, cid, 1) {
                plan.ops.push(warmup(lid));
            }
        }
        _ => {}
    }
    plan
}

#[derive(Debug, Clone)]
pub struct Candidate {
    pub hit: Hit,
    pub record: Record,
    pub title: String,
}

#[derive(Debug, Clone)]
pub struct Analysis {
    pub probe: &'static str,
    pub candidates: Vec<Candidate>,
    pub record: Record,
    pub plan: Plan,
    pub clear: bool,
    pub actionable: bool,
}

/// `analyzeQuestion`: the immediate local analysis of a pinned question.
pub fn analyze(
    course: &Course,
    lecture_id: &str,
    segment_id: Option<&str>,
    question: &str,
    mastery_of: &dyn Fn(&str) -> Option<f64>,
) -> Analysis {
    let probe = detect_probe(&course.policy, question);
    let score = |cid: Option<&str>| {
        classify(
            course,
            lecture_id,
            segment_id,
            cid,
            probe,
            cid.and_then(mastery_of),
        )
    };
    let candidates: Vec<Candidate> = detect_concepts(course, question)
        .into_iter()
        .map(|hit| Candidate {
            record: score(Some(&hit.concept_id)),
            title: course
                .graph
                .get(&hit.concept_id)
                .map_or_else(String::new, |c| c.title.clone()),
            hit,
        })
        .collect();
    let primary = candidates.first();
    let record = primary.map_or_else(|| score(None), |c| c.record.clone());
    let plan = plan_ops(course, lecture_id, segment_id, &record, mastery_of);
    let clear = primary.is_some_and(|c| c.hit.confidence >= course.policy.local_confidence_min);
    Analysis {
        probe,
        actionable: clear && !plan.ops.is_empty(),
        candidates,
        record,
        plan,
        clear,
    }
}

/// The analysis of a concept the learner named (R9.7), with no text detection.
pub fn analyze_chosen(
    course: &Course,
    lecture_id: &str,
    segment_id: Option<&str>,
    concept_id: &str,
    probe: &'static str,
    mastery_of: &dyn Fn(&str) -> Option<f64>,
) -> Analysis {
    let record = classify(
        course,
        lecture_id,
        segment_id,
        Some(concept_id),
        probe,
        mastery_of(concept_id),
    );
    let plan = plan_ops(course, lecture_id, segment_id, &record, mastery_of);
    let concept = course.graph.get(concept_id);
    let title = concept.map_or_else(String::new, |c| c.title.clone());
    let hit = Hit {
        concept_id: concept_id.to_string(),
        matched: title.clone(),
        length: title.len(),
        focus: true,
        tier: concept.map_or(0.0, |c| c.tier),
        confidence: 1.0,
    };
    Analysis {
        probe,
        actionable: !plan.ops.is_empty(),
        candidates: vec![Candidate {
            hit,
            record: record.clone(),
            title,
        }],
        record,
        plan,
        clear: true,
    }
}

// ---------------------------------------------------------------- overlay arithmetic

/// Minutes an overlay adds to its lecture (active and completed ops).
pub fn overlay_minutes(overlay: &Value) -> f64 {
    list(overlay, "ops")
        .iter()
        .filter(|op| matches!(s(op, "status"), Some("active" | "completed")))
        .map(|op| f(op, "est_min").unwrap_or(0.0))
        .sum()
}

#[derive(Debug, Default)]
pub struct Timeline<'a> {
    pub start: Vec<&'a Value>,
    /// One `(before, after)` pair per base segment, in order.
    pub segments: Vec<(Vec<&'a Value>, Vec<&'a Value>)>,
    pub end: Vec<&'a Value>,
}

/// `composeTimeline`: active and completed ops placed at base anchors in `seq` order.
pub fn compose<'a>(lecture: &Lecture, overlay: &'a Value) -> Timeline<'a> {
    let mut ops: Vec<&Value> = list(overlay, "ops")
        .iter()
        .filter(|op| matches!(s(op, "status"), Some("active" | "completed")))
        .collect();
    ops.sort_by(|a, b| {
        f(a, "seq")
            .unwrap_or(0.0)
            .total_cmp(&f(b, "seq").unwrap_or(0.0))
    });
    let mut out = Timeline {
        segments: lecture
            .segments
            .iter()
            .map(|_| Default::default())
            .collect(),
        ..Timeline::default()
    };
    for op in ops {
        let anchor = op.get("anchor").unwrap_or(&Value::Null);
        let position = s(anchor, "position").unwrap_or_default();
        let index = s(anchor, "segment_id")
            .and_then(|id| lecture.segments.iter().position(|s| s.segment_id == id));
        match (position, index) {
            ("start", _) => out.start.push(op),
            ("before", Some(i)) => out.segments[i].0.push(op),
            ("end", _) | (_, None) => out.end.push(op),
            (_, Some(i)) => out.segments[i].1.push(op),
        }
    }
    out
}
