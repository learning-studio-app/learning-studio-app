//! R32: the learner's own PDFs and pictures, added from a lesson's step.

mod common;

use std::io::{Cursor, Write};

use common::{course, Env, SERIES};
use image::{DynamicImage, ImageFormat, Rgb, RgbImage};
use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::app::Core;
use serde_json::{json, Value};

const PDF: &[u8] = b"%PDF-1.7\nnot a real document, only its first bytes\n";

fn picture(w: u32, h: u32) -> Vec<u8> {
    let image = RgbImage::from_fn(w, h, |x, y| Rgb([x as u8, y as u8, 40]));
    let mut out = Cursor::new(Vec::new());
    DynamicImage::ImageRgb8(image)
        .write_to(&mut out, ImageFormat::Jpeg)
        .unwrap();
    out.into_inner()
}

/// The first step of L01 that has concepts, and another.
fn steps() -> (MaterialStep, MaterialStep) {
    let course = course();
    let lecture = course.lecture("L01").unwrap();
    let mut with = lecture
        .segments
        .iter()
        .filter(|s| !s.concept_ids.is_empty())
        .map(|s| MaterialStep {
            series_id: SERIES.into(),
            lecture_id: "L01".into(),
            step_id: s.segment_id.clone(),
            step_number: None,
        });
    (with.next().unwrap(), with.next().unwrap())
}

fn bytes(bytes: Vec<u8>, name: &str) -> MaterialSource {
    MaterialSource::Bytes {
        bytes,
        name: name.into(),
    }
}

fn add(core: &Core, source: MaterialSource, step: Option<&MaterialStep>) -> (String, bool) {
    match core
        .add_material(source, step.cloned(), None, None, 0)
        .unwrap()
    {
        PaperAddEvent::Done {
            paper_id,
            already_saved,
            ..
        } => (paper_id, already_saved),
        other => panic!("{other:?}"),
    }
}

fn refused(core: &Core, source: MaterialSource) -> PaperProblemKind {
    match core.add_material(source, None, None, None, 0).unwrap() {
        PaperAddEvent::Failed { problem } => problem.kind,
        other => panic!("{other:?}"),
    }
}

fn record(env: &Env, id: &str) -> Value {
    let path = env.path(&format!("learner_repo/papers/{id}/paper.json"));
    serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap()
}

fn file(env: &Env, name: &str, bytes: &[u8]) -> String {
    let path = env.dir.path().join(name);
    std::fs::write(&path, bytes).unwrap();
    path.to_string_lossy().into_owned()
}

fn rect(left: f64, top: f64, width: f64, height: f64) -> PageRect {
    PageRect {
        left,
        top,
        width,
        height,
    }
}

fn of_step(core: &Core, step: &MaterialStep) -> Vec<MaterialItem> {
    core.material(SERIES, "L01", Some(&step.step_id)).unwrap()
}

#[test]
fn a_pdf_is_added_to_a_step_and_listed_there() {
    let (env, core) = Env::installed();
    let (first, second) = steps();
    let path = file(&env, "My reading notes.pdf", PDF);
    let (id, already) = add(&core, MaterialSource::Path { path }, Some(&first));
    assert!(!already);

    let saved = record(&env, &id);
    assert_eq!(saved["kind"], "pdf");
    assert_eq!(saved["bytes"], PDF.len());
    assert_eq!(saved["sha256"], saved["pdf_sha256"]);
    assert_eq!(
        saved["steps"],
        json!([{"course_id": SERIES, "lecture_id": "L01", "step_id": first.step_id}])
    );

    // The same file again is attached, not added twice.
    let (same, already) = add(&core, bytes(PDF.to_vec(), "copy.pdf"), Some(&second));
    assert_eq!((same, already), (id.clone(), true));
    assert_eq!(core.papers().unwrap().len(), 1);

    let listed = of_step(&core, &first);
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0].paper.title, "My reading notes");
    assert!(listed[0].paper.yours && listed[0].paper.has_file);
    assert!(listed[0].steps.iter().all(|s| s.step_number.is_some()));
    assert_eq!(core.material(SERIES, "L01", None).unwrap().len(), 1);

    core.unlink_material(&id, &first).unwrap();
    assert!(of_step(&core, &first).is_empty());
    assert_eq!(of_step(&core, &second).len(), 1);
    assert_eq!(core.paper(&id).unwrap().steps.len(), 1);
    let mut unknown = first.clone();
    unknown.step_id = "L01.S999".into();
    assert!(core.link_material(&id, &unknown).is_err());

    core.save_paper_position(&id, 1, 7, None).unwrap();
    assert_eq!(record(&env, &id)["pages"], 7);
}

