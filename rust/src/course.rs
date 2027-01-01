//! Port of `curriculum_loader.mjs`: course index, concept graph and lectures.
//!
//! Course content is untrusted: ids and file paths are validated before use.

use std::collections::{HashMap, HashSet};

use serde_json::Value;

use crate::api::types::{ErrorKind, StepKind};
use crate::error::{err, Result};
use crate::policy::Policy;
use crate::util::{f, list, s, sha256_hex, string, strs};

pub const MAX_MEDIA_BYTES: u64 = 32 * 1024 * 1024;

const NEWER: &str = "unsupported course";

fn newer(detail: impl std::fmt::Display) -> crate::api::types::StudioError {
    err(ErrorKind::NeedsNewerApp, format!("{NEWER}: {detail}"))
}

/// `^(?!.*\.\.)[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$`, minus prototype names.
pub fn is_safe_id(v: &str) -> bool {
    let mut bytes = v.bytes();
    bytes.next().is_some_and(|b| b.is_ascii_alphanumeric())
        && v.len() <= 128
        && bytes.all(|b| b.is_ascii_alphanumeric() || b"._:-".contains(&b))
        && !v.contains("..")
        && !["__proto__", "constructor", "prototype"].contains(&v)
}

pub fn is_lecture_id(v: &str) -> bool {
    v.len() == 3 && v.starts_with('L') && v[1..].bytes().all(|b| b.is_ascii_digit())
}

/// Where the papers' conversations are kept, beside the courses' (R29.12).
pub const PAPERS_DIR: &str = "papers";

pub fn is_series_id(v: &str) -> bool {
    let ok = |b: u8| b.is_ascii_lowercase() || b.is_ascii_digit();
    let mut bytes = v.bytes();
    v != PAPERS_DIR
        && bytes.next().is_some_and(ok)
        && v.len() <= 64
        && bytes.all(|b| ok(b) || b == b'_' || b == b'-')
}

/// A relative path that stays inside its root and is safe to put in a URL.
pub fn is_safe_path(p: &str) -> bool {
    !p.is_empty()
        && p.len() <= 200
        && p.split('/').all(|part| {
            !part.is_empty()
                && part != "."
                && part != ".."
                && !part.ends_with('.')
                && part
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
        })
}

/// `^lecture_[0-9]{2}/[A-Za-z0-9_-]+\.(mp4|png|jpg|webp)$`
pub fn is_media_file(p: &str) -> bool {
    let Some(rest) = p.strip_prefix("lecture_") else {
        return false;
    };
    let Some((dir, name)) = rest.split_once('/') else {
        return false;
    };
    let Some((stem, ext)) = name.rsplit_once('.') else {
        return false;
    };
    dir.len() == 2
        && dir.bytes().all(|b| b.is_ascii_digit())
        && !stem.is_empty()
        && stem
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
        && ["mp4", "png", "jpg", "webp"].contains(&ext)
}

/// An `https:` URL without credentials, or `None`.
pub fn https_url(v: Option<&str>) -> Option<String> {
    let v = v?;
    let rest = v.strip_prefix("https://")?;
    let host = rest.split(['/', '?', '#']).next()?;
    let clean = v.len() <= 2048 && !v.chars().any(|c| c.is_control() || c.is_whitespace());
    (clean && !host.is_empty() && !host.contains('@')).then(|| v.to_string())
}

fn youtube_id(m: &Value) -> Option<String> {
    let valid = |id: &str| {
        id.len() == 11
            && id
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
    };
    let direct = s(m, "youtube_id").or_else(|| s(m, "video_id"));
    if let Some(id) = direct.filter(|id| valid(id)) {
        return Some(id.to_string());
    }
    let url = s(m, "url").or_else(|| s(m, "youtube_url"))?;
    ["youtu.be/", "?v=", "&v=", "/embed/", "/live/"]
        .iter()
        .find_map(|marker| {
            let tail = &url[url.find(marker)? + marker.len()..];
            let id = tail.get(..11)?;
            let ends = tail[11..].chars().next().is_none_or(|c| "?&#/".contains(c));
            (valid(id) && ends).then(|| id.to_string())
        })
}

fn first<'a>(v: &'a Value, keys: &[&str]) -> &'a str {
    keys.iter()
        .find_map(|k| s(v, k).filter(|x| !x.is_empty()))
        .unwrap_or_default()
}

