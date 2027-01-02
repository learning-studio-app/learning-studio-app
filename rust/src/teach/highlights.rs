//! Highlighted words in papers, as anchors the topic pages and the search can read. A pin
//! stays in `paper.json`; its anchor is added beside it. Independent of how notes are kept.

use std::collections::HashSet;

use learning_studio_core::proto::{self, Anchor, Area, Context};
use learning_studio_core::time::timestamp;
use learning_studio_core::{anchors, topics, Files};
use serde_json::Value;

use super::failed;
use crate::api::types::TopicHighlight;
use crate::app::{lock, Core};
use crate::error::Result;
use crate::util::{list, parse_iso, s};

/// The ids of every anchor ever written, removed ones too.
pub(super) fn marked(files: &dyn Files) -> Result<HashSet<String>> {
    let mut ids = HashSet::new();
    for path in files.list(anchors::FOLDER).map_err(failed)? {
        let text = files.read(&path).map_err(failed)?.unwrap_or_default();
        for line in text.lines() {
            let Ok(line) = serde_json::from_str::<Value>(line) else {
                continue;
            };
            let id = s(&line, "anchorId").or_else(|| s(&line, "anchor_id"));
            ids.extend(id.map(str::to_string));
        }
    }
    Ok(ids)
}

pub(crate) fn all_anchors(files: &dyn Files) -> Result<Vec<Anchor>> {
    let mut found = Vec::new();
    for path in files.list(anchors::FOLDER).map_err(failed)? {
        let text = files.read(&path).map_err(failed)?.unwrap_or_default();
        found.extend(anchors::parse(&text).items);
    }
    Ok(found)
}

impl Core {
    /// Gives every saved pin its anchor. A pin stays in `paper.json`, as before.
    pub(crate) fn copy_pins(&self, paper_id: &str) -> Result<()> {
        let record = self.paper_record(paper_id)?;
        let pins = list(&record, "pins");
        if pins.is_empty() || anchors::path(paper_id).is_err() {
            return Ok(());
        }
        // Before the lock: it reads the installed course.
        let concepts = self.material_concepts(&record);
        let _guard = lock(&self.inner);
        let mut files = self.learner_files();
        let done = marked(&files)?;
        let mut topic_ids = None;
        for pin in pins {
            let Some(pin_id) = s(pin, "pin_id") else {
                continue;
            };
            let anchor_id = format!("A-{}", pin_id.to_lowercase());
            if done.contains(&anchor_id) {
                continue;
            }
            let topic_ids = match &topic_ids {
                Some(found) => found,
                None => {
                    let all = topics::read(&files).map_err(failed)?.items;
                    let about = |t: &proto::Topic| {
                        let mut named = t.concepts.iter().filter(|c| c.confirmed);
                        named.any(|c| concepts.contains(&c.concept_id))
                    };
                    let found = all.into_iter().filter(about).map(|t| t.topic_id);
                    topic_ids.insert(found.collect::<Vec<_>>())
                }
            };
            let page = pin["page"].as_i64().unwrap_or(0) as i32;
            let number = |r: &Value, key: &str| r[key].as_f64().unwrap_or(0.0);
            let areas = list(pin, "rects")
                .iter()
                .map(|r| Area {
                    x: number(r, "left"),
                    y: number(r, "top"),
                    width: number(r, "width"),
                    height: number(r, "height"),
                    page,
                })
                .collect();
            let created = s(pin, "created_at").and_then(parse_iso);
            let anchor = Anchor {
                anchor_id,
                context: Some(Context {
                    paper_id: paper_id.to_string(),
                    page,
                    ..Context::default()
                }),
                source_version: s(&record, "sha256")
                    .or_else(|| s(&record, "pdf_sha256"))
                    .unwrap_or_default()
                    .to_string(),
                areas,
                quote: s(pin, "quote").unwrap_or_default().to_string(),
                topic_ids: topic_ids.clone(),
                created: created.map(timestamp),
                ..Anchor::default()
            };
            anchors::put(&mut files, paper_id, &anchor).map_err(failed)?;
        }
        Ok(())
    }

    pub(crate) fn remove_pin_anchor(&self, paper_id: &str, pin_id: &str) -> Result<()> {
        if anchors::path(paper_id).is_err() {
            return Ok(());
        }
        let _guard = lock(&self.inner);
        let anchor_id = format!("A-{}", pin_id.to_lowercase());
        anchors::remove(&mut self.learner_files(), paper_id, &anchor_id).map_err(failed)
    }

    /// Highlighted words in papers that are about a topic.
    pub(crate) fn highlights_on(&self, topic_id: &str) -> Result<Vec<TopicHighlight>> {
        let papers = self.papers()?;
        for paper in papers.iter().filter(|p| !p.unreadable) {
            if let Err(e) = self.copy_pins(&paper.paper_id) {
                log::warn!("a paper's pins have no anchors yet: {e:?}");
            }
        }
        let anchors = {
            let _guard = lock(&self.inner);
            all_anchors(&self.learner_files())?
        };
        let mut out = Vec::new();
        for anchor in anchors {
            let Some(context) = anchor.context.filter(|c| !c.paper_id.is_empty()) else {
                continue;
            };
            if anchor.quote.is_empty() || !anchor.topic_ids.iter().any(|t| t == topic_id) {
                continue;
            }
            let Some(paper) = papers.iter().find(|p| p.paper_id == context.paper_id) else {
                continue;
            };
            out.push(TopicHighlight {
                paper_id: context.paper_id,
                paper_title: paper.title.clone(),
                page: context.page.max(1) as u32,
                quote: anchor.quote,
            });
        }
        Ok(out)
    }
}
