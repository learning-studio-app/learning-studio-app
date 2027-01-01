# Learning Studio app: v1 requirements

Status: accepted for v1. Companion: [UX_SPEC.md](UX_SPEC.md).
Sources read: `learning-studio/docs/specs/01–04`, `plugin/sidecars/learning_studio/lib/*.mjs`, `public/app.js`, `course-llm-research-engineer` (course.json, concept_graph.json, L01–L24, schemas, examples), `catalog/catalog.json`.

Terms. **Core** = the Rust crate. **Shell** = the Flutter app. **Plugin** = the existing Learning Studio sidecar. **Step** = one lecture segment. **Review stop** = overlay items inserted between steps. Size classes (window width, logical px): **compact** < 600, **medium** 600–1023, **expanded** ≥ 1024.

Priority. **P0** = v1 does not ship without it. **P1** = in v1 scope, built after every P0 passes; first to cut. Nothing else is in v1.

---

## 1. Who it is for

An engineer or researcher working through *LLM Research Engineer 2027* (24 lectures × 120 min, JAX labs) alone, over weeks. They read on whatever device is at hand: lectures and labs at a laptop, reading, quizzes and reviews on an iPad or phone, often offline (train, plane). They have no tutor agent and may have no API key. They are comfortable with code and maths and impatient with chrome.

## 2. Core journeys

**J1. Start a course and study a lecture (any device).** Install → pick the course from the library → text downloads in seconds → open L01 → move step by step through reading, animation, diagram, paper, quiz, exercise, break, recap → leave at any point → reopen on the same step and scroll position.

**J2. Hit something they do not know.** On any step, *Ask about this* → type "what is a Jacobian?" → within 200 ms, offline, the app names the concept, shows its authored short explanation, and says what it added: a 4-minute bridge and two checks here, a warm-up at the start of L04. They do the bridge, answer the checks, the gap closes. With an API key, a tutor answer streams in afterwards and may refine the plan.

**J3. Come back and keep it.** Open the app days later → *Review* shows what is due (spaced repetition) and which reviews are still open → ten minutes of un-cued questions on a phone → mastery and due dates update → *Continue L02* is one tap away.

---

## 3. Plugin features: keep, later, drop

| # | Plugin feature | v1 | Reason |
|---|---|---|---|
| 1 | Single-cursor lecture player, 9 step kinds | **Keep (P0)** | The product. |
| 2 | Outline grouped by objective, step completion, resume | **Keep (P0)** | Needed to navigate 22–27 steps. |
| 3 | Manim MP4 and diagram PNG playback, chapters, transcript, zoom | **Keep (P0)** | Authored media is the course's signature; files are small (51 MB total). |
| 4 | YouTube clip steps, inline embed | **Keep, reduced (P0)**; inline embed later | v1 opens the clip externally at `start_s`. Inline needs a webview per platform (none on Linux). See D4. |
| 5 | Quizzes: MCQ, server grading, `show_when` visibility, explanation | **Keep (P0)** | Only mastery evidence source besides questions. |
| 6 | Confidence pills and think-out-loud text on answers | **Keep (P0)** | Changes mastery and FSRS rating; cheap. |
| 7 | Prediction-before-explanation gates (64 authored) | **Keep (P0)** | Authored pedagogy; pure UI. |
| 8 | Exercises: task, hints, self-report, copyable test command | **Keep (P0)** | Decision 5. Command only in expanded class. |
| 9 | Ask about this: frozen pin, local Stage 1 gap engine | **Keep (P0)** | Works offline with no key. |
| 10 | Per-lecture overlays, +30 min cap, dismiss/restore/complete, rebase | **Keep (P0)** | Output of the gap engine. |
| 11 | Ops: bridge card, pop question, warm-up review, prereq gate, stretch card, frontier diagnostics | **Keep (P0)** | All produced by local `planOps`. |
| 12 | Ops: `annotate_segment`, `insert_resource`, `suggest_skip` | **Keep (P1)** | Only a tutor proposal creates them; ship with R17. |
| 13 | Mastery EMA, concept status, pace mode, gap resolve/reopen | **Keep (P0)** | Core state. |
| 14 | FSRS v5 review deck, un-cued | **Keep (P0)** | Journey J3; pure maths. |
| 15 | Gaps list: Start / Later / Not needed, "Why suggested?" | **Keep (P0)** | Review-first screen. |
| 16 | Roadmap by phase with progress | **Keep (P0)** | Becomes the Course screen. |
| 17 | Base / Personalized roadmap toggle | Drop | One view; added minutes shown as a quiet suffix. |
| 18 | Concept map, direct-neighbour view, list, search, inspector | **Keep (P0)** | Shows where a gap sits. |
| 19 | Concept map, full 71-node graph | Later | Layout work; neighbours plus list cover navigation. |
| 20 | Course catalog, resume-first | **Keep (P0)** | Entry point. Bundled snapshot; refresh is P1. |
| 21 | Course mount by git submodule, Update course | Replaced | Decision 2: HTTPS download at a pinned commit. Update is P1. |
| 22 | Study notes (human, anchored) | **Keep, reduced (P1)** | Plain notes per step, plugin file shape. No tags, pins, filters. |
| 23 | Notes: LLM-directed, Send to Agent, export Markdown | Later | Needs a host agent. |
| 24 | Two-stage tutor via host agent and inbox files | Replaced (P1) | Decision 4: direct Claude API call, same proposal shape and Stage 2 rules. |
| 25 | Manual JSON proposal import | Drop | Debug tool for the inbox protocol. |
| 26 | Supplemental lessons (`insert_lesson`, `SUP-*`) | Later | Tutor-authored lessons need review UX and 12-lesson lifecycle. Proposals containing it are accepted with that op skipped. |
| 27 | Cited propositions, proposition mastery, broken premises | Later | Read-only display adds little without the Paper Reader; state fields preserved untouched. |
| 28 | Paper Reader (PDF, probes, code) | Later | Separate product surface. Paper steps link to the source. |
| 29 | Upfront diagnostic probe | Later | Valuable, but 500 lines of session logic; v1 learns from asks and quizzes. |
| 30 | Audit log table (10 columns) | Drop | "Why suggested?" per gap carries the same facts in words. |
| 31 | Study Companion view | Drop | Existed to sit beside a host chat. |
| 32 | Focus modes (Stage / Notes), pane resizers | Reduced (P0) | One Focus toggle in expanded (hides rail and outline). |
| 33 | All lecture materials drawer | Reduced (P0) | Lecture detail lists resources. |
| 34 | Course authoring, Evolve, Build Swarm, Drafts and Contributions | Drop | Authoring stays in the plugin. |
| 35 | Prompt persona overrides | Drop | No host agents. |
| 36 | Agents and Swarm settings | Drop | Same. |
| 37 | Git learner repo, auto-commit, push/pull | Later | v1 writes the same files in the same tree and offers Export. |
| 38 | MCP server, protocol markers | Drop | Not applicable. |
| 39 | Activity time tracking | Later | Not needed for any v1 decision. |
| 40 | Break countdown timer | **Keep (P0)** | Trivial; part of the lecture's rhythm. |

