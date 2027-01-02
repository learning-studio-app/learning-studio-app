//! R29: paper records, fetching, and what a course says about a paper.

mod common;

use std::collections::HashMap;
use std::fs;
use std::io::{Cursor, Read};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use common::*;
use rust_lib_learning_studio::api::types::*;
use rust_lib_learning_studio::app::Core;
use rust_lib_learning_studio::paper_source::{self, problem, PaperSource, Reply};
use rust_lib_learning_studio::sources::Seams;
use rust_lib_learning_studio::util::uuid_v4;
use serde_json::{json, Value};

const PDF: &[u8] = b"%PDF-1.7\nnot a real document, only its first bytes\n";
const LINK: &str = "https://example.org/files/marbles.pdf";

#[derive(Clone)]
enum Answer {
    Body(&'static str, Vec<u8>),
    Redirect(String),
    Status(u16),
    /// Declares this length and sends nothing.
    Declares(u64),
    /// Never stops sending.
    Endless,
    /// Says nothing for this long.
    Silent(Duration),
}

#[derive(Default)]
struct Web {
    pages: Mutex<HashMap<String, Answer>>,
    asked: Mutex<Vec<String>>,
}

impl Web {
    fn put(&self, url: &str, answer: Answer) {
        self.pages.lock().unwrap().insert(url.into(), answer);
    }
    fn pdf(&self, url: &str) {
        self.put(url, Answer::Body("application/pdf", PDF.to_vec()));
    }
    fn asked(&self) -> Vec<String> {
        self.asked.lock().unwrap().clone()
    }
}

struct Endless;

impl Read for Endless {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        buf.fill(b'x');
        Ok(buf.len())
    }
}

struct Fake(Arc<Web>);

impl PaperSource for Fake {
    fn get(&self, url: &str, _timeout: Duration) -> Result<Reply, PaperProblem> {
        self.0.asked.lock().unwrap().push(url.to_string());
        let answer = self.0.pages.lock().unwrap().get(url).cloned();
        let mut reply = Reply {
            status: 200,
            location: None,
            content_type: None,
            length: None,
            body: Box::new(Cursor::new(Vec::new())),
        };
        match answer {
            None => return Err(problem(PaperProblemKind::Offline)),
            Some(Answer::Body(kind, bytes)) => {
                reply.content_type = Some(kind.into());
                reply.length = Some(bytes.len() as u64);
                reply.body = Box::new(Cursor::new(bytes));
            }
            Some(Answer::Redirect(to)) => {
                reply.status = 302;
                reply.location = Some(to);
            }
            Some(Answer::Status(status)) => reply.status = status,
            Some(Answer::Declares(length)) => reply.length = Some(length),
            Some(Answer::Endless) => reply.body = Box::new(Endless),
            Some(Answer::Silent(time)) => {
                std::thread::sleep(time);
                return Err(problem(PaperProblemKind::TimedOut));
            }
        }
        Ok(reply)
    }
}

fn with_web(env: &Env) -> (Core, Arc<Web>) {
    let web = Arc::new(Web::default());
    let config = env.config();
    let mut seams = Seams::today(&config).unwrap();
    seams.papers = Arc::new(Fake(web.clone()));
    let clock = env.clock.clone();
    let core = Core::with_seams(
        config,
        seams,
        Box::new(move || clock.load(std::sync::atomic::Ordering::SeqCst)),
        Box::new(uuid_v4),
    )
    .unwrap();
    (core, web)
}

fn add(core: &Core, input: PaperInput) -> Vec<PaperAddEvent> {
    let mut events = Vec::new();
    core.add_paper("add", input, &mut |e| events.push(e))
        .unwrap();
    events
}

fn link(core: &Core, text: &str) -> PaperAddEvent {
    add(core, PaperInput::Link { text: text.into() })
        .pop()
        .unwrap()
}

fn done(event: PaperAddEvent) -> (String, bool, Option<PaperProblemKind>) {
    match event {
        PaperAddEvent::Done {
            paper_id,
            already_saved,
            pdf_problem,
        } => (paper_id, already_saved, pdf_problem.map(|p| p.kind)),
        other => panic!("{other:?}"),
    }
}

fn failed(event: PaperAddEvent) -> PaperProblem {
    match event {
        PaperAddEvent::Failed { problem } => problem,
        other => panic!("{other:?}"),
    }
}

