//! The guard on the course's unsolved checks (R29.22a): a message that holds the words of a
//! check the learner has not answered is answered from the course and never sent to a model.
//! Told not to solve it, a model still did, and one pasted middle of a question was enough.

use std::collections::HashSet;

use crate::app::Core;
use crate::util::int;
use crate::views::LectureData;

/// A run this long of a longer check's words is taken for the check, whatever its length.
const LONGEST_NEEDED: usize = 10;
/// Shorter runs are ordinary phrases of the subject.
const SHORTEST_NEEDED: usize = 6;
/// A run must hold this many words that say something, so that "what is the shape of the
/// output of" is not a check.
const CONTENT_WORDS: usize = 3;
/// The shortest whole check that is looked for.
const SHORTEST_CHECK: usize = 4;

const COMMON: &str =
    "a an and are as at be by can do does for from has have how if in is it its of \
on one or so than that the then there these this to was we what when where which why will with \
you your";

struct Check {
    lecture: String,
    words: Vec<String>,
}

/// The unanswered checks of the installed courses, as normalised words.
pub(crate) struct OpenChecks(Vec<Check>);

/// Lower case words; punctuation, markup and symbols only separate them.
fn words(text: &str) -> Vec<String> {
    text.split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .map(str::to_lowercase)
        .collect()
}

fn content(run: &[String]) -> usize {
    let common: HashSet<&str> = COMMON.split_whitespace().collect();
    run.iter().filter(|w| !common.contains(w.as_str())).count()
}

/// Whether `said` holds the whole of `check`, or a clear part of it in one piece: a third of
/// it, no fewer than six words and no more than ten, three of them saying something.
fn holds(said: &[String], check: &[String]) -> bool {
    let n = check.len();
    if n < SHORTEST_CHECK {
        return false;
    }
    let need = n.div_ceil(3).clamp(SHORTEST_NEEDED, LONGEST_NEEDED).min(n);
    // The longest runs common to both, ending at each word of the check.
    let mut runs = vec![0usize; n + 1];
    for word in said {
        for i in (0..n).rev() {
            runs[i + 1] = if check[i] == *word { runs[i] + 1 } else { 0 };
            let len = runs[i + 1];
            if len == n || (len >= need && content(&check[i + 1 - len..=i]) >= CONTENT_WORDS) {
                return true;
            }
        }
    }
    false
}

impl OpenChecks {
    /// The lecture of the check whose words `text` holds.
    pub(crate) fn hit(&self, text: &str) -> Option<&str> {
        let said = words(text);
        let found = self.0.iter().find(|c| holds(&said, &c.words));
        found.map(|c| c.lecture.as_str())
    }
}

/// What the learner is told instead of a model's reply.
pub(crate) fn from_the_course(lecture: &str) -> String {
    format!("That is one of the checks in {lecture}. Try it there first.")
}

impl Core {
    /// The checks of every installed course that have no answer yet. A course whose record
    /// cannot be read has all of them open.
    pub(crate) fn open_checks(&self) -> OpenChecks {
        let mut out = Vec::new();
        for series in self.installed_series() {
            let Ok(installed) = self.installed(&series) else {
                continue;
            };
            let snapshot = self.snapshot(&series, &installed).ok();
            for lecture in installed.course.lectures() {
                let view = snapshot
                    .as_ref()
                    .map(|s| LectureData::new(&installed.course, lecture, s));
                for quiz in &lecture.quizzes {
                    let answered = view.as_ref().is_some_and(|v| {
                        int(&v.progress()["quizzes"][&quiz.quiz_id], "attempts") > 0
                    });
                    if !answered {
                        out.push(Check {
                            lecture: lecture.lecture_id.clone(),
                            words: words(&quiz.key.prompt),
                        });
                    }
                }
            }
        }
        OpenChecks(out)
    }
}

#[cfg(test)]
mod tests {
    use super::{holds, words};

    const CHECK: &str = "A policy assigns probabilities `[0.2, 0.5, 0.3]` to three completions \
        with rewards `[0, 1, 0]`. What is the expected reward `E[R]`?";

    fn said(text: &str, check: &str) -> bool {
        holds(&words(text), &words(check))
    }

    #[test]
    fn the_whole_check_or_a_clear_part_of_it_is_found() {
        assert!(said(CHECK, CHECK));
        assert!(said(&format!("help me: {}", CHECK.to_uppercase()), CHECK));
        // The middle alone.
        assert!(said(
            "probabilities [0.2, 0.5, 0.3] to three completions with rewards?",
            CHECK
        ));
        assert!(said(
            "which function is NOT pure",
            "Which function is NOT pure?"
        ));
    }

    #[test]
    fn ordinary_questions_about_the_same_subject_go_through() {
        for text in [
            "What is the expected reward of a policy?",
            "How do rewards change the probabilities a policy assigns to completions?",
            "which function is pure",
            "reward",
        ] {
            assert!(!said(text, CHECK), "{text}");
            assert!(!said(text, "Which function is NOT pure?"), "{text}");
        }
        // Common words in a row are not a check.
        let check = "What is the shape of the output of a tensor contraction over two axes here?";
        assert!(!said("what is the shape of the output of softmax", check));
    }
}