#[test]
fn a_record_from_before_is_a_pdf_on_no_step() {
    let (env, core) = Env::installed();
    let path = env.path("learner_repo/papers/paper-old-1/paper.json");
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(
        &path,
        json!({"paper_id": "paper-old-1", "title": "Old"}).to_string(),
    )
    .unwrap();
    let view = core.paper("paper-old-1").unwrap();
    assert_eq!(view.summary.kind, MaterialKind::Pdf);
    assert!(view.steps.is_empty() && view.image_path.is_none());
}

#[test]
fn a_picture_is_kept_marked_turned_and_deleted_with_everything() {
    let (env, core) = Env::installed();
    let (first, _) = steps();
    let original = picture(2_400, 1_200);
    let (id, _) = add(&core, bytes(original.clone(), "IMG_0042.jpg"), Some(&first));
    let view = core.paper(&id).unwrap();
    assert_eq!(view.summary.kind, MaterialKind::Image);
    assert_eq!(view.summary.title, "Photo");
    assert!(!view.summary.has_pdf && view.summary.has_file && view.pdf_path.is_none());
    let kept = std::fs::read(view.image_path.unwrap()).unwrap();
    let image = image::load_from_memory(&kept).unwrap();
    assert_eq!((image.width(), image.height()), (2_000, 1_000));
    let saved = record(&env, &id);
    assert_eq!(
        (&saved["kind"], &saved["pages"]),
        (&json!("image"), &json!(1))
    );
    assert_eq!(saved["bytes"], kept.len());
    assert_ne!(saved["sha256"], saved["source_sha256"]);

    // Two marks: one pinned and noted, one only noted.
    let mark = rect(0.1, 0.2, 0.3, 0.1);
    core.pin_passage(&id, 1, "", std::slice::from_ref(&mark))
        .unwrap();
    let note = |area: PageRect, body: &str| {
        core.save_paper_note(&id, None, "", body, 1, None, None, Some(area))
            .unwrap()
    };
    assert_eq!(note(mark, "on the pin").area, Some(mark));
    note(rect(0.5, 0.5, 0.2, 0.2), "another");
    assert_eq!(of_step(&core, &first)[0].marks, 2);

    // A marked picture can't be cropped. A turn is a number: file and marks stay put.
    assert!(core
        .edit_picture(&id, Some(rect(0.0, 0.0, 0.5, 0.5)), None)
        .is_err());
    let view = core.edit_picture(&id, None, Some(1)).unwrap();
    assert_eq!(view.summary.turns, 1);
    assert_eq!(view.pins[0].rects[0], mark);
    assert_eq!(
        std::fs::read(view.image_path.clone().unwrap()).unwrap(),
        kept
    );
    let turned = record(&env, &id);
    assert_eq!(
        (&turned["turns"], &turned["sha256"]),
        (&json!(1), &saved["sha256"])
    );
    // The same number again writes nothing.
    env.advance(1_000);
    core.edit_picture(&id, None, Some(1)).unwrap();
    assert_eq!(record(&env, &id), turned);
    let areas: Vec<PageRect> = core
        .paper_notes(&id)
        .unwrap()
        .into_iter()
        .filter_map(|n| n.area)
        .collect();
    assert!(areas.contains(&mark));
    assert_eq!(of_step(&core, &first)[0].marks, 2);
    let image = image::open(view.image_path.unwrap()).unwrap();
    assert_eq!((image.width(), image.height()), (2_000, 1_000));

    // Gone from this device: the same file only, and still shown turned.
    core.remove_paper_pdf(&id).unwrap();
    assert!(!core.paper(&id).unwrap().summary.has_file);
    let attach = |path: String| {
        let mut events = Vec::new();
        let input = PaperInput::Attach {
            paper_id: id.clone(),
            path,
        };
        core.add_paper("add-1", input, &mut |e| events.push(e))
            .unwrap();
        events.pop().unwrap()
    };
    match attach(file(&env, "other.jpg", &picture(30, 30))) {
        PaperAddEvent::Failed { problem } => {
            assert_eq!(problem.kind, PaperProblemKind::DifferentFile);
        }
        other => panic!("{other:?}"),
    }
    let done = attach(file(&env, "again.jpg", &original));
    assert!(matches!(done, PaperAddEvent::Done { .. }), "{done:?}");
    let back = image::open(core.paper(&id).unwrap().image_path.unwrap()).unwrap();
    assert_eq!((back.width(), back.height()), (2_000, 1_000));
    assert_eq!(core.paper(&id).unwrap().summary.turns, 1);

    let kept = core.paper(&id).unwrap().image_path.unwrap();
    core.delete_material(&id).unwrap();
    assert!(!std::path::Path::new(&kept).exists());
    assert!(core.paper(&id).is_err());
    assert!(core.paper_notes(&id).unwrap().is_empty());
    let anchors = env.path(&format!("learner_repo/anchors/{id}.jsonl"));
    let left = std::fs::read_to_string(anchors).unwrap_or_default();
    assert!(
        !left.contains("on the pin") && !left.contains("\"areas\""),
        "{left}"
    );
}

