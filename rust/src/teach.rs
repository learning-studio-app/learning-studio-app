//! What the teacher does with what it knows (R30, PLAN 9b and 9c). The core decides
//! (`rules::teach`); this asks it, words its answers from UX §8.9 and records what the
//! host must: lines told, fluency declared, nudges answered, refreshers and the core's own
//! questions. The course's records are never touched.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;

use learning_studio_core::context::{self, RefresherItem};
use learning_studio_core::proto::{
    self, event::What, Context, Event, Fluency, NudgeResponse, RefresherStatus, Topic,
};
use learning_studio_core::rules::teach::{self, Line, Moment};
use learning_studio_core::rules::{History, Params};
use learning_studio_core::time::{event_time, local_day, millis, timestamp};
use learning_studio_core::{events, topics, Error, Files};
use serde_json::{json, Value};

use crate::api::types::*;
use crate::app::{confidence_name, lecture_of, lock, segment_of, Core, Installed};
use crate::course::{Concept, Course, Lecture, PopQuestion};
use crate::error::{err, invalid, Result};
use crate::learner::{area_titles, confidence, course_topics, event_id, fluency, time_zone};
use crate::util::{int, s, sha256_hex, strs, uuid_v4};

mod highlights;
pub(crate) use highlights::all_anchors;
mod knowledge;
mod note_seam;
mod notebook;
mod paper;
mod sharing;
pub(crate) use paper::{Need, Standing};
pub(crate) use sharing::{rules_text, Learner};

const RUNS: &str = "local/refresher_runs.json";
/// The most checks of one refresher (R30.7).
const RUN_CHECKS: usize = 3;
/// Orders the events written within one millisecond.
static WRITTEN: AtomicU64 = AtomicU64::new(0);

pub(crate) fn failed(e: Error) -> StudioError {
    err(ErrorKind::Io, e.to_string())
}

fn not_found(what: &str) -> StudioError {
    err(ErrorKind::NotFound, what)
}

/// The history of one series, as one call sees it. Events it records are added to it.
struct Known {
    series: String,
    installed: Arc<Installed>,
    /// Concept to topic.
    ids: HashMap<String, String>,
    topics: Vec<Topic>,
    events: Vec<Event>,
    now: i64,
    offset: Option<i32>,
    nudges: bool,
    /// The checks the course has on record as answered (R13).
    answered: HashSet<String>,
    /// R30.U10: nothing is said from what is known, and the teacher adds nothing to it.
    paused: bool,
    params: Params,
}

impl Known {
    fn course(&self) -> &Course {
        &self.installed.course
    }

