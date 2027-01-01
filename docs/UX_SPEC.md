# Learning Studio app: UX specification (v1)

Companion to [REQUIREMENTS.md](REQUIREMENTS.md); `R…` and `D…` refer to it. All sizes are logical pixels. Copy in "quotes" or `code style` under a **Copy** heading is exact.

## 1. Character

A reading instrument for a long technical course: a well-set paper with a ruler along the top. Warm paper, ink, hairline rules, one green accent for the course's actions, one ochre for everything that is the learner's own (their pin, prediction, notes, reviews added for them). Lists and running text, not cards: the only boxed things are code, media and the learner's own material. Three recurring devices carry the identity:

- **The spine.** A two-hour lecture drawn as a ruler of its steps, each as wide as its planned minutes. It is the progress bar, the map and the way into the outline.
- **The margin.** On wide windows, reviews, notes and "why" sit beside the text like marginalia, never on top of it.
- **Fill marks.** Gap severity is a circle filling up (◔ ◑ ●), mastery is a three-bar ladder (▱▱▱ → ▰▰▰), tier is a five-bar ladder. All read without colour.

## 2. Size classes and modifiers

| Class | Window width | Typical |
|---|---|---|
| compact | < 600 | Phone portrait; iPad 1/3 split; narrow desktop window |
| medium | 600–1023 | Phone landscape; iPad portrait; iPad 1/2 and 2/3 split |
| expanded | ≥ 1024 | iPad landscape full screen; laptop |

Modifiers, independent of class: **short** = window height < 480 (phone landscape); **pointer** = a mouse or trackpad is present; **keys** = a hardware keyboard is present. Layout reacts to the window on every resize; nothing asks what device it is. All state in R19.1 survives a class change.

## 3. Information architecture

```
Library ─ (choose/install course)
└─ Course ──────── home of a course: Continue + contents by phase
   ├─ Lecture detail ─ summary, objectives, resources, questions, notes, offline
   │   └─ Study ────── the lecture player (one step at a time)
   │        ├─ Outline          ├─ Ask            ├─ Review stop
   │        ├─ Code/Table viewer└─ Diagram zoom
   ├─ Review ───── suggested reviews, due cards → Review session
   ├─ Concepts ─── list/search → Concept detail (neighbour diagram)
   └─ Settings ─── Appearance · Storage · AI tutor · Data · About
```

Destinations: **Course**, **Review**, **Concepts**. Study is not a tab; it is where Continue goes, and it is always one action away via the resume control.

| | compact | medium | expanded |
|---|---|---|---|
| Destinations | Bottom bar, 3 items, 64 high, icon + label | Left rail 72, icons, label under active | Left rail 80, icon + label |
| Library, Settings | Course top bar: course-title button (→ Library), gear (→ Settings) | Rail bottom: two icons | Rail bottom: two icons + labels |
| Resume control | Bar above the bottom bar on all three destinations: `▶ L01 · Step 9 of 27 · 81 min left` (56 high, whole bar is the target) | First rail item `▶` labelled with lecture id | Same as medium |
| Study | Full-screen route; bottom bar hidden; back chevron returns to where Study was opened from | In content area; rail stays (hidden when short) | In content area; rail stays; Focus hides rail and outline |
| Badge | Review shows count of due cards + open gaps (number, max "99+") | same | same |

With no course installed the app shows Library alone, with no navigation chrome.

## 4. Screens and states (summary)

| Screen | Attention goes to | Empty | Loading | Error / offline | Done |
|---|---|---|---|---|---|
| Library | Continue on the installed course; else Get course | "No courses yet" never occurs (catalog is bundled) | Install progress in the row | Inline under the row + Try again | Course opens |
| Course | The Continue block | Not started: block reads **Start L01** | Skeleton rules, < 300 ms no skeleton | Lecture failed to load: row says so, others work | All lectures complete: block reads "Course complete" + Review link |
| Lecture detail | Start/Continue button | No questions/notes: section omitted | – | Media offline note in Offline row | "Completed" + **Review again** |
| Study | The step's content; Next is the only filled control | – | Media progress inside the media frame only | Media offline frame (§5.5) | Recap → **Finish lecture** |
| Review | First suggested review, else due deck | §8.4 copy | – | – | §8.4 copy |
| Concepts | Search field, then the list | Search with no match: "No concept matches "…"" | – | – | – |
| Settings | – | – | Key test spinner in the button | Inline beside the control | Inline "Saved" for 2 s |

Loading rule everywhere: content that is local appears without spinners; only network work (install, media, tutor) shows progress, and it shows it in place.

## 5. Study: the lecture player

### 5.1 Layout

**Compact**
```
┌────────────────────────────────────┐
│ ‹  L01 · JAX, autodiff, tokens…  ⋮ │ top bar 48: back · lecture id + short_title · menu
│ ▮▮▮▮▮▮▮▮▯▯▯ · ▯▯▯▯▯▯▯▯▯▯▯▯▯▯▯      │ spine row 28 (one 48-high tap target with the line below)
│ 9 of 27 · 0:34–0:39 · Reading      │ step meta 20
├────────────────────────────────────┤
│ From the Jacobian to JVP, VJP and  │ step title
│ grad: one worked example           │
│                                    │
│ Body text …                        │ one scroll column, 16 side margins
│▕ code block, edge to edge         ▏│
│ …                                  │
├────────────────────────────────────┤
│  ‹        Ask about this    Next › │ action bar 64 + bottom safe area
└────────────────────────────────────┘
```
Top bar and spine scroll away with content and return on any upward scroll; the action bar never hides.