#[test]
fn slides_and_other_files_are_refused_and_limits_hold() {
    let (env, core) = Env::installed();
    let slides = PaperProblemKind::Slides;
    assert_eq!(refused(&core, bytes(PDF.to_vec(), "deck.PPTX")), slides);
    let keynote = env.dir.path().join("talk.key");
    std::fs::create_dir(&keynote).unwrap();
    let path = keynote.to_string_lossy().into_owned();
    assert_eq!(refused(&core, MaterialSource::Path { path }), slides);
    // A presentation with no telling name.
    let mut zip = zip::ZipWriter::new(Cursor::new(Vec::new()));
    zip.start_file(
        "ppt/presentation.xml",
        zip::write::SimpleFileOptions::default(),
    )
    .unwrap();
    zip.write_all(b"<p/>").unwrap();
    let deck = zip.finish().unwrap().into_inner();
    assert_eq!(refused(&core, bytes(deck.clone(), "download")), slides);
    let path = file(&env, "download", &deck);
    assert_eq!(refused(&core, MaterialSource::Path { path }), slides);

    let other = PaperProblemKind::NotMaterial;
    assert_eq!(
        refused(&core, bytes(b"plain words".to_vec(), "a.txt")),
        other
    );
    assert_eq!(
        refused(&core, bytes(b"\xff\xd8\xff broken".to_vec(), "a.jpg")),
        PaperProblemKind::BadPicture
    );
    // Too large is said from the size alone.
    let huge = env.dir.path().join("huge.jpg");
    std::fs::File::create(&huge)
        .unwrap()
        .set_len(101 * 1024 * 1024)
        .unwrap();
    let path = huge.to_string_lossy().into_owned();
    assert_eq!(
        refused(&core, MaterialSource::Path { path }),
        PaperProblemKind::TooLarge
    );
    assert!(core.papers().unwrap().is_empty());
}

