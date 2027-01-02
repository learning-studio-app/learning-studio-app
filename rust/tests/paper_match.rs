//! Which course ideas a paper's words touch, on the real course: what the looser match adds
//! and, as much, what it leaves alone.

mod common;

use common::course;
use rust_lib_learning_studio::{engine, paper_match};

const ORDINARY: [&str; 30] = [
    "We thank our colleagues for their helpful comments and feedback.",
    "The rest of this paper is organized as follows.",
    "Table 2 lists the shapes of the devices used in the study.",
    "Our results are shown in the context of earlier work.",
    "Adam and Eve appear in the first chapter of the story.",
    "The team met at noon to plan the next sampling of river water.",
    "He gave a single example and then moved on.",
    "This section describes the data we collected over three years.",
    "The state of the art has changed a great deal since then.",
    "All code and data are available from the authors on request.",
    "The experiments were repeated five times with different seeds.",
    "We leave a fuller study of these effects to future work.",
    "Figure 3 shows the architecture of the building.",
    "The committee reached a decision after a long discussion.",
    "Prices rose sharply in the second half of the year.",
    "Each participant filled in a short form before the interview.",
    "The river overflows its banks in most springs.",
    "She is training for a marathon in the autumn.",
    "The policy was revised to reward early registration.",
    "A kernel of truth remains in the old saying.",
    "The library will be closed on public holidays.",
    "Our pipeline of new projects is full for the coming months.",
    "Memory of the event faded within a generation.",
    "The expert witness disagreed with the earlier report.",
    "We rotate the samples by hand every two hours.",
    "The model citizen returned the lost wallet.",
    "In practice the difference between the two is small.",
    "The functions of the committee are set out in its charter.",
    "The curvature of the road made the corner hard to see.",
    "Attention to detail matters more than speed here.",
];

fn before(course: &rust_lib_learning_studio::course::Course, text: &str) -> Vec<String> {
    engine::detect_concepts(course, text)
        .into_iter()
        .map(|h| h.concept_id)
        .collect()
}

#[test]
fn the_looser_match_adds_nothing_to_ordinary_sentences_but_a_name() {
    let course = course();
    for sentence in ORDINARY {
        let old = before(&course, sentence);
        let new = paper_match::concepts_in(&course, sentence);
        println!("{sentence}\n    before {old:?}\n    after  {new:?}");
        // The one it can't tell apart: the optimizer's name is also a person's.
        if sentence.starts_with("Adam and Eve") {
            assert_eq!(new, ["train.adamw"]);
        } else {
            assert_eq!(new, old, "{sentence}");
        }
    }
}

#[test]
fn a_papers_own_wording_finds_its_ideas() {
    let course = course();
    for (sentence, idea) in [
        (
            "All runs use Adam with a peak learning rate.",
            "train.adamw",
        ),
        ("Plain SGD converged more slowly.", "train.adamw"),
        ("We tie the embedding matrices.", "tfm.embeddings"),
        (
            "A data-parallel baseline is used.",
            "dist.data_parallel_fsdp",
        ),
        (
            "Residual connections surround each sub-layer.",
            "tfm.transformer_block",
        ),
        ("The Jacobians are never formed.", "math.jacobian"),
        ("We use multi head attention.", "tfm.self_attention"),
    ] {
        let found = paper_match::concepts_in(&course, sentence);
        println!(
            "{sentence}\n    before {:?}\n    after  {found:?}",
            before(&course, sentence)
        );
        assert!(found.iter().any(|id| id == idea), "{sentence}: {found:?}");
        // What the engine finds stays, first.
        assert!(found.starts_with(&before(&course, sentence)));
    }
}