**Medium**: as compact with rail 72 on the left, 32 side margins, reading column `min(680, width − 64)` centred. Outline is a left side sheet (320, scrim). Ask per §6.1.

**Expanded**
```
┌────┬──────────────┬───────────────────────────────────────────┬─────────────┐
│rail│ OUTLINE 280  │ ▮▮▮▮▮▮▮▮▯▯▯ · ▯▯▯▯▯▯▯▯▯  9 of 27 · 0:34–0:39 │ ASK 380     │
│ 80 │ A JAX model  │───────────────────────────────────────────│ (only while │
│    │  ✓ 1 Orient… │ Step title                       ┆ margin │  open)      │
│    │  ✓ 2 Why b…  │ Reading column, max 680          ┆ 240    │             │
│    │ B Jacobians  │ …                                ┆ notes, │             │
│    │  ● 9 From t… │                                  ┆ review │             │
│    │  ◇ review 6m │───────────────────────────────────────────│             │
│    │    10 Check… │ ‹ Previous     Ask about this     Next: Check: one pass… › │
└────┴──────────────┴───────────────────────────────────────────┴─────────────┘
```
- Content width `Wc` = window − rail − outline (if open) − Ask (if open). Reading column = `min(680, Wc − 64)`, left-aligned to a 32 margin when the margin column shows, else centred.
- Margin column (240, 24 gutter) shows when `Wc ≥ 1008`; otherwise its items render inline at their anchor.
- Outline toggles with its button or `O`; width fixed at 280. Opening Ask closes the outline when window < 1520 and restores it on close.
- **Focus** (`F`, or the button at the right of the spine row): hides rail and outline, centres the column; `Esc` or `F` leaves.
- Media frames may exceed the reading column up to `min(960, Wc − 64)`.

**Short modifier** (any class): top bar, spine and meta collapse into one 40 row; the action bar becomes a 56-wide vertical strip on the trailing edge (Previous, Ask, Next stacked, each 56×56); media fits the remaining height; bottom bar is replaced by the rail.

### 5.2 The spine

- One bar per base step, width proportional to `duration_min`, minimum 3, gap 1 (compact) or 2. Total width = content width.
- States: **to do** = 6 high, 1 px `rule-strong` outline, no fill; **done** = 6 high, filled `ink-2`; **current** = 10 high, filled `accent`; `break` steps draw as a centred 4 px dot instead of a bar, so the lecture visibly has two halves.
- A review stop draws a 6 px diamond under the boundary it is anchored to: filled `mark` when it has active items, outlined when all complete.
- Meta line, mono digits: `9 of 27 · 0:34–0:39 · Reading`; with pending review time append ` · +6 min review`. Times are planned lecture minutes (`start_min`, `start_min + duration_min`) as `h:mm`.
- The whole spine + meta is one control. Tap, Enter or `O` opens the Outline. Semantics label: "Step 9 of 27, Reading, planned 34 to 39 minutes. 8 steps done. Opens outline." Pointer hover over a bar shows a tooltip with that step's number, title and minutes; clicking a bar in expanded jumps to it.

### 5.3 Outline

Solves "27 steps on a phone": the learner never scrolls a flat list of 27.

- Groups: consecutive steps sharing `objective_ids[0]` form a group titled with that objective's text (2 lines max, then ellipsis); a step with no objective joins the preceding group; leading steps with none form a group titled "Start"; a `break` is a full-width divider row "Break · 3 min"; a trailing `recap` with no objective forms "Wrap-up".
- Group header shows `done/total` and planned minutes. On open, only the group containing the current step is expanded; others are collapsed to their header (so L01 opens as about 6 rows plus one open group). Headers toggle.
- Row (56 min height): state mark (✓ done, ● current, ○ to do), number, title (2 lines max), kind icon, minutes. Review stops appear as an indented row under their anchor: `◇ Review: Jacobian matrix · 6 min` in `mark`.
- Row menu (long-press, right-click, or trailing ⋯ on keyboard focus): **Mark not done** / **Mark done**.
- Compact: bottom sheet, opens at 92 % height, drag handle, closes on select, swipe down, scrim tap or back. Medium: left side sheet. Expanded: persistent pane. Opening scrolls the current row to the vertical centre and gives it focus.
- Footer (all classes): `Lecture details` link.

### 5.4 Action bar

| Control | Spec |
|---|---|
| Previous | Icon button `‹`, label "Previous step"; disabled on the first item. Expanded shows the word "Previous". |
| Ask about this | Text button with a speech-mark icon, centred. Never filled. |
| Next | The only filled (`accent`) control on the screen. Compact/medium label "Next"; expanded "Next: <title>" truncated at 40 characters. Variants: next item is a review stop → outlined in `mark`, label "Review · 6 min"; last step → "Finish lecture". |

Step change is a 120 ms cross-fade, scroll resets to top (or the saved offset when returning), focus moves to the step title, and the title is announced. There is no horizontal swipe between steps: horizontal gestures belong to code, tables and images.

### 5.5 Step templates

Every step: title (Step title style), then content in the order below. The kind is named once, in the meta line.

