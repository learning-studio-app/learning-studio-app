//! Your topics, topic pages, and taking knowledge away (R30.6 to R30.12, PLAN 9d).
//!
//! Pages are the core's: it chooses and words what the teacher writes (`page_changes`),
//! reads and merges them so that erased text stays erased, and does the erasing. This makes
//! the edits and arranges the screens.

use std::collections::{BTreeMap, HashMap, HashSet};

use learning_studio_core::files::MemoryFiles;

use learning_studio_core::pages::{self, Block, Kind, Page};
use learning_studio_core::proto::{self, event::What, Context, Event};
use learning_studio_core::rules::teach::Line;
use learning_studio_core::rules::{page_changes, AreaBelief};
use learning_studio_core::time::{event_time, local_day};
use learning_studio_core::{context, erase, search, Files};
use serde_json::json;

use super::{failed, not_found, question_view, time_words, Known};
use crate::api::types::*;
use crate::app::{lock, Core};
use crate::error::{invalid, Result};
use crate::learner::{fluency, Believed, Subjects};
use crate::util::set;
use crate::views::concept_row;

const ABOUT_TITLE: &str = "About you";
const MAX_PAGE: usize = 200_000;
const DAY_MS: i64 = 86_400_000;

/// "14 Feb", on the learner's day.
fn day_words(at: i64, offset: Option<i32>) -> String {
    const MONTHS: [&str; 12] = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
    ];
    let date = crate::util::iso(local_day(at, offset).saturating_mul(DAY_MS));
    let month: usize = date.get(5..7).and_then(|m| m.parse().ok()).unwrap_or(1);
    let day: u32 = date.get(8..10).and_then(|d| d.parse().ok()).unwrap_or(1);
    format!("{day} {}", MONTHS[(month.max(1) - 1) % 12])
}

impl Known {
    pub(super) fn day_of(&self, e: &Event) -> i64 {
        local_day(event_time(e).unwrap_or_default(), e.utc_offset_minutes)
    }

    fn topic(&self, id: &str) -> Result<&proto::Topic> {
        self.topics
            .iter()
            .find(|t| t.topic_id == id)
            .ok_or_else(|| not_found("unknown topic"))
    }

    /// A page as it would start: a header and the title. Nothing is written.
    pub(super) fn new_page(&self, id: &str) -> Result<Page> {
        if id == pages::ABOUT_ME {
            return Ok(Page::parse(format!("---\nid: {id}\n---\n\n")));
        }
        let topic = self.topic(id)?;
        let name = topic.name.trim();
        let mut page = Page::parse(format!("---\nid: {id}\n---\n\n# {name}\n"));
        page.set_label("name", name).map_err(failed)?;
        if !topic.area_id.is_empty() {
            page.set_label("area", &topic.area_id).map_err(failed)?;
        }
        Ok(page)
    }

    /// The teacher's sentences on a page, with their section.
    fn teachers(&self, page: &Page) -> Vec<pages::Sentence> {
        let all = page.sentences(&self.events).into_iter();
        all.filter(|s| s.teacher).collect()
    }
}

impl Core {
    pub(super) fn edit_page(
        &self,
        known: &mut Known,
        page: &mut Page,
        section: &str,
        (old, new): (&str, &str),
        evidence: &[String],
        context: &Context,
    ) -> Result<()> {
        let edit = page
            .edit(section, old, new, evidence, &known.events)
            .map_err(|e| invalid(e.to_string()))?;
        let topics = match edit.page_id.as_str() {
            pages::ABOUT_ME => Vec::new(),
            id => vec![id.to_string()],
        };
        self.write_event(known, What::PageEdit(edit), context.clone(), topics)?;
        Ok(())
    }

    /// A page as the core would save it, with the erasure it is written after, so that it
    /// is never taken for a copy from before it.
    fn stamped(&self, id: &str, page: &Page) -> Result<Page> {
        let mut scratch = MemoryFiles::default();
        if let Some(record) = self.learner_files().read(erase::RECORD).map_err(failed)? {
            scratch.write(erase::RECORD, &record).map_err(failed)?;
        }
        pages::save(&mut scratch, id, page).map_err(|e| invalid(e.to_string()))?;
        let path = pages::path(id).map_err(failed)?;
        let text = scratch.read(&path).map_err(failed)?;
        Ok(Page::parse(text.unwrap_or_default()))
    }