#[derive(Debug, Clone)]
pub struct Resource {
    pub resource_id: String,
    pub title: String,
    pub kind: String,
    pub authors: Option<String>,
    pub year: Option<i32>,
    pub url: Option<String>,
    /// For the paper test (R29.4).
    pub arxiv_id: Option<String>,
    pub pdf_url: Option<String>,
}

#[derive(Debug, Clone)]
pub struct PopQuestion {
    pub quiz_id: String,
    pub numeric: bool,
    pub prompt: String,
    pub explanation: String,
    pub choices: Vec<String>,
    pub answer_index: usize,
    pub answer: f64,
    pub tolerance: f64,
}

#[derive(Debug, Clone)]
pub struct Concept {
    pub concept_id: String,
    pub title: String,
    pub tier: f64,
    pub prerequisites: Vec<String>,
    pub keywords: Vec<String>,
    pub taught_in: Option<String>,
    pub summary: String,
    /// Normalised resource references, copied verbatim into op payloads.
    pub resources: Vec<Value>,
    pub pops: Vec<PopQuestion>,
}

#[derive(Debug, Default)]
pub struct Graph {
    pub list: Vec<Concept>,
    index: HashMap<String, usize>,
    ancestors: HashMap<String, HashSet<String>>,
    pub dependents: HashMap<String, Vec<String>>,
    pub keyword_index: Vec<(String, String)>,
    pops: HashMap<String, (usize, usize)>,
}

fn pop_question(q: &Value, fallback_id: &str) -> Option<PopQuestion> {
    if !q.is_object() {
        return None;
    }
    let raw_choices = q.get("choices").or_else(|| q.get("options"));
    let choices: Vec<String> = raw_choices
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|c| c.as_str().map(str::to_string))
        .collect();
    let numeric = s(q, "type") == Some("numeric");
    let id = first(q, &["quiz_id", "id"]);
    let mut out = PopQuestion {
        quiz_id: if id.is_empty() { fallback_id } else { id }.to_string(),
        numeric,
        prompt: first(q, &["prompt", "question"]).to_string(),
        explanation: first(q, &["explanation", "rationale"]).to_string(),
        choices: Vec::new(),
        answer_index: 0,
        answer: 0.0,
        tolerance: 0.0,
    };
    if numeric {
        out.answer = f(q, "answer")?;
        out.tolerance = f(q, "tolerance").unwrap_or(0.0).abs();
    } else {
        let index = q
            .get("answer_index")
            .filter(|v| v.is_i64() || v.is_u64())
            .or_else(|| q.get("correct_index"))
            .and_then(Value::as_u64)? as usize;
        if choices.len() < 2 || index >= choices.len() {
            return None;
        }
        out.choices = choices;
        out.answer_index = index;
    }
    (!out.prompt.is_empty()).then_some(out)
}

fn resource_ref(r: &Value) -> Option<Value> {
    if let Some(id) = r.as_str() {
        return Some(serde_json::json!({ "resource_id": id }));
    }
    if !r.is_object() {
        return None;
    }
    let mut out = serde_json::Map::new();
    let url = https_url(s(r, "url"));
    let note = first(r, &["note", "why"]);
    for (key, value) in [
        ("resource_id", s(r, "resource_id")),
        ("title", s(r, "title")),
        ("kind", s(r, "kind")),
        ("url", url.as_deref()),
        ("note", Some(note)),
    ] {
        if let Some(v) = value.filter(|v| !v.is_empty()) {
            out.insert(key.into(), v.into());
        }
    }
    if let Some(yt) = youtube_id(r) {
        out.insert("youtube_id".into(), yt.into());
    }
    ["resource_id", "title", "url"]
        .iter()
        .any(|k| out.contains_key(*k))
        .then_some(Value::Object(out))
}