| Kind | Content order | Notes |
|---|---|---|
| reading | body → Sources | Sources: plain list of resource titles with an external-link mark. |
| diagram | image frame → `notes_md` → "Description" disclosure (`alt`) | Frame: 16:9 max, `object-fit: contain`, `sunken` background; tap/Enter → zoom. |
| manim | player frame → `notes_md` → Chapters → Transcript disclosure | Controls under the frame: play/pause (56), scrubber, `0:09 / 1:10` mono, speed. Chapters: list rows, each seeks. |
| video | clip block → `notes_md` | Clip block (no thumbnail): title, "Percy Liang · Stanford Online", "Watch 0:00–5:00 · 5 min", button **Open on YouTube**. On return to the app the block shows "Back from the video? Carry on below." |
| paper | "In brief" label → `excerpt_md` → attribution (UI small, `ink-3`) → **Open source** | `section` shown before the attribution. |
| quiz | questions in order (§5.7) | |
| exercise | §5.9 | |
| break | body → timer | Timer: mono `3:00`, **Start** / **Pause**; at 0:00 shows "Break over" and nothing else happens. Next is always available. |
| recap | body → **Finish lecture** in the action bar | |

Media frame states: **not downloaded, online** → starts downloading on step entry, frame shows title, size and a determinate bar, **Cancel**; **downloading**; **ready**; **not downloaded, offline** → frame shows a crossed-cloud icon, "Not downloaded", "Connect once to download this animation (2.7 MB). The description and transcript below are available now.", with Description/Transcript expanded by default; **failed** → "Could not download." **Try again**.

### 5.6 Code and tables on narrow windows

**Code block.** `sunken` background, 4 radius, mono 13/20 (compact) or 14/22. Header row 32: language label left, **Wrap** toggle and **Copy** right. Default is no wrap with horizontal pan inside the block; a 24 px fade on the trailing edge shows there is more. On compact the block bleeds to the window edges (negative 16 margins, 16 inner padding), which gives about 46 columns at 360 wide; median line in the course is 38, 90th percentile 75. **Wrap** soft-wraps with a `↪` continuation mark and a 2-character hanging indent. A block wider than its frame shows an expand button (top-right, or double-tap): **Code viewer**, full screen, both-axis pan, pinch or `Ctrl/⌘ +/−` font size 10–20, Wrap, Copy, works in landscape. Inline code wraps at any character and never widens the page.

**Table.** Header row in UI label style, body in reading size −1, 1 px `rule` row separators, no vertical rules, cell padding 8×12. Column width: content-sized between 88 and 240, cells wrap. If total width ≤ frame, it fits. Otherwise the table pans horizontally inside its frame with the first column pinned (its trailing edge gets a 1 px `rule-strong` line while panned) and a trailing fade; compact bleeds to the edges. Expand button → **Table viewer** (full screen, both-axis pan, header row pinned, landscape). Tables are exposed to screen readers as tables with row and column headers.

### 5.7 Quiz question

```
 Check 1 of 2
 Because @jax.jit expects pure functions, …                      (prompt, body style)
 ┌ A  0 ─────────────────────────────────────────┐
 ├ B  1 ─────────────────────────────────────────┤  rows ≥ 56 high, full width,
 ├ C  2 ─────────────────────────────────────────┤  radio semantics, 1 px rule,
 └ D  4 ─────────────────────────────────────────┘  selected = 2 px accent + filled radio
 How sure are you?   ( Low )( Medium )( High )       optional, none preselected
 ▸ Explain your thinking (optional)                  expands a 3-line field, 600 max, counter from 500
 [ Check ]                                            filled only when a choice is selected
```
After **Check**: choices lock. Correct → chosen row gets `✓ Correct` (`success`), explanation appears under a "Why" label. Incorrect → chosen row gets `✕ Not quite` (`severe`), the right row gets `✓ Correct answer`, explanation appears, **Try again** (text button) resets the choices. Incorrect + High → callout above the explanation, `mark-tint` background: "You were sure of this one. That is worth a closer look." with **Ask about my reasoning**. Result announced via live region: "Correct." / "Not quite. The correct answer is C."
Keys: `1–4` or `A–D` select, `Enter` checks, `T` try again.

### 5.8 Prediction gate

Shown in place of the step's content (R7.1), under the step title.
```
 ▍Predict first                                          (3 px mark rule, mark-tint background)
 ▍Before watching: suppose a neural network loss maps n = 1,000,000,000 weights …
 ▍┌──────────────────────────────────────────────┐
 ▍│ Your prediction                              │  multiline, 3–8 lines, 600 max
 ▍└──────────────────────────────────────────────┘
 ▍How sure are you?  ( Low )( Medium )( High )
 ▍▸ Show hint
 ▍[ Commit and reveal ]     Skip and show
```
- Below the gate, where content will be: a `sunken` placeholder of the media's aspect ratio (or 96 high for text steps) labelled "Hidden until you predict or skip".
- On commit the gate collapses (200 ms) into a comparison, then the content renders beneath it: compact/medium stack "You predicted" (learner text, `mark` rule) over "Key idea" (`expected_key_idea_md`, `accent` rule); expanded with margin puts "You predicted" in the margin column beside "Key idea". Under it: **Ask about my prediction** (text button). No grading, no score.
- Skip reveals the content and the Key idea block only, with "Skipped prediction" in `ink-3`.
- Focus lands in the text field when the step opens with a pointer or keys; with touch the keyboard stays down until the field is tapped, so the prompt is readable first. `Ctrl/⌘+Enter` commits.

### 5.9 Exercise

Order: badge line (`Core · 17 min in class · 20 min homework`), **Task** (`brief_md`), **Done when** (`done_when_md`, boxed in `sunken`), **Functions** (mono chips), ▸ **Show hints**, then by class:
- compact/medium: note (UI style, `ink-2`): "Labs run on a computer. Read the task and plan your approach here; mark it done after you have run the tests." and `Starter file: labs/lecture_01/exercises.py` (mono, copyable).
- expanded: **Run it yourself** with four copyable mono lines (R8.2), each with its own Copy button, and the caption "Learning Studio does not run code. Run these in your own terminal."
- Status: segmented control `Not started · In progress · Done`, and under Done: "Self-reported".