    /// R30.6: brings the pages of the topics just answered up to date, with the edits the
    /// core asks for. Never fails the answer.
    pub(super) fn keep_pages(
        &self,
        known: &mut Known,
        topics: &[String],
        line: Option<&Line>,
        context: &Context,
    ) {
        for topic in topics {
            if let Err(e) = self.keep_page(known, topic, line, context) {
                log::warn!("the page of {topic} was not brought up to date: {e:?}");
            }
        }
    }

    fn keep_page(
        &self,
        known: &mut Known,
        topic: &str,
        line: Option<&Line>,
        context: &Context,
    ) -> Result<()> {
        let there = pages::load(&self.learner_files(), topic).map_err(failed)?;
        let moment = known.moment(&context.lecture_id);
        let changes = page_changes(&known.history(), &moment, topic, line, there.as_ref());
        if changes.is_empty() {
            return Ok(());
        }
        let mut page = match there {
            Some(page) => page,
            None => known.new_page(topic)?,
        };
        for change in &changes {
            let words = (change.old_text.as_str(), change.new_text.as_str());
            self.edit_page(
                known,
                &mut page,
                &change.section,
                words,
                &change.evidence,
                context,
            )?;
        }
        let mut files = self.learner_files();
        pages::save(&mut files, topic, &page).map_err(failed)?;
        pages::write_index(&mut files).map_err(failed)
    }
}

// ---------------------------------------------------------------- screens

/// The names of the installed courses, and of their subjects.
struct Names {
    courses: BTreeMap<String, String>,
    areas: Subjects,
}

impl Names {
    fn courses_of(&self, topic: &proto::Topic) -> Vec<String> {
        let mut out: Vec<String> = Vec::new();
        for c in topic.concepts.iter().filter(|c| c.confirmed) {
            if let Some(title) = self.courses.get(&c.course_id) {
                if !out.contains(title) {
                    out.push(title.clone());
                }
            }
        }
        out
    }

    fn area(&self, id: &str) -> String {
        self.areas.name(id)
    }
}

/// "refresher around now", or around the day it is expected.
fn expected_text(expected: Option<&str>, now: i64, offset: Option<i32>) -> Option<String> {
    let at = expected.and_then(crate::util::parse_iso)?;
    Some(if at <= now {
        "refresher around now".to_string()
    } else {
        format!("refresher around {}", day_words(at, offset))
    })
}

/// What "Shown so far" rests on, and what the next level still takes.
fn shown_reason(area: &AreaBelief) -> Option<String> {
    let mut reasons = area.reasons.iter();
    let has = reasons
        .find(|r| r.text.ends_with("unaided answers right"))
        .map(|r| r.text.clone());
    let missing = area.next_level.and_then(|next| {
        let name = match next.level {
            proto::Fluency::Some => "For \"knows the basics\"",
            proto::Fluency::Working => "For \"uses it well\"",
            proto::Fluency::Fluent => "For \"deep\"",
            _ => "For a first reading",
        };
        let count = |n: usize, one: &str, many: &str| {
            (n > 0).then(|| format!("{n} {}", if n == 1 { one } else { many }))
        };
        let parts: Vec<String> = [
            count(next.answers, "more answer", "more answers"),
            count(next.topics, "more topic", "more topics"),
            count(
                next.recalls,
                "more right on a later day",
                "more right on later days",
            ),
            count(next.right, "more right in a row", "more right in a row"),
        ]
        .into_iter()
        .flatten()
        .collect();
        (!parts.is_empty()).then(|| format!("{name}: {}", parts.join(", ")))
    });
    let said: Vec<String> = [has, missing].into_iter().flatten().collect();
    (!said.is_empty()).then(|| said.join(" · "))
}

/// A topic's row.
struct Row {
    topic: OverviewTopic,
    area_id: String,
}

