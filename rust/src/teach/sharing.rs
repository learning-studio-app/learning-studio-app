//! What a model sees about the learner (R30.14), built by the core; the learner's choice of
//! whether a provider over a network may read their pages and notes; and the few sentences a
//! model may write on a topic page when a lesson closes (R30.10).

use learning_studio_core::context::{self, Limits, Request, Share};
use learning_studio_core::pages;
use learning_studio_core::proto::event::What;
use learning_studio_core::rules::{self, MAX_PROPOSED_PER_LESSON};
use serde::Deserialize;
use serde_json::json;

use super::{failed, Known};
use crate::api::types::*;
use crate::app::{lock, provider_name, Core};
use crate::error::{invalid, Result};
use crate::util::set;

const TEACHER: &str = include_str!("../../core/prompts/teacher.md");
/// How many lines are looked at, so a reply full of refused ones ends.
const PAGE_LINES: usize = 6;

/// The learner part of one model request.
#[derive(Default)]
pub(crate) struct Learner {
    /// The `<learner_context>` block.
    pub text: String,
    /// It holds text of a page or note.
    pub read_pages: bool,
    /// A model may write on these topic pages now; `None` when writing is closed.
    pub writing: Option<String>,
}

#[derive(Deserialize)]
struct PageLine {
    page: String,
    #[serde(default)]
    section: String,
    #[serde(default)]
    old_text: String,
    #[serde(default)]
    new_text: String,
    evidence: Vec<String>,
}

/// The rules that come with a learner context, without the line about nudges: the app
/// offers none to a model.
pub(crate) fn rules_text() -> String {
    let kept = TEACHER.lines().filter(|l| !l.contains("<allowed_nudge>"));
    kept.collect::<Vec<_>>().join("\n").trim().to_string()
}

impl Known {
    /// Whether the core would still take a sentence from a model about this lesson: it is
    /// asked with each thing done in it. The rules are all the core's.
    fn writing_open(&self, lecture: &str) -> Result<bool> {
        let (history, moment) = (self.history(), self.moment(lecture));
        let here = self.events.iter().filter(|e| {
            let context = e.context.as_ref();
            context.is_some_and(|c| c.course_id == self.series && c.lecture_id == lecture)
        });
        for event in here {
            for id in &event.topic_ids {
                let Ok(mut page) = self.new_page(id) else {
                    continue;
                };
                let change = rules::Change {
                    new_text: "Asked about this in this lesson.".to_string(),
                    evidence: vec![event.event_id.clone()],
                    ..rules::Change::default()
                };
                if rules::propose_edit(&history, &moment, &mut page, &change).is_ok() {
                    return Ok(true);
                }
            }
        }
        Ok(false)
    }

    /// The topics of a step, or of the whole lesson when it is being closed.
    fn step_topics(&self, lecture: &str, step: &str, closing: bool) -> Vec<String> {
        if closing {
            return self.lesson_topics(lecture);
        }
        let segment = self.course().lecture(lecture).and_then(|l| l.segment(step));
        segment.map_or_else(Vec::new, |s| self.topic_ids(&s.concept_ids))
    }
}

impl Core {
    /// Nothing from a page or note leaves for a provider over a network without a yes.
    pub(super) fn share(&self) -> Share {
        match self.teacher_sharing() {
            Ok(s) if !s.needs_choice && s.provider.is_some() => Share::Everything,
            Ok(s) if s.choice == ShareChoice::Yes => Share::Everything,
            _ => Share::BeliefsOnly,
        }
    }

    pub(crate) fn may_share_pages(&self) -> bool {
        self.share() == Share::Everything
    }

    /// The active provider, where it is and the key its choice is kept under.
    fn sharing_with(&self) -> Option<(ProviderKind, HostClass, String)> {
        let settings = self.settings();
        let profile = settings
            .providers
            .iter()
            .find(|p| Some(p.kind) == settings.active_provider)?;
        let host = crate::providers::host_class(&profile.base_url).ok()?;
        // Another server under the same name is asked about again.
        let server = crate::providers::host_port(&profile.base_url).ok()?;
        let key = format!("{}@{server}", provider_name(profile.kind));
        Some((profile.kind, host, key))
    }

    pub fn teacher_sharing(&self) -> Result<TeacherSharing> {
        let Some((provider, host, key)) = self.sharing_with() else {
            return Ok(TeacherSharing {
                provider: None,
                host: None,
                needs_choice: false,
                choice: ShareChoice::NotAsked,
            });
        };
        let kept = self.local_file("settings.json").ok();
        let choice = match kept.and_then(|v| v["share_pages"][&key].as_bool()) {
            Some(true) => ShareChoice::Yes,
            Some(false) => ShareChoice::No,
            None => ShareChoice::NotAsked,
        };
        Ok(TeacherSharing {
            provider: Some(provider),
            host: Some(host),
            needs_choice: host != HostClass::ThisDevice,
            choice,
        })
    }

    pub fn set_teacher_sharing(&self, share: bool) -> Result<()> {
        let (_, _, key) = self
            .sharing_with()
            .ok_or_else(|| invalid("no model is set up"))?;
        let _guard = lock(&self.inner);
        let mut v = self
            .local_file("settings.json")
            .unwrap_or_else(|_| json!({}));
        if !v["share_pages"].is_object() {
            set(&mut v, "share_pages", json!({}));
        }
        set(&mut v["share_pages"], &key, share);
        self.write_local("settings.json", &v)
    }

