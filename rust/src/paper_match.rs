//! Which of a course's ideas a paper's words touch. A paper does not use the course's exact
//! keywords, so beside `engine::detect_concepts` (which lessons keep unchanged, as the
//! plugin has it) words are compared whatever their number or hyphens, and the phrases and
//! named steps of the ideas' titles count too.

use crate::course::Course;
use crate::engine;

/// A word as it is compared: lower case and singular.
fn stem(word: &str) -> String {
    let word = word.to_lowercase();
    let cut = |n: usize| word[..word.len() - n].to_string();
    match word.as_str() {
        "matrices" => "matrix".to_string(),
        "vertices" => "vertex".to_string(),
        w if w.len() > 4 && w.ends_with("ies") => cut(3) + "y",
        w if w.len() > 4 && w.ends_with("sses") => cut(2),
        w if w.len() > 3
            && w.ends_with('s')
            && !["ss", "us", "is"].iter().any(|e| w.ends_with(e)) =>
        {
            cut(1)
        }
        _ => word,
    }
}

/// The words of a text; a hyphen, dot or underscore parts them as a space does.
fn words(text: &str) -> Vec<String> {
    text.split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .map(stem)
        .collect()
}

/// The words of a keyword, unless it is code or a formula: parted, those would be found in
/// ordinary words ("x.at[" as "x at").
fn keyword_words(keyword: &str) -> Option<Vec<String>> {
    keyword
        .chars()
        .all(|c| c.is_alphanumeric() || matches!(c, ' ' | '-' | '_' | '.'))
        .then(|| words(keyword))
}

/// From a title such as "SGD → Adam → AdamW, schedules & weight decay": the steps of an
/// arrow, and the parts of two words or more. A single word of a title ("context",
/// "sampling") says too little.
fn title_terms(title: &str) -> Vec<Vec<String>> {
    let parts = title
        .split([',', '&', ';', '/', '(', ')', ':'])
        .flat_map(|p| p.split(" and "));
    let mut out = Vec::new();
    for part in parts {
        if part.contains('→') {
            let named = part.split('→').map(words);
            out.extend(named.filter(|w| !w.is_empty()));
            continue;
        }
        let found = words(part);
        // Each a word with letters: "J·v" and "16 bytes" are no phrases.
        let said = |w: &String| w.len() > 1 && w.chars().any(char::is_alphabetic);
        if found.len() > 1 && found.iter().all(said) {
            out.push(found);
        }
    }
    out
}

/// The ids of the ideas `text` touches: the engine's matches first, in its order.
pub fn concepts_in(course: &Course, text: &str) -> Vec<String> {
    let mut found: Vec<String> = engine::detect_concepts(course, text)
        .into_iter()
        .map(|h| h.concept_id)
        .collect();
    let said = words(text);
    let mut more: Vec<(usize, &str)> = Vec::new();
    for concept in &course.graph.list {
        if found.contains(&concept.concept_id) {
            continue;
        }
        let at = concept
            .keywords
            .iter()
            .filter_map(|k| keyword_words(k))
            .chain(title_terms(&concept.title))
            .filter(|term| !term.is_empty())
            .filter_map(|term| said.windows(term.len()).position(|w| w == term))
            .min();
        if let Some(at) = at {
            more.push((at, &concept.concept_id));
        }
    }
    more.sort_by_key(|(at, _)| *at);
    found.extend(more.into_iter().map(|(_, id)| id.to_string()));
    found
}