fn record_path(env: &Env, id: &str) -> PathBuf {
    env.path(&format!("learner_repo/papers/{id}/paper.json"))
}

fn record(env: &Env, id: &str) -> Value {
    json_of(record_path(env, id))
}

fn file_in(env: &Env, name: &str, bytes: &[u8]) -> String {
    let path = env.path(name);
    fs::write(&path, bytes).unwrap();
    path.to_string_lossy().into_owned()
}

#[test]
fn a_linked_pdf_is_saved_as_a_record_and_a_file() {
    let env = Env::new();
    let (core, web) = with_web(&env);
    web.put(LINK, Answer::Redirect("/moved/marbles.pdf".into()));
    web.pdf("https://example.org/moved/marbles.pdf");

    let (id, already, trouble) = done(link(&core, LINK));
    assert_eq!((already, trouble), (false, None));
    let text = fs::read_to_string(record_path(&env, &id)).unwrap();
    assert!(text.starts_with("{\n  \"paper_id\": ") && text.ends_with("}\n"));
    let saved = record(&env, &id);
    assert_eq!(saved["pdf_url"], LINK);
    assert_eq!(saved["source_url"], Value::Null);
    assert_eq!(saved["pdf_bytes"], PDF.len());
    assert_eq!(saved["pdf_sha256"].as_str().unwrap().len(), 64);
    assert_eq!(
        fs::read(env.path(&format!("local/papers/{id}.pdf"))).unwrap(),
        PDF
    );
    let view = core.paper(&id).unwrap();
    assert_eq!(view.summary.title, "marbles");
    assert!(view.pdf_path.unwrap().ends_with(&format!("{id}.pdf")));

    // Asking again neither fetches nor writes.
    let before = web.asked().len();
    assert!(done(link(&core, LINK)).1);
    assert_eq!(web.asked().len(), before);
}

#[test]
fn addresses_that_are_not_public_are_never_asked_for() {
    let env = Env::new();
    let (core, web) = with_web(&env);
    for text in [
        "http://example.org/a.pdf",
        "https://localhost/a.pdf",
        "https://127.0.0.1/a.pdf",
        "https://192.168.1.4/a.pdf",
        "https://[::1]/a.pdf",
        "https://printer.local/a.pdf",
        "https://example.org:8443/a.pdf",
        "https://me:pw@example.org/a.pdf",
    ] {
        assert_eq!(
            failed(link(&core, text)).kind,
            PaperProblemKind::NotPublic,
            "{text}"
        );
    }
    assert_eq!(
        failed(link(&core, "marbles")).kind,
        PaperProblemKind::NotAnAddress
    );
    assert!(web.asked().is_empty());
    assert!(core.papers().unwrap().is_empty());
}

#[test]
fn every_redirect_is_checked_and_only_three_are_followed() {
    let env = Env::new();
    let (core, web) = with_web(&env);
    for target in [
        "http://example.org/b.pdf",
        "https://10.0.0.1/b.pdf",
        "//localhost/b.pdf",
        "https://example.org:81/b.pdf",
    ] {
        web.put(LINK, Answer::Redirect(target.into()));
        assert_eq!(
            failed(link(&core, LINK)).kind,
            PaperProblemKind::NotPublic,
            "{target}"
        );
    }
    assert!(web.asked().iter().all(|url| url == LINK));

    let hop = |n: u32| format!("https://example.org/hop{n}.pdf");
    web.put(LINK, Answer::Redirect(hop(1)));
    web.put(&hop(1), Answer::Redirect(hop(2)));
    web.put(&hop(2), Answer::Redirect(hop(3)));
    web.put(&hop(3), Answer::Redirect(hop(4)));
    web.pdf(&hop(4));
    let (id, _, trouble) = done(link(&core, LINK));
    assert_eq!(trouble, Some(PaperProblemKind::TooManyRedirects));
    assert!(!web.asked().contains(&hop(4)));
    assert!(!core.paper(&id).unwrap().summary.has_pdf);
}