impl Known {
    fn concept_of(&self, topic: &proto::Topic) -> Option<String> {
        let mine = topic
            .concepts
            .iter()
            .filter(|c| c.confirmed && c.course_id == self.series);
        mine.map(|c| c.concept_id.clone())
            .find(|id| self.course().graph.get(id).is_some())
    }

    fn corrected_today(&self, topic: &str) -> bool {
        let today = local_day(self.now, self.offset);
        self.events.iter().any(|e| {
            matches!(e.what, Some(What::Correction(_)))
                && e.topic_ids.iter().any(|t| t == topic)
                && self.day_of(e) == today
        })
    }

    /// Every topic with evidence, as rows.
    fn rows(&self, names: &Names, believed: &Believed, state: &serde_json::Value) -> Vec<Row> {
        let history = self.history();
        context::overview(&history, self.now, self.offset)
            .into_iter()
            .map(|summary| {
                let topic = self.topics.iter().find(|t| t.topic_id == summary.topic_id);
                let view = believed.view(&summary.topic_id);
                let concept_id = topic.and_then(|t| self.concept_of(t));
                let words = if summary.weak {
                    "has gone wrong lately"
                } else {
                    summary.words
                };
                let courses = topic.map(|t| names.courses_of(t)).unwrap_or_default();
                Row {
                    area_id: summary.area_id,
                    topic: OverviewTopic {
                        status: concept_id
                            .as_deref()
                            .map(|id| concept_row(self.course(), state, id).status),
                        concept_id,
                        state_words: words.to_string(),
                        mix_up: view.mix_up,
                        corrected_today: self.corrected_today(&summary.topic_id),
                        last_used: summary.last_used,
                        expected_text: expected_text(
                            view.expected_by.as_deref(),
                            self.now,
                            self.offset,
                        ),
                        courses: if courses.len() > 1 {
                            courses
                        } else {
                            Vec::new()
                        },
                        topic_id: summary.topic_id,
                        name: summary.name,
                    },
                }
            })
            .collect()
    }
}

/// The first words of the learner's own page about themselves.
fn excerpt(page: &Page) -> Option<String> {
    let line = page
        .blocks()
        .iter()
        .filter(|b| matches!(b.kind, Kind::Text | Kind::Item))
        .map(|b| b.raw.split_whitespace().collect::<Vec<_>>().join(" "))
        .find(|l| !l.is_empty())?;
    Some(match line.char_indices().nth(160) {
        Some((end, _)) => format!("{}…", &line[..end]),
        None => line,
    })
}

/// "[^3]: event a, b": the events a teacher's footnote cites.
fn cited(block: &Block) -> Option<(String, Vec<String>)> {
    let (label, ids) = block
        .raw
        .trim()
        .strip_prefix("[^")?
        .split_once("]: event ")?;
    let ids = ids.split(',').map(|i| i.trim().to_string()).collect();
    Some((label.to_string(), ids))
}

/// A block's words without its closing footnotes, and their labels.
fn without_footnotes(block: &Block) -> (String, Vec<String>) {
    let mut words = block.raw.trim_end();
    if block.kind == Kind::Item {
        words = words
            .trim_start()
            .trim_start_matches(|c: char| !c.is_whitespace());
    }
    let mut labels = Vec::new();
    while let Some((rest, label)) = words.strip_suffix(']').and_then(|w| w.rsplit_once("[^")) {
        labels.insert(0, label.to_string());
        words = rest.trim_end();
    }
    (
        words.split_whitespace().collect::<Vec<_>>().join(" "),
        labels,
    )
}