#[test]
fn a_title_comes_from_the_pdf_when_it_is_one() {
    let (env, core) = Env::installed();
    let add_titled = |name: &str, body: &[u8], title: &str| {
        let source = bytes(body.to_vec(), name);
        match core
            .add_material(source, None, Some(title), None, 0)
            .unwrap()
        {
            PaperAddEvent::Done { paper_id, .. } => paper_id,
            other => panic!("{other:?}"),
        }
    };
    let title = |id: &str| core.paper(id).unwrap().summary.title;
    let good = add_titled("scan01.pdf", PDF, "Attention and its uses");
    assert_eq!(title(&good), "Attention and its uses");
    assert!(!core.offer_paper_title(&good, "Something else").unwrap());

    let poor = add_titled(
        "week 3.pdf",
        b"%PDF-1.7\nsecond",
        "Microsoft Word - draft.docx",
    );
    assert_eq!(title(&poor), "week 3");
    for junk in ["untitled", "paper_final_v2", "a.tex", "  "] {
        assert!(!core.offer_paper_title(&poor, junk).unwrap(), "{junk}");
    }
    assert!(core.offer_paper_title(&poor, "Gradients by hand").unwrap());
    assert_eq!(title(&poor), "Gradients by hand");

    core.rename_paper(&poor, "  Mine  ").unwrap();
    assert_eq!(title(&poor), "Mine");
    assert!(!core.offer_paper_title(&poor, "Gradients by hand").unwrap());
    assert!(core.rename_paper(&poor, " \n ").is_err());
    assert!(record(&env, &poor).get("title_from").is_none());
}

#[test]
fn a_mark_keeps_its_number_for_life() {
    let (env, core) = Env::installed();
    let (id, _) = add(&core, bytes(picture(1_200, 800), "a.jpg"), None);
    assert!(core.paper_marks(&id).unwrap().is_empty());
    let low = rect(0.6, 0.7, 0.2, 0.1);
    let high = rect(0.1, 0.1, 0.2, 0.1);
    let pin = |area: PageRect| {
        env.advance(1_000);
        core.pin_passage(&id, 1, "", std::slice::from_ref(&area))
            .unwrap();
    };
    let numbers = || {
        core.paper_marks(&id)
            .unwrap()
            .into_iter()
            .map(|m| (m.number, m.pin_id.is_some(), m.note_id.is_some()))
            .collect::<Vec<_>>()
    };
    // Made low on the picture first, then high: numbered as made, not as they lie.
    pin(low);
    env.advance(1_000);
    core.save_paper_note(&id, None, "", "note", 1, None, None, Some(high))
        .unwrap();
    let first = core.paper_marks(&id).unwrap();
    assert_eq!(numbers(), [(1, true, false), (2, false, true)]);
    assert!((first[0].rect.left - 0.6).abs() < 1e-9);

    // A turn moves no stored rectangle and renumbers nothing.
    let before = record(&env, &id)["updated_at"].clone();
    for turns in [1, 2, 1] {
        core.edit_picture(&id, None, Some(turns)).unwrap();
        assert_eq!(numbers(), [(1, true, false), (2, false, true)]);
    }
    assert_ne!(record(&env, &id)["updated_at"], before);

    // A note on a pinned region is that mark, and keeps the number when the pin goes.
    let low_now = core.paper_marks(&id).unwrap()[0].rect;
    env.advance(1_000);
    core.save_paper_note(&id, None, "", "on the pin", 1, None, None, Some(low_now))
        .unwrap();
    assert_eq!(numbers(), [(1, true, true), (2, false, true)]);
    let pin_id = core.paper_marks(&id).unwrap()[0].pin_id.clone().unwrap();
    core.remove_pin(&id, &pin_id).unwrap();
    assert_eq!(numbers(), [(1, false, true), (2, false, true)]);

    // A removed mark's number is not used again.
    let note = core.paper_marks(&id).unwrap()[1].note_id.clone().unwrap();
    core.delete_paper_note(&id, &note).unwrap();
    assert_eq!(numbers(), [(1, false, true)]);
    pin(rect(0.4, 0.4, 0.1, 0.1));
    assert_eq!(numbers(), [(1, false, true), (3, true, false)]);

    // Reading them again writes nothing.
    let saved = record(&env, &id);
    core.paper_marks(&id).unwrap();
    assert_eq!(record(&env, &id), saved);

    // A PDF has none.
    let (pdf, _) = add(&core, bytes(PDF.to_vec(), "a.pdf"), None);
    assert!(core.paper_marks(&pdf).unwrap().is_empty());
}