#[test]
fn what_is_not_a_pdf_or_is_too_large_is_not_kept() {
    let env = Env::new();
    let (core, web) = with_web(&env);

    web.put(LINK, Answer::Declares(50 * 1024 * 1024 + 1));
    let problem = failed(link(&core, LINK));
    assert_eq!(problem.kind, PaperProblemKind::TooLarge);
    assert_eq!(problem.bytes, Some(50 * 1024 * 1024 + 1));
    web.put(LINK, Answer::Endless);
    assert_eq!(failed(link(&core, LINK)).kind, PaperProblemKind::TooLarge);
    web.put(LINK, Answer::Body("application/pdf", b"GIF89a".to_vec()));
    assert_eq!(failed(link(&core, LINK)).kind, PaperProblemKind::NotPdf);
    assert!(core.papers().unwrap().is_empty());

    // A web page or a refusal keeps the link, so the PDF can be attached later.
    web.put(
        LINK,
        Answer::Body("text/html", b"<html>sign in</html>".to_vec()),
    );
    let (id, _, trouble) = done(link(&core, LINK));
    assert_eq!(trouble, Some(PaperProblemKind::WebPage));
    web.put(LINK, Answer::Status(403));
    assert_eq!(done(link(&core, LINK)).2, Some(PaperProblemKind::Refused));
    assert!(!env.path(&format!("local/papers/{id}.pdf")).exists());

    web.pdf(LINK);
    done(
        add(
            &core,
            PaperInput::Download {
                paper_id: id.clone(),
            },
        )
        .pop()
        .unwrap(),
    );
    assert!(core.paper(&id).unwrap().summary.has_pdf);
}

#[test]
fn a_silent_server_can_be_given_up_on() {
    let env = Env::new();
    let (core, web) = with_web(&env);
    web.put(LINK, Answer::Silent(Duration::from_secs(20)));
    let core = Arc::new(core);
    let other = core.clone();
    let cancel = std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(300));
        other.cancel_paper_add("add");
    });
    let started = Instant::now();
    assert_eq!(failed(link(&core, LINK)).kind, PaperProblemKind::Cancelled);
    assert!(started.elapsed() < Duration::from_secs(5));
    cancel.join().unwrap();
    assert!(core.papers().unwrap().is_empty());

    let source: Arc<dyn PaperSource> = Arc::new(Fake(web));
    let started = Instant::now();
    let timed_out = paper_source::fetch(
        &source,
        LINK,
        100,
        Duration::from_millis(200),
        &AtomicBool::new(false),
        &mut |_, _| {},
    );
    assert_eq!(
        timed_out.err().map(|p| p.kind),
        Some(PaperProblemKind::TimedOut)
    );
    assert!(started.elapsed() < Duration::from_secs(5));
}

const ATOM: &str = r#"<feed><entry><id>http://arxiv.org/abs/2106.09685v2</id>
<published>2021-06-17T00:00:00Z</published><title>Small  Changes &amp; Large Models</title>
<summary>One paragraph.</summary><author><name>A. Writer</name></author></entry></feed>"#;
const API: &str = "https://export.arxiv.org/api/query?id_list=2106.09685";
const ARXIV_PDF: &str = "https://arxiv.org/pdf/2106.09685.pdf";

#[test]
fn an_arxiv_id_takes_its_details_from_arxiv() {
    let env = Env::new();
    let (core, web) = with_web(&env);
    assert_eq!(
        failed(link(&core, "2106.09685")).kind,
        PaperProblemKind::Offline
    );
    assert!(core.papers().unwrap().is_empty());

    web.put(
        API,
        Answer::Body("application/atom+xml", b"<feed></feed>".to_vec()),
    );
    assert_eq!(
        failed(link(&core, "2106.09685")).kind,
        PaperProblemKind::NoSuchArxivId
    );

    web.put(API, Answer::Body("application/atom+xml", ATOM.into()));
    web.put(ARXIV_PDF, Answer::Status(500));
    let events = add(
        &core,
        PaperInput::Link {
            text: "https://arxiv.org/abs/2106.09685".into(),
        },
    );
    assert!(matches!(events[0], PaperAddEvent::Details));
    let (id, _, trouble) = done(events.last().unwrap().clone());
    assert_eq!(
        (id.as_str(), trouble),
        ("arxiv-2106.09685", Some(PaperProblemKind::Refused))
    );
    let view = core.paper(&id).unwrap();
    assert_eq!(view.summary.title, "Small Changes & Large Models");
    assert_eq!(view.summary.authors, ["A. Writer"]);
    assert_eq!(view.summary.year, Some(2021));
    assert_eq!(view.abstract_md, "One paragraph.");
    assert_eq!(
        view.source_url.as_deref(),
        Some("https://arxiv.org/abs/2106.09685")
    );
}