    fn history(&self) -> History<'_> {
        History::new(&self.events, &self.topics, &self.params)
    }

    fn topic_ids<'c>(&self, concepts: impl IntoIterator<Item = &'c String>) -> Vec<String> {
        let mut out: Vec<String> = Vec::new();
        for id in concepts.into_iter().filter_map(|c| self.ids.get(c)) {
            if !out.contains(id) {
                out.push(id.clone());
            }
        }
        out
    }

    /// What a lecture teaches and shows.
    fn lesson_topics(&self, lecture: &str) -> Vec<String> {
        let Some(lecture) = self.course().lecture(lecture) else {
            return Vec::new();
        };
        let shown = lecture.segments.iter().flat_map(|s| &s.concept_ids);
        self.topic_ids(lecture.teaches.iter().chain(shown))
    }

    fn lesson(&self, lecture: &str) -> Context {
        Context {
            course_id: self.series.clone(),
            lecture_id: lecture.to_string(),
            ..Context::default()
        }
    }

    fn step(&self, lecture: &str, step: &str) -> Context {
        Context {
            step_id: step.to_string(),
            course_commit: self.installed.pin.commit.clone(),
            ..self.lesson(lecture)
        }
    }

    fn moment(&self, lecture: &str) -> Moment {
        Moment {
            lesson: self.lesson(lecture),
            lesson_topics: self.lesson_topics(lecture),
            now: self.now,
            utc_offset_minutes: self.offset,
            nudges: self.nudges,
            paused: self.paused,
        }
    }

    fn name(&self, topic: &str) -> String {
        self.topics
            .iter()
            .find(|t| t.topic_id == topic)
            .map_or_else(|| topic.to_string(), |t| t.name.clone())
    }

    /// The course's concept behind a topic.
    fn concept(&self, topic: &str) -> Option<&Concept> {
        let found = self.topics.iter().find(|t| t.topic_id == topic)?;
        found
            .concepts
            .iter()
            .filter(|c| c.confirmed && c.course_id == self.series)
            .find_map(|c| self.course().graph.get(&c.concept_id))
    }

    fn subject(&self, area: &str) -> String {
        let titles = area_titles(&self.installed);
        topics::subject_name(&self.topics, area, titles.get(area).map(String::as_str))
    }

    fn bridge(&self, topic: &str) -> Option<String> {
        let summary = self.concept(topic)?.summary.clone();
        Some(summary).filter(|s| !s.is_empty())
    }

    /// The questions about a concept in the core's order: its own pop questions and the
    /// course's checks on it up to `lecture` that have been answered. An unanswered one
    /// belongs to its lecture: asked here, its key would show before an attempt.
    fn questions<'a>(&'a self, concept: &'a Concept, lecture: &str) -> Vec<&'a PopQuestion> {
        let course = self.course();
        let until = course.index_of(lecture).unwrap_or_default();
        let checks = course
            .lectures()
            .filter(|l| course.index_of(&l.lecture_id).is_some_and(|i| i <= until))
            .flat_map(|l| &l.quizzes)
            .filter(|q| q.concept_ids.contains(&concept.concept_id))
            .filter(|q| self.answered.contains(&q.key.quiz_id))
            .map(|q| &q.key);
        let mut out: Vec<&PopQuestion> = Vec::new();
        for q in concept.pops.iter().chain(checks) {
            if !q.numeric && !out.iter().any(|x| x.quiz_id == q.quiz_id) {
                out.push(q);
            }
        }
        let ids: Vec<String> = out.iter().map(|q| q.quiz_id.clone()).collect();
        teach::check_order(&self.history(), &ids)
            .into_iter()
            .filter_map(|id| out.iter().find(|q| q.quiz_id == id).copied())
            .collect()
    }

    fn question(&self, quiz: &str) -> Option<&PopQuestion> {
        let course = self.course();
        let check = course.lectures().find_map(|l| l.quiz(quiz)).map(|q| &q.key);
        check.or_else(|| course.graph.remedial(quiz).map(|(_, q)| q))
    }

    /// A question on a topic, for the core's "ask one".
    fn ask_one(&self, topic: &str, lecture: &str) -> Option<ConceptQuestion> {
        let concept = self.concept(topic)?;
        let found = *self.questions(concept, lecture).first()?;
        Some(question_view(&concept.concept_id, found))
    }

    fn told_today(&self, line: &Line, lesson: &Context) -> bool {
        let today = local_day(self.now, self.offset);
        let area = line.area_id.clone().unwrap_or_default();
        self.events.iter().any(|e| {
            matches!(&e.what, Some(What::Told(t))
                if t.line_id == line_name(line) && t.area_id == area && t.choice.is_empty())
                && e.topic_ids.first() == line.topic_id.as_ref()
                && e.context
                    .as_ref()
                    .is_some_and(|c| c.lecture_id == lesson.lecture_id)
                && event_time(e).map(|at| local_day(at, e.utc_offset_minutes)) == Some(today)
        })
    }

    // -------------------------------------------------------------- words

    /// The line's text (UX §8.9). `lecture` is the lesson it speaks of.
    fn words(&self, line: &Line, lecture: &str) -> BeliefLine {
        use teach::LineId as L;
        let topic = line.topic_id.as_deref().map(|t| self.name(t));
        let topic = topic.unwrap_or_default();
        let area = line.area_id.as_deref().map(|a| self.subject(a));
        let area = area.unwrap_or_default();
        let time = line.days.map(time_words);
        let date = line.date.clone().unwrap_or_default();
        let minutes = line.minutes.unwrap_or_default();
        let (count, of) = (line.count.unwrap_or_default(), line.of.unwrap_or_default());
        let declared = match line.declared {
            Some(Fluency::New) => "was new to you:",
            Some(Fluency::Some) => "you'd only met",
            Some(Fluency::Working) => "you use",
            _ => "you could teach",
        };
        let after =
            |t: &Option<String>| t.as_ref().map_or(String::new(), |t| format!(" after {t}"));
        let text = match line.id {
            L::F1 => format!("This lesson leans on {area}. Where are you with it?"),
            L::F2 => "Thanks. I'll take it from the start.".to_string(),
            L::F3 => "Thanks. I'll offer each check first, and the explanation is there \
                      whenever you want it."
                .to_string(),
            L::A1 => format!(
                "Welcome back. It's been {}. {lecture} builds on {topic}, which you last used \
                 on {date}. {minutes} minutes on it first will make the lesson easier.",
                time.unwrap_or_default()
            ),
            L::A2 => format!("{lecture} builds on {topic}, which you haven't used since {date}."),
            L::O1 => format!(
                "This lesson builds on {topic}, which you haven't used for {}. Want {minutes} \
                 minutes on it first?",
                time.unwrap_or_else(|| "a while".to_string())
            ),
            L::O2 => format!(
                "{topic} has caught you more than once. It comes back in this lesson, so I'll \
                 slow down there."
            ),
            L::O3 => format!("You know {area}, so I'll offer each check first."),
            L::S1 => "You know this area, so try the check first?".to_string(),
            L::S2 => "You have this. The explanation is folded below if you want it.".to_string(),
            L::S3 => format!("One more on {topic} before we move on; it's still settling."),
            L::S4 => format!(
                "Quick one first: this step builds on {topic}, which hasn't come up for {}.",
                time.unwrap_or_else(|| "a while".to_string())
            ),
            L::V1 => format!("Still there{}. On we go.", after(&time)),
            L::V2 => "It had faded a little and came back quickly. Here is the short version, \
                      then on we go."
                .to_string(),
            L::V3 => format!(
                "This one has gone for now, which is normal{}. I've put a {minutes}-minute \
                 refresher on your list.",
                after(&time)
            ),
            L::V4 => "This didn't settle the first time round: right on the day, not since. \
                      I've put a refresher on your list."
                .to_string(),
            L::W1 => format!(
                "{topic} has gone wrong on {count} days, the last on {date}. I've put a \
                 refresher on your list."
            ),
            L::C1 => format!(
                "Before I show it: what makes you sure? I'm asking because {count} of {of} \
                 sure answers in {area} were wrong."
            ),
            L::C2 => format!(
                "Not this time. In {area}, {count} of {of} sure answers were wrong, so it's \
                 worth a second look before you commit here."
            ),
            L::C3 => format!(
                "Right. You marked it unsure, and {count} of {of} unsure answers in {area} \
                 were right. You know more here than you're marking."
            ),
            L::M1 => format!(
                "You told me {declared} {area}. So far {count} of {of} answers here were right \
                 without help, so I'll explain in full for now. That changes as soon as the \
                 answers do."
            ),
            L::M2 => format!(
                "You told me {declared} {area}. {count} of {of} answers were right without \
                 help, so I'll stop over-explaining and offer checks first."
            ),
            L::H1 => "this has helped before".to_string(),
            L::NPlan => "When will you come back to this? Picking a time now makes it easier \
                         to do."
                .to_string(),
            L::NOne => format!(
                "There's a lot waiting. If you do one thing, do this one, because {lecture} \
                 needs it."
            ),
        };
        BeliefLine {
            id: line_id(line.id),
            text,
            concept_id: line
                .topic_id
                .as_deref()
                .and_then(|t| self.concept(t))
                .map(|c| c.concept_id.clone()),
            area_id: line.area_id.clone(),
        }
    }

    fn card(&self, item: &RefresherItem, group: RefresherGroup) -> RefresherCard {
        let latest = self
            .events
            .iter()
            .filter_map(|e| match &e.what {
                Some(What::Refresher(r)) if r.refresher_id == item.refresher_id => {
                    Some((event_time(e).unwrap_or_default(), &e.event_id, r))
                }
                _ => None,
            })
            .max_by(|a, b| (a.0, a.1).cmp(&(b.0, b.1)));
        let done = latest
            .filter(|(_, _, r)| r.status() == RefresherStatus::Done)
            .map(|(at, _, _)| crate::util::iso(at));
        RefresherCard {
            refresher_id: item.refresher_id.clone(),
            topic_id: item.topic_id.clone(),
            concept_id: self.concept(&item.topic_id).map(|c| c.concept_id.clone()),
            title: item.topic.clone(),
            minutes: item.minutes.max(1) as u32,
            note: latest.map(|(_, _, r)| r.note.clone()).unwrap_or_default(),
            group,
            done_at: done,
        }
    }

    /// Every card of the list, waiting ones in the order shown, then the done ones.
    fn cards(&self, next: &str) -> (Vec<RefresherCard>, Vec<RefresherCard>) {
        if self.paused {
            return Default::default();
        }
        let list = context::refresher_list(
            &self.history(),
            &self.lesson_topics(next),
            self.now,
            self.offset,
        );
        let cards = |items: &[RefresherItem], group| -> Vec<RefresherCard> {
            items.iter().map(|i| self.card(i, group)).collect()
        };
        let mut waiting = cards(&list.before_next, RefresherGroup::BeforeNext);
        waiting.extend(cards(
            &list.worth_another_look,
            RefresherGroup::WorthAnotherLook,
        ));
        waiting.extend(cards(&list.rest, RefresherGroup::NotUsedLately));
        let done = cards(&list.done_lately, RefresherGroup::NotUsedLately);
        (waiting, done)
    }

    fn refresher(&self, id: &str) -> Result<proto::Refresher> {
        self.history()
            .backlog()
            .into_iter()
            .find(|r| r.refresher_id == id)
            .ok_or_else(|| not_found("no such refresher"))
    }
}