### 5.10 Review stop

A stop is one page in the flow (one scroll), between two steps.
```
 ▍Review added for you · 6 min                               (mark rule, mark-tint header band)
 ▍You asked "what is a Jacobian?" at step 9.  Why this?
 ──────────────────────────────────────────────────────────
 Bridge: Jacobian matrix                          4 min
 <body_md> …            Resources (external links)
 [ Done ]
 ──────────────────────────────────────────────────────────
 Check 1 of 2  (quiz component)
 Check 2 of 2
 ──────────────────────────────────────────────────────────
 Skip for now            Not needed
```
- Meta line reads `Review after step 9 · 6 min`. The spine keeps step 9 current and highlights the diamond.
- **Skip for now** = Next without completing; the stop stays active. **Not needed** asks once ("Remove this review? It will not be suggested again for this question.") then dismisses all its active items (R10.3).
- **Why this?** expands the R12.2 facts in words.
- Warm-up at lecture start: header "Warm-up · 3 min" + "From your question in L01". Gate at lecture start: header "Before you start · 3 min", the checks, then result line "2 of 2. You're set." or "1 of 2. A short bridge is below." (bridge appears inline), and always **Continue to step 1**.
- Stretch card: header "Ahead of the course · 2 min", body, "Taught properly in L07" link, **Done**.
- Expanded with margin: annotations (`annotate_segment`) render in the margin beside their step rather than as a stop; bridge and checks stay in the column.
- All items complete → stop shows "Review complete ✓" and collapses to a single line on later visits.

## 6. Ask about this

### 6.1 Placement

| Condition | Container |
|---|---|
| compact; or medium with width < 840 | Non-modal bottom sheet. Opens at 46 % of height; with the keyboard up it sits on the keyboard and shrinks to header + 3-line field + Send so at least 35 % of the screen still shows the step. Drag to three detents: peek (64: pin label + draft preview), half, full. The step behind stays scrollable; the action bar is covered. |
| medium ≥ 840; any class when short | Right side sheet 360 (short: 50 % of width), no scrim, step stays scrollable. |
| expanded | Docked right panel 380; the reading column reflows left, nothing is covered. |

Closing (✕, `Esc`, back gesture, drag below peek) keeps the draft for that step until sent or cleared.

### 6.2 Composer

```
 Ask about this                                    ✕
 ◈ Step 9 · From the Jacobian to JVP, VJP and grad  (pin chip, mark outline; manim adds "· 0:09")
 ┌────────────────────────────────────────────────┐
 │ What is unclear?                               │  autofocus, 3–8 lines, 4000 max
 └────────────────────────────────────────────────┘
 Checked on this device. Nothing is sent.                       [ Ask ]
```
- With the tutor enabled the caption reads: "Checked on this device, then sent to Claude with this step's context. What is sent?" (link opens §8.7 tutor disclosure).
- Opening freezes the pin and pauses media. If the learner scrolls or the window changes, the pin does not. Navigation controls are unavailable while the composer is open except through closing it.
- `Ctrl/⌘+Enter` sends. Empty or whitespace-only disables **Ask**.

### 6.3 Result (same container, replaces the composer; the question stays visible at the top)

Order: verdict line → short explanation → what changed → actions → tutor answer (if enabled).

| Case | Verdict line (severity mark + text) | What changed |
|---|---|---|
| minor | ◔ "**<Concept>** · small gap · <relation>" | "Added after this step: 1 check (+1 min)." |
| moderate | ◑ "**<Concept>** · gap · <relation>" | "Added after this step: a 4 min bridge and 2 checks (+6 min). Added to L04: a 3 min warm-up." |
| severe | ● "**<Concept>** · deep gap · <relation>" | As moderate plus "First, 2 quick checks on what it builds on." and "L04 will start with a short check." |
| on_level, taught | ✓ "**<Concept>** is what this step teaches." | "Nothing added. Keep going; the checks ahead cover it." |
| on_level, prerequisite | ✓ "**<Concept>** · you're close on this." | "Nothing added." |
| stretch | ↗ "**<Concept>** is ahead of the course · taught in L07." | "Added after this step: a 2 min preview." |
| tangent | ○ "**<Concept>** is outside this lecture's path." | "Added to L05: a 3 min warm-up." or "Nothing added." |
| no concept / low confidence | ○ "I couldn't match this to a concept in the course." | "Your question is saved with this step." + (R9.6) **Choose a concept** |
| over cap | as its severity | "This lecture already has 30 extra minutes. These are saved but not scheduled:" + list |
| already in place | as its severity | "Its review is already in place." |

Relation words: `taught` "taught in this lecture"; `reviewed` "reviewed in this lecture"; `assumed` "assumed by this lecture"; `ancestor` "a prerequisite further back"; `future` "taught later, in L<nn>"; `unrelated` "not on this lecture's path".

**Short explanation**: label + the concept's `remedial_bridge_summary` in body style. Collapsed to 4 lines with "More" on compact.
**Actions**: gap cases → **Go to review** (filled) and **Keep reading**; other cases → **Done**; always a quiet **Ask another**.
**Tutor block** (R17): label "Tutor" + streaming text with a caret; while waiting, "Tutor is reading your question…" (no spinner over content). On completion one status line: "Plan updated: <what changed>" / "Suggestion withdrawn" / "Reviewed, no change" / "Tutor reply could not be used. The plan above stands." Errors per §8.6.