#[test]
fn a_chosen_file_is_copied_once_and_can_be_removed() {
    let env = Env::new();
    let (core, _) = with_web(&env);
    let path = file_in(&env, "Marble notes.pdf", PDF);
    let (id, already, _) = done(
        add(&core, PaperInput::File { path: path.clone() })
            .pop()
            .unwrap(),
    );
    assert!(!already);
    assert!(
        done(
            add(&core, PaperInput::File { path: path.clone() })
                .pop()
                .unwrap()
        )
        .1
    );
    // A copy, not a reference.
    fs::remove_file(&path).unwrap();
    assert!(core.paper(&id).unwrap().pdf_path.is_some());

    core.remove_paper_pdf(&id).unwrap();
    assert!(core.paper(&id).unwrap().pdf_path.is_none());
    assert_eq!(record(&env, &id)["pdf_sha256"], Value::Null);

    let not_pdf = file_in(&env, "page.pdf", b"<html>");
    let attach = |path: &str| PaperInput::Attach {
        paper_id: id.clone(),
        path: path.into(),
    };
    assert_eq!(
        failed(add(&core, attach(&not_pdf)).pop().unwrap()).kind,
        PaperProblemKind::NotPdf
    );
    let again = file_in(&env, "again.pdf", PDF);
    done(add(&core, attach(&again)).pop().unwrap());
    assert!(core.paper(&id).unwrap().pdf_path.is_some());

    let huge = fs::File::create(env.path("huge.pdf")).unwrap();
    huge.set_len(100 * 1024 * 1024 + 1).unwrap();
    let path = env.path("huge.pdf").to_string_lossy().into_owned();
    assert_eq!(
        failed(add(&core, PaperInput::File { path }).pop().unwrap()).kind,
        PaperProblemKind::TooLarge
    );

    core.delete_paper(&id).unwrap();
    assert!(core.papers().unwrap().is_empty());
    assert!(!env.path(&format!("local/papers/{id}.pdf")).exists());
    assert!(!record_path(&env, &id).parent().unwrap().exists());
}

fn a_paper(env: &Env, core: &Core) -> String {
    let path = file_in(env, "marbles.pdf", PDF);
    done(add(core, PaperInput::File { path }).pop().unwrap()).0
}

fn rect() -> PageRect {
    PageRect {
        left: 0.1,
        top: 0.2,
        width: 0.5,
        height: 0.02,
    }
}

#[test]
fn place_outline_and_pins_are_kept() {
    let env = Env::new();
    let (core, _) = with_web(&env);
    let id = a_paper(&env, &core);
    assert_eq!(
        core.open_paper(&id).unwrap().summary.status,
        ReadingStatus::Reading
    );
    core.save_paper_position(&id, 3, 12, Some(1.5)).unwrap();
    assert!(core.save_paper_position(&id, 0, 12, None).is_err());
    let outline = |title: &str, page| OutlineEntry {
        title: title.into(),
        page,
    };
    core.save_paper_outline(&id, &[outline("Introduction", 1), outline("Method", 2)])
        .unwrap();
    // A record that has sections keeps them.
    core.save_paper_outline(&id, &[outline("Other", 1)])
        .unwrap();

    let pin = core
        .pin_passage(&id, 3, " two\r\nlines ", &[rect()])
        .unwrap();
    assert_eq!(pin.quote, "two\nlines");
    assert_eq!(pin.section.as_deref(), Some("Method"));
    assert!(pin.pin_id.starts_with("PIN-"));
    let second = core.pin_passage(&id, 1, &"é".repeat(2000), &[]).unwrap();
    assert_eq!(second.quote.chars().count(), 1200);

    let view = core.paper(&id).unwrap();
    assert_eq!(view.summary.current_page, 3);
    assert_eq!(view.summary.total_pages, Some(12));
    assert_eq!(view.zoom, Some(1.5));
    assert_eq!(view.sections.len(), 2);
    assert_eq!(view.pins[0].pin_id, second.pin_id);
    assert_eq!(view.pins[1].rects, [rect()]);
    // The zoom is this device's; the record the plugin reads does not carry it.
    assert!(record(&env, &id).get("zoom").is_none());

    core.remove_pin(&id, &pin.pin_id).unwrap();
    assert_eq!(core.paper(&id).unwrap().pins.len(), 1);
    for _ in 1..200 {
        core.pin_passage(&id, 1, "x", &[]).unwrap();
    }
    assert!(core.pin_passage(&id, 1, "x", &[]).is_err());
}