fn question_view(concept_id: &str, q: &PopQuestion) -> ConceptQuestion {
    ConceptQuestion {
        concept_id: concept_id.to_string(),
        quiz_id: q.quiz_id.clone(),
        prompt_md: q.prompt.clone(),
        choices: q.choices.clone(),
    }
}

fn time_words(days: i64) -> String {
    match days {
        1 => "1 day".to_string(),
        d if d < 14 => format!("{d} days"),
        d => format!("{} weeks", (d + 3) / 7),
    }
}

fn line_name(line: &Line) -> String {
    format!("{:?}", line.id)
}

fn line_id(id: teach::LineId) -> LineId {
    use teach::LineId as L;
    match id {
        L::F1 => LineId::F1,
        L::F2 => LineId::F2,
        L::F3 => LineId::F3,
        L::A1 => LineId::A1,
        L::A2 => LineId::A2,
        L::O1 => LineId::O1,
        L::O2 => LineId::O2,
        L::O3 => LineId::O3,
        L::S1 => LineId::S1,
        L::S2 => LineId::S2,
        L::S3 => LineId::S3,
        L::S4 => LineId::S4,
        L::V1 => LineId::V1,
        L::V2 => LineId::V2,
        L::V3 => LineId::V3,
        L::V4 => LineId::V4,
        L::W1 => LineId::W1,
        L::C1 => LineId::C1,
        L::C2 => LineId::C2,
        L::C3 => LineId::C3,
        L::M1 => LineId::M1,
        L::M2 => LineId::M2,
        L::H1 => LineId::H1,
        L::NPlan => LineId::NPlan,
        L::NOne => LineId::NOne,
    }
}

impl Core {
    /// Runs `work` on what is known of a series, with the data lock held.
    fn knowing<T>(&self, series: &str, work: impl FnOnce(&mut Known) -> Result<T>) -> Result<T> {
        let installed = self.installed(series)?;
        let answered = self
            .snapshot(series, &installed)?
            .state
            .map(|state| answered_checks(&state))
            .unwrap_or_default();
        let nudges = self.suggestions();
        let paused = self.paused();
        let _guard = lock(&self.inner);
        let mut files = self.learner_files();
        let ids = course_topics(&mut files, series, &installed.course).map_err(failed)?;
        let mut known = Known {
            series: series.to_string(),
            installed,
            ids,
            topics: topics::read(&files).map_err(failed)?.items,
            events: events::read(&files, None, None).map_err(failed)?.items,
            now: self.now_ms(),
            offset: self.utc_offset(),
            nudges,
            answered,
            paused,
            params: Params::default(),
        };
        work(&mut known)
    }

    fn write_event(
        &self,
        known: &mut Known,
        what: What,
        context: Context,
        topic_ids: Vec<String>,
    ) -> Result<String> {
        let at = (known.now, known.offset);
        let event = self.add_event(at, what, context, topic_ids)?;
        let id = event.event_id.clone();
        known.events.push(event);
        Ok(id)
    }

    /// Appends one event of this device to the log. The data lock is held by the caller.
    pub(crate) fn add_event(
        &self,
        (now, offset): (i64, Option<i32>),
        what: What,
        context: Context,
        topic_ids: Vec<String>,
    ) -> Result<Event> {
        let order = WRITTEN.fetch_add(1, Ordering::Relaxed) % 1_000_000;
        let time = event_id(now, "");
        let random = sha256_hex(uuid_v4().as_bytes());
        let event = Event {
            event_id: format!("{}{order:06}{}", &time[..10], &random[..10]),
            at: Some(timestamp(now)),
            source: Some(self.source().map_err(failed)?),
            context: Some(context),
            topic_ids,
            utc_offset_minutes: offset,
            time_zone: time_zone(),
            what: Some(what),
        };
        events::append_all(&mut self.learner_files(), std::slice::from_ref(&event))
            .map_err(failed)?;
        Ok(event)
    }