/// The page as the screen draws it: the learner's Markdown in runs, and between them the
/// teacher's sentences with what they came from.
fn page_blocks(page: &Page, title: &str, known: &Known, believed: &Believed) -> Vec<PageBlock> {
    let blocks = page.blocks();
    let notes: BTreeMap<String, Vec<String>> = blocks
        .iter()
        .filter(|b| b.kind == Kind::Definition)
        .filter_map(cited)
        .collect();
    let mut teachers = known.teachers(page);
    let mut out: Vec<PageBlock> = Vec::new();
    let mut run = String::new();
    let flush = |run: &mut String, out: &mut Vec<PageBlock>| {
        if !run.trim().is_empty() {
            out.push(PageBlock {
                kind: PageBlockKind::Markdown,
                markdown: run.trim_matches(['\n', '\r']).to_string(),
                sentence: None,
            });
        }
        run.clear();
    };
    let (mut section, mut number, mut titled) = (String::new(), 0, false);
    for block in &blocks {
        match block.kind {
            Kind::Header => continue,
            Kind::Definition if cited(block).is_some() => continue,
            Kind::Comment if block.raw.contains("both kept") => {
                flush(&mut run, &mut out);
                out.push(PageBlock {
                    kind: PageBlockKind::BothKept,
                    markdown: String::new(),
                    sentence: None,
                });
                continue;
            }
            Kind::Comment => continue,
            Kind::Heading(level) => {
                section = block.raw.trim().trim_start_matches('#').trim().to_string();
                // The screen's own title says it.
                if level == 1 && !titled && section == title {
                    titled = true;
                    continue;
                }
            }
            Kind::Text | Kind::Item => {
                let (words, labels) = without_footnotes(block);
                let at = teachers
                    .iter()
                    .position(|s| s.text == words && s.section == section);
                if let Some(at) = at.filter(|_| !labels.is_empty()) {
                    teachers.remove(at);
                    flush(&mut run, &mut out);
                    number += 1;
                    let evidence = labels
                        .iter()
                        .flat_map(|l| notes.get(l).into_iter().flatten())
                        .filter_map(|id| believed.events.get(id))
                        .map(|e| believed.evidence(e))
                        .collect();
                    out.push(PageBlock {
                        kind: PageBlockKind::Teacher,
                        markdown: String::new(),
                        sentence: Some(PageSentence {
                            section: section.clone(),
                            text: words,
                            number,
                            evidence,
                        }),
                    });
                    continue;
                }
            }
            _ => {}
        }
        run.push_str(block.raw);
    }
    flush(&mut run, &mut out);
    out
}

/// Every word of the query starts a word of the text, as the core's index matches.
fn matches(text: &str, query: &[String]) -> bool {
    let words = words(text);
    query
        .iter()
        .all(|q| words.iter().any(|w| w.starts_with(q.as_str())))
}

fn words(text: &str) -> Vec<String> {
    text.to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .map(str::to_string)
        .collect()
}

fn snippet(text: &str) -> String {
    let line = text.split_whitespace().collect::<Vec<_>>().join(" ");
    match line.char_indices().nth(120) {
        Some((end, _)) => format!("{}…", &line[..end]),
        None => line,
    }
}

fn hit(kind: SearchKind, title: &str, text: &str) -> SearchHit {
    SearchHit {
        kind,
        title: title.to_string(),
        snippet: snippet(text),
        topic_id: None,
        lecture_id: None,
        step_id: None,
        paper_id: None,
        page: None,
    }
}

impl Core {
    fn names(&self) -> Result<Names> {
        let courses = self.courses_with_records();
        let topics = learning_studio_core::topics::read(&self.learner_files())
            .map_err(failed)?
            .items;
        Ok(Names {
            courses: courses
                .iter()
                .map(|(id, c)| (id.clone(), c.course.title.clone()))
                .collect(),
            areas: Subjects::of(&courses, topics),
        })
    }