#[test]
fn what_the_app_does_not_know_survives_every_write() {
    let env = Env::new();
    let (core, _) = with_web(&env);
    let id = a_paper(&env, &core);
    let mut theirs = record(&env, &id);
    theirs["probes"] =
        json!([{ "probe_id": "PP-abcdef-01234567", "question_text": "Why four trays?" }]);
    theirs["added_by_a_later_version"] = json!({ "keep": true });
    theirs["reading_progress"]["note"] = json!("mine");
    fs::write(record_path(&env, &id), theirs.to_string()).unwrap();

    let check = |step: &str| {
        let now = record(&env, &id);
        assert_eq!(now["probes"], theirs["probes"], "{step}");
        assert_eq!(
            now["added_by_a_later_version"], theirs["added_by_a_later_version"],
            "{step}"
        );
        assert_eq!(now["reading_progress"]["note"], "mine", "{step}");
    };
    core.open_paper(&id).unwrap();
    check("open");
    core.save_paper_position(&id, 2, 4, None).unwrap();
    check("position");
    core.set_paper_status(&id, ReadingStatus::Studied).unwrap();
    check("status");
    let pin = core.pin_passage(&id, 1, "x", &[]).unwrap();
    check("pin");
    core.remove_pin(&id, &pin.pin_id).unwrap();
    check("unpin");
    core.remove_paper_pdf(&id).unwrap();
    check("remove pdf");
    assert_eq!(
        core.paper(&id).unwrap().asked_in_plugin,
        ["Why four trays?"]
    );
}

#[test]
fn a_damaged_record_is_listed_and_not_overwritten() {
    let env = Env::new();
    let (core, _) = with_web(&env);
    let id = a_paper(&env, &core);
    fs::write(record_path(&env, &id), "{ half").unwrap();
    let listed = core.papers().unwrap();
    assert!(listed[0].unreadable && listed[0].paper_id == id);
    assert!(core.pin_passage(&id, 1, "x", &[]).is_err());
    let path = file_in(&env, "marbles.pdf", PDF);
    failed(add(&core, PaperInput::File { path }).pop().unwrap());
    assert_eq!(
        fs::read_to_string(record_path(&env, &id)).unwrap(),
        "{ half"
    );
}

#[cfg(unix)]
#[test]
fn links_in_the_data_folder_are_not_followed() {
    use std::os::unix::fs::symlink;
    let env = Env::new();
    let (core, _) = with_web(&env);
    let id = a_paper(&env, &core);
    let outside = tempfile::tempdir().unwrap();
    let target = outside.path().join("secret");

    // The record itself.
    fs::copy(record_path(&env, &id), &target).unwrap();
    let kept = fs::read(&target).unwrap();
    fs::remove_file(record_path(&env, &id)).unwrap();
    symlink(&target, record_path(&env, &id)).unwrap();
    assert!(core.paper(&id).is_err());
    assert!(core.set_paper_status(&id, ReadingStatus::Studied).is_err());
    assert_eq!(fs::read(&target).unwrap(), kept);
    fs::remove_file(record_path(&env, &id)).unwrap();
    fs::copy(&target, record_path(&env, &id)).unwrap();

    // The PDF.
    let pdf = env.path(&format!("local/papers/{id}.pdf"));
    fs::remove_file(&pdf).unwrap();
    symlink(&target, &pdf).unwrap();
    assert!(core.paper(&id).unwrap().pdf_path.is_none());
    let path = file_in(&env, "again.pdf", PDF);
    failed(
        add(
            &core,
            PaperInput::Attach {
                paper_id: id.clone(),
                path,
            },
        )
        .pop()
        .unwrap(),
    );
    assert_eq!(fs::read(&target).unwrap(), kept);

    // A paper's folder.
    let dir = record_path(&env, &id).parent().unwrap().to_path_buf();
    fs::remove_dir_all(&dir).unwrap();
    symlink(outside.path(), &dir).unwrap();
    assert!(core.delete_paper(&id).is_err());
    assert!(target.exists());
}