    fn context_for(
        &self,
        known: &Known,
        lecture: &str,
        step: &str,
        (closing, share, writing): (bool, Share, bool),
    ) -> Result<context::LearnerContext> {
        let lesson = known.step(lecture, step);
        let topic_ids = known.step_topics(lecture, step, closing);
        let request = Request {
            lesson: &lesson,
            topic_ids: &topic_ids,
            share,
            // The app shows nudges itself, with their buttons.
            nudges: false,
            page_writing: writing,
            now: known.now,
            utc_offset_minutes: known.offset,
            limits: Limits::default(),
        };
        context::build(&self.learner_files(), &known.history(), &request).map_err(failed)
    }

    /// `None` when the learner has paused what the teacher knows.
    pub(crate) fn learner_for_turn(
        &self,
        series: &str,
        lecture: &str,
        step: &str,
        closing: bool,
    ) -> Result<Option<Learner>> {
        let share = self.share();
        self.ready_notes(series)?;
        self.knowing(series, |known| {
            if known.paused {
                return Ok(None);
            }
            let writing = closing && known.writing_open(lecture)?;
            let found = self.context_for(known, lecture, step, (closing, share, writing))?;
            let read_pages = found.learner_page.is_some()
                || !found.topic_pages.is_empty()
                || !found.notes.is_empty();
            let pages: Vec<String> = known
                .lesson_topics(lecture)
                .iter()
                .map(|id| format!("{id} \u{2014} {}", known.name(id)))
                .collect();
            let writing = (writing && !pages.is_empty()).then(|| {
                format!(
                    "Page writing is open. After your words you may write at most {MAX_PROPOSED_PER_LESSON} \
                     sentences on topic pages, each alone on its own line, as\n\
                     @@edit_page {{\"page\":\"<id>\",\"old_text\":\"\",\"new_text\":\"\u{2026}\",\
                     \"evidence\":[\"<event id>\"]}}\n\
                     Cite events about that page's topic. Follow the rules for writing on a \
                     topic page; no links or code. \
                     Pages:\n{}",
                    pages.join("\n")
                )
            });
            Ok(Some(Learner {
                text: found.text().trim_end().to_string(),
                read_pages,
                writing,
            }))
        })
    }

    pub fn learner_preview(
        &self,
        series: &str,
        lecture_id: &str,
        page_id: &str,
    ) -> Result<LearnerPreview> {
        let installed = self.installed(series)?;
        let lecture = crate::app::lecture_of(&installed.course, lecture_id)?;
        let closing = lecture
            .segment(page_id)
            .is_some_and(|s| s.kind == StepKind::Recap);
        let shared = self.share() == Share::Everything;
        self.ready_notes(series)?;
        self.knowing(series, |known| {
            if known.paused {
                return Ok(LearnerPreview {
                    paused: true,
                    worked_out: String::new(),
                    pages_and_notes: String::new(),
                    pages_sent: false,
                });
            }
            let writing = closing && known.writing_open(lecture_id)?;
            let build = |share| {
                let how = (closing, share, writing);
                self.context_for(known, lecture_id, page_id, how)
            };
            let worked_out = build(Share::BeliefsOnly)?.text().trim_end().to_string();
            let all = build(Share::Everything)?.text();
            let pages_and_notes = pages_part(&all).to_string();
            Ok(LearnerPreview {
                paused: false,
                pages_sent: shared && !pages_and_notes.is_empty(),
                worked_out,
                pages_and_notes,
            })
        })
    }

    /// Makes the changes a closing reply asked for, as far as the core's rules allow.
    pub(crate) fn apply_page_edits(
        &self,
        series: &str,
        lecture: &str,
        lines: &[String],
    ) -> Result<()> {
        if lines.is_empty() {
            return Ok(());
        }
        self.knowing(series, |known| {
            for line in lines.iter().take(PAGE_LINES) {
                let Ok(asked) = serde_json::from_str::<PageLine>(line) else {
                    continue;
                };
                let mut files = self.learner_files();
                let mut page = match pages::load(&files, &asked.page).map_err(failed)? {
                    Some(page) => page,
                    None => match known.new_page(&asked.page) {
                        Ok(page) => page,
                        Err(_) => continue,
                    },
                };
                let change = rules::Change {
                    section: asked.section,
                    old_text: as_written(&asked.old_text),
                    new_text: as_written(&asked.new_text),
                    evidence: asked.evidence,
                };
                let moment = known.moment(lecture);
                let proposed = rules::propose_edit(&known.history(), &moment, &mut page, &change);
                let Ok(edit) = proposed else {
                    continue;
                };
                // With the lesson as its context, which is how the core counts it.
                let topics = vec![edit.page_id.clone()];
                let context = known.lesson(lecture);
                self.write_event(known, What::PageEdit(edit), context, topics)?;
                pages::save(&mut files, &asked.page, &page).map_err(failed)?;
                pages::write_index(&mut files).map_err(failed)?;
            }
            Ok(())
        })
    }
}

/// A page is sent with `&` and `<` as entities. A model that copies them into a sentence
/// means the characters: kept as entities, they would be escaped again.
fn as_written(text: &str) -> String {
    text.replace("&lt;", "<").replace("&amp;", "&")
}

/// The pages and notes of a context as sent. Text of others has its `<` escaped, so the
/// tags found here are the core's own.
pub(super) fn pages_part(text: &str) -> &str {
    let after = "</beliefs>\n";
    let start = text.find(after).map_or(text.len(), |at| at + after.len());
    let rest = &text[start..];
    let end = ["<refresher>", "</learner_context>"]
        .iter()
        .filter_map(|tag| rest.find(tag))
        .min()
        .unwrap_or(rest.len());
    rest[..end].trim_end()
}