    /// Words a line and records that it was told, once a day in a lesson.
    fn tell(
        &self,
        known: &mut Known,
        line: &Line,
        lesson: &Context,
        of: &str,
    ) -> Result<BeliefLine> {
        let said = known.words(line, of);
        if !known.told_today(line, lesson) {
            let told = proto::Told {
                line_id: line_name(line),
                area_id: line.area_id.clone().unwrap_or_default(),
                choice: String::new(),
            };
            let topics = line.topic_id.clone().into_iter().collect();
            self.write_event(known, What::Told(told), lesson.clone(), topics)?;
        }
        Ok(said)
    }

    /// Records that "Before this:" was shown, once a day on a step, so that the core
    /// does not show it on another step of the lesson.
    fn tell_before_this(&self, known: &mut Known, topic: &str, step: &Context) -> Result<()> {
        let today = local_day(known.now, known.offset);
        let shown = known.events.iter().any(|e| {
            matches!(&e.what, Some(What::Told(t)) if t.line_id == teach::BEFORE_THIS)
                && e.topic_ids.iter().any(|t| t == topic)
                && e.context.as_ref().is_some_and(|c| {
                    c.course_id == step.course_id
                        && c.lecture_id == step.lecture_id
                        && c.step_id == step.step_id
                })
                && known.day_of(e) == today
        });
        if shown {
            return Ok(());
        }
        let area = known.topics.iter().find(|t| t.topic_id == topic);
        let told = proto::Told {
            line_id: teach::BEFORE_THIS.to_string(),
            area_id: area.map(|t| t.area_id.clone()).unwrap_or_default(),
            choice: String::new(),
        };
        let topics = vec![topic.to_string()];
        self.write_event(known, What::Told(told), step.clone(), topics)?;
        Ok(())
    }

    /// Keeps a line of a lesson in its conversation (R24.1), so that it is still there on
    /// return: it is not said a second time, so it can't be worked out again.
    fn keep_line(&self, series: &str, lecture: &str, page: &str, line: &BeliefLine) -> Result<()> {
        let path = self.layout.conversation_file(series, lecture);
        let mut message = self.message(Some(page), "teacher", "belief", &line.text);
        if let Some(concept) = &line.concept_id {
            crate::util::set(&mut message, "why_concept_id", concept.clone());
        }
        let there = crate::conversations::read(&path)?.iter().any(|m| {
            s(m, "kind") == Some("belief")
                && s(m, "segment_id") == Some(page)
                && s(m, "text_md") == Some(&line.text)
        });
        if !there {
            crate::conversations::append(&path, &[message], &self.faults)?;
        }
        Ok(())
    }

    /// R30.7: every refresher the core proposes goes into the backlog as planned.
    fn propose(&self, known: &mut Known, next: &str) -> Result<()> {
        if known.paused {
            return Ok(());
        }
        let found = known
            .history()
            .propose_refreshers(&known.lesson_topics(next), known.now);
        for proposal in found {
            let refresher = proto::Refresher {
                refresher_id: format!("r-{}", uuid_v4()),
                topic_id: proposal.topic_id.clone(),
                reason: proposal.reason.into(),
                note: proposal
                    .reasons
                    .first()
                    .map(|r| r.text.clone())
                    .unwrap_or_default(),
                minutes: proposal.minutes,
                due: Some(timestamp(known.now)),
                status: RefresherStatus::Planned.into(),
            };
            let context = known.lesson(next);
            self.write_event(
                known,
                What::Refresher(refresher),
                context,
                vec![proposal.topic_id],
            )?;
        }
        Ok(())
    }

    fn mark(
        &self,
        known: &mut Known,
        mut refresher: proto::Refresher,
        status: RefresherStatus,
        lesson: Context,
    ) -> Result<()> {
        refresher.status = status.into();
        let topics = vec![refresher.topic_id.clone()];
        self.write_event(known, What::Refresher(refresher), lesson, topics)?;
        Ok(())
    }

    /// The lesson Today offers, and how much else waits there.
    fn next_lesson(&self, series: &str) -> Result<(String, usize)> {
        let view = self.today(series)?;
        let lesson = view.next.or(view.lesson);
        let id = lesson.map(|l| l.lecture_id).unwrap_or_default();
        Ok((id, view.due_count as usize))
    }

    pub fn today_knowledge(&self, series: &str) -> Result<TodayKnowledge> {
        let (next, due) = self.next_lesson(series)?;
        self.knowing(series, |known| {
            self.propose(known, &next)?;
            let moment = known.moment(&next);
            let plan = teach::today(&known.history(), &moment, due);
            let nudge = plan.line.as_ref().and_then(|l| match l.id {
                teach::LineId::A1 => Some(NudgeKind::Default),
                teach::LineId::NOne => Some(NudgeKind::FewerChoices),
                _ => None,
            });
            let refresher = plan.refresher.as_ref().map(|item| {
                let (waiting, _) = known.cards(&next);
                waiting
                    .into_iter()
                    .find(|c| c.refresher_id == item.refresher_id)
                    .unwrap_or_else(|| known.card(item, RefresherGroup::BeforeNext))
            });
            let line = match &plan.line {
                Some(line) => Some(self.tell(known, line, &moment.lesson, &next)?),
                None => None,
            };
            Ok(TodayKnowledge {
                line,
                refresher,
                refresher_filled: plan.leads,
                waiting: plan.waiting as u32,
                nudge,
            })
        })
    }

    pub fn lesson_opening(
        &self,
        series: &str,
        lecture_id: &str,
        step_id: &str,
    ) -> Result<LessonOpening> {
        lecture_of(&self.installed(series)?.course, lecture_id)?;
        self.check_page(series, lecture_id, Some(step_id))?;
        self.knowing(series, |known| {
            self.propose(known, lecture_id)?;
            let moment = known.moment(lecture_id);
            let opening = teach::opening(&known.history(), &moment);
            let refresher = opening.refresher.as_ref().map(|item| {
                let (waiting, _) = known.cards(lecture_id);
                waiting
                    .into_iter()
                    .find(|c| c.refresher_id == item.refresher_id)
                    .unwrap_or_else(|| known.card(item, RefresherGroup::BeforeNext))
            });
            let mut lines = Vec::new();
            for line in &opening.lines {
                let said = self.tell(known, line, &moment.lesson, lecture_id)?;
                self.keep_line(series, lecture_id, step_id, &said)?;
                lines.push(said);
            }
            if let Some(card) = &refresher {
                let offered = known.refresher(&card.refresher_id)?;
                let lesson = known.step(lecture_id, step_id);
                self.mark(known, offered, RefresherStatus::Offered, lesson)?;
            }
            let fluency = match &opening.fluency {
                Some(line) => {
                    let said = self.tell(known, line, &moment.lesson, lecture_id)?;
                    self.keep_line(series, lecture_id, step_id, &said)?;
                    Some(said)
                }
                None => None,
            };
            Ok(LessonOpening {
                lines,
                refresher,
                fluency,
            })
        })
    }