#[test]
fn a_course_paper_remembers_where_it_is_cited() {
    let (env, _) = Env::installed();
    let (core, web) = with_web(&env);
    let lecture = core.lecture_view(SERIES, "L01").unwrap();
    let step = lecture
        .items
        .iter()
        .find_map(|i| match i {
            TimelineItem::Step(s) if s.kind == StepKind::Paper => Some(s.clone()),
            _ => None,
        })
        .expect("L01 has a paper step");
    let paper = step.paper.clone().expect("a paper step offers its paper");
    assert_eq!(paper.saved_paper_id, None);
    assert_eq!(paper.section, step.paper_section);
    assert!(step.sources.iter().any(|r| r.paper.is_some()));

    // Offline, the course still names the paper.
    let input = PaperInput::Course {
        series_id: SERIES.into(),
        lecture_id: Some("L01".into()),
        segment_id: Some(step.segment_id.clone()),
        paper: paper.clone(),
    };
    let (id, _, trouble) = done(add(&core, input.clone()).pop().unwrap());
    assert_eq!(trouble, Some(PaperProblemKind::Offline));
    let saved = record(&env, &id);
    assert_eq!(saved["course_links"][0]["segment_id"], step.segment_id);
    assert_eq!(
        saved["course_links"][0]["resource_id"],
        json!(paper.resource_id)
    );
    let concepts: Vec<&str> = step
        .concepts
        .iter()
        .map(|c| c.concept_id.as_str())
        .collect();
    assert_eq!(saved["concept_ids"], json!(concepts));
    assert_eq!(
        core.paper(&id).unwrap().used_in[0].step_number,
        Some(step.number)
    );

    // With the PDF, and opened again from the same place, there is one link.
    let url = saved["pdf_url"].as_str().expect("the course's PDF link");
    web.pdf(url);
    done(
        add(
            &core,
            PaperInput::Download {
                paper_id: id.clone(),
            },
        )
        .pop()
        .unwrap(),
    );
    assert!(done(add(&core, input).pop().unwrap()).1);
    assert_eq!(
        record(&env, &id)["course_links"].as_array().unwrap().len(),
        1
    );

    // Every place that shows the resource now knows it is saved.
    let saved_as = Some(id.clone());
    let again = core.lecture_view(SERIES, "L01").unwrap();
    let shown = again
        .items
        .iter()
        .find_map(|i| match i {
            TimelineItem::Step(s) if s.segment_id == step.segment_id => s.paper.clone(),
            _ => None,
        })
        .unwrap();
    assert_eq!(shown.saved_paper_id, saved_as);
    let resource = paper.resource_id.clone().unwrap();
    let detail = core.lecture_detail(SERIES, "L01").unwrap();
    assert!(detail
        .resources
        .iter()
        .any(|r| r.paper.as_ref().is_some_and(
            |p| p.resource_id.as_deref() == Some(&resource) && p.saved_paper_id == saved_as
        )));
    let cited = core
        .concepts(SERIES)
        .unwrap()
        .iter()
        .filter_map(|c| core.concept_detail(SERIES, &c.concept_id).ok())
        .flat_map(|c| c.resources)
        .filter_map(|r| r.paper)
        .collect::<Vec<_>>();
    assert!(!cited.is_empty());
}

// ---------------------------------------------------------------- the plugin

/// Runs the plugin's store (copied into `fixtures` by tool/refresh_plugin_paper_store.mjs).
/// Needs Node; without it the test is skipped, except on CI.
fn plugin(data: &Path, calls: Value) -> Option<Vec<Value>> {
    let script = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/tools/plugin_papers.mjs");
    let child = Command::new("node")
        .arg(script)
        .arg(data)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn();
    let mut child = match child {
        Ok(child) => child,
        Err(e) => {
            assert!(std::env::var_os("CI").is_none(), "CI needs node: {e}");
            eprintln!("skipped: node is not installed");
            return None;
        }
    };
    std::io::Write::write_all(
        &mut child.stdin.take().unwrap(),
        calls.to_string().as_bytes(),
    )
    .unwrap();
    let out = child.wait_with_output().unwrap();
    assert!(out.status.success(), "the plugin's store failed");
    Some(serde_json::from_slice(&out.stdout).unwrap())
}