impl Graph {
    fn load(raw: &Value) -> Result<Graph> {
        let concepts = raw
            .get("concepts")
            .unwrap_or(raw)
            .as_array()
            .map_or(&[][..], Vec::as_slice);
        let mut g = Graph::default();
        for c in concepts.iter().filter(|c| c.is_object()) {
            let id = first(c, &["concept_id", "id"]).to_string();
            let Some(tier) = f(c, "tier") else { continue };
            if id.is_empty() {
                continue;
            }
            if !is_safe_id(&id) {
                return Err(newer("invalid concept id"));
            }
            let pops = list(c, "remedial_pop_questions")
                .iter()
                .enumerate()
                .filter_map(|(i, q)| pop_question(q, &format!("{id}.RQ{}", i + 1)))
                .collect();
            let title = first(c, &["title", "name"]);
            let concept = Concept {
                title: if title.is_empty() { &id } else { title }.to_string(),
                concept_id: id.clone(),
                tier,
                prerequisites: strs(c, "prerequisites"),
                keywords: strs(c, "keywords"),
                taught_in: s(c, "taught_in")
                    .filter(|x| !x.is_empty())
                    .map(str::to_string),
                summary: string(c, "remedial_bridge_summary"),
                resources: list(c, "remedial_resources")
                    .iter()
                    .filter_map(resource_ref)
                    .collect(),
                pops,
            };
            match g.index.get(&id) {
                Some(&i) => g.list[i] = concept,
                None => {
                    g.index.insert(id, g.list.len());
                    g.list.push(concept);
                }
            }
        }
        // Unknown and self-loop edges are dropped rather than failing the course.
        for c in &mut g.list {
            let own = c.concept_id.clone();
            c.prerequisites
                .retain(|p| *p != own && g.index.contains_key(p));
        }
        for c in &g.list {
            g.dependents.entry(c.concept_id.clone()).or_default();
        }
        for c in &g.list {
            for p in &c.prerequisites {
                g.dependents
                    .entry(p.clone())
                    .or_default()
                    .push(c.concept_id.clone());
            }
        }
        let mut seen = HashSet::new();
        for c in &g.list {
            for raw in &c.keywords {
                let keyword = crate::engine::lower(raw).trim().to_string();
                if keyword.encode_utf16().count() < 2
                    || !seen.insert((c.concept_id.clone(), keyword.clone()))
                {
                    continue;
                }
                g.keyword_index.push((c.concept_id.clone(), keyword));
            }
        }
        for (ci, c) in g.list.iter().enumerate() {
            for (qi, q) in c.pops.iter().enumerate() {
                g.pops.insert(q.quiz_id.clone(), (ci, qi));
            }
        }
        g.ancestors = g
            .list
            .iter()
            .map(|c| (c.concept_id.clone(), g.walk_ancestors(&c.concept_id)))
            .collect();
        Ok(g)
    }

    pub fn get(&self, id: &str) -> Option<&Concept> {
        self.index.get(id).map(|&i| &self.list[i])
    }

    pub fn has(&self, id: &str) -> bool {
        self.index.contains_key(id)
    }

    /// An authored remedial question, by `<concept_id>.RQn`.
    pub fn remedial(&self, quiz_id: &str) -> Option<(&Concept, &PopQuestion)> {
        let &(c, q) = self.pops.get(quiz_id)?;
        Some((&self.list[c], &self.list[c].pops[q]))
    }

    fn walk_ancestors(&self, id: &str) -> HashSet<String> {
        let mut out = HashSet::new();
        let mut stack: Vec<&String> = self
            .get(id)
            .map(|c| c.prerequisites.iter().collect())
            .unwrap_or_default();
        while let Some(p) = stack.pop() {
            if p == id || !out.insert(p.clone()) {
                continue;
            }
            if let Some(c) = self.get(p) {
                stack.extend(c.prerequisites.iter());
            }
        }
        out
    }

    pub fn ancestors(&self, id: &str) -> Option<&HashSet<String>> {
        self.ancestors.get(id)
    }
}

#[derive(Debug, Clone)]
pub struct Prediction {
    pub prompt_md: String,
    pub hint_md: Option<String>,
    pub key_idea_md: Option<String>,
}