    pub fn refresher_backlog(&self, series: &str) -> Result<RefresherBacklog> {
        let (next, _) = self.next_lesson(series)?;
        self.knowing(series, |known| {
            self.propose(known, &next)?;
            let (waiting, done_lately) = known.cards(&next);
            Ok(RefresherBacklog {
                next_lecture_id: Some(next.clone()).filter(|n| !n.is_empty()),
                waiting,
                done_lately,
            })
        })
    }

    pub fn refresher_run(&self, series: &str, refresher_id: &str) -> Result<RefresherRun> {
        let (next, _) = self.next_lesson(series)?;
        self.knowing(series, |known| {
            let refresher = known.refresher(refresher_id)?;
            let concept = known
                .concept(&refresher.topic_id)
                .ok_or_else(|| not_found("this topic is not in the course"))?;
            // A run left half way goes on where it was, with the same checks.
            let mut runs = self.local_runs();
            let saved = strs(&runs[refresher_id], "quizzes");
            let mut all = known.questions(concept, &next);
            let resumed: Vec<&PopQuestion> = saved
                .iter()
                .filter_map(|id| all.iter().find(|q| q.quiz_id == *id).copied())
                .collect();
            let (checks, next_check) = if !saved.is_empty() && resumed.len() == saved.len() {
                let at = runs[refresher_id]["next"].as_u64().unwrap_or(0);
                (resumed, at as u32)
            } else {
                all.truncate(RUN_CHECKS);
                (all, 0)
            };
            let ids: Vec<&str> = checks.iter().map(|q| q.quiz_id.as_str()).collect();
            crate::util::set(
                &mut runs,
                refresher_id,
                json!({ "quizzes": ids, "next": next_check }),
            );
            let checks = checks
                .iter()
                .map(|q| question_view(&concept.concept_id, q))
                .collect();
            let bridge_md = concept.summary.clone();
            self.save_runs(&runs)?;
            let item = RefresherItem {
                refresher_id: refresher.refresher_id.clone(),
                topic_id: refresher.topic_id.clone(),
                topic: known.name(&refresher.topic_id),
                minutes: refresher.minutes,
                reason: refresher.reason(),
                due: refresher.due.as_ref().and_then(millis),
                last_used: None,
            };
            let (waiting, _) = known.cards(&next);
            let card = waiting
                .into_iter()
                .find(|c| c.refresher_id == refresher_id)
                .unwrap_or_else(|| known.card(&item, RefresherGroup::NotUsedLately));
            Ok(RefresherRun {
                refresher: card,
                bridge_md,
                checks,
                next_check,
                lecture_id: Some(next.clone()).filter(|n| !n.is_empty()),
            })
        })
    }

    fn local_runs(&self) -> Value {
        self.learner_files()
            .read(RUNS)
            .ok()
            .flatten()
            .and_then(|t| serde_json::from_str(&t).ok())
            .filter(Value::is_object)
            .unwrap_or_else(|| json!({}))
    }

    fn save_runs(&self, runs: &Value) -> Result<()> {
        self.learner_files()
            .write(RUNS, &runs.to_string())
            .map_err(failed)
    }

    pub fn finish_refresher(&self, series: &str, refresher_id: &str) -> Result<Option<BeliefLine>> {
        let (next, _) = self.next_lesson(series)?;
        self.knowing(series, |known| {
            let refresher = known.refresher(refresher_id)?;
            let topic = refresher.topic_id.clone();
            let lesson = known.lesson(&next);
            if refresher.status() != RefresherStatus::Done {
                self.mark(known, refresher, RefresherStatus::Done, lesson.clone())?;
            }
            let mut runs = self.local_runs();
            if let Some(all) = runs.as_object_mut() {
                all.shift_remove(refresher_id);
            }
            self.save_runs(&runs)?;
            self.propose(known, &next)?;
            let moment = known.moment(&next);
            match teach::closing(&known.history(), &moment, &topic) {
                Some(line) => {
                    self.keep_pages(known, std::slice::from_ref(&topic), Some(&line), &lesson);
                    self.tell(known, &line, &lesson, &next).map(Some)
                }
                None => Ok(None),
            }
        })
    }

    pub fn respond_refresher(
        &self,
        series: &str,
        refresher_id: &str,
        lecture_id: Option<&str>,
        choice: RefresherChoice,
    ) -> Result<()> {
        self.knowing(series, |known| {
            let refresher = known.refresher(refresher_id)?;
            // From the backlog it takes no lesson's turn.
            let lesson = known.lesson(lecture_id.unwrap_or_default());
            let status = match choice {
                RefresherChoice::Later => RefresherStatus::Snoozed,
                RefresherChoice::DontSuggest => RefresherStatus::Dismissed,
            };
            self.mark(known, refresher, status, lesson)
        })
    }