## 7. Other screens

### 7.1 Library
A list, not a grid. Each course is a block separated by a rule: title (display style), subtitle, `level · 24 lectures · 48 h`, three `highlights` as plain lines, then one action. Installed: progress line "3 of 24 lectures" + **Continue** (filled). Available: **Get course · 2.4 MB**. Others: "In development" (`ink-3`), no button. Installing: the action becomes a determinate bar with "Downloading 12 of 27" and **Cancel**. Expanded: blocks stay one column, max width 760, left-aligned at 32.

### 7.2 Course
```
 LLM Research Engineer 2027                                   ⚙        (compact: title button → Library)
 A JAX-first path from autodiff to frontier systems
 3 of 24 lectures · 6 h of 48 h
 ▍Continue · L04 Backprop by hand                                      (accent rule, accent-tint)
 ▍Step 9 of 22 · 64 min left                          [ Continue ]
 ─ Phase 1 · Foundations: JAX, autodiff, tokens…              3/4 ─
  ✓ 01  JAX, autodiff, tokens and napkin math   120 min  ▮▮▮▮▮▮▮▮▮▮  ↓
  ▸ 04  …                                       120 min  ▮▮▮▮▯▯▯▯▯▯  +6 min review
 ─ Phase 2 · Training science …                               0/4 ─   (collapsed)
```
- Phase headers are collapsible; the phase containing the Continue lecture is open, others collapsed. Header: `Phase n · <title>` + `done/total`.
- Lecture row ≥ 64 high: status mark (none = not started, ▸ in progress, ✓ completed; circles are reserved for gaps), two-digit number (mono), `short_title` (2 lines max), minutes, a mini spine (120×6, same drawing rules as §5.2 without diamonds), suffixes: `+6 min review` (`mark`), `↓` when all media is cached.
- Tap a row → Lecture detail (compact/medium: pushed page; expanded: right pane 420 beside the list, list max 720).
- Lecture detail order: id + `title`; `summary`; **[Start | Continue · Step k | Review again]**; Objectives (numbered); Builds on (`builds_on.math`, `mental_model`); Concepts taught (chips → Concept detail); Offline row ("Animations and diagrams · 7.4 MB" + **Download** / progress / "Downloaded ✓ · Remove"); Your questions; Notes; Resources.

### 7.3 Review
Single column, max 720.
1. **Suggested reviews (n)**: rows with severity mark, concept title, "6 min · in L01 after step 9", the originating question in quotes (1 line). Row actions: **Start** (filled on the first row only, text button on the rest), **Later**, **Not needed**; ▸ **Why suggested?** expands: "You asked "…" at L01 step 9 · asked what it is · reviewed in this lecture · gap. Score: 1 × 1.0 × (1 − 0.30) = 0.70."
2. **Due now (n)**: one line "7 questions · about 7 min" + **Start review**. Below it, `Next: tomorrow (3), in 4 days (5)`.
3. **Closed** (collapsed): resolved gaps with date.

**Review session** (full-screen route in compact; in-content otherwise): top `3 of 7` + thin progress rule + ✕; the quiz component with confidence always visible; after Check, below the explanation: concept title (link), "Next review: in 4 days"; **Next** (filled). End: "7 reviewed · 6 correct. Next due tomorrow." + **Done**. No concept, lecture or tier is shown before the answer.

### 7.4 Concepts
- **List** (all classes): search field pinned at top; groups "Tier 1 · Math foundations" etc. with tier ladder; row ≥ 56: mastery ladder or gap circle, title, right-aligned "L01" (taught-in) in mono.
- **Detail**: title; `Tier 2 · Functional JAX & autodiff`; status line ("No observations yet" / "3 observations · proficient" / "Open gap · moderate"); summary; **Neighbour diagram**; Taught in (link); Builds on (list); Leads to (list); Resources.
- **Neighbour diagram**: compact/medium: vertical, prerequisites in a wrapped row on top, the concept in the middle (filled `accent-tint`, 2 px `accent` outline), dependents below; straight connectors, solid to prerequisites, dashed to dependents; nodes are 48-high pills with title (2 lines max) and status mark. Expanded: horizontal, prerequisites left, dependents right, same rules. More than 6 on a side → sixth pill reads "+4 more" and scrolls to the list. Arrow keys move focus between nodes, Enter opens.
- compact: list → pushed detail. medium: list 320 + detail. expanded: list 320 + detail (diagram on top, max 720) ; no separate inspector pane.
- This is the phone answer to the concept map: a searchable list and a one-hop diagram you walk by tapping, with Back retracing the walk. There is no pannable 71-node canvas in v1.

### 7.5 Settings
Sections as a single scrolling page (compact) or section list 240 + pane (medium/expanded). Controls per R15, R17. Reading size: five-step slider labelled `A` … `A` with a live two-line preview containing prose, inline code and `∂f/∂xⱼ ≈ uᵀ·J`. API key field is obscured, shows only the last 4 characters after saving, with **Test key**, **Remove key**.

### 7.6 Notes (P1)
**Add note** in the Study top-bar menu (compact/medium) and as a margin button beside the step title (expanded). Editor: bottom sheet (compact), side sheet (medium), margin-anchored popover 320 (expanded); title field optional, body field, **Save**, **Delete**. A step with notes shows `✎ 2` in `mark` after the meta line (compact/medium) or the notes themselves in the margin (expanded).