#[test]
fn a_photo_says_it_is_not_read_when_asked_what_is_needed_first() {
    let (_env, core) = Env::installed();
    let (first, _) = steps();
    let (id, _) = add(&core, bytes(picture(100, 100), "a.jpg"), Some(&first));
    core.paper_needs(&id, None, None).unwrap();
    let said = core.paper_thread(&id, None).unwrap().messages;
    let reply = &said.last().unwrap().text_md;
    assert!(reply.starts_with("I can't read the picture."), "{reply}");
    assert!(reply.contains("ype what it says"), "{reply}");
}

#[test]
fn calls_that_overlap_leave_one_turn_and_marks_that_fit_the_file() {
    let (env, core) = Env::installed();
    let (id, _) = add(&core, bytes(picture(1_200, 800), "a.jpg"), None);
    let file = core.paper(&id).unwrap().image_path.unwrap();
    let pixels = std::fs::read(&file).unwrap();
    let mark = rect(0.1, 0.2, 0.3, 0.1);
    std::thread::scope(|scope| {
        for n in 0..8 {
            let (core, id, mark) = (&core, &id, &mark);
            scope.spawn(move || core.edit_picture(id, None, Some(n)).unwrap());
            scope.spawn(move || {
                core.pin_passage(id, 1, "", std::slice::from_ref(mark))
                    .unwrap()
            });
            scope.spawn(move || core.paper_marks(id).unwrap());
        }
    });
    let view = core.paper(&id).unwrap();
    assert!(view.summary.turns < 4);
    assert_eq!(record(&env, &id)["turns"], view.summary.turns);
    assert_eq!(view.pins.len(), 8, "no change to the record was lost");
    assert!(view.pins.iter().all(|pin| pin.rects == [mark]));
    assert_eq!(std::fs::read(&file).unwrap(), pixels);

    // Whatever order they run in, calls for one number end at it.
    std::thread::scope(|scope| {
        for _ in 0..4 {
            scope.spawn(|| core.edit_picture(&id, None, Some(3)).unwrap());
        }
    });
    assert_eq!(core.paper(&id).unwrap().summary.turns, 3);
}

#[test]
fn a_crop_and_a_turn_chosen_together_are_of_what_was_seen() {
    let (env, core) = Env::installed();
    // Turned once, the 1,200 by 800 picture is seen as 800 by 1,200.
    let source = file(&env, "b.jpg", &picture(1_200, 800));
    let source = MaterialSource::Path { path: source };
    let crop = rect(0.0, 0.0, 1.0, 0.25);
    let added = core
        .add_material(source, None, None, Some(crop), 1)
        .unwrap();
    let PaperAddEvent::Done { paper_id: id, .. } = added else {
        panic!("{added:?}");
    };
    let size = || {
        let path = core.paper(&id).unwrap().image_path.unwrap();
        let kept = image::open(path).unwrap();
        (kept.width(), kept.height())
    };
    // The top quarter of what was seen is a quarter of the file's own width.
    assert_eq!(size(), (300, 800));
    assert_eq!(core.paper(&id).unwrap().summary.turns, 1);
    assert_eq!(
        record(&env, &id)["crop"],
        json!({"left": 0.0, "top": 0.0, "width": 0.25, "height": 1.0})
    );

    // Cropped and turned in one call: the crop is of the picture at the new number.
    core.edit_picture(&id, Some(rect(0.0, 0.0, 1.0, 0.5)), Some(2))
        .unwrap();
    assert_eq!(size(), (300, 400));
    assert_eq!(core.paper(&id).unwrap().summary.turns, 2);
}

/// Records written by an earlier build of this change, or by hand.
#[test]
fn a_record_with_an_odd_turn_still_opens() {
    let (env, core) = Env::installed();
    let (id, _) = add(&core, bytes(picture(120, 80), "a.jpg"), None);
    let path = env.path(&format!("learner_repo/papers/{id}/paper.json"));
    for (odd, shown) in [
        (json!(7), 3),
        (json!(-1), 0),
        (json!("1"), 0),
        (json!(1.5), 0),
    ] {
        let mut saved = record(&env, &id);
        saved["turns"] = odd;
        std::fs::write(&path, saved.to_string()).unwrap();
        assert_eq!(core.paper(&id).unwrap().summary.turns, shown);
    }
}