    pub fn knowledge_overview(&self, series: &str) -> Result<KnowledgeOverview> {
        let installed = self.installed(series)?;
        let state = self.snapshot(series, &installed)?.state.unwrap_or_default();
        let (next, _) = self.next_lesson(series)?;
        let (names, believed) = (self.names()?, self.believed()?);
        self.knowing(series, |known| {
            self.propose(known, &next)?;
            let (waiting, _) = known.cards(&next);
            let beliefs = known.history().beliefs(known.now);
            let rows = known.rows(&names, &believed, &state);
            let seen: HashSet<String> = rows.iter().map(|r| r.topic.topic_id.clone()).collect();
            let mut areas: BTreeMap<String, Vec<OverviewTopic>> = BTreeMap::new();
            // A subject with a declared level is listed before it has a topic to show.
            for area in &beliefs.areas {
                if area.declared != proto::Fluency::Unspecified {
                    areas.entry(area.area_id.clone()).or_default();
                }
            }
            for row in rows {
                areas.entry(row.area_id).or_default().push(row.topic);
            }
            let subjects = areas
                .into_iter()
                .map(|(area_id, topics)| {
                    let found = beliefs.areas.iter().find(|a| a.area_id == area_id);
                    OverviewSubject {
                        title: names.area(&area_id),
                        declared: found.map_or(FluencyLevel::Unsaid, |a| fluency(a.declared)),
                        shown: found.map_or(FluencyLevel::Unsaid, |a| fluency(a.shown)),
                        shown_reason: found.and_then(shown_reason),
                        pace_text: found.and_then(|a| a.lasting_days).map(|days| {
                            format!(
                                "In this subject, what you learn has been lasting about {}",
                                time_words(days)
                            )
                        }),
                        area_id,
                        topics,
                    }
                })
                .collect();
            let mut not_started: Vec<NotStartedTopic> = known
                .ids
                .values()
                .filter(|id| !seen.contains(*id))
                // An erased topic is gone until there is something new about it.
                .filter(|id| known.topics.iter().any(|t| t.topic_id == **id))
                .collect::<HashSet<_>>()
                .into_iter()
                .map(|id| NotStartedTopic {
                    topic_id: id.clone(),
                    name: known.name(id),
                })
                .collect();
            not_started.sort_by(|a, b| (&a.name, &a.topic_id).cmp(&(&b.name, &b.topic_id)));
            let about = pages::load(&self.learner_files(), pages::ABOUT_ME).map_err(failed)?;
            Ok(KnowledgeOverview {
                paused: known.paused,
                about_me: about.as_ref().and_then(excerpt),
                refreshers: waiting.len() as u32,
                next_refresher: waiting.first().map(|c| c.title.clone()),
                subjects,
                not_started,
            })
        })
    }

    pub fn topic_page(&self, series: &str, topic_id: &str) -> Result<TopicPage> {
        pages::path(topic_id).map_err(|_| not_found("unknown topic"))?;
        let installed = self.installed(series)?;
        let state = self.snapshot(series, &installed)?.state.unwrap_or_default();
        let (next, _) = self.next_lesson(series)?;
        let (names, believed) = (self.names()?, self.believed()?);
        let notes = self.course_notes(series)?;
        let highlights = self.highlights_on(topic_id)?;
        // A paper's note is under a topic its paper's ideas are in.
        let papers: HashMap<String, Vec<String>> = notes
            .iter()
            .filter_map(|n| n.view.paper_id.clone())
            .filter_map(|id| {
                let record = self.paper_record(&id).ok()?;
                let concepts = crate::util::strs(&record, "concept_ids");
                Some((id, concepts))
            })
            .collect();
        self.knowing(series, |known| {
            let about = topic_id == pages::ABOUT_ME;
            let page = match pages::load(&self.learner_files(), topic_id).map_err(failed)? {
                Some(page) => page,
                None => self.stamped(topic_id, &known.new_page(topic_id)?)?,
            };
            let topic = known.topics.iter().find(|t| t.topic_id == topic_id);
            let title = match topic {
                _ if about => ABOUT_TITLE.to_string(),
                Some(topic) => topic.name.clone(),
                None => pages::title(&page, topic_id),
            };
            let blocks = page_blocks(&page, &title, known, &believed);
            let row = known
                .rows(&names, &believed, &state)
                .into_iter()
                .map(|r| r.topic)
                .find(|r| r.topic_id == topic_id);
            let view = believed.view(topic_id);
            let why = if about { Vec::new() } else { view.reasons };
            let concept_id = topic.and_then(|t| known.concept_of(t));
            let (waiting, _) = known.cards(&next);
            // Notes tied to the topic, or on a step that is about it now.
            let on_step = |n: &NoteView| {
                let lecture = n.lecture_id.as_deref();
                let step = lecture.and_then(|l| known.course().lecture(l));
                let step = step.and_then(|l| l.segment(n.segment_id.as_deref()?));
                step.is_some_and(|s| {
                    known
                        .topic_ids(&s.concept_ids)
                        .iter()
                        .any(|t| t == topic_id)
                })
            };
            let my_notes = notes
                .iter()
                .filter(|n| {
                    n.topic_ids.iter().any(|t| t == topic_id)
                        || (n.series == series && on_step(&n.view))
                        || (n.view.paper_id.as_ref())
                            .and_then(|p| papers.get(p))
                            .is_some_and(|c| known.topic_ids(c).iter().any(|t| t == topic_id))
                })
                .map(|n| n.view.clone())
                .collect();
            let labels = page
                .labels()
                .into_iter()
                .filter(|(key, _)| !matches!(key.as_str(), "id" | "name" | "erasedAt"))
                .map(|(key, values)| PageLabel { key, values })
                .collect();
            let (state_words, mix_up, last_used, expected) = match &row {
                Some(r) => (
                    r.state_words.clone(),
                    r.mix_up,
                    r.last_used.clone(),
                    r.expected_text.clone(),
                ),
                None if about => (String::new(), false, None, None),
                None => ("new here".to_string(), false, None, None),
            };
            Ok(TopicPage {
                topic_id: topic_id.to_string(),
                title,
                area_title: topic.map(|t| names.area(&t.area_id)).unwrap_or_default(),
                courses: topic.map(|t| names.courses_of(t)).unwrap_or_default(),
                labels,
                status: concept_id
                    .as_deref()
                    .map(|id| concept_row(known.course(), &state, id).status),
                concept_id,
                state_words,
                mix_up,
                last_used,
                expected_text: expected,
                why_summary: why
                    .iter()
                    .map(|r| r.text.as_str())
                    .collect::<Vec<_>>()
                    .join(" · "),
                why,
                refresher: waiting.into_iter().find(|c| c.topic_id == topic_id),
                blocks,
                my_notes,
                highlights: highlights.clone(),
                text: page.text().to_string(),
            })
        })
    }