### 7.7 Recovery
Full-screen, no navigation: "Your saved progress could not be read." + body "Nothing has been deleted. Export a copy first, then start fresh or import a backup." + **Export data**, **Import data**, **Start fresh**.

## 8. Copy

Voice: plain, second person, no exclamation marks, no praise inflation. Sentence case everywhere. "Gap" never "weakness"; "review" never "remedial"; "check" for questions inside lectures; "Tutor" for the API feature.

### 8.1 Kind names
`reading` Reading · `video` Video · `manim` Animation · `diagram` Diagram · `paper` Paper · `exercise` Exercise · `quiz` Check · `break` Break · `recap` Recap.

### 8.2 Status words
Concept: `unknown` "No observations yet" · `developing` "Developing" · `proficient` "Proficient" · `mastered` "Mastered" · `gap_open` "Open gap" · `remediating` "In review". Severity: `minor` "Small gap" · `moderate` "Gap" · `severe` "Deep gap" · `stretch` "Ahead of the course" · `tangent` "Outside this lecture" · `on_level` "On level". Probe: `definitional` "asked what it is" · `procedural` "asked how to do it" · `conceptual` "asked why" · `analytical` "asked for analysis". Pace `remedial`: one line on Course under progress, "Taking it slower while a deep gap is open."

### 8.3 Install and media
- "Get course · 2.4 MB" · "Downloading 12 of 27" · "You're offline. Connect to download this course." · "The download did not finish. Nothing was installed." · "This course needs a newer version of the app."
- "Download for offline · 7.4 MB" · "Downloaded" · "Remove downloaded media? Your progress is not affected."

### 8.4 Review empty and done states
- No gaps, no cards: "Nothing to review yet. Checks you answer and questions you ask will show up here."
- No gaps, none due: "Nothing due. Next: tomorrow, 3 questions."
- Session done: "7 reviewed · 6 correct. Next due tomorrow."
- Gap closed (inline, once, where the second correct answer happened): "Gap closed: Jacobian matrix."

### 8.5 Confirmations
- Not needed (gap): "Remove this review? It will not be suggested again for this question." **Remove** / **Keep**
- Remove course: "Remove LLM Research Engineer 2027 from this device? Your progress, questions and notes are kept." **Remove** / **Cancel**
- Reset progress: "This deletes your progress, questions and reviews for this course on this device. Type the course title to confirm."

### 8.6 Tutor errors
Offline: "Tutor unavailable offline. Your question is saved." · 401: "Claude rejected the key. Check it in Settings." · 429: "The tutor is rate-limited right now." **Try again** · other: "The tutor could not answer." **Try again**.

### 8.7 Privacy (Settings → About, and linked from the composer)
"Your progress, answers, questions and notes are stored on this device only. There is no account and nothing is uploaded. The app downloads course files from GitHub. If you add a Claude API key, each question you ask is sent to Anthropic with the step you were on; nothing else is sent. Video links open in YouTube, outside this app."
Tutor disclosure (**What is sent?**): "Sent: your question, the step's title and summary, the concepts this lecture covers, and what the on-device check found. Not sent: your notes, your other questions, your answer history, anything identifying you or this device."

## 9. Design system

### 9.1 Type

All fonts are bundled (SIL OFL 1.1); no system or network fonts.

| Role | Family | Why |
|---|---|---|
| Reading, titles | **Noto Serif** (variable, roman + italic) | Screen-first serif; covers every superscript, subscript and modifier letter the course uses (ᵀ ᵢ ⱼ ⁻¹ ₙ) in one face, so `Wᵀ` never mixes fonts. |
| Maths fallback | **STIX Two Math** | Supplies the 26 operators and arrows Noto Serif lacks (→ ∂ ∇ ∈ ∑ ≈ ≤ ⊗ ⟨ ⟩ …) in a matching serif. |
| Code, numerals, ids | **JuliaMono** (Regular, Bold) | Monospace built for scientific Unicode; covers all 118 non-ASCII code points of the course on its own. |
| UI | **IBM Plex Sans** (variable) | Compact, technical, distinct from the reading face; labels and buttons only. |

Fallback chains (Flutter `fontFamilyFallback`): reading `Noto Serif → STIX Two Math → JuliaMono`; UI `IBM Plex Sans → Noto Serif → STIX Two Math`; code `JuliaMono`. Verified against the course text: reading chain 118/118, code 118/118 (Noto Serif alone misses 26, JetBrains Mono 34, IBM Plex Mono 64, Source Serif 4 33). R5.2's test keeps this true for future courses.

Reading size `R`: default 17 (compact) / 18 (medium, expanded); Settings steps −2, −1, 0, +2, +4; multiplied by the OS text scale.

| Style | Font | Size / line | Weight | Use |
|---|---|---|---|---|
| Display | Noto Serif | 28 / 34 (compact 24 / 30) | 600 | Course title, Library titles |
| Step title | Noto Serif | 24 / 30 (compact 22 / 28) | 600 | One per step |
| Heading | Noto Serif | R+2 / 1.35 | 600 | In-content headings, section labels in detail pages |
| Body | Noto Serif | R / 1.6 | 400 | All course prose; bold 700, italic true italic |
| Body small | Noto Serif | R−1 / 1.5 | 400 | Tables, margin items, attributions |
| UI label | IBM Plex Sans | 14 / 20 | 500 | Rows, chips, captions |
| UI small | IBM Plex Sans | 12 / 16 | 500 | Meta, badges (never below 12) |
| Button | IBM Plex Sans | 15 / 20 | 600 | All buttons |
| Mono meta | JuliaMono | 12 / 16, tabular | 400 | Spine meta, times, lecture numbers |
| Code | JuliaMono | 13 / 20 (compact), 14 / 22 | 400 | Blocks; inline code at 0.88 em on `sunken`, 2×4 padding |

