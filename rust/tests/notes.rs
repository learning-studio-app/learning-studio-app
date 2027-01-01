//! The learner's notes on the core's store (R30.11, PLAN 9f).

mod common;

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

use common::{Env, SERIES};
use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::app::Core;
use serde_json::{json, Value};

const STEP: &str = "L01.S09";

fn walk(dir: &Path, out: &mut Vec<PathBuf>) {
    for entry in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        if entry.path().is_dir() {
            walk(&entry.path(), out);
        } else {
            out.push(entry.path());
        }
    }
}

/// Every file of the notes folder and its bytes.
fn notes_folder(env: &Env) -> BTreeMap<String, String> {
    let root = env.path("learner_repo/notes");
    let mut found = Vec::new();
    walk(&root, &mut found);
    found
        .into_iter()
        .map(|p| {
            let name = p.strip_prefix(&root).unwrap().to_str().unwrap().to_string();
            (name, std::fs::read_to_string(p).unwrap())
        })
        .collect()
}

fn markdown(env: &Env) -> Vec<String> {
    let all = notes_folder(env).into_keys();
    all.filter(|n| n.ends_with(".md")).collect()
}

fn put(env: &Env, path: &str, text: &str) {
    let full = env.path(path);
    std::fs::create_dir_all(full.parent().unwrap()).unwrap();
    std::fs::write(full, text).unwrap();
}

/// A record as the app wrote it before, and as the plugin writes it.
fn old(id: &str, title: &str, body: &str, anchor: Value) -> String {
    let note = json!({
        "note_id": id, "scope": SERIES, "author": "human", "title": title,
        "body_md": body, "tags": [], "pinned": false, "anchor": anchor,
        "created_at": "2027-01-02T10:00:00.000Z", "updated_at": "2027-01-03T10:00:00.000Z",
    });
    format!("{note}\n")
}

fn on_step(step: &str) -> Value {
    json!({"kind": "segment", "lecture_id": "L01", "segment_id": step})
}

fn topic_pages_with(core: &Core, body: &str) -> usize {
    let overview = core.knowledge_overview(SERIES).unwrap();
    let rows = overview.subjects.into_iter().flat_map(|s| s.topics);
    let ids = rows
        .map(|t| t.topic_id)
        .chain(overview.not_started.into_iter().map(|t| t.topic_id));
    ids.filter(|id| {
        let page = core.topic_page(SERIES, id).unwrap();
        page.my_notes.iter().any(|n| n.body_md == body)
    })
    .count()
}

