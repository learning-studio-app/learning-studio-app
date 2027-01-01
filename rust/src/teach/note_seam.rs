//! Where the other features meet the notes: the only calls into `notebook.rs` besides the
//! app's own note calls. To keep notes in the older files instead, these two change.

use crate::api::types::NoteView;
use crate::app::Core;
use crate::error::Result;

/// A note, the course it is in (empty for none) and the topics it is tied to.
pub(crate) struct CourseNote {
    pub view: NoteView,
    pub series: String,
    pub topic_ids: Vec<String>,
}

impl Core {
    /// Makes the notes readable by the core's learner context.
    pub(crate) fn ready_notes(&self, series: &str) -> Result<()> {
        self.copy_notes(series)
    }

    pub(crate) fn course_notes(&self, series: &str) -> Result<Vec<CourseNote>> {
        let all = self.notebook(series)?.into_iter();
        Ok(all
            .map(|n| CourseNote {
                view: n.view,
                series: n.series,
                topic_ids: n.topic_ids,
            })
            .collect())
    }
}