Measure: 680 max. Paragraph spacing 0.8 em. Lists indent 24. No justified text, no hyphenation. Numerals tabular in anything that updates.

### 9.2 Colour tokens

Contrast figures are against `paper`; every text token is ≥ 4.5:1 on `paper`, `surface`, `sunken` and both tints in both themes (computed).

| Token | Role | Light | Dark |
|---|---|---|---|
| `paper` | Window background, reading ground | `#FAF8F3` | `#15171A` |
| `surface` | Sheets, panels, fields | `#FFFFFF` | `#1B1E22` |
| `sunken` | Code, media frames, placeholders, inline code | `#F1EEE6` | `#101214` |
| `rule` | Hairlines, separators (decorative) | `#DDD8CC` | `#2E3338` |
| `rule-strong` | Control outlines, to-do spine bars (≥ 3:1) | `#8C877B` 3.4 | `#737A82` 4.1 |
| `ink` | Body text, titles | `#1A1916` 16.6 | `#E8E5DE` 14.3 |
| `ink-2` | Secondary text, done spine bars | `#45423B` 9.4 | `#C4C0B7` 9.9 |
| `ink-3` | Meta, captions, disabled labels | `#66625A` 5.7 | `#9A968D` 6.1 |
| `accent` | Course actions: Next, Continue, links, current step, selection | `#0B5D54` 7.3 | `#6FC7B4` 9.0 |
| `on-accent` | Text on filled accent (figure is against `accent`) | `#FFFFFF` 7.8 | `#0A1F1C` 8.6 |
| `accent-tint` | Continue block, selected row, key idea | `#DCEDE9` | `#17332F` |
| `mark` | The learner's own: pin, prediction, notes, reviews added for them | `#8A5200` 6.0 | `#E0B15A` 9.1 |
| `mark-tint` | Gate, review-stop header, callouts | `#F6E9D2` | `#33290F` |
| `success` | Correct | `#1E6B3A` 6.2 | `#7FCB95` 9.3 |
| `sev-minor` | Small gap | `#6B5E2E` 6.1 | `#CDBB72` 9.4 |
| `sev-moderate` | Gap | `#9A4A0A` 5.9 | `#F0A063` 8.5 |
| `sev-severe` | Deep gap; incorrect; destructive | `#A1241F` 7.1 | `#F28B82` 7.5 |
| `stretch` | Ahead of the course | `#3B4BA0` 7.3 | `#A5B4FF` 9.0 |

Syntax (on `sunken`): keyword `accent`; string `mark`; number `stretch`; decorator `sev-moderate`; comment `ink-3` italic; everything else `ink`.
Focus ring: 2 px `accent`, 2 px offset, on every focusable element, pointer or keys. Selection highlight: `accent-tint`. Scrim: `#000000` at 40 %. Theme follows the OS unless overridden; dark is not pure black, to keep long-session contrast comfortable.

### 9.3 Marks that work without hue

| Meaning | Mark | Always paired with |
|---|---|---|
| Small gap / gap / deep gap | 12 px circle a quarter / half / fully filled (◔ ◑ ●) and a left rule 2 / 3 / 4 px | the words in §8.2 |
| On level / ahead / outside | ✓ / ↗ / dashed hollow circle | words |
| Mastery: none, developing, proficient, mastered | three-bar ladder, 0 / 1 / 2 / 3 filled | status word in detail views |
| Tier 1–5 | five-bar ladder, n filled | "Tier n" |
| Step: to do / current / done | hollow short bar, tall filled bar, filled short bar; ○ ● ✓ in lists | – |
| Correct / incorrect | ✓ / ✕ with the words | – |
| Learner's own vs course | 3 px leading rule + tint vs none | header text ("Review added for you", "You predicted") |

In greyscale and for all common colour-vision deficiencies every state above remains distinguishable by shape, fill or weight.

### 9.4 Space, shape, elevation
Grid 4: `4 8 12 16 24 32 48 64`. Page margins: 16 compact, 32 otherwise. Section spacing 32; between paragraphs per §9.1; list rows separated by a 1 px `rule`, not by gaps or boxes. Radius: 4 (code, chips, fields, buttons), 12 (top corners of bottom sheets), 0 elsewhere. Elevation: none on the page; sheets and the docked Ask panel get a 1 px `rule` edge, and floating sheets one soft shadow (`0 4 24`, 12 % black). Icons: outlined, 1.5 px stroke, 24 box (20 in dense rows), from a single bundled set; every icon-only control has a tooltip (pointer) and a semantics label.
Targets: touch ≥ 48×48 with ≥ 8 between adjacent targets; pointer ≥ 32×32. The action bar, choice rows and chapter rows are ≥ 56 high.

### 9.5 Motion
| Use | Duration, curve |
|---|---|
| Press, selection, toggle | 120 ms, ease-out |
| Step change | 120 ms cross-fade; no slide |
| Sheets, panels, outline, disclosure, gate collapse | 200 ms, ease-out (in), 160 ms ease-in (out) |
| Spine current-bar move | 200 ms, ease-in-out |
| Progress | Determinate bars only; indeterminate only for Test key and first tutor token (a three-dot pulse) |