---

## 4. Conformance: what must match the plugin exactly

The core is a port. These are bit-for-bit; each has a fixture-driven `cargo test`.

**C1. Gap engine vectors.** All 47 vectors in `examples/gap_engine_test_vectors.json` pass:
- 27 `classification`: every key of `expected` equal (`t_lec`, `t_q`, `contrast_delta`, `relation`, `depth`, `probe_weight`, `mastery_before`, `gap_score`, `severity`) and `expected_ops` equal in order (`lecture_id`, `type`, `position`, `concept_id`, and any other key present).
- 20 `text_detection`: `expected_probe`, `expected_concepts` (order), `expected_primary_concept_id`.
The fixture file is read from the course checkout at test time, not copied by hand.

**C2. Numeric rules.** `round4(x) = floor(x × 10000 + 0.5) / 10000` on IEEE-754 f64 (JavaScript `Math.round` semantics, not Rust's `round`, which differs for negative halves). Applied exactly where `gap_engine.mjs` applies it: `gap_score`, mastery, `confidenceAdjustedAlpha`.

**C3. Mastery.** `updateMastery`, `confidenceAdjustedAlpha`, concept status order (`gap_open`, `remediating`, `unknown`, `mastered` ≥ 0.8, `proficient` ≥ 0.6, `developing`), gap resolution (`consecutive_correct ≥ 2` and `mastery ≥ 0.6`), pace mode, reopen with `generation + 1`, as in spec 02 §2.7. Test: replaying `examples/gap_journal.example.jsonl` yields `math.jacobian` mastery `0.21` after the question and `0.6129`, `consecutive_correct 2`, status `proficient`, gap `resolved` at the end.

**C4. Policy.** `resolvePolicy(course.json.gap_policy)` with the plugin's defaults and clamps. Course values override defaults.

**C5. FSRS.** `reviewCard`, `retrievability`, `ratingFromOutcome`, `fsrsCardId`, `isDue`, `dueCards` equal to `lib/fsrs.mjs` with `DEFAULT_FSRS_PARAMS` (19 weights, retention 0.9, max interval 36500). Fixture: `core/tests/fixtures/fsrs_vectors.json`, generated once by a Node script that imports the plugin's `fsrs.mjs` (script committed in `core/tests/tools/`), at least 300 cases covering every `(state, rating)` pair, elapsed 0 s, 5 min, 0.5 d, 1 d, 7 d, 90 d, and chains of 6 reviews. Equal means: `stability` and `difficulty` identical to 4 decimals, `due_at` and `last_reviewed_at` identical ISO strings, `state`, `reps`, `lapses` identical.

**C6. Identifiers.** `question_id = Q-<base36(now_ms) left-padded to 8, last 12>-<sha256(series_id|request_id_lowercase)[:8]>`; `gap_id = G-<sha256(concept_id|question_id)[:10]>`; `op_id = OP-<sha256(slot|lecture_id)[:10]>` with slot strings from spec 02 §3.4; `event_id = E-<sha256(type|key)[:16]>`. Regexes `QUESTION_ID_RE`, `SERIES_ID_RE` from `storage.mjs`.

**C7. Timeline composition.** `composeTimeline`, `overlayMinutes`, overflow at `overlay_cap_min`, `rebaseOverlay` as in spec 02 §4. Test: `examples/overlays/L01.overlay.example.json` composed over L01 places the bridge and two checks after `L01.S09`.

**C8. File shapes.** Every file the core writes validates against the course's `schemas/`: `learner_state.schema.json`, `overlay.schema.json`, `gap_journal_event.schema.json`; tutor proposals against `proposal.schema.json`. Tested with a JSON Schema validator in `cargo test`.

**C9. Quiz visibility.** `show_when` evaluated as `studio.mjs #showWhen` (`always`, `if_any`, `if_all`; conditions `gap_open`, `mastery_below` (needs evidence), `missed`, `correct`).

Not bit-for-bit: UI copy, layout, storage transaction mechanics, network code, anything under "later".

---

## 5. v1 requirements

Verification baseline for every requirement: `cargo test` in the core, `flutter test` (widget tests at 360×780, 820×1180, 1440×900), and a Linux desktop build that runs J1–J3 against the real course content. iOS, Android, macOS and Windows must compile from the same code; no platform-specific feature is in v1.

### R1. Library and install (P0)
The app ships `assets/catalog.json` (a copy of `catalog/catalog.json`) and a pin per installable course: `series_id → { git_url, commit }` (see D2).
- R1.1 With no course installed the app opens on Library. Entries with `status: "available"` and a pin show **Get course**; others show **In development** and cannot be installed.
- R1.2 **Get course** downloads text content only (R2) and shows progress as files completed of total. On success the course opens on its Course screen.
- R1.3 Failure states, each with **Try again**: no connection; host unreachable or HTTP ≥ 500; HTTP 404 (pin wrong); integrity failure. A failed install leaves no partial course visible.
- R1.4 Installed courses list first with progress (`done lectures / total`) and **Continue**.
- R1.5 **Remove course** deletes its content and cached media after confirmation and keeps learner data. Reinstalling restores progress.
- R1.6 (P1) **Check for updates** fetches `catalog.json` from the catalog repository's default branch over HTTPS; a changed pin shows **Update course**, which installs the new commit beside the old, switches atomically, then runs R10.6.
*Accept:* widget test for each state; core integration test installs from a local HTTP fixture server; killing the process mid-install and restarting shows the course as not installed.

### R2. Course download and loading (P0)
- R2.1 Source: the files at the pinned commit of the public repository. Text set = `course.json`, then every path in `course.json.files` that is a file (`concept_graph`, `source_catalog`, each `lectures.*`). Fetched from `https://raw.githubusercontent.com/<owner>/<repo>/<commit>/<path>` (see D1 for the archive alternative). `labs/`, `nanolm/`, `schemas/`, `examples/`, `media/` are not part of the text set.
- R2.2 Stored under `<app-data>/courses/<series_id>/<commit>/…`; a `manifest.json` records path, byte size and SHA-256 of each file; install completes by an atomic rename of the directory.
- R2.3 Loader ports `curriculum_loader.mjs`: unknown or self-loop edges are dropped, not fatal; `ancestors` is cycle-safe; `lectureClosure` = transitive prerequisites of `teaches ∪ previews ∪ reviews ∪ assumes`; keyword index built from `keywords` (length ≥ 2).
- R2.4 A course whose `course.json` has `schema_version ≠ 1`, or a lecture that fails to parse, fails install with "This course needs a newer version of the app." One bad lecture at load time (after install) disables that lecture only.
- R2.5 Total text set for the flagship course is about 2.4 MB in 27 files; install completes in under 10 s on a 5 Mbit/s link.
- R2.6 After install, every function in R4–R15 works with the network disabled, except media not yet cached (R3) and external links.
*Accept:* loader test over the real course: 24 lectures, 71 concepts, 133 edges, 547 segments with kind counts reading 137, exercise 96, video 77, quiz 74, paper 64, diagram 26, manim 25, break 24, recap 24; 240 quizzes; 64 prediction gates.

### R3. Media (P0)
- R3.1 Media files (`media[].file`, must match `^lecture_[0-9]{2}/[A-Za-z0-9_-]+\.(mp4|png|jpg|webp)$`, ≤ 32 MiB) are fetched on first view from `…/<commit>/media/<file>` into `<app-data>/media/<series_id>/<commit>/` and verified against `media[].bytes`. A size mismatch discards the file.
- R3.2 Opening a step with uncached media while online downloads it automatically with a determinate progress bar; PNGs display when complete; MP4s play from the local file only (no streaming).
- R3.3 Offline with uncached media: the step shows the media title, the `alt` text or transcript, and "Not downloaded". Everything else on the step works.
- R3.4 **Download for offline** exists per lecture (lecture detail) and for the whole course (Settings → Storage), shows size before starting (sum of `bytes`), can be cancelled, resumes by skipping verified files.
- R3.5 **Remove downloaded media** per course. Media cache is never counted as learner data.
- R3.6 Manim player: play/pause, scrub, 0.75× / 1× / 1.25× / 1.5×, chapter list from `chapters[]` (tap seeks to `t_s`), transcript from `transcript_md`, elapsed/total time. Never autoplays; never auto-advances.
- R3.7 Diagram: fitted image with `alt` as the screen-reader label; tap or Enter opens a zoom view (pinch, double-tap, pan; on desktop scroll-zoom and drag), 1× to 5×.
- R3.8 Video (YouTube) step: shows title, authors/channel and the window `start_s–end_s` from the step, `notes_md`, and **Open on YouTube**, which opens `https://www.youtube.com/watch?v=<youtube_id>&t=<start_s>s` in the system handler. The app loads nothing from YouTube itself.
*Accept:* core test with fixture server covers cache hit, size mismatch, cancel, resume; widget tests for the four media states (not downloaded/online, downloading, ready, offline).

### R4. Lecture player (P0)
- R4.1 One cursor: exactly one step (or review stop) is shown. Changing step stops any playing media before the new step renders.
- R4.2 Order = `composeTimeline(base, overlay)`. Base step numbering (`Step k of N`) counts base steps only; review stops never change `N` or planned minutes.
- R4.3 **Next** / **Previous** move along the timeline. **Outline** lists every base step grouped as in UX §5.3 with kind, planned minutes, done mark, and review stops at their anchors; selecting an entry jumps to it.
- R4.4 Done rules. Pressing Next marks the current step done when its kind is `reading`, `diagram`, `manim`, `video`, `paper`, `break` or `recap` and any prediction gate on it is committed or skipped. A `quiz` step is done when every visible question has an attempt. An `exercise` step is done only by **Mark done**. Jumping via the outline never marks anything done. Done can be undone from the outline entry's menu (**Mark not done**).
- R4.5 Lecture `status`: `not_started` → `in_progress` on first step view → `completed` when every base step is done.
- R4.6 Position persists: `learner_state.current` (`lecture_id`, `segment_id`, `media_id`, `media_time_s`) is written on every step change and when the app is backgrounded; scroll offset per step is kept in `local/ui_state.json`. Cold start restores lecture, step and scroll.
- R4.7 Opening a lecture is all-or-nothing: on a load error the previous screen stays and a message names the lecture.
- R4.8 Recap step's primary action is **Finish lecture**; it returns to the Course screen with the next lecture highlighted.
*Accept:* widget test walks all 27 steps of L01 at each size class with no overflow errors; cursor and done set survive an app restart (core test on persisted state).

### R5. Step content rendering (P0)
- R5.1 Markdown-lite renderer for all `*_md` and `body_md` fields supports exactly what the course uses: paragraphs, `**bold**`, `*italic*`, `` `inline code` ``, fenced code blocks with a language tag (`python`, `text`), `-` bullet lists, `1.` numbered lists, `#`–`####` headings, pipe tables with a header row, hard line breaks. Anything else renders as literal text. No HTML, no LaTeX, no images, no link syntax.
- R5.2 Every non-ASCII code point present in the installed course renders with a real glyph (no tofu), in prose and in code, including combining marks (U+0302–U+0307) on their base letters. Test: enumerate code points of the installed course and assert coverage by the bundled font fallback chain (UX §9.1); the flagship course has 118.
- R5.3 Python code blocks are syntax-highlighted by a bundled tokenizer (keywords, strings, comments, numbers, decorators); `text` blocks are plain. Each block has **Copy**.
- R5.4 Per kind: `reading`/`break`/`recap` show `body_md` (+ `resource_ids` as a Sources list); `paper` shows `excerpt_md`, `attribution`, `section`, and **Open source** (the resource URL, external); `diagram`/`manim`/`video` show media then `notes_md`; `quiz` shows its `quiz_ids` filtered by R6.1; `exercise` per R8.
- R5.5 External URLs open in the system browser only when present in `source_catalog.json` or a lecture `resources[]` entry; no other URL is ever made tappable.
*Accept:* golden-free structural widget tests for each construct; a table with 7 columns and a 108-character code line render at 360 px width with zero horizontal page overflow (UX §5.6).

### R6. Quizzes (P0)
- R6.1 A question is shown when `show_when` passes (C9). Hidden questions do not block step completion.
- R6.2 Answering: select one choice, optionally confidence `low | medium | high`, optionally reasoning (≤ 600 chars), **Check**. The core grades (`answer_index`), returns correct/incorrect, the correct choice and `explanation`. The shell never holds the answer key before grading.
- R6.3 Retry is allowed after an incorrect answer. Evidence: first correct answer counts target 1.0; each incorrect answer while unsolved counts target 0.0; answers after solved change nothing (spec 02 §2.7 table).
- R6.4 Incorrect with `high` confidence shows the misconception callout with **Ask about my reasoning** (opens Ask prefilled, R9).
- R6.5 Each counted answer updates mastery for every `concept_ids` entry, gap resolution, and the FSRS card (`fsrsCardId`, rating from `ratingFromOutcome`), and appends `quiz_answered` (and `gap_resolved` if any) to the journal.
- R6.6 Pop questions, warm-ups and gate checks use the same component and rules; their results are scoped to the op's `generation`.
*Accept:* core tests for the evidence table; widget test: answer wrong/high → callout; answer right → explanation, choices locked, Next enabled.

### R7. Prediction gates (P0)
- R7.1 On a step with `prediction`, media, `notes_md`/`excerpt_md`/`body_md` and `expected_key_idea_md` are not rendered (not merely hidden from view; absent from the widget and semantics trees) until the learner commits or skips.
- R7.2 Gate shows `prompt_md`, a text field (≤ 600 chars), optional confidence, **Show hint** (reveals `hint_md`), **Commit and reveal** (enabled with ≥ 1 non-space character), **Skip and show**.
- R7.3 After commit: the learner's text and `expected_key_idea_md` are shown together, then the step content. **Ask about my prediction** opens Ask prefilled with `My prediction: <text>`.
- R7.4 Gate state (`committed` with text and confidence, or `skipped`) persists in `local/predictions.json` keyed `series_id:lecture_id:segment_id`; revisiting shows the revealed state. Predictions never change mastery.
*Accept:* widget test asserts the key idea string is not findable before commit and is after; state survives restart.

### R8. Exercises (P0)
- R8.1 All classes show title, difficulty, `est_min` / `homework_min`, `brief_md`, `done_when_md`, function names, hints behind **Show hints**, and status control `Not started | In progress | Done (self-reported)` mapped to `not_started | in_progress | self_reported_done`. The app never writes `tests_passed` and never shows a Run control.
- R8.2 Expanded class adds **Run it yourself**: copyable lines `git clone <git_url>`, `git -C <repo> checkout <commit>`, `cd <test_command_cwd>`, and `test_command`; plus starter and test file paths. On Windows a command of the form `NAME=value rest` is shown as `$env:NAME="value"; rest`.
- R8.3 Compact and medium show instead: "Labs run on a computer. Read the task and plan your approach here; mark it done after you have run the tests." and the file path for later.
- R8.4 Status changes append `exercise_updated` to the journal; self-report is not mastery evidence.
*Accept:* widget tests for both presentations; PowerShell transform unit-tested on all 96 `test_command` values.

### R9. Ask about this (P0)
- R9.1 Available on every step and review stop. Opening freezes a pin `{series_id, lecture_id, segment_id, media_id, media_time_s, time_kind}` (`media_time_s` rounded to 0.1 s with `time_kind: "playhead"` when a manim player has a position; otherwise both omitted) and pauses media. The pin label is human-readable (`S09 · From the Jacobian to JVP…`).
- R9.2 Question text 1–4000 chars after stripping control characters. Submit is idempotent per `request_id` (UUID v4 made when the composer opens).
- R9.3 On submit the core runs `analyzeQuestion` (probe, concepts, classify, `planOps`), persists the question, gap record, ops and mastery change in one transaction, and returns a result within 200 ms on a mid-range phone, with no network.
- R9.4 Local injection only when `primary.confidence ≥ local_confidence_min (0.7)`; otherwise the question is saved with no ops.
- R9.5 The result always contains: detected concept title (or none), relation and severity in words (UX §6.3), the concept's `remedial_bridge_summary` as **Short explanation** when a concept was detected, and the list of what was added, with lecture and minutes, or the reason nothing was (on level, cap reached → overflow, below confidence, no concept).
- R9.6 (P1) **Not the right idea?** lets the learner pick another concept from the step's concepts or search; the core retracts the first observation and re-runs classification with the chosen concept, using Stage 2 replace-and-replay rules.
- R9.7 Questions are listed per lecture under **Your questions** in lecture detail, newest first, with their outcome.
*Accept:* C1; core test for idempotency (same `request_id` twice → one question, one set of ops); end-to-end widget test of J2 on `L01.S09` produces a bridge (4 min), RQ1, RQ2 after S09 and a warm-up at the start of L04, `added_min = 6`.

### R10. Overlays and review stops (P0)
- R10.1 Ops at the same anchor form one review stop, shown in `seq` order. Types rendered: `insert_bridge_card`, `insert_pop_question`, `add_warmup_review`, `add_prereq_gate`, `insert_stretch_card`; with R17 also `annotate_segment`, `insert_resource`, `suggest_skip`.
- R10.2 Every stop states why it exists (originating question, concept, severity in words) and its minutes.
- R10.3 Learner actions: **Done** on bridge, stretch, warm-up intro (→ `completed`, `evidence: self_report`); questions complete only by answering; **Not needed** → `dismissed` with `dismissed_reason: "learner"` (final: never revived automatically); **Restore** from the gap's detail, refused with a message when it would exceed the cap.
- R10.4 Cap: `added_min` over `active + completed` ops ≤ `overlay_cap_min` (30). Ops beyond it are stored `overflow` and listed under the gap as "Not scheduled: this lecture already has 30 extra minutes."
- R10.5 Prerequisite gate at a lecture start: shows its checks; passing (`≥ min_correct`) completes it; failing opens the bridge for that concept (`on_fail: open_bridge`). The learner may always **Continue anyway**; nothing is ever locked.
- R10.6 On load, if `overlay.base_sha256` differs from the installed lecture's, run `rebaseOverlay`; orphaned ops are listed under the gap as "No longer fits this lecture" and can be dismissed.
- R10.7 A missed diagnostic or gate check opens a gap via `openGapFromMiss` (synthetic definitional question, evidence not double-counted).
*Accept:* C7; core tests for cap/overflow, dismiss-is-final, restore at cap, gate pass/fail, recurrence generation.

### R11. Course screen (P0)
- R11.1 Shows course title, overall progress (lectures completed, hours done of `core_hours`), one **Continue** action (lecture, step, minutes left), then the six phases with their lectures.
- R11.2 Lecture row: number, `short_title`, planned minutes, progress (steps done / total), status, added review minutes if > 0, media offline state.
- R11.3 Lecture detail: `title`, `summary`, objectives, "Builds on" (`builds_on`), concepts taught (link to R14), resources list, Your questions (R9.7), **Start / Continue / Review again**, **Download for offline** (R3.4).
*Accept:* widget tests at three size classes; progress numbers match core state after a scripted session.

### R12. Review (P0)
- R12.1 **Suggested reviews**: one entry per gap with status `open` or `remediating`, ordered severe → minor then oldest first: concept title, severity, minutes remaining (sum of active op `est_min`), where its items are. Actions **Start** (jumps to the first active op's stop), **Later** (no state change), **Not needed** (dismisses all its active ops, marks gap `dismissed`).
- R12.2 **Why suggested?** per gap: the question text, lecture and step, probe in words, relation in words, severity, and the score line `depth × weight × (1 − mastery) = gap_score`.
- R12.3 **Due now (N)**: `dueCards(now)`; session presents one question at a time, un-cued (no concept or lecture title before answering), with confidence; after grading shows explanation, concept, and next due date. Session can be left at any point; answered cards are already saved.
- R12.4 Empty states distinguish "nothing yet" (no cards exist) from "nothing due" (shows next due time and count).
- R12.5 Resolved gaps are listed collapsed under **Closed** with the date.
*Accept:* C5; widget tests for the three list states and a three-card session; due count drops immediately after each answer.

### R13. Concepts (P0)
- R13.1 List of all concepts grouped by tier (1–5), each with status in words and an evidence count; search by title and keywords (case-insensitive substring), results update per keystroke.
- R13.2 Concept detail: title, tier name, status line ("No observations yet" / "3 observations · proficient"; never a raw mastery float in the headline), `remedial_bridge_summary`, taught-in lecture (link), prerequisites and dependents as links, open gap if any, remedial resources (external).
- R13.3 Neighbour diagram: the concept with its direct prerequisites and dependents (max 6 each, then "+n more" linking to the list), edges drawn, each node tappable and focusable.
- R13.4 Back returns through the visited-concept history.
*Accept:* loader counts (71 concepts; tier counts 14/11/16/14/16); widget test navigates `autodiff.vjp_reverse_mode → math.jacobian → back`.

### R14. Storage and durability (P0)
- R14.1 Layout under `<app-data>/`:
  `learner_repo/state/<series_id>/learner_state.json`, `learner_repo/state/<series_id>/gap_journal.jsonl`, `learner_repo/overlays/<series_id>/LXX.overlay.json`, `learner_repo/notes/<series_id>.jsonl`, and `local/` (`settings.json`, `ui_state.json`, `predictions.json`, install records). Same relative paths and shapes as the plugin's learner repository; `local/` is never exported.
- R14.2 Every mutation is one transaction: overlays, then state (with `version + 1`), then journal append; written via temp file + fsync + rename, with a write-ahead record so a crash between files is replayed or rolled back on next start.
- R14.3 Single writer: all mutations go through one core actor; the shell never writes these files.
- R14.4 A corrupt `learner_state.json` is not overwritten: the app shows a recovery screen offering **Export data** and **Start fresh** (which moves the old tree to `learner_repo.corrupt-<timestamp>/`).
- R14.5 Unknown keys in files written by the plugin (`proposition_mastery`, `probe_history`, `active_probe`, supplemental lessons in `course.overlay.json`) are preserved on rewrite.
*Accept:* C8; crash-injection test at each write boundary leaves a state that loads and validates; round-trip test on a plugin-written state keeps unknown keys byte-equal after a mutation.

### R15. Settings and data (P0)
- R15.1 Appearance: theme `System | Light | Dark`; reading size 5 steps (UX §9.1); both apply immediately and persist.
- R15.2 Storage: per-course text size, media cached/total, Download all, Remove media, Remove course.
- R15.3 Data: **Export my data** writes a `.zip` of `learner_repo/` via the platform save/share dialog; **Import data** restores such a zip after confirmation (replaces current, old tree kept as in R14.4); **Reset progress** per course (typed confirmation: the course title).
- R15.4 About: version, course commits, licences (fonts, packages), privacy statement (UX §8.7 copy).
*Accept:* export → reset → import restores an identical `learner_state.json`.

### R16. Notes (P1)
- R16.1 On any step: **Add note** (title optional ≤ 200, body ≤ 24,000 chars, plain markdown-lite), anchored `{kind: "segment", lecture_id, segment_id}`; edit and delete.
- R16.2 A step with notes shows a count; lecture detail lists that lecture's notes; records use the plugin's note shape (`note_id` matching `^N-[0-9a-z]{6,12}-[0-9a-f]{8}$`, `author: "human"`, `scope = series_id`), one JSON object per line, rewrite-on-change with the same atomic write.
*Accept:* file validates against the plugin's note validator rules (ported as a unit test); note survives restart.

### R17. AI tutor (P1)
- R17.1 Off until a key is saved. Settings → AI tutor: paste key, **Test key** (one minimal API call), model choice, **Remove key**. The key lives only in the OS secure store (Keychain, Keystore, Credential Manager, libsecret), is passed to the core per call, and is never written to files, logs, exports or crash reports.
- R17.2 When enabled, after the local result (R9.5) the core calls the Claude Messages API with: the question, frozen pin, the step's title and `tutor_context` (≤ 900 chars), objective, lecture tier, candidate and lecture concepts (≤ 60), local analysis, next lectures with anchor rules. Not sent: notes, reasoning text from other answers, other questions, mastery history beyond the candidate concepts, identifiers of the device or learner.
- R17.3 Response = streamed answer text (markdown-lite, Unicode maths, no LaTeX) plus one structured proposal (tool call whose input schema is `proposal.schema.json`).
- R17.4 The proposal passes `validateProposal` (strict key allowlists; unknown key rejects the whole proposal; ids, tiers, mastery, severity, status never accepted from the model) and Stage 2 reconciliation (spec 02 §3.3–3.4: re-score from `mastery_before`, downgrades, slot identity, upsert over local ops, `dismissed_reason: "learner"` final). `insert_lesson`, `detected_propositions`, `proposed_propositions` are recorded in `tutor.skipped` with reason `unsupported_in_app_v1` and otherwise ignored.
- R17.5 Outcome shown on the question: **Plan updated** / **Suggestion withdrawn** / **Reviewed, no change** / **Tutor reply could not be used** (invalid proposal; the answer text is still shown; local plan stands).
- R17.6 Failures never lose the question or the local plan: offline → "Tutor unavailable offline. Your question is saved."; 401 → "Key rejected"; 429/5xx → **Try again**. No automatic resend.
- R17.7 The answer text is stored with the question (`answer_md`, device-local in `local/answers/<question_id>.md`), shown in Your questions.
*Accept:* core tests with a mocked HTTP server for each outcome; the plugin's proposal-validation test cases (`test/`) that apply to the v1 op set, ported; key absent from every file under `<app-data>` after a session (grep test).

### R18. Offline and network (P0)
- R18.1 The app makes network requests only to: `raw.githubusercontent.com` (or the archive host under D1), the catalog URL (R1.6), and `api.anthropic.com` (R17, only with a key). External links leave the app.
- R18.2 Connectivity is detected by request outcome, not a reachability probe. Offline is shown only where it matters (uncached media, install, tutor), never as a global banner.
- R18.3 No telemetry, analytics, crash upload, account or sign-in.
*Accept:* integration test with all outbound connections refused: J1 (text), J2, J3 pass on an installed course.

### R19. Adaptive layout (P0)
- R19.1 Layout class follows window width at every frame (resize, rotation, iPad split view, Stage Manager); switching class keeps the cursor, scroll position, composer draft, gate text, quiz selection and playing media.
- R19.2 No horizontal page scrolling at any width ≥ 320 px; only code blocks, tables and zoomed images pan horizontally.
- R19.3 All features exist in all classes except R8.2 (expanded only) and keyboard shortcuts (hardware keyboard only).
*Accept:* widget tests pump 320, 360, 599, 600, 820, 1023, 1024, 1440 px widths over Study, Course, Review, Concepts; resize mid-composer keeps the draft.

### R20. Accessibility (P0)
- R20.1 Text scaling to 200 % with no clipped or overlapping text and all actions reachable.
- R20.2 Contrast: text ≥ 4.5:1, large text and meaningful non-text ≥ 3:1, both themes (token table UX §9.2 is pre-verified).
- R20.3 Every control has a screen-reader label, role and state; step changes are announced; media have text alternatives (`alt`, `transcript_md`).
- R20.4 Touch targets ≥ 48×48 dp on touch, ≥ 32×32 px with pointer; full keyboard operation on desktop with a visible focus ring.
- R20.5 Severity, status and correctness are never conveyed by colour alone.
- R20.6 Reduced motion honoured (UX §9.5).
*Accept:* Flutter semantics tests (`meetsGuideline` for tap target, labelled tap target, text contrast) on every screen; 200 % text-scale widget tests at 360 px.

### R21. Performance (P0)
- R21.1 Cold start to last position ≤ 2 s on a mid-range phone; step change ≤ 100 ms; course load (24 lectures + graph) ≤ 500 ms in the core.
- R21.2 Core calls never block the UI isolate; long operations report progress streams.
*Accept:* core benchmarks in CI for load and `analyzeQuestion`; frame timing checked manually on one phone before release.

---

## 6. Form-factor differences

| Area | Compact (< 600) | Medium (600–1023) | Expanded (≥ 1024) |
|---|---|---|---|
| Primary navigation | Bottom bar, 3 destinations | Rail, icons | Rail, icons + labels |
| Lecture outline | Bottom sheet | Side sheet over content | Persistent left pane (collapsible) |
| Ask | Non-modal bottom sheet | Right side sheet | Docked right panel, content reflows |
| Review stop, notes, why-suggested | Inline in the column | Inline | Margin column beside the text |
| Code, tables | Horizontal pan + full-screen viewer | Fit when possible | Fit when possible |
| Exercises | Read, plan, self-report | Same as compact | Adds commands and paths (R8.2) |
| Concepts | List → detail page with vertical diagram | List + detail two-pane | List + detail two-pane |
| Keyboard shortcuts | If a keyboard is attached | Same | Yes, shown in tooltips |
| Media | Full-bleed width | Column width | Up to 960 px wide |
| Pointer hover states, right-click copy | No | If a pointer is present | Yes |

Device type is never checked; only window size, input modality (touch/pointer/keyboard) and, for R8.2's PowerShell form, the operating system.

---

## 7. Non-goals for v1

- Running, testing or grading code. No terminal, no sandbox, no `tests_passed`.
- Accounts, cloud sync, multi-device merge, git operations on learner data.
- Course authoring, editing, evolving or contributing; editing base lectures in any way.
- A chat interface. The tutor answers one pinned question; there is no thread, history view beyond Your questions, or follow-up.
- Tutor-written supplemental lessons; propositions UI; Paper Reader; diagnostic probe; full concept graph; inline YouTube; activity statistics, streaks, badges or any gamification.
- Notifications and reminders.
- More than English UI; right-to-left layout.
- Web build as a supported target.
- Catalog management beyond the bundled list and its refresh; arbitrary "add course by URL".

---

## 8. Build order

1. **M1 Core.** Loader (R2), gap engine and policy (C1–C4), FSRS (C5), ids (C6), timeline (C7), storage (R14), schemas (C8). Exit: all conformance tests green.
2. **M2 Study.** Install (R1), media (R3), player and rendering (R4–R8), adaptive layout (R19). Exit: J1 on Linux at three widths.
3. **M3 Adapt.** Ask (R9), overlays (R10), Review (R12), Course (R11), Concepts (R13), Settings (R15), offline (R18), accessibility and performance (R20, R21). Exit: J2, J3; P0 complete.
4. **M4 P1.** Notes (R16), tutor (R17), updates (R1.6), concept override (R9.6).

---

## 9. Decisions

All seven recommendations below were accepted. Navigation is three destinations plus the resume control (UX §3). The app's licence is GPL-3.0; code ported from the plugin is Apache-2.0, which allows that.

| # | Question | Recommendation |
|---|---|---|
| D1 | Decision 2 says "archive". The repository archive is about 55 MB because it contains all media (51 MB) and labs; "media on demand" then has no meaning and a phone's first run costs 55 MB. | Fetch the 27 text files individually at the pinned commit (2.4 MB) and media per file, as R2/R3 specify. Same trust model (HTTPS, commit-addressed). If the archive is preferred: one streamed `codeload.github.com/<owner>/<repo>/tar.gz/<commit>` request, extract text and media, skip `labs/`, `nanolm/`; R3.2–R3.5 reduce to "already offline". |
| D2 | `catalog.json` has no commit field, so there is nothing to pin to. | Add optional `commit` (40-hex) per course to the catalog schema. Until merged, the app carries `assets/course_pins.json`; current pin for the flagship course: `2dc6a8d1b02239246aa709c15c527b8e0bf45f7b`. |
| D3 | Tutor default model. | Default `claude-opus-5-6`; offer `claude-sonnet-5-6` and `claude-haiku-5-5` in Settings with a one-line cost note. The learner pays, so the choice is theirs. |
| D4 | YouTube clips (77 steps): external open vs inline embed. | External in v1 (works on all six platforms, no third-party requests from the app). Inline embed later on platforms with a webview. |
| D5 | Is the AI tutor P1 (as written) or P0? | P1. The Stage 2 reducer is the largest port (the plugin's `inbox_reducer.mjs` is 2,600 lines); v1 is coherent without it and decision 4 requires the app to be fully useful without a key. |
| D6 | R4.4 marks passive steps done on Next; the plugin uses an explicit completion control. | Keep R4.4. On a phone an extra tap per step across 27 steps is the wrong cost; undo exists. |
| D7 | R9.5 shows the concept's authored `remedial_bridge_summary` as an immediate "Short explanation" even when no gap is opened. The plugin shows it only inside bridge cards. | Keep. It is the only answer a learner without a key ever gets, it is authored content, and it does not touch mastery or overlays. |