#[test]
fn a_note_on_a_step_is_markdown_with_an_anchor_and_is_on_its_topic_pages() {
    let (env, core) = Env::installed();
    let saved = core
        .save_note(SERIES, "L01", STEP, None, "Rows", "Rows are outputs.")
        .unwrap();
    assert_eq!(saved.segment_id.as_deref(), Some(STEP));
    assert!(!saved.place_lost);

    let files = notes_folder(&env);
    let (path, text) = files.iter().find(|(p, _)| p.ends_with(".md")).unwrap();
    assert!(path.starts_with("2027/2027-01-11-n-"), "{path}");
    assert!(text.contains("\n# Rows\n\nRows are outputs.\n"), "{text}");
    let anchors = &files[&format!("anchors/{SERIES}.L01.jsonl")];
    assert!(anchors.contains(r#""stepId":"L01.S09""#), "{anchors}");
    assert!(
        anchors.contains(r#""quote":""#) && anchors.contains("topicIds"),
        "{anchors}"
    );
    assert!(!files.keys().any(|p| p == &format!("{SERIES}.jsonl")));

    // One per topic of the step.
    assert!(topic_pages_with(&core, "Rows are outputs.") >= 3);
    let hits = core.search_knowledge(SERIES, "outputs").unwrap();
    let hit = hits.iter().find(|h| h.kind == SearchKind::Note).unwrap();
    assert_eq!(hit.step_id.as_deref(), Some(STEP));
    assert_eq!(hit.lecture_id.as_deref(), Some("L01"));
}

#[test]
fn older_notes_are_copied_once_and_only_a_delete_takes_a_line_out_of_their_file() {
    let (env, core) = Env::installed();
    let before = old(
        "N-abc123-0a1b2c3d",
        "Old",
        "Kept as written.",
        on_step(STEP),
    ) + "not a note\n"
        + &old("N-abc124-0a1b2c3d", "", "No title.", on_step("L01.S07"));
    let path = format!("learner_repo/notes/{SERIES}.jsonl");
    put(&env, &path, &before);

    let notes = core.notes(SERIES, "L01").unwrap();
    assert_eq!(notes.len(), 2, "{notes:?}");
    let first = notes.iter().find(|n| n.title == "Old").unwrap();
    assert_eq!(first.note_id, "N-abc123-0a1b2c3d");
    assert_eq!(first.body_md, "Kept as written.");
    assert_eq!(first.updated_at, "2027-01-03T10:00:00.000Z");
    assert_eq!(first.segment_id.as_deref(), Some(STEP));
    assert!(topic_pages_with(&core, "Kept as written.") >= 3);

    let copied = notes_folder(&env);
    core.notes(SERIES, "L01").unwrap();
    assert_eq!(notes_folder(&env), copied, "a second look changes nothing");
    assert_eq!(std::fs::read_to_string(env.path(&path)).unwrap(), before);

    // A deleted note's text is gone from the old file too; the other lines stay as they were.
    core.delete_note(SERIES, "N-abc123-0a1b2c3d").unwrap();
    assert_eq!(core.notes(SERIES, "L01").unwrap().len(), 1);
    assert_eq!(markdown(&env).len(), 1);
    let (_, rest) = before.split_once('\n').unwrap();
    assert_eq!(std::fs::read_to_string(env.path(&path)).unwrap(), rest);
    assert!(!notes_folder(&env)
        .values()
        .any(|text| text.contains("Kept as written.")));

    // One of no course, in its own old file.
    let standalone = "learner_repo/notes/standalone.jsonl";
    let lone = old("N-abc126-0a1b2c3d", "", "Of no course.", Value::Null);
    put(&env, standalone, &lone);
    core.delete_note(SERIES, "N-abc126-0a1b2c3d").unwrap();
    assert_eq!(std::fs::read_to_string(env.path(standalone)).unwrap(), "");

    // A copy of the old file from before the delete does not bring the note back, and one
    // the plugin adds is copied when next seen.
    let more = before
        + &old(
            "N-abc125-0a1b2c3d",
            "Later",
            "From the plugin.",
            on_step(STEP),
        );
    put(&env, &path, &more);
    assert_eq!(core.notes(SERIES, "L01").unwrap().len(), 2);
}

#[test]
fn a_note_follows_its_words_and_is_kept_when_they_go() {
    let (env, core) = Env::installed();
    core.save_note(SERIES, "L01", STEP, None, "", "Follow me.")
        .unwrap();
    // As after a course update: written at an older commit, on a step that no longer has
    // the words.
    let path = env.path(&format!("learner_repo/notes/anchors/{SERIES}.L01.jsonl"));
    let mut anchor: Value =
        serde_json::from_str(std::fs::read_to_string(&path).unwrap().trim()).expect("one anchor");
    anchor["sourceVersion"] = json!("older");
    anchor["context"]["stepId"] = json!("L01.S01");
    std::fs::write(&path, format!("{anchor}\n")).unwrap();
    let moved = core.notes(SERIES, "L01").unwrap();
    assert_eq!(moved[0].segment_id.as_deref(), Some(STEP), "{moved:?}");

    anchor["quote"] = json!("words that are nowhere in this lesson");
    std::fs::write(&path, format!("{anchor}\n")).unwrap();
    let lost = core.notes(SERIES, "L01").unwrap();
    assert_eq!(lost.len(), 1);
    assert!(lost[0].place_lost && lost[0].segment_id.is_none());
    assert_eq!(lost[0].body_md, "Follow me.");
}

#[test]
fn a_pin_has_an_anchor_and_stays_in_the_paper() {
    let (env, core) = Env::installed();
    core.topic_beliefs().unwrap();
    core.fluency_subjects(SERIES).unwrap();
    let record = json!({
        "paper_id": "arxiv-1706.03762", "title": "Attention", "concept_ids": ["math.jacobian"],
        "pins": [{"pin_id": "PIN-abc-0a1b2c3d", "page": 2, "quote": "Rows are outputs",
                  "rects": [], "created_at": "2027-01-02T10:00:00.000Z"}],
    });
    put(
        &env,
        "learner_repo/papers/arxiv-1706.03762/paper.json",
        &record.to_string(),
    );
    let overview = core.knowledge_overview(SERIES).unwrap();
    let found = overview
        .not_started
        .iter()
        .map(|t| core.topic_page(SERIES, &t.topic_id).unwrap())
        .find(|p| !p.highlights.is_empty())
        .expect("the Jacobian's page");
    assert_eq!(found.highlights[0].quote, "Rows are outputs");
    assert_eq!(found.highlights[0].page, 2);

    let pinned = core
        .pin_passage("arxiv-1706.03762", 3, "Columns are inputs", &[])
        .unwrap();
    let anchors = "anchors/arxiv-1706.03762.jsonl";
    assert!(notes_folder(&env)[anchors].contains("Columns are inputs"));
    core.remove_pin("arxiv-1706.03762", &pinned.pin_id).unwrap();
    let page = core.topic_page(SERIES, &found.topic_id).unwrap();
    assert_eq!(page.highlights.len(), 1);
}