    pub fn answer_concept_check(&self, answer: &ConceptCheckAnswer) -> Result<ConceptCheckResult> {
        let (next, _) = self.next_lesson(&answer.series_id)?;
        let series = answer.series_id.as_str();
        let lecture = answer.lecture_id.clone().unwrap_or_else(|| next.clone());
        self.knowing(series, |known| {
            let question = known
                .question(&answer.quiz_id)
                .filter(|q| !q.numeric && (answer.answer_index as usize) < q.choices.len())
                .ok_or_else(|| invalid("no such check"))?
                .clone();
            let topic = known
                .ids
                .get(&answer.concept_id)
                .ok_or_else(|| not_found("unknown concept"))?
                .clone();
            let correct = answer.answer_index as usize == question.answer_index;
            let today = local_day(known.now, known.offset);
            let before = known
                .events
                .iter()
                .filter(|e| {
                    matches!(&e.what, Some(What::Answer(a)) if a.check_id == answer.quiz_id)
                        && event_time(e).map(|at| local_day(at, e.utc_offset_minutes))
                            == Some(today)
                })
                .count();
            let guess = known.history().expected_recall(&topic, known.now);
            let said = answer.confidence.map(confidence_name);
            let event = proto::Answer {
                correct,
                confidence: confidence(said).into(),
                reasoning: String::new(),
                attempt: before as i32 + 1,
                // The bridge a run opens with does not make its checks warm: the core's
                // verdict needs the first answer since the break.
                cued: false,
                check_id: answer.quiz_id.clone(),
                expected_recall: guess,
            };
            let step = answer.step_id.clone().unwrap_or_default();
            let context = known.step(&lecture, &step);
            let id = self.write_event(
                known,
                What::Answer(event),
                context.clone(),
                vec![topic.clone()],
            )?;
            self.propose(known, &next)?;
            let moment = known.moment(&lecture);
            // A run's verdict is said once, as it closes (R30.7).
            let more_checks = answer.refresher_id.is_some();
            let note = teach::after_answer(&known.history(), &moment, &id, false, more_checks);
            let line = match &note.line {
                Some(line) => {
                    let said = self.tell(known, line, &context, &lecture)?;
                    if !step.is_empty() {
                        self.keep_line(series, &lecture, &step, &said)?;
                    }
                    Some(said)
                }
                None => None,
            };
            self.keep_pages(
                known,
                std::slice::from_ref(&topic),
                note.line.as_ref(),
                &context,
            );
            // Never the same check under its own answer: another one on the topic.
            let again = note.ask_again.then(|| known.concept(&topic)).flatten();
            let again = again.and_then(|c| {
                let all = known.questions(c, &lecture);
                let other = all.into_iter().find(|q| q.quiz_id != answer.quiz_id)?;
                Some(question_view(&answer.concept_id, other))
            });
            let bridge = note.show_bridge.then(|| known.bridge(&topic)).flatten();
            if let Some(run) = answer.refresher_id.as_deref() {
                let mut runs = self.local_runs();
                let checks = strs(&runs[run], "quizzes");
                if let Some(at) = checks.iter().position(|q| *q == answer.quiz_id) {
                    runs[run]["next"] = json!(at + 1);
                    self.save_runs(&runs)?;
                }
            }
            Ok(ConceptCheckResult {
                correct,
                correct_index: question.answer_index as u32,
                explanation_md: question.explanation.clone(),
                line,
                bridge_md: bridge,
                next: again,
            })
        })
    }

    pub fn step_plan(&self, series: &str, lecture_id: &str, step_id: &str) -> Result<StepPlan> {
        let installed = self.installed(series)?;
        let lecture = lecture_of(&installed.course, lecture_id)?;
        let segment = segment_of(lecture, step_id)?;
        let data = self.snapshot(series, &installed)?;
        let state = data.state.unwrap_or_default();
        let (next, _) = self.next_lesson(series)?;
        self.knowing(series, |known| {
            self.propose(known, &next)?;
            let moment = known.moment(lecture_id);
            let step_topics = known.topic_ids(&segment.concept_ids);
            // Never a step with a prediction: its gate decides what shows.
            let first = first_check(known.course(), &state, lecture, step_id, &known.answered);
            let plan = teach::step(&known.history(), &moment, &step_topics, first.is_some());
            let check = first.filter(|_| plan.check_first);
            let return_check = plan
                .return_check
                .as_deref()
                .and_then(|t| known.ask_one(t, lecture_id));
            let one_more_check = plan
                .one_more_check
                .as_deref()
                .and_then(|t| known.ask_one(t, lecture_id));
            let before_this = plan.before_this.as_deref().and_then(|t| {
                let concept = known.concept(t)?;
                Some(Bridge {
                    concept_id: concept.concept_id.clone(),
                    title: concept.title.clone(),
                    body_md: known.bridge(t)?,
                })
            });
            if let Some(topic) = plan
                .before_this
                .as_deref()
                .filter(|_| before_this.is_some())
            {
                self.tell_before_this(known, topic, &known.step(lecture_id, step_id))?;
            }
            // A line that offers something is said only with the thing to offer.
            let offered = |line: &&Line| match line.id {
                teach::LineId::S1 => check.is_some(),
                teach::LineId::S3 => one_more_check.is_some(),
                teach::LineId::S4 => return_check.is_some(),
                _ => true,
            };
            let context = known.step(lecture_id, step_id);
            let line = match plan.line.as_ref().filter(offered) {
                Some(line) => {
                    let said = self.tell(known, line, &context, lecture_id)?;
                    self.keep_line(series, lecture_id, step_id, &said)?;
                    Some(said)
                }
                None => None,
            };
            Ok(StepPlan {
                line,
                return_check,
                check_first: check.is_some(),
                check_quiz_id: check,
                one_more_check,
                before_this,
            })
        })
    }

    pub fn before_reveal(
        &self,
        series: &str,
        lecture_id: &str,
        step_id: &str,
        quiz_id: &str,
        confidence_marked: Option<Confidence>,
    ) -> Result<Option<BeliefLine>> {
        let installed = self.installed(series)?;
        let lecture = lecture_of(&installed.course, lecture_id)?;
        segment_of(lecture, step_id)?;
        let concepts = concepts_of(&installed.course, quiz_id);
        let marked = confidence(confidence_marked.map(confidence_name));
        self.knowing(series, |known| {
            let moment = known.moment(lecture_id);
            let topics = known.topic_ids(&concepts);
            match teach::before_reveal(&known.history(), &moment, &topics, marked) {
                Some(line) => {
                    let context = known.step(lecture_id, step_id);
                    let said = self.tell(known, &line, &context, lecture_id)?;
                    self.keep_line(series, lecture_id, step_id, &said)?;
                    Ok(Some(said))
                }
                None => Ok(None),
            }
        })
    }