Nothing moves on its own: no autoplay, no auto-advance, no animated illustrations, no celebration. With reduced motion (OS setting): all of the above become instant (0 ms) except determinate progress; the tutor's streamed text appears in sentence chunks instead of a moving caret.

## 10. Accessibility

- **Text scale.** Layouts are tested at OS scale 200 % × reading size +4 at 360 wide. At ≥ 160 %: the action bar stacks to two rows (Previous + Ask, then full-width Next); choice rows grow; the meta line wraps; the bottom bar keeps icons and drops to single-line labels with ellipsis; the rail drops labels. Nothing is clipped, truncated titles get a full-text semantics label, and the Code/Table viewers honour the scale.
- **Screen readers.** Headings: step title is the page's level-1 heading; in-content headings follow. Landmarks: navigation, main, complementary (outline, Ask, margin). Reading order in expanded: spine → title → column → margin → action bar. Spine label per §5.2. Maths is read as the Unicode text; code blocks are announced "Code, Python, 12 lines" and are navigable by line. Diagrams use `alt`; animations offer the transcript as their text alternative, announced as available. Gate placeholder: "Content hidden until you predict or skip." Live regions: quiz verdict, Ask verdict line, download completion, "Step 10 of 27, Check".
- **Keyboard.** Every action is reachable with Tab/Shift+Tab, activates with Enter or Space, and has a visible focus ring. Sheets trap focus and return it to their opener; the docked Ask panel does not trap. Shortcuts (§11) are inactive while a text field has focus, except those with `Ctrl/⌘` and `Esc`.
- **Contrast and colour.** Tokens per §9.2; §9.3 guarantees non-colour cues. Disabled controls keep ≥ 3:1 and say why in a tooltip or adjacent text where it is not obvious.
- **Motion and time.** §9.5. The break timer never expires anything. No time limits anywhere.
- **Pointer and touch.** No action requires a gesture: every swipe, pinch, long-press and drag has a button or menu equivalent (sheet close buttons, zoom +/−, row ⋯ menu, viewer font size buttons).

## 11. Keyboard shortcuts (keys modifier)

| Keys | Action | Where |
|---|---|---|
| `→` or `N` / `←` or `P` | Next / Previous | Study |
| `O` | Outline open/close | Study |
| `/` | Ask about this | Study |
| `F` | Focus on/off | Study, expanded |
| `Space` / `K` | Play/pause | Animation step |
| `J` / `L` | Back / forward 5 s | Animation step |
| `1–4` or `A–D` | Select choice | Step or session with one unanswered question in view; otherwise the focused question |
| `Enter` | Check / activate | |
| `T` | Try again | Question |
| `Ctrl/⌘+Enter` | Send question; commit prediction; save note | Composer, gate, note |
| `Esc` | Close sheet, viewer, Ask, Focus | Anywhere |
| `Ctrl/⌘+1 / 2 / 3` | Course / Review / Concepts | Anywhere |
| `Ctrl/⌘+R` | Resume lecture | Anywhere |
| `Ctrl/⌘+F` | Focus search | Concepts |
| `Ctrl/⌘+,` | Settings | Anywhere |
| `Ctrl/⌘ +` / `−` / `0` | Reading size up / down / default | Anywhere |
| `?` | Shortcut list (sheet) | Anywhere |

Tooltips on pointer hover show the shortcut after the label ("Next step  →").

## 12. iPad, split view, landscape

- **iPad full screen, landscape**: expanded. Portrait: medium. Touch targets stay ≥ 48 regardless of class; with a trackpad the pointer rules add hover and tooltips, and with a keyboard §11 applies.
- **Split View / Slide Over / Stage Manager**: the class follows the window. 1/3 split and Slide Over are compact (the full phone layout, including the bottom sheet Ask); 1/2 is compact on 11-inch, medium on 13-inch; 2/3 is medium. Dragging the divider re-lays out live with no reload: the outline pane becomes a sheet (closed), the docked Ask panel becomes the bottom or side sheet (kept open, same draft, same pin), the margin column folds inline at its anchors, the playing animation keeps playing.
- **Beside a terminal or notebook** (the expected laptop and iPad use): at compact width on desktop the player is fully usable; R8.2's commands appear only in expanded, so at narrower desktop widths the exercise shows the file path and the note "Widen the window to see the commands."
- **Phone landscape** (medium + short): §5.1 short layout. Intended for animations, diagrams, wide code and tables; the Code/Table viewers and diagram zoom use the full screen with a single ✕. The composer is a right side sheet at 50 % so the keyboard does not cover the step.
- **Safe areas**: content respects notches and the home indicator; the action bar and bottom bar extend their background under the home indicator with controls above it.
- **Desktop window minimum**: 320×480. Window size and position are restored on launch.

## 13. Component inventory

Implement once, reuse everywhere: `Spine` (full, mini), `OutlineList`, `ActionBar` (horizontal, vertical), `MarkdownLite` (with `CodeBlock`, `DataTable`, viewers), `MediaFrame` (diagram, animation, clip; five states), `QuizQuestion`, `ConfidencePicker`, `PredictionGate`, `ReviewStop` (bridge, checks, warm-up, gate, stretch), `ExercisePanel`, `AskSheet` (three containers, composer + result), `SeverityMark`, `MasteryLadder`, `TierLadder`, `NeighbourDiagram`, `OwnBlock` (mark rule + tint container), `ResumeBar`, `AdaptiveScaffold` (bar/rail, sheets vs panes, margin column). Each takes the size class and modifiers from one `LayoutInfo` inherited value computed from the window; no component reads screen size or platform itself.