    pub fn save_topic_page(
        &self,
        series: &str,
        topic_id: &str,
        base: &str,
        text: &str,
    ) -> Result<TopicPage> {
        let path = pages::path(topic_id).map_err(|_| not_found("unknown topic"))?;
        if text.len() > MAX_PAGE {
            return Err(invalid("the page is too long"));
        }
        self.knowing(series, |known| {
            if topic_id != pages::ABOUT_ME {
                known.topic(topic_id)?;
            }
            let mut files = self.learner_files();
            let merged = |files: &dyn Files, ours: &str, theirs: &str| {
                pages::merge_current(files, topic_id, base, ours, theirs).map_err(failed)
            };
            // What the editor opened may have been erased since: none of it comes back.
            if merged(&files, base, base)?.is_none() {
                return Err(invalid(
                    "this page was erased after you opened it; open it again",
                ));
            }
            let page = match files.read(&path).map_err(failed)? {
                Some(current) if current != base => {
                    // What is typed now is current, whatever its header says.
                    let ours = self.stamped(topic_id, &Page::parse(text))?;
                    let both = merged(&files, ours.text(), &current)?;
                    both.map_or(ours, Page::parse)
                }
                _ => Page::parse(text),
            };
            pages::save(&mut files, topic_id, &page).map_err(|e| invalid(e.to_string()))?;
            pages::write_index(&mut files).map_err(failed)
        })?;
        self.topic_page(series, topic_id)
    }

    pub fn remove_page_sentence(
        &self,
        series: &str,
        topic_id: &str,
        section: &str,
        text: &str,
    ) -> Result<TopicPage> {
        pages::path(topic_id).map_err(|_| not_found("unknown topic"))?;
        self.knowing(series, |known| {
            let mut files = self.learner_files();
            let there = pages::load(&files, topic_id).map_err(failed)?;
            let mut page = there.ok_or_else(|| not_found("no such page"))?;
            let notes: BTreeMap<String, Vec<String>> = page
                .blocks()
                .iter()
                .filter(|b| b.kind == Kind::Definition)
                .filter_map(cited)
                .collect();
            let mut evidence: Vec<String> = page
                .blocks()
                .iter()
                .map(without_footnotes)
                .filter(|(words, _)| words == text)
                .flat_map(|(_, labels)| labels)
                .flat_map(|l| notes.get(&l).cloned().unwrap_or_default())
                .collect();
            // The events it came from may be gone; the removal still needs one to cite.
            evidence.retain(|id| known.events.iter().any(|e| e.event_id == *id));
            if evidence.is_empty() {
                evidence.extend(known.events.last().map(|e| e.event_id.clone()));
            }
            let context = known.lesson("");
            self.edit_page(known, &mut page, section, (text, ""), &evidence, &context)?;
            pages::save(&mut files, topic_id, &page).map_err(failed)
        })?;
        self.topic_page(series, topic_id)
    }