    pub fn answer_note(
        &self,
        series: &str,
        lecture_id: &str,
        step_id: &str,
        quiz_id: &str,
        tried_first: bool,
    ) -> Result<AnswerNote> {
        lecture_of(&self.installed(series)?.course, lecture_id)?;
        let (next, _) = self.next_lesson(series)?;
        self.knowing(series, |known| {
            let last = known
                .events
                .iter()
                .filter(|e| {
                    matches!(&e.what, Some(What::Answer(a)) if a.check_id == quiz_id)
                        && e.context
                            .as_ref()
                            .is_some_and(|c| c.course_id == series && c.lecture_id == lecture_id)
                })
                .max_by_key(|e| (event_time(e), e.event_id.clone()))
                .map(|e| (e.event_id.clone(), e.topic_ids.clone()));
            let Some((event, topics)) = last else {
                return Ok(AnswerNote {
                    line: None,
                    fold_explanation: false,
                    drop_one_more_check: false,
                    bridge_md: None,
                });
            };
            self.propose(known, &next)?;
            let moment = known.moment(lecture_id);
            let history = known.history();
            let note = teach::after_answer(&history, &moment, &event, tried_first, false);
            let context = known.step(lecture_id, step_id);
            let line = match &note.line {
                Some(line) => {
                    let said = self.tell(known, line, &context, lecture_id)?;
                    self.keep_line(series, lecture_id, step_id, &said)?;
                    Some(said)
                }
                None => None,
            };
            self.keep_pages(known, &topics, note.line.as_ref(), &context);
            let bridge_md = note
                .show_bridge
                .then(|| topics.iter().find_map(|t| known.bridge(t)))
                .flatten();
            Ok(AnswerNote {
                line,
                fold_explanation: note.fold_explanation,
                drop_one_more_check: note.drop_one_more_check,
                bridge_md,
            })
        })
    }

    /// One nudge is recorded for a lesson, when the learner has responded.
    fn nudged(
        &self,
        known: &mut Known,
        lecture: &str,
        kind: proto::NudgeKind,
        text: &str,
        response: NudgeResponse,
    ) -> Result<()> {
        if known.paused {
            return Ok(());
        }
        let lesson = known.lesson(lecture);
        let already = known.events.iter().any(|e| {
            matches!(&e.what, Some(What::Nudge(_)))
                && e.context.as_ref().is_some_and(|c| {
                    c.course_id == lesson.course_id && c.lecture_id == lesson.lecture_id
                })
        });
        if already {
            return Ok(());
        }
        let nudge = proto::Nudge {
            kind: kind.into(),
            text: text.to_string(),
            response: response.into(),
        };
        self.write_event(known, What::Nudge(nudge), lesson, Vec::new())?;
        Ok(())
    }

    /// `lecture_id` is `None` on Today, where the nudge is about the next lesson.
    pub fn answer_nudge(
        &self,
        series: &str,
        lecture_id: Option<&str>,
        kind: NudgeKind,
        reply: NudgeReply,
    ) -> Result<()> {
        let lecture = match lecture_id {
            Some(id) => id.to_string(),
            None => self.next_lesson(series)?.0,
        };
        let kind = match kind {
            NudgeKind::CheckCertainty => proto::NudgeKind::CheckCertainty,
            NudgeKind::Default => proto::NudgeKind::Default,
            NudgeKind::Plan => proto::NudgeKind::Plan,
            NudgeKind::FewerChoices => proto::NudgeKind::FewerChoices,
        };
        let response = match reply {
            NudgeReply::Taken => NudgeResponse::Taken,
            NudgeReply::Declined => NudgeResponse::Declined,
            NudgeReply::Ignored => NudgeResponse::Ignored,
        };
        self.knowing(series, |known| {
            self.nudged(known, &lecture, kind, "", response)
        })
    }

    pub fn fluency_subjects(&self, series: &str) -> Result<Vec<SubjectFluency>> {
        self.knowing(series, |known| {
            let mut areas: BTreeMap<String, String> = BTreeMap::new();
            for concept in &known.course().graph.list {
                if let Some((area, _)) = concept.concept_id.split_once('.') {
                    areas.insert(area.to_string(), known.subject(area));
                }
            }
            let beliefs = known.history().beliefs(known.now);
            Ok(areas
                .into_iter()
                .map(|(area_id, title)| {
                    let found = beliefs.areas.iter().find(|a| a.area_id == area_id);
                    SubjectFluency {
                        declared: found.map_or(FluencyLevel::Unsaid, |a| fluency(a.declared)),
                        shown: found.map_or(FluencyLevel::Unsaid, |a| fluency(a.shown)),
                        area_id,
                        title,
                    }
                })
                .collect())
        })
    }

    fn declare(
        &self,
        known: &mut Known,
        area_id: &str,
        level: Fluency,
        context: Context,
    ) -> Result<()> {
        let declared = proto::Declared {
            area_id: area_id.to_string(),
            level: level.into(),
        };
        self.write_event(known, What::Declared(declared), context, Vec::new())?;
        Ok(())
    }

    /// With a lesson's step, F2 or F3 is also kept in its conversation.
    pub fn declare_fluency(
        &self,
        series: &str,
        area_id: &str,
        level: FluencyLevel,
        lecture_id: Option<&str>,
        step_id: Option<&str>,
    ) -> Result<Option<BeliefLine>> {
        let level = match level {
            FluencyLevel::Unsaid => Fluency::Unspecified,
            FluencyLevel::New => Fluency::New,
            FluencyLevel::Met => Fluency::Some,
            FluencyLevel::Uses => Fluency::Working,
            FluencyLevel::Teaches => Fluency::Fluent,
        };
        if let Some(lecture) = lecture_id {
            lecture_of(&self.installed(series)?.course, lecture)?;
            self.check_page(series, lecture, step_id)?;
        }
        self.knowing(series, |known| {
            let lecture = lecture_id.unwrap_or_default();
            let context = known.lesson(lecture);
            self.declare(known, area_id, level, context)?;
            let Some(id) = teach::fluency_reply(level) else {
                return Ok(None);
            };
            let line = Line {
                id,
                topic_id: None,
                area_id: Some(area_id.to_string()),
                count: None,
                of: None,
                days: None,
                date: None,
                minutes: None,
                declared: None,
            };
            let said = known.words(&line, lecture);
            if let (Some(lecture), Some(step)) = (lecture_id, step_id) {
                self.keep_line(series, lecture, step, &said)?;
            }
            Ok(Some(said))
        })
    }