#[derive(Debug, Clone)]
pub struct Segment {
    pub segment_id: String,
    pub title: String,
    pub kind: StepKind,
    pub start_min: f64,
    pub duration_min: f64,
    pub tier: Option<f64>,
    pub objective_ids: Vec<String>,
    pub concept_ids: Vec<String>,
    pub content: Value,
    pub prediction: Option<Prediction>,
    /// Authored notes for a model teacher; never shown.
    pub tutor_context: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MediaKind {
    Youtube,
    Manim,
    Diagram,
}

#[derive(Debug, Clone)]
pub struct Media {
    pub media_id: String,
    pub kind: MediaKind,
    pub title: String,
    pub youtube_id: Option<String>,
    pub file: Option<String>,
    pub bytes: Option<u64>,
    pub start_s: f64,
    pub end_s: Option<f64>,
    pub duration_s: Option<f64>,
    pub chapters: Vec<(f64, String)>,
    pub alt: String,
    pub transcript_md: String,
    pub credit: String,
}

#[derive(Debug, Clone)]
pub struct Quiz {
    pub quiz_id: String,
    pub key: PopQuestion,
    pub concept_ids: Vec<String>,
    pub show_when: Option<Value>,
}

#[derive(Debug, Clone)]
pub struct Exercise {
    pub exercise_id: String,
    pub raw: Value,
}

/// A worked example from `tutor_guidance.contrasts`.
#[derive(Debug, Clone)]
pub struct Contrast {
    pub segment_id: String,
    pub question: String,
    pub response: String,
}

#[derive(Debug, Clone)]
pub struct Lecture {
    pub lecture_id: String,
    pub number: u32,
    pub title: String,
    pub short_title: String,
    pub summary: String,
    pub expected_tier: f64,
    pub duration_min: f64,
    pub teaches: Vec<String>,
    pub previews: Vec<String>,
    pub reviews: Vec<String>,
    pub assumes: Vec<String>,
    pub objectives: Vec<(String, String)>,
    pub builds_on_math: Option<String>,
    pub builds_on_mental_model: Option<String>,
    /// `feeds_into.handoff_md`, shown under "Next time".
    pub handoff_md: Option<String>,
    pub segments: Vec<Segment>,
    pub media: Vec<Media>,
    pub resources: Vec<Resource>,
    pub exercises: Vec<Exercise>,
    pub quizzes: Vec<Quiz>,
    pub contrasts: Vec<Contrast>,
    pub base_version: String,
    pub base_sha256: String,
}

impl Lecture {
    pub fn segment(&self, id: &str) -> Option<&Segment> {
        self.segments.iter().find(|s| s.segment_id == id)
    }
    pub fn segment_number(&self, id: &str) -> Option<u32> {
        self.segments
            .iter()
            .position(|s| s.segment_id == id)
            .map(|i| i as u32 + 1)
    }
    pub fn quiz(&self, id: &str) -> Option<&Quiz> {
        self.quizzes.iter().find(|q| q.quiz_id == id)
    }
    pub fn resource(&self, id: &str) -> Option<&Resource> {
        self.resources.iter().find(|r| r.resource_id == id)
    }
    pub fn media(&self, id: &str) -> Option<&Media> {
        self.media.iter().find(|m| m.media_id == id)
    }
}

fn step_kind(name: &str) -> StepKind {
    match name {
        "video" => StepKind::Video,
        "manim" => StepKind::Manim,
        "diagram" => StepKind::Diagram,
        "paper" => StepKind::Paper,
        "exercise" => StepKind::Exercise,
        "quiz" => StepKind::Quiz,
        "break" => StepKind::Break,
        "recap" => StepKind::Recap,
        _ => StepKind::Reading,
    }
}

fn media(m: &Value) -> Option<Media> {
    if !m.is_object() {
        return None;
    }
    let media_id = first(m, &["media_id", "id"]).to_string();
    if media_id.is_empty() {
        return None;
    }
    let path = first(m, &["file", "path", "src"]);
    let file = is_media_file(path).then(|| path.to_string());
    let yt = youtube_id(m);
    let mut kind = first(m, &["kind", "type"]);
    if kind == "video" || kind == "lecture_video" {
        kind = if yt.is_some() { "youtube" } else { "manim" };
    }
    let kind = match kind {
        "youtube" => MediaKind::Youtube,
        "manim" | "animation" => MediaKind::Manim,
        "diagram" | "image" | "nano_banana" => MediaKind::Diagram,
        _ if yt.is_some() => MediaKind::Youtube,
        _ if file.as_deref().is_some_and(|p| p.ends_with(".mp4")) => MediaKind::Manim,
        _ => MediaKind::Diagram,
    };
    let title = s(m, "title").unwrap_or(&media_id).to_string();
    Some(Media {
        kind,
        title,
        youtube_id: (kind == MediaKind::Youtube).then_some(yt).flatten(),
        bytes: m.get("bytes").and_then(Value::as_u64),
        file,
        start_s: f(m, "start_s").unwrap_or(0.0),
        end_s: f(m, "end_s"),
        duration_s: f(m, "duration_s"),
        chapters: list(m, "chapters")
            .iter()
            .filter(|c| c.is_object())
            .map(|c| {
                let t = ["t_s", "start_s", "time_s"]
                    .iter()
                    .find_map(|k| f(c, k))
                    .unwrap_or(0.0);
                (t.max(0.0), first(c, &["title", "label"]).to_string())
            })
            .collect(),
        alt: first(m, &["alt", "alt_text", "description"]).to_string(),
        transcript_md: first(
            m,
            &["transcript_md", "narration_md", "narration", "transcript"],
        )
        .to_string(),
        credit: first(m, &["credit", "channel", "source", "attribution"]).to_string(),
        media_id,
    })
}

fn lecture(raw: &Value, index: &Value, number: u32, bytes: &[u8], status: &str) -> Result<Lecture> {
    let pick = |keys: &[&str]| {
        let own = first(raw, keys);
        if own.is_empty() {
            first(index, keys).to_string()
        } else {
            own.to_string()
        }
    };
    let list_or_index = |key: &str| {
        if raw.get(key).is_some_and(|v| !v.is_null()) {
            strs(raw, key)
        } else {
            strs(index, key)
        }
    };
    let lecture_id = {
        let own = first(raw, &["lecture_id", "id"]);
        if own.is_empty() {
            string(index, "lecture_id")
        } else {
            own.to_string()
        }
    };
    if lecture_id != string(index, "lecture_id") {
        return Err(newer("lecture id does not match the index"));
    }

    let mut segments = Vec::new();
    for (i, seg) in list(raw, "segments").iter().enumerate() {
        if !seg.is_object() {
            continue;
        }
        let given = first(seg, &["segment_id", "id"]);
        let segment_id = if given.is_empty() {
            format!("{lecture_id}.S{:02}", i + 1)
        } else {
            given.to_string()
        };
        if !is_safe_id(&segment_id) {
            return Err(newer("invalid segment id"));
        }
        let safe = |key: &str| {
            strs(seg, key)
                .into_iter()
                .filter(|x| is_safe_id(x))
                .collect()
        };
        let prediction = seg.get("prediction").and_then(|p| {
            let text = |key: &str| {
                let t = s(p, key).unwrap_or_default().trim();
                (!t.is_empty()).then(|| t.to_string())
            };
            Some(Prediction {
                prompt_md: text("prompt_md")?,
                hint_md: text("hint_md"),
                key_idea_md: text("expected_key_idea_md"),
            })
        });
        segments.push(Segment {
            title: s(seg, "title").unwrap_or(&segment_id).to_string(),
            kind: step_kind(s(seg, "kind").unwrap_or("reading")),
            start_min: f(seg, "start_min").unwrap_or(0.0),
            duration_min: f(seg, "duration_min").unwrap_or(0.0),
            tier: f(seg, "tier"),
            objective_ids: safe("objective_ids"),
            concept_ids: safe("concept_ids"),
            content: seg.get("content").cloned().unwrap_or(Value::Null),
            prediction,
            tutor_context: string(seg, "tutor_context"),
            segment_id,
        });
    }

    let mut objectives = Vec::new();
    let raw_objectives = match raw.get("objectives") {
        Some(v) if !v.is_null() => list(raw, "objectives"),
        _ => list(index, "objectives"),
    };
    for (i, o) in raw_objectives.iter().enumerate() {
        let fallback = format!("{lecture_id}.O{}", i + 1);
        if let Some(text) = o.as_str() {
            objectives.push((fallback, text.to_string()));
        } else if o.is_object() {
            let given = first(o, &["objective_id", "id"]);
            let id = if given.is_empty() {
                fallback
            } else {
                given.to_string()
            };
            if !is_safe_id(&id) {
                return Err(newer("invalid objective id"));
            }
            let text = first(o, &["text", "statement", "title", "description"]);
            objectives.push((id, text.to_string()));
        }
    }

    let mut quizzes: Vec<Quiz> = Vec::new();
    for (i, q) in list(raw, "quizzes").iter().enumerate() {
        let fallback = format!("{lecture_id}.Q{:02}", i + 1);
        let Some(key) = pop_question(q, &fallback) else {
            continue;
        };
        if quizzes.iter().any(|x| x.quiz_id == key.quiz_id) {
            continue;
        }
        quizzes.push(Quiz {
            quiz_id: key.quiz_id.clone(),
            concept_ids: strs(q, "concept_ids"),
            show_when: q.get("show_when").filter(|v| v.is_object()).cloned(),
            key,
        });
    }

    let resources = list(raw, "resources")
        .iter()
        .filter(|r| r.is_object())
        .filter_map(|r| {
            let resource_id = first(r, &["resource_id", "id"]).to_string();
            let kind = first(r, &["kind", "type"]);
            (!resource_id.is_empty()).then(|| Resource {
                resource_id,
                title: string(r, "title"),
                kind: if kind.is_empty() { "doc" } else { kind }.to_string(),
                authors: s(r, "authors").map(str::to_string),
                year: f(r, "year").map(|y| y as i32),
                url: https_url(s(r, "url")),
                arxiv_id: s(r, "arxiv_id").map(str::to_string),
                pdf_url: https_url(s(r, "pdf_url")),
            })
        })
        .collect();

    let exercises = list(raw, "exercises")
        .iter()
        .filter(|e| e.is_object())
        .enumerate()
        .map(|(i, e)| {
            let given = first(e, &["exercise_id", "id"]);
            Exercise {
                exercise_id: if given.is_empty() {
                    format!("{lecture_id}.EX{}", i + 1)
                } else {
                    given.to_string()
                },
                raw: e.clone(),
            }
        })
        .collect();

    let version = raw.get("base_version").or_else(|| raw.get("version"));
    let base_version = match version {
        Some(Value::String(v)) => v.clone(),
        Some(Value::Number(v)) => v.to_string(),
        _ => status.to_string(),
    };
    let builds = |key: &str| {
        raw.get("builds_on")
            .and_then(|b| s(b, key))
            .map(str::to_string)
    };
    let title = pick(&["title"]);
    Ok(Lecture {
        number,
        title: if title.is_empty() {
            lecture_id.clone()
        } else {
            title
        },
        short_title: pick(&["short_title"]),
        summary: pick(&["summary", "abstract", "description"]),
        expected_tier: f(raw, "expected_tier")
            .or_else(|| f(index, "expected_tier"))
            .unwrap_or(1.0),
        duration_min: f(raw, "duration_min")
            .or_else(|| f(index, "duration_min"))
            .unwrap_or(120.0),
        teaches: list_or_index("teaches"),
        previews: list_or_index("previews"),
        reviews: list_or_index("reviews"),
        assumes: list_or_index("assumes"),
        objectives,
        builds_on_math: builds("math"),
        builds_on_mental_model: builds("mental_model"),
        contrasts: raw
            .get("tutor_guidance")
            .map_or(&[][..], |g| list(g, "contrasts"))
            .iter()
            .map(|c| Contrast {
                segment_id: string(c, "segment_id"),
                question: string(c, "question"),
                response: string(c, "response"),
            })
            .collect(),
        handoff_md: raw
            .get("feeds_into")
            .and_then(|f| s(f, "handoff_md"))
            .filter(|h| !h.trim().is_empty())
            .map(str::to_string),
        segments,
        media: list(raw, "media").iter().filter_map(media).collect(),
        resources,
        exercises,
        quizzes,
        base_version,
        base_sha256: sha256_hex(bytes),
        lecture_id,
    })
}

#[derive(Debug, Clone)]
pub struct Phase {
    pub phase_id: String,
    pub title: String,
    pub summary: String,
    pub lecture_ids: Vec<String>,
}

#[derive(Debug)]
pub struct Course {
    pub course_id: String,
    pub version: String,
    pub title: String,
    pub subtitle: String,
    pub core_hours: f64,
    pub phases: Vec<Phase>,
    pub tiers: Vec<(u32, String)>,
    pub policy: Policy,
    pub graph: Graph,
    pub lecture_ids: Vec<String>,
    /// `None` where the lecture file cannot be read.
    lectures: Vec<Option<Lecture>>,
    /// Index entry titles, so an unreadable lecture can still be listed.
    pub index_titles: Vec<String>,
    first_taught: HashMap<String, usize>,
    closures: Vec<HashSet<String>>,
}

/// Reads one course file by its path relative to the course root.
pub type Reader<'a> = &'a dyn Fn(&str) -> Option<Vec<u8>>;

fn json_file(read: Reader, path: &str) -> Result<(Value, Vec<u8>)> {
    if !is_safe_path(path) {
        return Err(err(ErrorKind::Integrity, "unsafe path in course index"));
    }
    let bytes =
        read(path).ok_or_else(|| err(ErrorKind::Integrity, format!("missing file {path}")))?;
    let value = serde_json::from_slice(&bytes)
        .map_err(|e| err(ErrorKind::Integrity, format!("invalid JSON in {path}: {e}")))?;
    Ok((value, bytes))
}

/// The course index's own checks, before any other file is needed.
pub fn check_index(course: &Value) -> Result<()> {
    if !course.is_object() {
        return Err(err(ErrorKind::Integrity, "course.json is not an object"));
    }
    if f(course, "schema_version") != Some(1.0) {
        return Err(newer("schema_version"));
    }
    Ok(())
}

/// Every text file of a course besides `course.json` (R2.1).
pub fn text_files(course: &Value) -> Result<Vec<String>> {
    let null = Value::Null;
    let files = course.get("files").unwrap_or(&null);
    let mut out = vec![s(files, "concept_graph")
        .unwrap_or("concept_graph.json")
        .to_string()];
    out.extend(s(files, "source_catalog").map(str::to_string));
    // Optional subject titles (R30.1), listed like any other file of the course.
    out.extend(s(files, "areas").map(str::to_string));
    if let Some(lectures) = files.get("lectures").and_then(Value::as_object) {
        out.extend(
            lectures
                .values()
                .filter_map(|v| v.as_str().map(str::to_string)),
        );
    }
    for entry in list(course, "lectures") {
        let id = first(entry, &["lecture_id", "id"]);
        if is_lecture_id(id) && wants_full(entry) {
            out.push(lecture_file(entry, id));
        }
    }
    let mut seen = HashSet::new();
    out.retain(|p| p != "course.json" && seen.insert(p.clone()));
    if out.len() > 500 || !out.iter().all(|p| is_safe_path(p)) {
        return Err(err(ErrorKind::Integrity, "unsafe file list in course.json"));
    }
    Ok(out)
}

fn wants_full(entry: &Value) -> bool {
    let status = s(entry, "status");
    status == Some("full")
        || (s(entry, "file").is_some_and(|f| !f.is_empty()) && status != Some("roadmap"))
}

fn lecture_file(entry: &Value, id: &str) -> String {
    s(entry, "file").map_or_else(|| format!("lectures/{id}.json"), str::to_string)
}

impl Course {
    /// `strict` (at install) fails on any bad lecture; otherwise only that lecture is lost.
    pub fn load(read: Reader, strict: bool) -> Result<Course> {
        let (course, _) = json_file(read, "course.json")?;
        check_index(&course)?;
        let null = Value::Null;
        let files = course.get("files").unwrap_or(&null);
        let graph_path = s(files, "concept_graph").unwrap_or("concept_graph.json");
        let (graph_raw, _) = json_file(read, graph_path)?;
        let graph = Graph::load(&graph_raw)?;
        if graph.list.is_empty() {
            return Err(newer("empty concept graph"));
        }

        let mut index: Vec<Value> = Vec::new();
        for entry in list(&course, "lectures").iter().filter(|l| l.is_object()) {
            let id = first(entry, &["lecture_id", "id"]).to_string();
            if is_lecture_id(&id) && !index.iter().any(|e| s(e, "lecture_id") == Some(&id)) {
                let mut entry = entry.clone();
                crate::util::set(&mut entry, "lecture_id", id);
                index.push(entry);
            }
        }
        if index.is_empty() {
            return Err(newer("no lectures"));
        }

        let mut lectures = Vec::new();
        for (i, entry) in index.iter().enumerate() {
            let id = string(entry, "lecture_id");
            let number = i as u32 + 1;
            let loaded = if wants_full(entry) {
                json_file(read, &lecture_file(entry, &id)).and_then(|(raw, bytes)| {
                    if !raw.is_object() {
                        return Err(newer("lecture is not an object"));
                    }
                    let n = f(&raw, "number").map_or(number, |n| n as u32);
                    lecture(&raw, entry, n, &bytes, "full")
                })
            } else {
                let bytes = entry.to_string().into_bytes();
                lecture(entry, entry, number, &bytes, "roadmap")
            };
            match loaded {
                Ok(l) => lectures.push(Some(l)),
                Err(e) if strict => return Err(e),
                Err(_) => lectures.push(None),
            }
        }

        let lecture_ids: Vec<String> = index.iter().map(|e| string(e, "lecture_id")).collect();
        let mut first_taught = HashMap::new();
        let mut closures = Vec::new();
        for (i, l) in lectures.iter().enumerate() {
            let mut closure = HashSet::new();
            if let Some(l) = l {
                for c in &l.teaches {
                    first_taught.entry(c.clone()).or_insert(i);
                }
                for c in [&l.teaches, &l.previews, &l.reviews, &l.assumes]
                    .into_iter()
                    .flatten()
                {
                    if let Some(a) = graph.ancestors(c) {
                        closure.extend(a.iter().cloned());
                    }
                }
            }
            closures.push(closure);
        }

        let phases = list(&course, "phases")
            .iter()
            .filter(|p| p.is_object())
            .enumerate()
            .map(|(i, p)| {
                let given = first(p, &["phase_id", "id"]);
                let phase_id = if given.is_empty() {
                    format!("P{}", i + 1)
                } else {
                    given.to_string()
                };
                let mut ids = strs(p, "lecture_ids");
                if ids.is_empty() {
                    ids = strs(p, "lectures");
                }
                ids.retain(|id| lecture_ids.contains(id));
                if ids.is_empty() {
                    ids = index
                        .iter()
                        .filter(|e| first(e, &["phase_id", "phase"]) == phase_id)
                        .map(|e| string(e, "lecture_id"))
                        .collect();
                }
                let title = first(p, &["title", "name"]);
                Phase {
                    title: if title.is_empty() { &phase_id } else { title }.to_string(),
                    summary: string(p, "summary"),
                    phase_id,
                    lecture_ids: ids,
                }
            })
            .collect();

        let version = match course.get("version") {
            Some(Value::String(v)) => v.clone(),
            Some(Value::Number(v)) => v.to_string(),
            _ => "1".to_string(),
        };
        let course_id = first(&course, &["course_id", "id"]);
        let title = s(&course, "title").unwrap_or("Learning Studio");
        Ok(Course {
            course_id: if course_id.is_empty() {
                "course"
            } else {
                course_id
            }
            .to_string(),
            version,
            title: title.to_string(),
            subtitle: string(&course, "subtitle"),
            core_hours: f(&course, "core_hours").unwrap_or(0.0),
            phases,
            tiers: list(&course, "tiers")
                .iter()
                .filter_map(|t| Some((f(t, "tier")? as u32, string(t, "name"))))
                .collect(),
            policy: Policy::resolve(course.get("gap_policy").unwrap_or(&null)),
            graph,
            index_titles: index
                .iter()
                .map(|e| {
                    let t = first(e, &["short_title", "title"]);
                    if t.is_empty() {
                        string(e, "lecture_id")
                    } else {
                        t.to_string()
                    }
                })
                .collect(),
            lecture_ids,
            lectures,
            first_taught,
            closures,
        })
    }

    pub fn lecture(&self, id: &str) -> Option<&Lecture> {
        self.lectures.get(self.index_of(id)?)?.as_ref()
    }

    pub fn lectures(&self) -> impl Iterator<Item = &Lecture> {
        self.lectures.iter().flatten()
    }

    pub fn index_of(&self, id: &str) -> Option<usize> {
        self.lecture_ids.iter().position(|l| l == id)
    }

    /// Transitive prerequisites of everything a lecture teaches, previews, reviews or assumes.
    pub fn closure_has(&self, lecture_id: &str, concept_id: &str) -> bool {
        self.index_of(lecture_id)
            .is_some_and(|i| self.closures[i].contains(concept_id))
    }

    pub fn first_taught(&self, concept_id: &str) -> Option<usize> {
        self.first_taught.get(concept_id).copied()
    }

    /// The lecture that teaches a concept, for display.
    pub fn taught_in(&self, concept_id: &str) -> Option<String> {
        self.first_taught(concept_id)
            .map(|i| self.lecture_ids[i].clone())
            .or_else(|| self.graph.get(concept_id)?.taught_in.clone())
    }
}