    pub fn delete_topic_page(&self, topic_id: &str) -> Result<()> {
        let path = pages::path(topic_id).map_err(|_| not_found("unknown topic"))?;
        let _guard = lock(&self.inner);
        let mut files = self.learner_files();
        files.remove(&path).map_err(failed)?;
        pages::write_index(&mut files).map_err(failed)
    }

    /// The search index, brought up to date with the files. It is this device's alone.
    fn index(&self) -> Result<search::Index> {
        let folder = self.layout.local();
        std::fs::create_dir_all(&folder).map_err(crate::error::io)?;
        let path = folder.join("index.sqlite");
        let mut index = search::Index::open(&path)
            .or_else(|_| {
                // A damaged index is only a copy.
                let _ = std::fs::remove_file(&path);
                search::Index::open(&path)
            })
            .map_err(failed)?;
        index.update(&self.learner_files()).map_err(failed)?;
        Ok(index)
    }

    pub fn erase_topic(&self, topic_id: &str) -> Result<EraseOutcome> {
        pages::path(topic_id).map_err(|_| not_found("unknown topic"))?;
        let _guard = lock(&self.inner);
        let mut files = self.learner_files();
        let erased = erase::topic(&mut files, topic_id, self.now_ms())
            .map_err(|e| invalid(e.to_string()))?;
        // Takes the erased text out of the index too.
        if let Err(e) = self.index() {
            log::warn!("the search index was not brought up to date: {e:?}");
        }
        Ok(EraseOutcome {
            notes_left: erased.notes_left.len() as u32,
        })
    }

    pub fn erase_knowledge(&self) -> Result<EraseOutcome> {
        let _guard = lock(&self.inner);
        let mut files = self.learner_files();
        let erased = erase::all(&mut files, self.now_ms()).map_err(failed)?;
        files.remove("local/refresher_runs.json").map_err(failed)?;
        files.remove("local/index.sqlite").map_err(failed)?;
        Ok(EraseOutcome {
            notes_left: erased.notes_left.len() as u32,
        })
    }

    /// R30.12: a correction. Earlier evidence on the topic no longer counts; the course's
    /// own records and review dates are not touched.
    pub fn start_fresh_on(&self, series: &str, topic_id: &str) -> Result<()> {
        self.knowing(series, |known| {
            known.topic(topic_id)?;
            let correction = proto::Correction {
                claim: "start fresh".to_string(),
            };
            let context = known.lesson("");
            let topics = vec![topic_id.to_string()];
            self.write_event(known, What::Correction(correction), context, topics)?;
            Ok(())
        })
    }

    pub fn topic_checks(&self, series: &str, topic_id: &str) -> Result<Vec<ConceptQuestion>> {
        let (next, _) = self.next_lesson(series)?;
        self.knowing(series, |known| {
            known.topic(topic_id)?;
            let Some(concept) = known.concept(topic_id) else {
                return Ok(Vec::new());
            };
            let questions = known.questions(concept, &next);
            Ok(questions
                .into_iter()
                .take(super::RUN_CHECKS)
                .map(|q| question_view(&concept.concept_id, q))
                .collect())
        })
    }

