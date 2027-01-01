//! What is known of the learner, for the teacher beside a paper (R29.19, R29.20): the topics,
//! what each needs, the learner context of a turn, and the two events a paper writes.

use learning_studio_core::context::{self, Limits, Request, Share};
use learning_studio_core::proto::{self, event::What, Context, TopicState};
use learning_studio_core::rules::{History, Params};
use learning_studio_core::time::local_day;
use learning_studio_core::{events, topics};

use super::failed;
use super::sharing::{pages_part, Learner};
use crate::app::{lock, Core};
use crate::error::Result;

/// The line id a paper's belief sentence is recorded as told under.
const TOLD: &str = "PaperBrief";

/// Where the learner stands on an idea, in the order the ideas are needed (R29.19).
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub(crate) enum Standing {
    Wrong,
    Settling,
    Unused,
    Nothing,
    Going,
    Solid,
}

/// One of a paper's ideas.
#[derive(Debug, Clone)]
pub(crate) struct Need {
    pub concept_id: String,
    pub topic_id: String,
    pub title: String,
    pub standing: Standing,
    /// Days since it was last used.
    pub days: Option<i64>,
    pub last_used: Option<String>,
}

impl Core {
    /// `concepts` with their topics and how the learner stands on each, in the order given,
    /// one per topic.
    pub(crate) fn paper_standings(&self, series: &str, concepts: &[String]) -> Result<Vec<Need>> {
        let mut found = self.concept_standings(series, concepts)?;
        let mut seen = std::collections::HashSet::new();
        found.retain(|n| seen.insert(n.topic_id.clone()));
        Ok(found)
    }

    /// `paper_standings` for every one of `concepts`, also two of one topic.
    pub(crate) fn concept_standings(&self, series: &str, concepts: &[String]) -> Result<Vec<Need>> {
        self.knowing(series, |known| {
            let history = known.history();
            let seen = context::overview(&history, known.now, known.offset);
            let today = local_day(known.now, known.offset);
            let mut out: Vec<Need> = Vec::new();
            for concept_id in concepts {
                let Some(concept) = known.course().graph.get(concept_id) else {
                    continue;
                };
                let Some(topic_id) = known.ids.get(concept_id).cloned() else {
                    continue;
                };
                let found = seen.iter().find(|t| t.topic_id == topic_id);
                let standing = match found {
                    Some(t) if t.weak => Standing::Wrong,
                    Some(t) => match t.state {
                        TopicState::Shaky => Standing::Settling,
                        TopicState::Fading => Standing::Unused,
                        TopicState::Developing => Standing::Going,
                        TopicState::Strong => Standing::Solid,
                        TopicState::Unspecified => Standing::Nothing,
                    },
                    None => Standing::Nothing,
                };
                out.push(Need {
                    concept_id: concept_id.clone(),
                    title: concept.title.clone(),
                    standing,
                    days: history.last_used(&topic_id).map(|day| today - day),
                    last_used: found.and_then(|t| t.last_used.clone()),
                    topic_id,
                });
            }
            Ok(out)
        })
    }

    /// The learner part of a paper's turn: the core's context for the paper's topics, with no
    /// nudge, no refresher and page writing closed. With it, what of it is worked out and what
    /// is from pages and notes. `None` while the learner has paused what the teacher knows.
    pub(crate) fn paper_learner(
        &self,
        series: &str,
        paper: (&str, u32),
        topic_ids: &[String],
        share: Option<Share>,
    ) -> Result<Option<(Learner, String, String)>> {
        let share = share.unwrap_or_else(|| self.share());
        self.ready_notes(series)?;
        self.knowing(series, |known| {
            if known.paused {
                return Ok(None);
            }
            let lesson = Context {
                paper_id: paper.0.to_string(),
                page: i32::try_from(paper.1).unwrap_or_default(),
                ..Context::default()
            };
            let build = |share| -> Result<context::LearnerContext> {
                let request = Request {
                    lesson: &lesson,
                    topic_ids,
                    share,
                    nudges: false,
                    page_writing: false,
                    now: known.now,
                    utc_offset_minutes: known.offset,
                    limits: Limits::default(),
                };
                let mut found = context::build(&self.learner_files(), &known.history(), &request)
                    .map_err(failed)?;
                found.refresher = None;
                found.nudge = None;
                // The page about the learner belongs to no topic of the paper.
                found.learner_page = None;
                found.beliefs = found
                    .beliefs
                    .replace("(this step)", "(this paper)")
                    .replace("(this step builds on it)", "(this paper builds on it)");
                Ok(found)
            };
            let found = build(share)?;
            let read_pages = !found.topic_pages.is_empty() || !found.notes.is_empty();
            let text = found.text().trim_end().to_string();
            let about = build(Share::BeliefsOnly)?.text().trim_end().to_string();
            let pages = pages_part(&build(Share::Everything)?.text()).to_string();
            let learner = Learner {
                text,
                read_pages,
                writing: None,
            };
            Ok(Some((learner, about, pages)))
        })
    }

    /// R29.20: one `question` event for a message the learner sends in a paper, about the
    /// topics matched in it. No course is needed for it.
    pub(crate) fn paper_question(
        &self,
        paper: (&str, u32),
        topic_ids: Vec<String>,
        text: &str,
    ) -> Result<()> {
        let now = (self.now_ms(), self.utc_offset());
        let context = Context {
            paper_id: paper.0.to_string(),
            page: i32::try_from(paper.1).unwrap_or_default(),
            ..Context::default()
        };
        let question = proto::Question {
            text: text.to_string(),
        };
        let _guard = lock(&self.inner);
        self.add_event(now, What::Question(question), context, topic_ids)?;
        Ok(())
    }

    /// R29.20: `told` for the belief line of a paper's brief, once a day for each paper.
    pub(crate) fn paper_told(&self, paper_id: &str, topic_id: &str) -> Result<()> {
        let (now, offset) = (self.now_ms(), self.utc_offset());
        let today = local_day(now, offset);
        let _guard = lock(&self.inner);
        let files = self.learner_files();
        let log = events::read(&files, None, None).map_err(failed)?.items;
        let said = log.iter().any(|e| {
            matches!(&e.what, Some(What::Told(t)) if t.line_id == TOLD)
                && e.context.as_ref().is_some_and(|c| c.paper_id == paper_id)
                && learning_studio_core::time::event_time(e)
                    .map(|at| local_day(at, e.utc_offset_minutes))
                    == Some(today)
        });
        if said {
            return Ok(());
        }
        let history = topics::read(&files).map_err(failed)?.items;
        let params = Params::default();
        let area = History::new(&log, &history, &params).area_of(topic_id);
        let told = proto::Told {
            line_id: TOLD.to_string(),
            area_id: area.to_string(),
            choice: String::new(),
        };
        let context = Context {
            paper_id: paper_id.to_string(),
            ..Context::default()
        };
        let topics = vec![topic_id.to_string()];
        self.add_event((now, offset), What::Told(told), context, topics)?;
        Ok(())
    }
}