#[test]
fn the_plugin_names_papers_as_the_app_does() {
    let env = Env::new();
    let (core, web) = with_web(&env);
    let links = [
        LINK,
        "https://example.org/landing/page",
        "https://openreview.net/forum?id=abc123",
        "https://aclanthology.org/2020.acl-main.1/",
    ];
    let ids = [
        "2106.09685",
        "arXiv:1706.03762v5",
        "https://arxiv.org/abs/hep-th/9901001v2",
        "https://export.arxiv.org/pdf/2005.14165.pdf",
        "https://evil.example/abs/2106.09685",
        "2106.09685/../x",
    ];
    let file = file_in(&env, "My Paper (final).pdf", PDF);
    let outside = tempfile::tempdir().unwrap();
    let mut calls: Vec<Value> = links
        .iter()
        .map(|u| json!(["open", { "arxiv_id_or_url": u, "fetch_remote": false, "fetch_pdf": false }]))
        .collect();
    calls.extend(ids.iter().map(|i| json!(["normalizeArxivId", i])));
    calls.push(json!(["uploadPdf", {
        "pdf_base64": "JVBERi0xLjcKbm90IGEgcmVhbCBkb2N1bWVudCwgb25seSBpdHMgZmlyc3QgYnl0ZXMK",
        "filename": "My Paper (final).pdf",
    }]));
    let Some(theirs) = plugin(outside.path(), json!(calls)) else {
        return;
    };

    for (url, answer) in links.iter().zip(&theirs) {
        web.put(url, Answer::Status(404));
        if let Some(pdf) = answer["paper"]["pdf_url"].as_str() {
            web.put(pdf, Answer::Status(404));
        }
        assert_eq!(
            done(link(&core, url)).0,
            answer["paper"]["paper_id"],
            "{url}"
        );
    }
    for (input, answer) in ids.iter().zip(&theirs[links.len()..]) {
        let ours = paper_source::arxiv(input);
        assert_eq!(ours.is_some(), !answer.is_null(), "{input}");
        if let Some(ours) = ours {
            assert_eq!(ours.paper_id, answer["paper_id"], "{input}");
            assert_eq!(ours.pdf_url, answer["pdf_url"], "{input}");
        }
    }
    let (id, ..) = done(add(&core, PaperInput::File { path: file }).pop().unwrap());
    assert_eq!(id, theirs.last().unwrap()["paper"]["paper_id"]);
}

#[test]
fn the_plugin_reads_the_apps_records_and_the_app_reads_them_back() {
    let env = Env::new();
    let (core, _) = with_web(&env);
    let id = a_paper(&env, &core);
    core.save_paper_position(&id, 2, 3, Some(2.0)).unwrap();
    core.save_paper_outline(
        &id,
        &[OutlineEntry {
            title: "Introduction".into(),
            page: 1,
        }],
    )
    .unwrap();
    let pin = core
        .pin_passage(&id, 2, "the same place", &[rect()])
        .unwrap();

    let Some(theirs) = plugin(
        env.dir.path(),
        json!([
            ["list", {}],
            ["get", { "paper_id": id }],
            ["update", { "paper_id": id, "reading_progress": { "status": "studied", "current_page": 3 } }],
        ]),
    ) else {
        return;
    };
    assert_eq!(theirs[0]["papers"][0]["paper_id"], id.as_str());
    assert_eq!(theirs[1]["paper"]["sections"][0]["title"], "Introduction");
    assert_eq!(theirs[1]["paper"]["reading_progress"]["current_page"], 2);
    assert_eq!(theirs[1]["paper"]["pdf_local"], true);

    let view = core.paper(&id).unwrap();
    assert_eq!(view.summary.status, ReadingStatus::Studied);
    assert_eq!(view.summary.current_page, 3);
    assert_eq!(view.summary.total_pages, Some(3));
    assert_eq!(view.pins.len(), 1);
    assert_eq!(view.pins[0].pin_id, pin.pin_id);
    assert_eq!(view.pins[0].rects, [rect()]);
    assert_eq!(view.sections[0].title, "Introduction");
    assert!(view.pdf_path.is_some());
}