    pub fn recap_sentences(&self, series: &str, lecture_id: &str) -> Result<Vec<RecapSentence>> {
        self.knowing(series, |known| {
            if known.paused {
                return Ok(Vec::new());
            }
            let today = local_day(known.now, known.offset);
            let files = self.learner_files();
            let mut out: Vec<RecapSentence> = Vec::new();
            for e in &known.events {
                let Some(What::PageEdit(edit)) = &e.what else {
                    continue;
                };
                let here = e
                    .context
                    .as_ref()
                    .is_some_and(|c| c.course_id == series && c.lecture_id == lecture_id);
                if !here || edit.new_text.is_empty() || known.day_of(e) != today {
                    continue;
                }
                let Some(page) = pages::load(&files, &edit.page_id).map_err(failed)? else {
                    continue;
                };
                // Only what is still on the page, and still the teacher's.
                let standing = known.teachers(&page);
                if let Some(s) = standing.into_iter().find(|s| s.text == edit.new_text) {
                    out.push(RecapSentence {
                        topic_name: known.name(&edit.page_id),
                        topic_id: edit.page_id.clone(),
                        section: s.section,
                        text: s.text,
                    });
                }
            }
            Ok(out)
        })
    }

    pub fn search_knowledge(&self, series: &str, query: &str) -> Result<Vec<SearchHit>> {
        let query_words = words(query);
        if query_words.is_empty() {
            return Ok(Vec::new());
        }
        self.installed(series)?;
        // This course's notes and those of no course.
        let notes: Vec<NoteView> = self
            .course_notes(series)?
            .into_iter()
            .filter(|n| n.series == series || n.series.is_empty())
            .map(|n| n.view)
            .collect();
        let mut highlights = Vec::new();
        for paper in self.papers()?.into_iter().filter(|p| !p.unreadable) {
            let view = self.paper(&paper.paper_id)?;
            for pin in view.pins.into_iter().filter(|p| !p.quote.is_empty()) {
                if matches(&pin.quote, &query_words) {
                    highlights.push(SearchHit {
                        paper_id: Some(paper.paper_id.clone()),
                        page: Some(pin.page),
                        ..hit(SearchKind::Highlight, &paper.title, &pin.quote)
                    });
                }
            }
        }
        self.knowing(series, |known| {
            let mut out: Vec<SearchHit> = Vec::new();
            let found = self.index()?.search(query, &[], 50).map_err(failed)?;
            let plain = |s: &str| s.replace(['[', ']'], "");
            for found in found {
                let event = known.events.iter().find(|e| e.event_id == found.id);
                let context = event.and_then(|e| e.context.as_ref());
                match found.kind {
                    search::Kind::Page => out.push(SearchHit {
                        topic_id: Some(found.id.clone()),
                        ..hit(SearchKind::Topic, &found.title, &plain(&found.snippet))
                    }),
                    search::Kind::Question => out.push(SearchHit {
                        lecture_id: context.map(|c| c.lecture_id.clone()),
                        step_id: context.map(|c| c.step_id.clone()),
                        ..hit(SearchKind::Question, &plain(&found.snippet), "")
                    }),
                    // Notes and highlights are matched below, with their places.
                    search::Kind::Note | search::Kind::Highlight => {}
                }
            }
            for topic in &known.topics {
                let listed = out
                    .iter()
                    .any(|h| h.topic_id.as_deref() == Some(&topic.topic_id));
                if !listed && matches(&topic.name, &query_words) {
                    out.push(SearchHit {
                        topic_id: Some(topic.topic_id.clone()),
                        ..hit(SearchKind::Topic, &topic.name, "")
                    });
                }
            }
            for note in &notes {
                if matches(&format!("{} {}", note.title, note.body_md), &query_words) {
                    out.push(SearchHit {
                        lecture_id: note.lecture_id.clone(),
                        step_id: note.segment_id.clone(),
                        paper_id: note.paper_id.clone(),
                        page: note.page,
                        ..hit(SearchKind::Note, &note.title, &note.body_md)
                    });
                }
            }
            out.extend(highlights);
            Ok(out)
        })
    }

    /// R30.U10, for this device.
    pub fn paused(&self) -> bool {
        self.local_file("settings.json")
            .ok()
            .and_then(|v| v["paused"].as_bool())
            .unwrap_or(false)
    }

    pub fn set_paused(&self, paused: bool) -> Result<()> {
        let _guard = lock(&self.inner);
        let mut v = self
            .local_file("settings.json")
            .unwrap_or_else(|_| json!({}));
        set(&mut v, "paused", paused);
        self.write_local("settings.json", &v)
    }
}