    pub fn skip_fluency(&self, series: &str, area_id: &str) -> Result<()> {
        self.knowing(series, |known| {
            let context = known.lesson("");
            self.declare(known, area_id, Fluency::Unspecified, context)
        })
    }

    /// `lecture_id` is the lesson the line was said in, which the reply holds for.
    pub fn answer_mismatch(
        &self,
        series: &str,
        area_id: &str,
        lecture_id: Option<&str>,
        reply: MismatchReply,
    ) -> Result<()> {
        let (id, choice) = match reply {
            MismatchReply::KeepWhatISaid => ("M1", "keep"),
            MismatchReply::ChangeIt => ("M1", "change"),
            MismatchReply::SoundsRight => ("M2", "right"),
            MismatchReply::KeepExplaining => ("M2", "keep_explaining"),
        };
        self.knowing(series, |known| {
            let told = proto::Told {
                line_id: id.to_string(),
                area_id: area_id.to_string(),
                choice: choice.to_string(),
            };
            let context = known.lesson(lecture_id.unwrap_or_default());
            self.write_event(known, What::Told(told), context, Vec::new())?;
            Ok(())
        })
    }

    pub fn lost_me_note(
        &self,
        series: &str,
        lecture_id: &str,
        step_id: &str,
    ) -> Result<Option<HelpNote>> {
        let installed = self.installed(series)?;
        segment_of(lecture_of(&installed.course, lecture_id)?, step_id)?;
        self.knowing(series, |known| {
            let moment = known.moment(lecture_id);
            let Some(help) = teach::lost_me(&known.history(), &moment) else {
                return Ok(None);
            };
            let kind = match help.kind.as_str() {
                "stepping_back" => HelpKind::SteppingBack,
                "short_bridge" => HelpKind::ShortBridge,
                "warm_up" => HelpKind::WarmUp,
                "detour" => HelpKind::Detour,
                "another_way" => HelpKind::AnotherWay,
                "hint" => HelpKind::Hint,
                _ => return Ok(None),
            };
            let context = known.step(lecture_id, step_id);
            let line = self.tell(known, &help.line, &context, lecture_id)?;
            Ok(Some(HelpNote { line, kind }))
        })
    }

    pub fn recap_nudge(&self, series: &str, lecture_id: &str) -> Result<Option<BeliefLine>> {
        let installed = self.installed(series)?;
        let lecture = lecture_of(&installed.course, lecture_id)?;
        let page = lecture
            .segments
            .iter()
            .find(|s| s.kind == StepKind::Recap)
            .or(lecture.segments.last())
            .map(|s| s.segment_id.clone());
        self.knowing(series, |known| {
            let moment = known.moment(lecture_id);
            let (Some(line), Some(page)) = (teach::recap(&known.history(), &moment), page) else {
                return Ok(None);
            };
            let context = known.step(lecture_id, &page);
            let said = self.tell(known, &line, &context, lecture_id)?;
            self.keep_line(series, lecture_id, &page, &said)?;
            Ok(Some(said))
        })
    }

    pub fn plan_return(&self, series: &str, lecture_id: &str, when: PlanWhen) -> Result<()> {
        let (text, response) = match when {
            PlanWhen::Tomorrow => ("Tomorrow", NudgeResponse::Taken),
            PlanWhen::InThreeDays => ("In 3 days", NudgeResponse::Taken),
            PlanWhen::NotSure => ("Not sure", NudgeResponse::Declined),
        };
        self.knowing(series, |known| {
            self.nudged(known, lecture_id, proto::NudgeKind::Plan, text, response)
        })
    }

    /// R30.13: all nudges on or off, for this device.
    pub fn suggestions(&self) -> bool {
        self.local_file("settings.json")
            .ok()
            .and_then(|v| v["suggestions"].as_bool())
            .unwrap_or(true)
    }

    pub fn set_suggestions(&self, on: bool) -> Result<()> {
        let _guard = lock(&self.inner);
        let mut v = self
            .local_file("settings.json")
            .unwrap_or_else(|_| json!({}));
        crate::util::set(&mut v, "suggestions", on);
        self.write_local("settings.json", &v)
    }
}

/// The check to try before a step is explained: the first unanswered one of the next
/// step that has checks. Never past a step with a prediction.
fn first_check(
    course: &Course,
    state: &Value,
    lecture: &Lecture,
    step_id: &str,
    answered: &HashSet<String>,
) -> Option<String> {
    let from = lecture
        .segments
        .iter()
        .position(|s| s.segment_id == step_id)?;
    for segment in &lecture.segments[from..] {
        if segment.prediction.is_some() {
            return None;
        }
        let shown = crate::views::step_quizzes(course, state, lecture, segment);
        if !shown.is_empty() {
            let open = shown.iter().find(|q| !answered.contains(&q.quiz_id));
            return open.map(|q| q.quiz_id.clone());
        }
    }
    None
}

/// The checks the course has on record as answered, in any lecture.
fn answered_checks(state: &Value) -> HashSet<String> {
    let lectures = state["lecture_progress"].as_object().into_iter().flatten();
    lectures
        .filter_map(|(_, p)| p["quizzes"].as_object())
        .flatten()
        .filter(|(_, q)| int(q, "attempts") > 0)
        .map(|(id, _)| id.clone())
        .collect()
}

fn concepts_of(course: &Course, quiz_id: &str) -> Vec<String> {
    let check = course.lectures().find_map(|l| l.quiz(quiz_id));
    check.map_or_else(
        || {
            let pop = course.graph.remedial(quiz_id);
            pop.into_iter().map(|(c, _)| c.concept_id.clone()).collect()
        },
        |q| q.concept_ids.clone(),
    )
}
