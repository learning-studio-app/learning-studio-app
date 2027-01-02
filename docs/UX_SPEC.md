# Learning Studio app: UX specification

Companion to [REQUIREMENTS.md](REQUIREMENTS.md); `R…` refers to it. All sizes are logical pixels. Copy in "quotes" or `code style` under a **Copy** heading is exact.

## 1. Character

Learning with a teacher who has the course open in front of you both. The page is what the teacher is showing; the dock under it is where you answer. It is not a chat log and not a reader with an assistant beside it: the teacher's voice sits at the top of every page, the authored material fills the page, and the learner moves on by replying.

Warm paper, ink, hairline rules. Lists and running text, not cards. Three voices, told apart by typeface and a rule, never by bubbles or avatars:

| Voice | Set in | Marked by |
|---|---|---|
| **The course** (authored material) | Reading serif on paper | Nothing. It is the page. |
| **The teacher** | UI sans, `ink` | The teacher mark (a small `accent` open-book circle, §6.2) before the first line, and a source: `from the course`, `on-device check`, or the model's name. No rule beside it |
| **The learner** (replies, predictions, notes, reviews added for them) | UI sans, `ink` | 3 px `mark` rule and `mark-tint` ground |

Recurring devices:
- **The spine.** A two-hour lesson drawn as a ruler of its steps, each as wide as its planned minutes: progress bar, map and way into the outline.
- **The dock.** One place, always at the bottom, where the teacher's current question and the learner's replies live. It rises into the conversation when there is one.
- **The margin.** On wide windows, notes and "why" sit beside the text like marginalia.
- **Fill marks.** Gap severity is a circle filling up (◔ ◑ ●), mastery a three-bar ladder, tier a five-bar ladder. All read without colour.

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
└─ Today ───────── the teacher meets you: where you are, what is waiting, what next
   ├─ Lesson ───── the teacher leads you through one lecture, a page at a time
   │    ├─ Outline        ├─ Conversation (per page)   ├─ Review stop
   │    ├─ Code/Table viewer   └─ Diagram zoom
   ├─ Course ───── contents by phase → Lesson detail (summary, objectives, offline, questions, transcript, notes)
   ├─ Review ───── suggested reviews, due cards → Review session
   ├─ Concepts ─── list/search → Concept detail (neighbour diagram)
   └─ Settings ─── Teacher model · Appearance · Storage · Data · About
```

Destinations: **Today**, **Course**, **Review**, **Concepts**. The app opens on Today. A lesson is entered from Today or Course and is not a tab.

| | compact | medium | expanded |
|---|---|---|---|
| Destinations | Bottom bar, 4 items, 64 high, icon + label | Left rail 72, icons, label under active | Left rail 80, icon + label |
| Library, Settings | Today top bar: course-title button (→ Library), gear (→ Settings) | Rail bottom: two icons | Rail bottom: two icons + labels |
| Lesson | Full-screen route; bottom bar hidden; back chevron returns to Today | In content area; rail stays (hidden when short) | In content area; rail stays; Focus hides rail and outline |
| Badge | Review shows count of due cards + open gaps (number, max "99+") | same | same |

With no course installed the app shows Library alone, with no navigation chrome.

## 4. Screens and states (summary)

| Screen | Attention goes to | Empty | Loading | Error / offline | Done |
|---|---|---|---|---|---|
| Library | Get course, or Continue | Never empty (catalog is bundled) | Install progress in the row | Inline under the row + Try again | Course opens on Today |
| Today | The teacher's greeting, then its first reply button | First run: course introduction + **Start L01** | None (local) | – | Course complete: says so, offers Review |
| Lesson | The teacher's line, then the material; the move-on reply is the only filled control | – | Media progress inside the media frame; model reply streams in the conversation | Media offline frame (§5.5); model failure line (§8.6) | Recap → **Finish lesson** |
| Course | The lesson list | – | – | A lesson that failed to load says so in its row | – |
| Lesson detail | Start/Continue | Empty sections omitted | – | Offline row note | "Completed" + **Review again** |
| Review | First suggested review, else due deck | §8.4 copy | – | – | §8.4 copy |
| Concepts | Search field, then the list | "No concept matches "…"" | – | – | – |
| Settings → Teacher model | The provider choice, then Test | "From the course only" explained | Spinner inside Load models / Test | Inline result line per R17.5 | "In use" on the active profile |

Loading rule everywhere: what is local appears without spinners; only network work (install, media, model) shows progress, and shows it in place.

## 5. Lesson

### 5.1 Layout

A lesson has two parts side by side in meaning: **the page** (spine → step title → teacher's line → the material → dock) and **the conversation panel** (§6.1), which holds everything the learner and the teacher say to each other. The page never grows when they talk.

**Compact (phone), panel closed**
```
┌────────────────────────────────────┐
│ ‹  L01 · JAX, autodiff, tokens…  ⋮ │ top bar 48: back · lesson · menu (Outline, Pace, Add note, Lesson details)
│ ▮▮▮▮▮▮▮▮▯▯▯ · ▯▯▯▯▯▯▯▯▯▯▯▯▯▯▯      │ spine 28
│ 9 of 27 · 0:34–0:39 · Reading      │ meta 20
├────────────────────────────────────┤
│ From the Jacobian to JVP, VJP and  │ step title (serif)
│ grad: one worked example           │
│ ◍ This is where you meet           │ teacher's line (sans, teacher mark)
│   Computational graphs. The check  │
│   right after this covers it.      │
│ One function, three objects. Take  │ the material (serif), as authored
│▕ code block, edge to edge         ▏│
├────────────────────────────────────┤
│ Take your time.       That lost me │ prompt 36: teacher's prompt + first quick reply
│ ‹ ( ◍ Ask your teacher      🎤 ) Continue › │ dock row 64 + safe area
└────────────────────────────────────┘
```
**Compact, panel at half** (and **full**: the sheet's top edge sits under the status bar, the page is covered)
```
┌────────────────────────────────────┐
│ ‹  L01 · JAX, autodiff, tokens…  ⋮ │
│ From the Jacobian to JVP, VJP and  │ page stays live: scrolls, selects, plays
│ grad: one worked example           │
╭────────────── ━━ ──────────────────╮ sheet: full app width, radius 16, handle
│ ◍ Teacher · from the course   ⋮  ✕ │ header 48
│ ─────── Step 9 · From the Jac… ─── │ step divider
│                 ( what is a Jacobian? ) │ learner bubble, right
│ ◍ Teacher                          │ teacher reply, plain, full width
│ For f: ℝⁿ → ℝᵐ the Jacobian …      │
│ ┌ ◑ Jacobian matrix · gap ───────┐ │ card
│ └ Go to review · 6 min   Later ──┘ │
│ (That lost me) (Explain it differently) │ suggestion chips
│ ( Ask or reply…             🎤  ↑ ) │ message box, above the keyboard
└────────────────────────────────────┘
```
Top bar and spine scroll away with content and return on any upward scroll; the dock row never hides. At half the dock is covered by the sheet; the move-on reply is reached by closing the sheet (or saying "next").

**Medium (iPad portrait)**: the page as compact with rail 72, 32 side margins, reading column `min(680, width − 64)` centred; the dock spans the column. Outline is a left side sheet (320, scrim). The panel is the same bottom sheet, edge to edge across the whole window **including over the rail**; its content is a centred column of max 720.
```
┌──┬─────────────────────────────────────┐
│ra│ spine · 9 of 27 · Reading           │
│il│   Step title                        │
│  │   ◍ Teacher's line                  │
│  │   Material, column ≤ 680            │
╭──┴──────────────── ━━ ─────────────────╮
│      ◍ Teacher · Claude Opus 5.6  ⋮ ✕  │  sheet over rail and page
│      thread, column ≤ 720              │
│      ( Ask or reply…          🎤  ↑ )  │
└────────────────────────────────────────┘
```
**Expanded (iPad landscape 1024–1279)**: rail · page · panel. The outline is a sheet opened from its button.
```
┌────┬───────────────────────────────────────┬──────────────────┐
│rail│ ☰  ▮▮▮▮▮▯▯▯ · ▯▯▯   9 of 27 · Reading │ ◍ Teacher  ⋮  »  │
│ 80 │ Step title                            │ ── Step 9 ─────  │
│    │ ◍ Teacher's line                      │     ( question ) │
│    │ Material, column ≤ 680                │ ◍ reply …        │
│    │                                       │ [card]           │
│    ├───────────────────────────────────────┤ (chips)          │
│    │ ‹ Previous   Take your time.  Continue ›│ ( Ask… 🎤 ↑ )  │
└────┴───────────────────────────────────────┴──────────────────┘
                                               panel 320–480
```
**Expanded (laptop, ≥ 1280)**: rail · outline · page · panel.
```
┌────┬────────────┬──────────────────────────────────────┬────────────────────┐
│rail│ OUTLINE 280│ ▮▮▮▮▮▮▯▯▯ · ▯▯▯    9 of 27 · Reading │ ◍ Teacher · from   │
│ 80 │ A JAX model│ Step title                            │   the course  ⋮ »  │
│    │  ✓ 1 Orien…│ ◍ Teacher's line                      │ ── Step 9 ───────  │
│    │ B Jacobians│ Material, column ≤ 680                │      ( question )  │
│    │  ● 9 From… │ …                                     │ ◍ reply …          │
│    │  ◇ review  │                                       │ [card]             │
│    │   10 Check…│───────────────────────────────────────│ (chips)            │
│    │            │ ‹ Previous  Take your time. Continue ›│ ( Ask or reply… 🎤 ↑ )│
└────┴────────────┴──────────────────────────────────────┴────────────────────┘
```
- The panel is part of the layout in expanded, from under the window's top edge to the bottom, with a 1 px `rule` on its leading edge. Width: default `clamp(320, 30 % of window, 380)`, resizable 320–480 by dragging its leading edge (or `Ctrl/⌘+Shift+←/→`, 20 px a step), remembered. Collapsed it leaves a **teacher button** (◍, 40, with an unread dot) at the trailing end of the page's spine row.
- Content width `Wc` = window − rail − outline (if docked) − panel (if open). Reading column = `min(680, Wc − 64)`, centred. The outline docks only when the window is ≥ 1280 **and** `Wc ≥ 560` with it docked; otherwise it is a sheet from the ☰ button.
- Margin column (240, 24 gutter) shows when `Wc ≥ 1008` (in practice: panel collapsed on a wide window); otherwise its items render inline at their anchor.
- The dock spans the page, not the panel: Previous · the teacher's prompt (one line, `ink-2`) · move-on reply. It holds no text field in expanded.
- **Focus** (`F`): hides rail, outline and panel, centres the column; the teacher button stays.
- Media frames may exceed the reading column up to `min(960, Wc − 64)`.

**Short modifier** (height < 480): top bar, spine and meta collapse into one 40 row; the dock becomes a 56-wide vertical strip on the trailing edge (Previous, teacher button, move-on; each 56×56); the teacher button opens the panel as a trailing side sheet at 50 % width, full height; media fits the remaining height.

**On my own pace** (R4.9): no teacher's line and no prompt; the panel starts collapsed (expanded) or closed (narrow) and its bar reads "Ask".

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
- Footer (all classes): `Lesson details` link.

### 5.4 The dock

The dock is how the learner moves; the panel is how they talk.

| Part | Spec |
|---|---|
| Previous | Icon button `‹` (48; the word "Previous" in expanded). Disabled on the first page. |
| Teacher's prompt | Teacher voice, `ink-2`, one line (two in medium). Narrow: on its own 36 row above the dock row, with the first quick reply (text button) at its trailing end. Expanded: inside the dock row between Previous and the move-on reply; the quick replies are the panel's suggestion chips, and when the panel is collapsed the first one shows after the prompt. |
| Ask bar (narrow only) | A pill that looks like the message box at rest: 44 high, radius 22, `surface`, 1 px `rule-strong`; teacher mark, "Ask your teacher", microphone at its trailing end where voice exists; an unread dot on the mark when the teacher has said something the learner has not seen. Tap: panel to half with the message box focused. Pull up: half without the keyboard. Microphone: starts a voice session without opening (§6.6.2). |
| Move-on reply | The only filled (`accent`) control on the screen, trailing. Labels per R22.2: "Continue", "Skip checks" (outlined, not filled), "Review · 6 min" (outlined in `mark`), "Finish lesson". Absent while a prediction is uncommitted. |

- The prompt and the first quick reply are visible from the moment the page opens, panel open or not: the learner can always see what the teacher expects next and can always say **That lost me** without scrolling or opening anything.
- Moving on: 120 ms cross-fade, scroll to top (or the saved offset when returning), focus to the step title, title and teacher's line announced. There is no horizontal swipe between pages.
- With touch, the keyboard belongs to the panel's message box; the dock does not ride on it.

### 5.5 Step templates

Every page: title, the teacher's line (R22.1; omitted when the rule yields none), then the material in the order below. The kind is named once, in the meta line. The teacher's line is at most 3 sentences, teacher voice, with its source tag in UI small `ink-3` on the line below.

| Kind | Content order | Notes |
|---|---|---|
| reading | body → Sources | Sources: plain list of resource titles with an external-link mark. |
| diagram | image frame → "Description" disclosure (`alt`). `notes_md` is the teacher's line. | Frame: 16:9 max, `object-fit: contain`, `sunken` background; tap/Enter → zoom. |
| manim | player frame → Chapters → Transcript disclosure. `notes_md` is the teacher's line. | Controls under the frame: play/pause (56), scrubber, `0:09 / 1:10` mono, speed. Chapters: list rows, each seeks. |
| video | clip block. `notes_md` is the teacher's line. | Clip block (no thumbnail): title, "Percy Liang · Stanford Online", "Watch 0:00–5:00 · 5 min", button **Open on YouTube**. On return to the app the block shows "Back from the video? Carry on below." |
| paper | "In brief" label → `excerpt_md` → attribution (UI small, `ink-3`) → **Open source** | `section` shown before the attribution. |
| quiz | questions in order (§5.7) | |
| exercise | §5.9 | |
| break | timer only; `body_md` is the teacher's line. | Timer: mono `3:00`, **Start** / **Pause**; at 0:00 shows "Break over" and nothing else happens. Continue is always available. |
| recap | lesson facts (teacher, R22.6) → body → "Next time" (`handoff_md`) | Move-on reply is **Finish lesson**. |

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
After **Check**: choices lock. Correct → chosen row gets `✓ Correct` (`success`), explanation appears under a "Why" label. Incorrect → chosen row gets `✕ Not quite` (`severe`), the right row gets `✓ Correct answer`, explanation appears, **Try again** (text button) resets the choices. Incorrect + High → callout above the explanation, `mark-tint` background: "You were sure of this one. Compare your reasoning with the explanation, line by line." With a model the callout adds **Tell me your reasoning** (opens the reasoning field if empty, then R23.2c). If reasoning was already written, the model's follow-up appears in the conversation without a further tap. Result announced via live region: "Correct." / "Not quite. The correct answer is C."
Keys: `1–4` or `A–D` select, `Enter` checks, `T` try again.

### 5.8 Prediction

The teacher asks; the page waits. Shown in place of the step's material (R7.1), under the step title.
```
 ▏Before watching: suppose a neural network loss maps n = 1,000,000,000 weights to   (teacher voice:
 ▏m = 1 scalar loss. How many passes does forward mode need versus reverse mode,      the authored prompt)
 ▏and what extra resource does reverse mode pay?                    from the course
 ▍┌──────────────────────────────────────────────┐
 ▍│ Your prediction                              │   learner voice: mark rule, mark-tint
 ▍└──────────────────────────────────────────────┘
 ▍How sure are you?  ( Low )( Medium )( High )      ▸ Show hint
 ▍[ Commit and reveal ]
 ░░░░░░░░░░░░ Hidden until you predict ░░░░░░░░░░░░   sunken placeholder, media aspect ratio or 96 high
```
- Dock while waiting: prompt "A guess is fine. Being wrong here is useful." and the single quick reply **Just show me**. No filled control in the dock; **Commit and reveal** is the filled control.
- On commit (200 ms collapse): "You predicted" (learner voice) and "Key idea" (`expected_key_idea_md`, serif, `accent` rule) stacked on compact/medium, side by side with the prediction in the margin on expanded; under them the teacher's line "Here is the key idea. Compare it with yours." and `Had it · Partly · Missed it` as three text toggles. Choosing **Missed it** adds "That is what this step is for. Read on, then try the check." The other two add nothing.
- With a model, its feedback (R23.2b) streams directly under the comparison, teacher voice, tagged with the model's name; the self-rating stays the learner's.
- Then the material renders beneath. Skipping shows the Key idea block only, with "Skipped prediction" in `ink-3`.
- Focus lands in the field when the page opens with a pointer or keys; with touch the keyboard stays down until the field is tapped. `Ctrl/⌘+Enter` commits.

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
 (dock)  ▏Do this now, or come back to it?      Not needed      [ Continue ]
```
- Meta line reads `Review after step 9 · 6 min`. The spine keeps step 9 current and highlights the diamond.
- **Continue** moves on whether or not the items are complete; incomplete items stay active. **Not needed** asks once ("Remove this review? It will not be suggested again for this question.") then dismisses all its active items (R10.3).
- **Why this?** expands the R12.2 facts in words.
- Warm-up at lecture start: header "Warm-up · 3 min" + "From your question in L01". Gate at lecture start: header "Before you start · 3 min", the checks, then result line "2 of 2. You're set." or "1 of 2. A short bridge is below." (bridge appears inline), and always **Continue to step 1**.
- Stretch card: header "Ahead of the course · 2 min", body, "Taught properly in L07" link, **Done**.
- All items complete → stop shows "Review complete ✓" and collapses to a single line on later visits.

### 5.11 Why the page does not become a chat log

- **The material is never inside a message.** Readings, figures, animations, checks and labs render on the page at full width with their own components. The teacher's line is at most 3 sentences; model replies are capped (R23.4).
- **The page's teacher line is not a message.** It leads the page and is not repeated in the panel. The panel shows, under a divider for each step, only what was said at that step.
- **Talking happens beside the page, not in it.** The column does not grow; the page stays readable and usable while the panel is open.
- **One conversation per lesson, ordered by step.** Moving on adds a divider; earlier steps stay above and can be scrolled to. The model still sees only the current step's last messages (R23.3).

## 6. Conversation

### 6.1 The panel

One component, `TeacherPanel`, in two placements. It holds the lesson's whole conversation and the only message box.

| | Expanded (≥ 1024) | Narrow (compact, medium) | Short |
|---|---|---|---|
| Placement | Right-hand sheet that is part of the layout (§5.1), full height | Bottom sheet across the full app width, over the rail and bottom bar, edge to edge | Trailing side sheet, 50 % width |
| Sizes | 320–480 wide, default `clamp(320, 30 %, 380)` | Detents: **closed** (the Ask bar, §5.4), **half** (50 % of window height, at least 320), **full** (to the status bar) | Open / closed |
| Default | Open. Width and open/collapsed are remembered per device | Closed on every page | Closed |
| Chrome | 1 px `rule` on the leading edge, no shadow, no scrim | Top radius 16, drag handle 36×4 `rule-strong` in a 20 high zone, shadow level 2; no scrim at half (the page stays live), page inert at full | Scrim |
| Ground | `surface` | `surface` | `surface` |

**Header, 48.** Teacher mark (24) · "Teacher" (UI label, `ink`) · source in UI small `ink-3`: "from the course" or the model name with its host class ("llama3.2 · on this device"). Trailing: `⋮` (Lesson transcript, Clear this lesson's conversation, Teacher model, Voice) and the close control: `»` collapse in expanded, `✕` in narrow. Below the header a 1 px `rule`.

**What opens it during a lesson**
- The learner asks for it: taps the Ask bar or pulls it up (narrow), the teacher button (expanded, collapsed), a quick reply that produces a teacher turn (**That lost me**, **Explain it differently**, **Tell me your reasoning**), `/` or `R`, or speaks in a voice session.
- The teacher has something that needs an answer: an on-device result that added a review, the reply-limit question, a model failure with **Try again**. Narrow: opens to half. Expanded and collapsed: it does **not** open; the teacher button shows an unread dot and the newest line as a tooltip-sized toast (one line, 4 s) above the dock.
- It never opens because a page opened, and no model is called when it opens.

**What closes it**
- `✕` / `»`, `Esc` with the message box empty and unfocused, dragging the sheet down past half, tapping the page at **full**.
- Narrow only: the move-on reply, **Go to review**, a step link, or **Keep reading** close it to the Ask bar so the page is what the learner sees next. Expanded: it stays as it is across pages.
- Keyboard up at half: if fewer than 120 px of thread would remain, the sheet goes to full while the keyboard is up and returns to half after.

**Moving on while it is open** adds the new step's divider at the bottom and scrolls to it. The message box keeps its draft across pages and across open/close.

### 6.2 The thread

The look is the chat panel people already know: the learner's words in bubbles at the right, the teacher's replies as plain text across the width, one rounded message box at the bottom.

```
 ───────────  Step 9 · From the Jacobian to JVP, VJP and grad  ───────────
                                            ╭─────────────────────────╮
                                            │ what is a Jacobian?     │
                                            ╰─────────────────────────╯
 ◍ Teacher · Claude Opus 5.6
 A Jacobian collects every partial derivative of a vector function: row i
 is the gradient of output i. Which row would a scalar loss have?
 ┌──────────────────────────────────────────────────────────────────┐
 │ ◑ Jacobian matrix · gap · reviewed in this lesson             ▸ │
 │ Added after this step: a 4 min bridge and 2 checks (+6 min).     │
 │ [ Go to review · 6 min ]   Later                                 │
 └──────────────────────────────────────────────────────────────────┘
 ⧉  🔊  ↻ Explain it differently   ⋯
                                   ( ↓ )
 ( That lost me )  ( Give me an example )  ( Why one row? )
 ╭──────────────────────────────────────────────────────────────────╮
 │ Ask or reply…                                            🎤  ↑   │
 ╰──────────────────────────────────────────────────────────────────╯
```

**Measures.** Side padding 16 (12 under 360 wide). Thread column max 720, centred. Gap between turns by different speakers 16, within one speaker 4, above and below a divider 20. Everything on the 4 grid.

| Part | Spec |
|---|---|
| Learner message | Bubble at the trailing side, max 82 % of the column, padding 10×14, radius 16 with the bottom-trailing corner 4, ground `mark-tint`, text `ink`, UI 15/22. No name, no rule. A message still queued or waiting to send is at 60 % opacity with ✕ to withdraw. |
| Teacher message | No bubble, full column width, ground is the panel. First message of a teacher group has a name row: teacher mark 20 + "Teacher" (UI small, `ink-2`) + " · " + source (UI small, `ink-3`: "from the course", "on-device check", or the model's name). Text `ink`, UI 15/22, markdown-lite (bold, inline code on `sunken`, lists, code blocks with Copy, tables scroll sideways inside themselves). No accent rule. |
| Teacher mark | A 20/24/40 circle, ground `accent-tint`, with the app's open-book glyph in `accent`. It is the one sign for "the teacher" everywhere: panel header, name rows, the page's teacher line, the Ask bar, the teacher button. |
| Cards | Under the text of the message that carries them, full column width, 8 apart (§6.3). |
| Message actions | A row of 32 icon buttons (48 touch targets) under a teacher message, `ink-3`, `ink` on hover: Copy, Read aloud (where voice exists), **Explain it differently** (model replies, icon + label), `⋯` (Details: model, tokens in and out, host class). Always shown under the newest teacher message; under older ones on hover or focus (pointer) or by long-press / the message's `⋯` (touch). |
| Step divider | Centred label in UI small `ink-3` between two 1 px `rule` lines: "Step 9 · <title, ellipsised>". It is a button: goes to that step (narrow: closes to the bar). The current step's divider label is `ink-2` and reads "Step 9 · here". A review stop's divider reads "Review after step 9". |
| Day divider | When the date changes between two messages: "Today", "Yesterday" or "Mon 4 Jan", same style, no lines. |
| Suggestion chips | One row above the message box, scrolls sideways, max 3: pill 32 high (40 on touch), radius 16, 1 px `rule-strong`, label `accent` UI label, ground `surface`, pressed `accent-tint`. Content: the page state's quick replies other than move-on (R22.2), then a `Suggestions` card's items (§6.3) or, with a model and none offered, "Give me an example". Tapping one sends it as the learner's message. |
| Message box | One rounded box: radius 20, 1 px `rule-strong` (2 px `accent` when focused), ground `surface`, min height 48, grows to 6 lines then scrolls; placeholder "Ask or reply…" (`ink-3`); 12 from the panel's edges and bottom safe area. Inside, trailing: microphone (32, where voice exists) and **Send** (32 circle, ground `ink`, arrow in `paper`; disabled at 40 % until there is text). While a reply streams Send becomes **Stop** (same circle, square glyph). `Enter` sends with a hardware keyboard, `Shift+Enter` new line; on touch the keyboard's send key sends. 4,000 max, counter from 3,800. |
| Scroll to newest | 36 circle, `surface`, 1 px `rule-strong`, ↓ in `ink-2`, centred 12 above the chips; shown when the thread is more than 120 px from its end; carries a dot in `accent` when something arrived below. The thread follows a streaming reply only while the learner is at the end. |
| Waiting | Name row, then a three-dot pulse where the text will start. Under reduced motion: the word "Thinking…". |

**Colours** are tokens only (§9.2), so dark follows: panel `surface` (`#FFFFFF` / `#1B1E22`), bubble `mark-tint` (`#F6E9D2` / `#33290F`) with `ink`, cards `paper` (`#FAF8F3` / `#15171A`) with a 1 px `rule` border, chips and box outlines `rule-strong`, Send `ink` on which the arrow is `paper`. `accent` stays for the teacher mark, links, chip labels and the page's move-on reply.

**Opening position.** The thread opens at the current step's divider with that step's messages below it; earlier steps are above, loaded 30 messages at a time as the learner scrolls up.

**Empty.** A step with nothing said shows its divider and, if the whole lesson is empty, a centred block: teacher mark 40, "Ask me about this page." (UI title), then with a model "I'll answer from the page you're on." and without "Without a model I match your words to course ideas. **Set up a model**" (UI small, `ink-2`). The chips are below as always.

**Motion.** A new message fades in over 120 ms; nothing slides. Sheet and panel open and close in 200 / 160 ms (§9.5). Streaming text appears as it arrives. Reduced motion: all instant, and a reply appears sentence by sentence.

**Relation to the page.** The page's teacher line is not copied into the thread. The page meta shows "· n messages" when the current step has any; tapping it opens the panel.

### 6.3 Cards

A card is a bordered block inside a teacher message: ground `paper`, 1 px `rule`, radius 12, padding 12, title row in UI label. Cards are native components rendered through `a2ui_flutter` from an A2UI description; the catalog below is the only one registered. A reply carries at most 3 cards plus `Suggestions`. A card never shows a grade, a verdict or the answer to a check that is still open.

| Card | From | Content | Actions | States |
|---|---|---|---|---|
| `Result` | core only | The on-device result: severity mark + verdict line (table below), short explanation (4 lines, **More**), what changed | Gap cases: **Go to review · n min** (outlined `mark`) and **Later**. No-match without a model: **Choose a concept**, **Set up a model** | Collapsed to its verdict line with ▸ when a model reply sits above it (R23.10); expanded otherwise; "Plan updated" / "No change" heading when it follows a model's `@@concept` |
| `LostMe` | core only | "Which one feels shaky?" and up to 4 concepts (title + mastery ladder or gap circle) | One button per concept, **None of these** | Answered: the chosen row stays marked, the rest disabled |
| `Check` | model or core, `quiz_id` | Header "Check from the lesson · step 10", then the §5.7 question component | Choices, confidence, **Check**, then **Try again** where allowed | Open → selected → graded (verdict and authored explanation). Already answered on its step: shown read-only with that result. Graded by the core and recorded as on its step |
| `StepLink` | model or core, `segment_id` | Kind icon, "Step 7 · The Jacobian matrix", minutes, status mark | The row is a button: go to the step | Current step: "You are here", disabled |
| `Concept` | model, `concept_id` | Concept title, status word with its mark, relation to this lesson, first 4 lines of its summary, **More** | **Open in Concepts** | All facts are filled by the core from the id; the model supplies only the id |
| `Figure` | model, `media_id` | A figure or animation poster from this lesson, caption, alt text | Tap: viewer (figure) or go to its step (animation) | Not downloaded: placeholder with "On step 8" and the download size |
| `Steps` | model | Optional title; 2–6 numbered items, each ≤ 140 characters | – | – |
| `Compare` | model | Two titled columns, 1–4 points each, ≤ 100 characters a point | – | Stacks under 360 wide |
| `Code` | model | Language label, ≤ 40 lines, optional caption; rendered by `CodeBlock` | **Copy** | The app does not run it |
| `Suggestions` | model | Up to 3 things the learner might say next, ≤ 60 characters each | Rendered as the chips above the message box, not as a block | Replaced by the next turn |
| `ReviewOffer`, `Limit`, `Failure` | core only | The review added, the reply-limit question (§6.5), a model failure line (§8.6) | **Go to review** / **Later**; **Keep going** / **Course only for now**; **Try again** | Resolved: actions disabled, the choice shown |

**Validation (R23.5).** The core parses the reply's card block, keeps only cards in this catalog, checks every id against the lists it offered in the context pack, enforces the limits above, and stores the cards with the message. A card that fails is shown as text when it has text (`Steps` as a numbered list, `Compare` as two lists, `Code` as a code block) and dropped otherwise; the rest of the reply is unaffected. The shell never renders a card the core did not pass.

**Without a model** the panel is complete: `Result`, `LostMe`, `ReviewOffer`, `Check` (from a review offer) and `StepLink` are produced by the core from the same records.

**The on-device result's verdict lines** (`Result` card), for every free-text message and every lost-me choice. Order inside the card: verdict line → short explanation → what changed → actions.

| Case | Verdict line (severity mark + text) | What changed |
|---|---|---|
| minor | ◔ "**<Concept>** · small gap · <relation>" | "Added after this step: 1 check (+1 min)." |
| moderate | ◑ "**<Concept>** · gap · <relation>" | "Added after this step: a 4 min bridge and 2 checks (+6 min). Added to L04: a 3 min warm-up." |
| severe | ● "**<Concept>** · deep gap · <relation>" | As moderate plus "First, 2 quick checks on what it builds on." and "L04 will start with a short check." |
| on_level, taught | ✓ "**<Concept>** is what this step teaches." | "Nothing added. Keep going; the checks ahead cover it." |
| on_level, prerequisite | ✓ "**<Concept>** · you're close on this." | "Nothing added." |
| stretch | ↗ "**<Concept>** is ahead of the course · taught in L07." | "Added after this step: a 2 min preview." |
| tangent | ○ "**<Concept>** is outside this lesson's path." | "Added to L05: a 3 min warm-up." or "Nothing added." |
| no concept / low confidence | no model: ○ "I can't read free text without a model. I looked for course concepts in your question and found none." · with a model: nothing is shown unless the model points at a concept | "Your question is saved with this step." + **Choose a concept**, **Set up a model** |
| over cap | as its severity | "This lesson already has 30 extra minutes. These are saved but not scheduled:" + list |
| already in place | as its severity | "Its review is already in place." |

Relation words: `taught` "taught in this lesson"; `reviewed` "reviewed in this lesson"; `assumed` "assumed by this lesson"; `ancestor` "a prerequisite further back"; `future` "taught later, in L<nn>"; `unrelated` "not on this lesson's path".

**Without a model** the full result is shown as above, and matched cases open with "I matched your question to **<Concept>**."
**With a model, the answer comes first.** The model's reply is the turn the learner reads; under it the on-device result is one collapsed line in UI small, `ink-2`, with its severity mark: "◑ Jacobian matrix · gap · 6 min review added ▸" (gap cases, with **Go to review** beside it), "✓ Jacobian matrix · on level ▸", "↗ Rotary embeddings · taught in L07 ▸". Tapping ▸ expands the short explanation and what changed. A no-match result is not shown. While waiting for the first token only the collapsed line shows. If the model fails, the full result replaces the line.
**Short explanation**: the concept's `remedial_bridge_summary`, collapsed to 4 lines with "More". **Actions**: gap cases → **Go to review** (outlined in `mark`) and **Keep reading**; other cases none.
When a model's `@@concept` changes the plan, a second on-device result follows the model's reply, headed "Plan updated" (or "No change").

### 6.4 That lost me

Opens the panel with a teacher message, `from the course`, carrying a `LostMe` card: "This step leans on a few earlier ideas. Which one feels shaky?" then up to 4 concept buttons (title + mastery ladder or gap circle), **None of these**, and with a model **Explain it differently**. Choosing a concept adds the learner's bubble "<Concept>" and its `Result` card. **None of these** → "Then tell me what is unclear, in your own words." and focus to the message box. With no candidates only that last line is shown.

### 6.5 Model replies

- First token wait: the name row, then a three-dot pulse; no spinner over the page. Text streams in place; the thread follows it only while the learner is at the end (§6.2, scroll to newest).
- **Stop** ends the stream; the turn keeps what arrived, tagged "stopped".
- Failure: a `Failure` card with one teacher line per §8.6 and **Try again**; the on-device result above it is unaffected.
- After the reply limit (R23.8): "That is 40 model replies in this lesson. Keep using the model here?" **Keep going** / **Course only for now**.
- Fallen back after three errors: "The model is not responding. I'll carry on from the course." **Try the model again**.
- Disagreement with a graded check: the model explains; a fixed line follows, `from the course`: "The answer key is the course's and stays as graded."

### 6.6 Voice

Voice is the same conversation, spoken. It adds one control (**Talk**, the microphone in the message box) and one state row in that box, and nothing else: no voice screen, no avatar, no waveform. Absent on Linux. Requirements: R27.

#### 6.6.1 Where Talk lives

| | Narrow (phone, iPad portrait) | Expanded (iPad landscape, laptop) |
|---|---|---|
| Talk control | The microphone inside the message box (panel open) and inside the Ask bar (panel closed). 32 glyph, 48 target. | The microphone inside the panel's message box; with the panel collapsed, a microphone beside the teacher button. `M` toggles it. |
| Voice state | The message box itself (§6.6.2). Panel closed: the Ask bar shows it. | The message box. Panel collapsed: a pill (max 320 wide, 44 high, `surface`, 1 px `rule-strong`) above the dock's trailing end. |
| Thread | A voice session does not open the panel by itself. What is said and answered is added to the thread as usual; the panel opens only for the reasons in §6.1. | |
| Teacher's line | A small speaker button at its trailing end reads that line once (no session needed). | |

The microphone is `ink-2` when idle and `mark` with the state word beside it while a session runs; the page's move-on reply stays the only filled `accent` control. Talk is not shown on Today, Course or Settings.

#### 6.6.2 Voice in the message box

While a session runs the message box carries the state on a 28 high row inside its top edge; the text area below shows the learner's live words.

```
 ╭──────────────────────────────────────────────────────────────╮
 │ ● Listening                                            End   │
 │ why does reverse mode need                          🎤   ↑   │
 ╰──────────────────────────────────────────────────────────────╯
   ● Sending · Cancel        (1 s, then the text becomes a bubble)
   … Thinking                                            End
   ▸ Speaking · "Which row would a scalar loss have?"    End      tap the row to interrupt
   ‖ Paused while the clip plays                 Resume  End
```
- The state word is always present; the mark before it is decoration. While **Speaking** the row shows the sentence being spoken, ellipsised to one line; the full text is in the thread or on the page.
- **Sending · Cancel** shows for 1 s as a determinate bar along the box's top edge (no bar with reduced motion: the word alone). Speaking again restarts listening with the text kept; **Cancel** leaves the text in the box for editing.
- A command is acknowledged on the row for 1 s ("Heard: next") and then acted on; it leaves no message in the thread.
- Tapping the row while **Speaking** stops the speech and starts listening.
- **Compact form** (panel closed or collapsed): the Ask bar, or the pill in expanded, shows the same row on one line: state word, then the live words or the spoken sentence, then **End**. Tapping it elsewhere opens the panel.
- When a session ends by itself the row shows the reason for 4 s: "Voice ended: nobody spoke." · "Voice ended when you left the app." · "Voice ended: the microphone is in use elsewhere."

#### 6.6.3 Captions

- Teacher speech: the text being spoken is the text on screen (teacher's line, question, explanation, thread reply). The message box's state row shows the sentence being spoken; the page does not scroll by itself.
- Learner speech: live in the message box; final text lands where typing would put it (thread message, prediction box, or a selected choice).
- Nothing is spoken that is not also readable, and nothing heard is acted on without being shown.

#### 6.6.4 What the teacher says, step by step

| Moment | Spoken | Not spoken |
|---|---|---|
| Page opens | The teacher's line. Then, the first two pages of a session only: "It's on screen. Say 'read the page' to hear it, or 'next' when you're ready." | The page body; source tags |
| Video, animation | The teacher's line and watching prompt, then "I'll wait while it plays." The session pauses when playback starts. | Transcript |
| Prediction gate | The prompt, then "What's your guess?" After speech: "I have: '<text>'. Say commit, or say it again." After commit: "Here is the key idea." then the key idea, then "Had it, partly, or missed it?" | Key idea or hint before commit |
| Check | "Check 1 of 2." The question. "A: … B: … C: … D: …" (a choice that is code or a formula is "C is on screen"). After a choice word: "B: <first eight words>. Say check, or pick another." Once per lesson: "You can also say how sure you are: low, medium or high." | Which choice is right; the explanation |
| Grade | "Correct." or "Not quite. The answer is C: <choice>." Then the misconception line when it applies, then the explanation, then the next question or the dock's result line. | |
| Question or "that lost me" | The on-device result: "I matched that to <concept>." and the short explanation; or, with a model, the model's reply as it streams (the collapsed on-device line under it is not spoken). A lost-me choice list is read as "Which one feels shaky? One: … Two: … Or say none of these." and answered by `first`…`fourth` or `none of these`. | Token counts, model name |
| Review stop | The stop's teacher line, then the bridge only on `read the page`. | |
| Recap | The recap facts and the dock line. | The recap body unless asked |
| Model failure | The one teacher line of §8.6. | Status codes, hosts |

A spoken turn is never longer than what is on screen for it; `stop` or a tap ends it.

#### 6.6.5 Commands and messages

The phrases are in R27.4. Rules the learner can rely on: a command is the whole utterance ("next"), a sentence is a message ("what comes next?"); a command never reaches a model; an answer letter only selects; `check` and `commit` are the only words that lock anything in. **?** in the strip's overflow (and the shortcut sheet) lists the phrases that apply on this page.

#### 6.6.6 Spoken form

Applied to teacher text before speaking; screen text is untouched. First matching rule wins.

| On screen | Spoken |
|---|---|
| `**Pytrees & tree_map**`, `*column*`, `# Heading` | "Pytrees and tree map", "column", the heading as a sentence |
| Bullet or numbered list | Each item as its own sentence |
| `[The Jacobian matrix](https://…)` | "The Jacobian matrix" |
| Bare URL | "a link on screen" |
| Fenced code block (consecutive blocks once) | "See the code on screen." |
| Inline code up to 24 characters: `jax.jit`, `tree_map`, `count_params(tree)` | "jax dot jit", "tree map", "count params of tree" (`.` → "dot", `_` → space, `f(x)` → "f of x", other punctuation dropped) |
| Inline code longer than 24 characters | "the code on screen" |
| Table | "There is a table on screen: <header cells>, <n> rows." |
| `10⁹`, `x²`, `ℝⁿ → ℝᵐ` | "ten to the nine", "x squared", "R n to R m" |
| `J·v`, `6·N·D`, `m×n`, `≈`, `≤`, `≥`, `≠` | "J times v", "6 times N times D", "m by n", "is about", "at most", "at least", "is not" |
| `uᵀ·J`, `Jᵢⱼ`, `∂fᵢ/∂xⱼ` | "u transpose times J", "J i j", "d f i by d x j" |
| `O(m·n)` | "order m times n" |
| `$x^2$`, `$\frac{a}{b}$`, `$\sum_i x_i$` | "x squared", "a over b", "the sum over i of x i" |
| Any other TeX, or a formula with an unmapped symbol or more than 12 symbols | "the formula on screen" |
| `L01`, `L01.S09`, `7B`, `112 GB`, `3.35 TFLOP/s` | "lesson 1", "step 9", "7 billion", "112 gigabytes", "3.35 teraflops per second" |
| Quiz, concept and gap ids; `from the course`; token counts | Nothing |

Sentences are split on `.`, `?`, `!`, `:` followed by a space and on line breaks; a streamed reply is spoken one completed sentence at a time.

#### 6.6.7 Media, other audio, leaving the app

- Course media starts (or another app takes audio, or a call comes in): the session pauses, microphone released. Strip: "Paused while the clip plays". It resumes when playback stops; Talk never listens over course audio.
- App leaves the foreground, the screen locks, or the learner leaves the lesson: the session ends and the microphone is released at once. Nothing listens in the background.
- Split View and rotation (§12): the session continues; the panel changes placement with the class.

#### 6.6.8 First use and settings

First tap on Talk, before the system permission prompt, a sheet:
```
 Talk with the teacher
 Your voice is turned into text on this device. No recording is kept.
 The text is then handled like anything you type.
 [ Use voice ]   [ Not now ]
```
Second line where the OS cannot promise on-device recognition: "Your voice is turned into text by this device's speech service, which may send audio to <Apple | Google | Microsoft>. Learning Studio keeps no recording." With a model in use the model's own privacy line (§8.7) follows, unchanged.

Settings gains a **Voice** section after Teacher model: Voice (picker, with **Test voice**: "This is how I sound."), Speed (0.8× · 1× · 1.2× · 1.5×), Read aloud ("Read the teacher's lines when a page opens." off), Keep listening ("After I speak, listen again." on), Interrupt by voice ("Talk over me to interrupt. Works best with headphones." on; Apple platforms only), then the privacy line above. While a screen reader runs the section shows one line instead of Read aloud and Keep listening: "Your screen reader does the speaking. Talk becomes Dictate."

#### 6.6.9 When voice can't work

| Situation | What shows (in the message box's state row, or the Ask bar when the panel is closed; never a dialog) |
|---|---|
| Microphone or speech permission denied | "Microphone access is off. You can still type." **Open Settings** |
| No recogniser, or no English recognition on this device | Talk is absent. The speaker button and Read aloud still work. Settings → Voice: "This device can't turn speech into text." |
| Recognition needs a connection and there is none | "Speech recognition needs a connection on this device. You can still type." |
| Nothing heard in one listen | Spoken and shown: "I didn't hear anything." Listens once more, then the session ends (§6.6.2). |
| A choice word was expected and not heard | "I didn't catch a letter. Say A, B, C or D, or tap one." Nothing is selected. |
| Speaking failed | The text stays on screen; no message. |
| The model fails mid-session | §8.6 line, spoken; the session continues from the course. |

#### 6.6.10 Screen readers and motion

With VoiceOver or TalkBack running: the app itself does not speak and there are no sessions; Talk is labelled "Dictate" and puts one utterance into the message box without sending. Otherwise: Talk's label is "Talk with the teacher" and its value is the state word; state changes are announced politely; the strip is a live region. Reduced motion: no pulse, no level meter, no progress bar under **Sending**.

### 6.7 Events and the AG-UI names

The shell renders a turn from the core's `TurnEvent` stream. The events map one to one onto AG-UI event types, so a backend speaking AG-UI can later replace the in-process stream without changing the panel. This is a naming seam only: no AG-UI package is used.

| Core `TurnEvent` | AG-UI event | Panel |
|---|---|---|
| `Started { msg_id }` | `RUN_STARTED`, then `TEXT_MESSAGE_START` | Name row and waiting dots |
| `Text(chunk)` | `TEXT_MESSAGE_CONTENT` | Append to the message |
| `Cards(cards)` (validated) | `CUSTOM` with name `a2ui`, value = the A2UI description | Render cards under the text |
| `Plan(result)` (on-device result, plan change) | `STATE_DELTA` | `Result` card; outline, spine and badges refresh |
| `Done { messages }` | `TEXT_MESSAGE_END`, then `RUN_FINISHED` | Replace the stream with the stored messages; show actions and chips |
| `Failed(failure)` | `RUN_ERROR` | `Failure` card |
| `LimitReached { replies }` | `CUSTOM` with name `limit_reached` | `Limit` card |
| Learner sends / taps a card action | the run's input message / `CUSTOM` with name `action` | Bubble; card state |
| **Stop** | the client ends the run | Message kept, tagged "stopped" |

## 7. Other screens

### 7.0 Today

One column, max 680, centred; the greeting is the screen.
```
 LLM Research Engineer 2027 ▾                                   ⚙      (compact: title → Library)
 ▏Welcome back. You stopped at step 9 of 27 in L01, on "From the Jacobian to JVP, VJP and grad".
 ▏Two things are waiting: 3 questions are due (about 3 min), and your review of Jacobian matrix
 ▏is still open (6 min). After that, 81 minutes of this lesson remain.
 ▏                                                                 from the course
 [ Continue L01 ]     Review first · 3 min     Do the Jacobian review · 6 min
 ─────────────────────────────────────────────────────────────────────
 L01 · JAX, autodiff, tokens and napkin math
 ▮▮▮▮▮▮▮▮▯▯▯ · ▯▯▯▯▯▯▯▯▯▯▯▯▯▯▯          9 of 27
 ─────────────────────────────────────────────────────────────────────
 Teacher: from the course only.  Set up a model                       (or: "Teacher: llama3.2 · on this device")
```
- Greeting sentences are assembled by the core (R25.1) from the templates in §8.8; display style 18/28 sans. Replies per R25.2: first filled, others text buttons; on compact they stack full width.
- The spine block is the current lesson's full spine (tap → Lesson at the cursor).
- States: first run (introduction + **Start L01**); between lessons ("You finished L01. Next is L02: <short_title>."); end of a lesson with steps open (R25.5, copy §8.8: a suggestion, never a list of step titles; **Start L02** filled, then **Do the 4 checks · 8 min**, then **Review first** if due); course complete; remedial pace adds "We're taking it slower while a deep gap is open."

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
- Lesson detail order: id + `title`; `summary`; **[Start | Continue · Step k | Review again]**; Objectives (numbered); Builds on (`builds_on.math`, `mental_model`); Concepts taught (chips → Concept detail); Offline row ("Animations and diagrams · 7.4 MB" + **Download** / progress / "Downloaded ✓ · Remove"); Your questions; Conversation ("12 replies" → transcript, §7.8); Notes; Resources.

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

Sections as one scrolling page (compact) or section list 240 + pane (medium/expanded): **Teacher model**, Voice (§6.6.8; absent on Linux), Appearance, Storage, Data, About. Appearance adds Pace (`With the teacher · On my own`). Reading size: five-step slider with a live preview containing prose, inline code and `∂f/∂xⱼ ≈ uᵀ·J`.

**Teacher model**
```
 Teacher model
 The teacher always works from the course. A model lets it read what you write and reply.
 ( ) From the course only                                           ← default
 ( ) Claude            ( ) OpenAI          ( ) Gemini
 ( ) OpenRouter        ( ) Local server (Ollama, MLX, any OpenAI-compatible)
 ── Local server ───────────────────────────────────────────────
 Preset   [ Ollama ] [ MLX ] [ Custom ]
 Address  [ http://localhost:11434/v1                ]   this device
 Key      [ optional                                 ]
 Model    [ llama3.2:3b                            ▾ ]   [ Load models ]
 [ Test ]   Works · 840 ms · llama3.2:3b
 [ Use this model ]
 Stays on this device. Nothing you write leaves this device.
 ▸ Using a phone or iPad with a model on your computer
```
- Choosing a kind shows its form: cloud kinds show Key (obscured; after saving only the last 4 characters), Model picker with **Load models**, **Test**, **Use this model**; Address is under ▸ Advanced, prefilled per R17.1. Local shows Preset, Address, optional Key, Model, Test.
- The line after the address is the host class, live as the address is typed: `this device` / `your network` / `internet`; an address that breaks R17.3 shows "Use https for servers outside your network." and disables Test.
- Test results (one line, with mark): "Works · 840 ms · <model>" · "Key rejected." · "Model not found on this server." · "Can't reach <host>:<port>. Is the server running?" · "Server error (<status>)." · "Rate-limited. Try again in a moment."
- **Use this model** is enabled only after a passing test of the current values; the active profile shows "In use" and **Stop using**; other saved profiles show **Use** and **Remove**.
- The privacy line under the button is chosen by kind and host class (§8.7) and is also shown, shortened, on Today and in every model reply's tag.
- ▸ Phone or iPad: "On the computer, let the server accept connections from your network (Ollama: start it with OLLAMA_HOST=0.0.0.0). Then enter the computer's address here, for example http://192.168.1.20:11434/v1. Both devices must be on the same network. The first time, allow Learning Studio to find devices on your local network."
- Below: "Ask before more than [40] model replies in one lesson" (stepper 10–200, Off).

### 7.6 Notes
**Add note** in the Lesson top-bar menu (compact/medium) and as a margin button beside the step title (expanded). Editor: bottom sheet (compact), side sheet (medium), margin-anchored popover 320 (expanded); title field optional, body field, **Save**, **Delete**. A step with notes shows `✎ 2` in `mark` after the meta line (compact/medium) or the notes themselves in the margin (expanded).

### 7.7 Recovery
Full-screen, no navigation: "Your saved progress could not be read." + body "Nothing has been deleted. Export a copy first, then start fresh or import a backup." + **Export data**, **Import data**, **Start fresh**.

### 7.8 Lesson transcript

From Lesson detail → Conversation. Read-only list grouped by step ("Step 9 · From the Jacobian to JVP…" as a heading linking to the page), each group its thread in the §6.2 styles, without quick replies. Empty: "No conversation in this lesson yet." Footer: **Clear this lesson's conversation** (§8.5).

### 7.9 Paper reader

A paper is read like a lesson page: the paper in the reading area, the teacher in the panel (§6.1, unchanged). There are no tabs. What the learner can do starts from the paper itself: select a passage, then ask, explain, pin or note. Requirements: R29.

#### 7.9.1 Ways in

| Where | Control | Copy |
|---|---|---|
| A `paper` step, under the excerpt and attribution | Outlined button | **Read the paper** · "Opens beside your teacher. p. <n> is where this step's idea is." (second sentence only when the course gives a section or page) |
| Lesson detail → Resources; review-stop bridge links; Concept detail → Resources | Text button at the row's trailing end, beside the external-link icon | **Read** |
| Library → **Papers** (second section under Courses; first when no course is installed) | Rows + **Add a paper** | see §7.9.2 |
| Today, when a paper is `reading` and was opened in the last 7 days | One quiet line under the lesson block | "You were on page 6 of 15 of <short title>. **Keep reading**" |

Library → Papers row: title (serif, 2 lines), "Vaswani et al. · 2017 · 15 pages", status word with its mark (○ Queued · ◐ Reading p. 6 · ✓ Studied · ✓✓ Implemented), "PDF saved · 2.1 MB" or "No PDF yet"; trailing `⋯` (Details, Set status, Remove PDF, Remove paper). Empty: "No papers yet. Add one by arXiv id, link or file, or open one from a lesson."

#### 7.9.2 Add a paper

A sheet (compact: full screen) with one field and one alternative:
```
 Add a paper
 [ arXiv id or link, or a link to a PDF                    ]   [ Add ]
 e.g. 1706.03762 · https://arxiv.org/abs/2106.09685 · https://…/paper.pdf
 or  [ Choose a PDF file ]
 Papers are saved on this device. Limit 50 MB.
```
| State | What shows |
|---|---|
| Fetching | "Getting details from arXiv…" then "Downloading PDF · 1.2 of 2.1 MB" (determinate when the size is known) with **Cancel** |
| Done | The paper opens |
| Not an id or https link | "That isn't an arXiv id or an https link." |
| `http://`, a private or local address | "I only fetch papers over https from public sites. Choose the file instead." |
| Offline | "You're offline. Saved papers still open. To add one now, choose a PDF file." |
| arXiv has no such id | "arXiv has no paper with that id." |
| Details found, PDF refused (web page, sign-in page, 403, 404, too many redirects, timeout) | The paper is added without a PDF: "I have the details but <host> didn't give me the PDF (<it sent a web page | it said no: 403 | it took too long>). Open it in your browser, save the PDF, then choose the file." **Open in browser** · **Choose a PDF file** |
| Too large | "This PDF is 61 MB. The limit is 50 MB." |
| Not a PDF (file or download) | "That file isn't a PDF." |
| Already saved | Opens the saved paper at its last page |
| No space | "Not enough space to save this PDF (needs 2.1 MB)." |

#### 7.9.3 Layouts

**Laptop and iPad landscape (expanded)**: rail · paper · teacher panel. Contents is a left sheet.
```
┌────┬──────────────────────────────────────────────┬────────────────────┐
│rail│ ‹  ☰  Attention Is All You Need   6 / 15  🔍 ⋮│ ◍ Teacher · model »│
│ 80 │ ┌──────────────────────────────────────────┐ │ ── Page 6 ───────  │
│    │ │                                          │ │   ❝ p. 6 · We call │
│    │ │   PDF page, fit to width                 │ │     our particular…│
│    │ │   ▓▓▓▓ selected passage ▓▓▓▓             │ │   ( why √dₖ ? )    │
│    │ │   ╭ Ask  Explain  Pin  Note  Copy  ⋯ ╮   │ │ ◍ Teacher          │
│    │ │                                          │ │ The dot products … │
│    │ └──────────────────────────────────────────┘ │ [ p. 4 · §3.2.1 ]  │
│    ├──────────────────────────────────────────────┤ (Derive it)(Quiz me)│
│    │ ‹ 5   Page 6 of 15   7 ›        ◐ Reading ▾  │ ( Ask or reply… 🎤 ↑)│
└────┴──────────────────────────────────────────────┴────────────────────┘
```
Paper area ground `sunken`; pages are white in both themes with a 1 px `rule` edge, 12 apart, centred, at most 960 wide at fit-width. At 1024 the panel defaults to 320 (§5.1) so the page is at least 560 wide.

**iPad portrait (medium)**: rail · paper; the teacher panel is the full-width bottom sheet.
```
┌──┬──────────────────────────────────────┐
│ra│ ‹ ☰ Attention Is All…   6 / 15  🔍 ⋮ │
│il│ ┌──────────────────────────────────┐ │
│  │ │ PDF page                         │ │
│  │ │ ▓▓ selected ▓▓  ╭Ask Explain Pin⋯╮│ │
│  │ └──────────────────────────────────┘ │
│  │ ‹ 5  Page 6 of 15  7 ›   ◐ Reading ▾ │
│  │ ( ◍ Ask your teacher            🎤 ) │
╭──┴───────────────── ━━ ─────────────────╮  after Ask: sheet at half, over the rail,
│ ❝ p. 6 · We call our particular…     ✕ │  the passage stays highlighted above it
│ ( Ask or reply…                  🎤 ↑ ) │
└─────────────────────────────────────────┘
```
**Phone (compact)**
```
┌────────────────────────────────────┐
│ ‹ Attention Is All…    6/15   ⋮    │ top bar 48; ⋮: Contents, Find, Text view, Details, Set status
│ ┌────────────────────────────────┐ │
│ │ PDF page, fit to width         │ │ double-tap: zoom to the column under the tap
│ │ ▓▓ selected ▓▓                 │ │ long-press selects; handles adjust
│ └────────────────────────────────┘ │
│ ╭ Ask   Explain   Pin   ⋯ ╮        │ selection actions, above the bar, never over the selection
│ ‹ 5   6 of 15   7 ›      Aa        │ page row 44: previous · go to · next · Text view
│ ( ◍ Ask your teacher          🎤 ) │ Ask bar 44 + safe area
└────────────────────────────────────┘
```
Top bar and page row hide on scroll down and return on scroll up; the Ask bar stays. Short windows (phone landscape): page row joins the top bar; the panel is the trailing side sheet (§5.1).

#### 7.9.4 The paper area

- **Top bar**: back · Contents ☰ (expanded, medium) · title (serif, one line) · "6 / 15" (tap: go to page) · Find 🔍 · `⋮` (Text view, Details, Set status, Open original in browser, Remove PDF).
- **Page row** (bottom): previous / next page, "Page 6 of 15", status menu (○ Queued · ◐ Reading · ✓ Studied · ✓✓ Implemented; words always shown in the menu). On narrow windows the Ask bar sits under it.
- **Contents** (left sheet 320, scrim; compact: full-height sheet): three parts, each a list. **Sections** (from the PDF outline or added by hand; "§3.2 Attention · p. 3"; a done section shows ✓; empty: "This PDF has no outline. Use the page numbers, or pin the places you want to return to."). **Pinned** (quote in 2 lines, "p. 6", newest first; `⋯`: Ask about this, Add note, Remove pin; empty: "Select a passage and choose Pin to keep it here."). **Details** (title, authors, year, venue, abstract with More, source link, "Used in L04 step 15", "Asked in the plugin" with those questions read-only, file size, **Remove PDF**, **Remove paper**).
- **Find**: a field under the top bar, "3 of 12" with previous / next, matches marked with `mark-tint`, the current one outlined in `mark`. On an image-only paper: "This PDF has no text to search."
- **Selection actions**: a floating row (radius 12, `surface`, 1 px `rule-strong`, shadow level 2; 40 high with a pointer, 48 on touch) placed above the selection, or below when there is no room, never covering it. **Ask** focuses the message box with the passage attached. **Explain** sends "Explain this passage at my level." at once. **Pin** pins and the row changes to "Pinned ✓ · Undo" for 4 s. **Note** opens the note editor with the quote. **Copy**. **⋯**: Derive it · Quiz me · What does this assume? · What do I need first? · Compare with related work. Without a model the model-only items are shown disabled with one line under the row: "Explaining needs a model. **Set up a model**"; **What do I need first?**, Pin, Note and Copy work.
- **Pinned passages** are highlighted `mark-tint` with a 2 px `mark` underline (visible without colour). Tapping one shows the row **Ask · Note · Remove pin**.
- **Links in the PDF**: a citation or section link jumps and shows the chip "Back to page 6" for 8 s. A web link shows "Open arxiv.org in your browser?" **Open** · **Cancel**; nothing opens without that tap.
- **Text view** (`Aa`, `T`): the page's text in the reading serif at the reading size, one paragraph per block, selectable; above it, once: "Text view shows the words only. Figures and formulas are in the page view." Each paragraph has a `⋯` with the selection actions, so no drag is needed.

#### 7.9.5 The teacher in a paper

The panel is the lesson's panel with these differences only.

- **Header source** as usual; `⋮` adds **What is sent?** and **Clear this paper's conversation**.
- **Brief** (first open; a teacher message, `from the course` or `on-device check`): "<Title>, <n> pages. Your course uses §3.2 for step 15 of L04. Two of the ideas it leans on are still settling for you: **Scaled dot-product attention**, **Softmax**. You haven't used **Jacobian matrix** for 6 weeks. Select any passage and ask me about it." with **Why this?** (the sentences come from the learner's record, R29.19; omitted when paused or when every idea is solid) Without a course link: "<Title>, <n> pages. Select any passage and ask me about it." Without a model the last sentence is "Select a passage to pin it or to see which course ideas it leans on. To have me explain passages, **set up a model**."
- **Dividers** are pages: "Page 6". Tapping one goes to that page.
- **Attached passage.** With a selection, the message box carries a quote chip above its text: "❝ p. 6 · We call our particular attention…  ✕" (one line, `mark-tint`). The learner's bubble then shows the quote (2 lines, **More**) above the question. With nothing selected the chip reads "❝ p. 6 · this page" and can be removed to ask about the paper in general (abstract only).
- **Chips**: with a selection "Explain this" · "Derive it" · "Quiz me"; without "What is this page saying?" · "What do I need first?"; a model's `Suggestions` replace the model chips as in §6.2.
- **Cards**: `PageLink` ("p. 4 · §3.2.1 Scaled dot-product attention", goes there; "You are here" when current), `Passage` (a pinned quote with "p. 6"; goes to it), `Section`, `Concept` (as §6.3; **Open in Concepts**), `Steps`, `Compare`, `Code` ("Not run. Copy it to try it yourself."), `Suggestions`.
- **Words, never ids**: in replies a section is named by its title, a pin as "the passage you pinned on page 6", an idea by its title, a page as "page 6"; no card code or id is ever visible (R29.22).
- **Quiz me**: the teacher asks one question in words; the reply is marked "Practice · not graded" in the name row. Nothing else on screen changes.
- **Possibly garbled formula**: under the quote chip, "This looks like a formula. The text I can read from it may be wrong; I'll say if I can't follow it."
- **On-device answers** (no model, or **What do I need first?**): "I looked for course ideas in this passage. Start with the ones at the top: " + up to 6 `Concept` cards, ordered by need and each with its state in words under the title ("has gone wrong lately", "still settling", "not used for a while · 6 weeks", "nothing yet", "going well, few answers so far", "solid"), tapping opens the topic in Your topics; or "I looked for course ideas in this passage and found none."; with no course installed "There's no course installed to compare this with."; for typed text without a model, the §6.3 no-match line with **Set up a model**.
- **Image-only page**: "This page is a picture of text, so I can't read it. I can still answer from the paper's abstract, and you can pin the page." The quote chip reads "❝ p. 6 · page image (not readable)".
- **Privacy** (§8.7 wording): empty state and first-send sheet: "The passage you select, or the text of the page you are on, and your question are sent to <Provider>, with what I've worked out about the ideas this paper leans on. The PDF itself is not." **Send** · **Not now** · "Don't ask again for papers". If the learner has not yet answered the pages-and-notes question for this provider (§7.10.7), it is asked on the same sheet as a second line with its own **Yes** / **No**, worded "…for the lesson or paper you're in". **What is sent?** shows the About you part exactly as in a lesson. Local model: "Nothing leaves this device." and no sheet.
- **Voice**: as §6.6; `next` and `back` turn pages; `read the page` reads the page's text in spoken form; a selection made by touch is the passage for the next spoken question.

#### 7.9.6 States

| Situation | What shows |
|---|---|
| Opening a saved paper | Page 1 or the last page read, at the saved zoom; a determinate bar only if rendering takes over 300 ms |
| Paper without a PDF | Title, authors, abstract in the reading area and: "No PDF saved for this paper." **Download PDF** (when a link is known) · **Choose a PDF file**. The teacher answers from the abstract and says so. |
| PDF cannot be opened (damaged, encrypted) | "This PDF can't be opened (<it is password-protected | it is damaged>)." **Choose another file** · **Remove PDF** |
| Whole paper is images | Banner once: "This PDF is scanned images. You can read and pin pages; selecting, searching and text view need a PDF with text." |
| Offline | Nothing changes for a saved paper; model failures follow §8.6 |
| Removed PDF | The record, pins, notes and conversation stay; pins show their quotes without highlights |
| Paper removed | Confirmation: "Remove this paper, its pins and its conversation from this device? Notes stay in Notes." |

#### 7.9.7 Keyboard, screen readers, large text

| Keys | Action |
|---|---|
| `↑` `↓` `Space` `Shift+Space` `PgUp` `PgDn` | Scroll |
| `←` / `→` | Previous / next page |
| `G` | Go to page |
| `Ctrl/⌘+F` | Find; `Enter` / `Shift+Enter` next / previous |
| `Ctrl/⌘ +` / `−` / `0` | Zoom in / out / fit width |
| `T` | Text view on / off |
| `O` | Contents |
| `P` | Pin the selection, or the page when nothing is selected |
| `A` | Ask about the selection, or the page |
| `/` or `R`, `Ctrl/⌘+\`, `M`, `Esc` | As in a lesson |

- Screen readers: the page view is announced as "Page 6 of 15, image of the page. Text view available."; Text view is the default while a screen reader runs, with paragraphs as separate items, each with custom actions Ask, Explain, Pin, Note. Pins are announced ("pinned passage"). The selection actions are a toolbar reachable by Tab after a selection.
- 200 % text: all chrome and Text view scale; the page view is zoomed by the learner. At 200 % on compact the selection actions wrap to two rows and the page row keeps only previous, "6/15", next.
- Reduced motion: page jumps and zoom are instant.
- Targets ≥ 48 on touch; selection handles 48.

### 7.10 What the teacher knows, and how it shows (increment 9, R30)

It is felt in the lesson first and read on a page second. Nothing here needs a model. All lines are in §8.9. Every line shaped by a belief ends with a quiet text link **Why this?** (12 sans, `ink-2`) that opens the topic (§7.10.4) at its reasons.

#### 7.10.1 The fluency question

In the lesson's opening, after the scripted line, for one subject (R30.4):
```
 ▏This lesson leans on Automatic differentiation. Where are you with it?
 ▏                                                          from the course
   ( New to me )  ( I've met it )  ( I use it )  ( I could teach it )     Skip
```
Standard reply chips (two rows on compact, **Skip** on its own row). One tap answers; the teacher replies with one line (F2/F3). Continue without answering counts as Skip. Today's first run has a last text reply **Tell me what you already know · 1 min**: a sheet with each subject as a row and the four choices as a segmented control plus **Not sure**; no row is required.

#### 7.10.2 Today and the start of a lesson: one refresher

```
 ▏Welcome back. It's been 6 weeks. L03 builds on Jacobian matrix, which you last used
 ▏on 20 Nov. Three minutes on it first will make the lesson easier.
 ▏                                                  from the course · Why this?
 [ Refresh Jacobian matrix · 3 min ]     Continue L03     Refreshers · 5
```
- Away 21 days or more: the refresher is the filled button (a nudge, §8.9 N-default). Otherwise Continue stays filled and the refresher is a text reply with the sentence A2.
- Opening the lesson without having done it, the teacher offers it once more inside the opening (O1) with **Do it now** · **Later** · **Don't suggest this**. **Later** snoozes to the next lesson; **Don't suggest this** dismisses for 30 days. Never more than one per lesson.
- A refresher is a short run inside the Review screen: heading "Refresher · Jacobian matrix · 3 min", the topic's bridge paragraph, then one to three checks, then one closing line with the verdict (V1–V4, or W1) and **Back to L03**.
- Footer of Today, under the teacher line: **Your topics** (on compact also the first row of the ⚙ sheet).

#### 7.10.3 Your topics

One column, max 680 (expanded: list at 360 on the left, the open topic on the right).
```
 ‹ Today                     Your topics                     🔍      [ Pause ▢ ]
 About you                                                               ›
   "I'm a physicist; linear algebra is home ground."
 Refreshers · 5                                           next: Jacobian matrix ›

 CALCULUS                    You said: I use it ▾   ·   Shown so far: uses it well
   Chain rule                solid                      last used 3 days ago    ›
   Jacobian matrix           not used for a while       refresher around now    ›
 TRANSFORMERS                You said: I could teach it ▾ · Shown so far: knows the basics
   Self-attention            still settling                                     ›
   Softmax temperature       has gone wrong lately · has caught you more than once ›
 JAX                         Not said ▾
   Tracing and jit           going well, few answers so far                     ›
 Not started · 58                                                        (collapsed)

 What a model sees:  Claude: pages and notes for the lesson you're in ▾    See it ›
 Erase everything my teacher knows…
```
- State words only, the core's overview words in both app and plugin: "solid", "going well, few answers so far", "not used for a while", "still settling", "has gone wrong lately" (the weak flag), and "new here" before any answer. A recurring mix-up adds "has caught you more than once" after the state. There is no "in review" for topics (that belongs to the course's gaps). No colours for good or bad; the existing mastery ladder sits left of each title.
- A topic shared by two courses shows both course names in `ink-2` under its title.
- Search (🔍, or typing on expanded) covers topic pages, notes, highlights and questions, and "also called" labels; results are grouped Topics / Notes / Questions.
- The subject's ▾ changes the declaration. "Shown so far" appears from six answers given without help, as one of "getting started", "knows the basics", "uses it well", "deep" (the upper two need answers across several topics and on later days; tapping it explains which is missing, with the counts); before that "Not enough answers yet".
- Empty state: "I don't know anything about you yet. After a few checks this will say what I've seen, and you can tell me where you're starting from." **Tell me what you already know**.
- **Pause** switch; when on, a line under the title: "Paused. I'm teaching every lesson the same way for everyone and not adding here. Your progress and reviews continue."

#### 7.10.4 A topic page, and editing it

```
 ‹ Your topics        Jacobian matrix                       Edit    ⋯
 calculus · also called: derivative matrix · LLM Research Engineer, Calculus I
 ───────────────────────────────────────────────────────────────────────
 not used for a while · last used 20 Nov · expected to need a refresher around now
 [ Refresh · 3 min ]    That's not right
 Why I think so ›   4 answers · 3 right without help · wrong once when sure

 ## What I've seen
 ▏Came back after 6 weeks on 1 Jan: wrong first, right after the bridge. Faded, not lost. ¹
 ▏Mixed up rows and columns of the Jacobian twice when sure. ²
 ▏A worked example with shapes was followed by a right answer both times. ³

 ## My notes
 Rows are outputs, columns are inputs. Think "one row per thing I measure".
 › Note on L01 step 9 · 20 Nov        › Highlight in "Attention Is All You Need", p. 4
 ───────────────────────────────────────────────────────────────────────
 ¹ 1 Jan, L03 step 2, two answers ›   ² 20 Nov and 24 Nov ›   ³ 24 Nov, 1 Jan ›
```
- The page is the Markdown file rendered. Teacher sentences carry the teacher rule at the left (2 px `ink-3`) and a superscript; tapping the superscript expands the evidence in place (each check's prompt in one line, date, right or wrong, confidence). Everything without the rule is the learner's.
- Header labels show as plain text under the title; unknown labels are shown as written.
- **Why I think so** expands the belief's reasons with the same evidence rows. Numbers are counts; the mastery number itself is not shown.
- **Edit** opens the whole page as Markdown in a plain editor (mono 14/22, the header included, footnotes visible), **Done** · **Cancel**. Above the editor, one line: "Write anything. If you change one of my sentences it becomes yours, and I'll stop updating it." On Done, a teacher sentence that was reworded loses its rule. Expanded: editor and preview side by side; compact: editor only with a **Preview** toggle.
- Long-press (or the row's ⋯) on a teacher sentence: **Remove** · **That's not right**. The teacher never rewrites the learner's text and never writes more than 12 sentences; when it replaces one, the old one is gone from the page and kept only as an event.
- If the same place was changed on two devices, both versions are shown one after the other under a thin label "Both kept. Delete the one you don't want."
- ⋯ menu: **Delete this page** · **Erase this topic…** · **Copy as Markdown**. (**Same as another topic** is later.)
- **About you** is the same screen for `about-me.md`, with one prompt when empty: "Tell me anything that would help me teach you: what you do, what you already know, how much time you have."

#### 7.10.5 The refresher backlog

```
 ‹ Your topics                 Refreshers · 5
 Before L03
   Jacobian matrix · 3 min       used 6 weeks ago; L03 builds on it        [ Start ]  ⋯
   Chain rule · 2 min            used 6 weeks ago; L03 builds on it         Start     ⋯
 Worth another look
   Softmax temperature · 4 min   wrong on 3 Dec and 9 Dec when sure         Start     ⋯
 Not used for a while
   KL divergence · 2 min         last used 14 Nov                           Start     ⋯
 Done lately · 3                                                        (collapsed)
```
- Order and the three groups are the core's (its backlog groups), shown under these headings; a refresher whose topic has recovered since is no longer listed. Only the first row's **Start** is filled. ⋯: **Later** · **Don't suggest this** · **Open topic**.
- No counts of days missed, no streak, no badge on the app icon or on Today beyond the plain "Refreshers · 5".
- Empty: "Nothing to refresh. I'll put things here when a lesson needs something you haven't used for a while."

#### 7.10.6 In the lesson: before and after

| Moment | Before | After (from the course, no model) | With a model, also |
|---|---|---|---|
| Opening, recurring mix-up | same line for everyone | O2: "Softmax temperature has caught you more than once. It comes back in this lesson, so I'll slow down there." | Names the mix-up from the topic page. |
| Step on a topic that is solid, or unseen in a subject at `I use it` or above | Explanation, then the check | S1 **Try the check** · **Show me the explanation**. Right → S2, body folded under **Show the explanation**. | Answers skip definitions. |
| Step on a topic still settling | Explanation, check, Continue | S3 **One more check** (filled) · Continue (text) | Re-explains from an example. |
| Step building on a topic last answered 14 days or more ago and likely forgotten (the core's "return") | nothing | S4 "Quick one first…" **Try it** · **Skip**; then the verdict line: V1 still there / V2 faded (bridge shown) / V3 lost (refresher added). A topic that has gone wrong lately gets W1 instead, with no verdict. | Consolidates the topic page at the recap. |
| Sure answer where sure and right have not matched | Result at once | C1 with a one-line box · **Just show me** (once per lesson). If wrong: C2 with the count. | The reason typed reaches `reasoning_followup`. |
| Right answer marked unsure, where unsure answers are mostly right | "Correct." | C3 with the count. | — |
| Said `I could teach it`, shown "knows the basics" (2 of 6 right) | nothing | Once: M1 **Keep what I said** · **Change it** | Depth follows what was shown. |
| Said `I've met it`, shown "uses it well" (9 of 10 right across three topics) | nothing | Once: M2 **Sounds right** · **Keep explaining in full** | — |
| That lost me | Fixed order | The kind that has worked first, caption H1. | — |
| Recap | Scripted facts | Plus, when the core allows a nudge: the plan question N-plan. Plus any sentence added to a topic page, shown with **Edit** · **Remove** · **Open topic**. | The model's closing reply; its page sentences appear the same way. |

Tone: what happened and the count, never a trait; no praise for a level. The folded explanation is an ordinary disclosure row, 48 high, in the semantics tree only when open; the step counts as read either way.

#### 7.10.7 Agreeing what a cloud model sees

The first time a network provider is about to be used after this increment, one teacher message, `from the course`, before anything is sent:
```
 ▏May Claude read your topic pages and notes for the lesson you're in?
 ▏It helps it answer in your terms. Without it, Claude still gets what I've worked
 ▏out about these topics (for example "not used for a while"), but none of your words.
   Yes, for this lesson's pages and notes     No     Show exactly what is sent
```
- Asked once per provider; the answer is kept on this device and shown (and changed) in Settings → Teacher and at the foot of Your topics. Changing provider asks again for the new one.
- **Show exactly what is sent** opens the existing sheet with a first section **About you**, showing the real text for this step in two labelled parts: "What I've worked out (always sent with a model)" and "Your pages and notes for this lesson (sent only if you agree)", the second greyed with "Not sent" when the answer is No.
- A model on this device: no question; the sheet says "Stays on this device."
- The reply tag of a turn that included pages or notes reads "… · read your pages for this lesson"; tapping it opens the sheet.

#### 7.10.8 Correcting and erasing

- **That's not right** (topic or sentence) → a small sheet: **Check me now** ("Two or three questions; whatever happens is what I'll go by") · **Start fresh on this** ("I'll go only by what you do from now on. Your course review dates don't change."). The topic row then shows "Corrected today".
- **Remove** a teacher sentence: gone at once, with a 5-second **Undo**.
- **Delete this page**: confirmation "Delete the page about Jacobian matrix? This removes the text you see. Your answers on it stay, and so does the record of what I wrote here before, so I may write on it again. To remove those too, use Erase this topic."
- **Erase this topic…**: confirmation "Erase Jacobian matrix? Your answers on it, what I worked out, its page and what I told you about it in your lesson conversations all go. Your messages, notes and highlights stay. Your place in the course doesn't change. If you keep your learning in Git, older versions there still hold it." **Erase** · **Cancel**.
- **Erase everything my teacher knows…**: a full-screen confirmation listing what goes ("Every record of what you answered, asked and told me, all topic pages, and what I told you about yourself in your lesson conversations.") and what stays ("Your place in each course and your review dates. The rest of your conversations with the teacher in each lesson. Your notes, highlights and handwriting. Use Reset progress or delete notes separately."), and one more line: "If you keep your learning in Git, older versions there still hold what is erased.", with the word ERASE typed on expanded and a hold-to-confirm button on touch. Afterwards Your topics shows its empty state.

#### 7.10.9 Sizes and access

- Compact: Your topics, a topic, the backlog and the editor are full screens; row actions sit behind ⋯. Medium: as compact with wider margins. Expanded: list and topic side by side.
- Every chip, switch and ⋯ is at least 48 high. The fluency chips are a radio group. A teacher sentence is read "Teacher's note, <sentence>, evidence: <n> answers"; a topic row "<title>, <state words>". **Why this?** is read "Why the teacher said this".
- Voice (R27): while the fluency question is pending its labels and "skip" are commands; "what makes you sure?" takes a spoken reason or "just show me"; a refresher offer takes "do it now", "later".

### 7.11 Where your learning is kept (increment 10, R31)

Settings → **Where your learning is kept** (always the first row of Settings). One column, max 560.

```
 ‹ Settings           Where your learning is kept
 ● This device only
   Nothing leaves this device. Use Export to make a copy.

 Keep it in step with your other devices, in a place you own:
 ┌ A private GitHub repository ────────────────────────────── Set up › ┐
 │ Works on every device and with the plugin. Keeps a history.         │
 ├ A folder · iCloud Drive ────────────────────────────────── Choose › ┤
 │ The simplest on iPhone, iPad and Mac.                               │
 ├ Google Drive ───────────────────────────────────────────── Sign in › ┤
 ├ Box ────────────────────────────────────────────────────── Sign in › ┘
 What is kept in step, and what never is ›
```
On laptops the folder row reads "A folder · any folder, such as one in iCloud Drive, Google Drive or Dropbox". Rows for places not built yet are absent, not greyed: today only GitHub is shown; the iCloud folder is next, Google Drive is postponed.

**What is kept in step** (a sheet, two columns): *Kept in step*: your answers and progress · your topics and their pages · your notes, highlights and handwriting · your papers list · your PDFs and pictures, up to 50 MB each (switch; the repository's history keeps deleted ones) · your conversations with the teacher (switch). *Stays on this device*: keys and sign-ins · the model you chose and what it may see · PDF files and pictures over 50 MB · downloaded courses · Pause and other settings.

**GitHub, three steps** (a sheet; each step one screen):
1. "Make a private repository": **Create it on GitHub** (opens GitHub's page with the name my-learning and Private chosen) · **I've made it, or have one already**.
2. "Paste a token": four numbered lines on making a fine-grained token limited to that one repository, **Open GitHub's token page**, the field, "It is kept only in this device's secure store." When sign-in with a code is available it comes first here (the code in large mono digits, **Copy code and open GitHub**) with **Use a token instead**. On the web build one more line: "In a browser the token passes through Learning Studio's relay on its way to GitHub. The relay keeps nothing."
3. The repository is named or picked (a public one is refused with its reason), then "Done. In step with GitHub." **Back to Today**.

**Folder, two steps:** the system folder picker, then "Done. In step with <folder name>." On iPhone and iPad a line under the button: "Pick a folder in iCloud Drive or On My iPad. For Google Drive or Box use their own rows."

**Both sides have something** (only then):
```
 ▏This device has 3 lessons, 41 topics and 12 notes, last used today.
 ▏GitHub has 5 lessons, 58 topics and 20 notes, last used on 28 Dec.
   [ Join them ]     Use what is in GitHub     Use what is on this device
 Joining keeps everything from both. Nothing is thrown away.
```
Each of the other two choices has a confirmation with the consequence in one sentence (R31.9).

**Connected:**
```
 ● A private GitHub repository · yourname/my-learning
   In step · 4 minutes ago                                   Sync now
   Include conversations with your teacher                       [on]
   Move to another place ›        Stop syncing ›
```
Status lines: "In step · <time> ago" · "Catching up…" (only while this screen is open) · "Last in step <time> ago. Will try when you're online." · a problem line in `ink` with one button: "GitHub sign-in has ended." **Sign in again** · "This repository is now public. Syncing has stopped so your answers aren't published." **Open on GitHub** · "The folder can't be found." **Choose it again** · "<Place> is full." **Open <place>**. The same status line sits at the foot of Your topics. A dot on ⚙ only for problem lines.

**Both kept.** After a sync that kept two versions, Today's greeting gains one sentence, once: "Your iPad and this Mac both changed the same paragraph about Jacobian matrix. I kept both." **Look** opens the page at the "Both kept" label (§7.10.4). For a note: "…both changed the note "Rows and columns". I kept both as two notes."

**Stop syncing:** "Everything stays on this device and in GitHub. This device forgets its sign-in." **Stop** · Cancel, then a link "Remove Learning Studio's access on GitHub".

**Erase (additions to §7.10.8):** with GitHub, the sentence "GitHub keeps earlier versions, so this is still in the repository's history." and, in a later slice, on Erase everything, a switch **Also clear the history on GitHub** with "Your other devices will pick up the cleared version next time they sync." With a folder, Drive or Box: "<Provider> may keep deleted files in its bin for a while. Empty it there."

Nothing about sync ever appears inside a lesson. Compact: all of the above are full screens; the code in step 1 is at least 28 pt and read digit by digit by screen readers.

### 7.12 Your own material in a lesson (R32, increment 11)

**Adding.** Step menu (⋯) and lesson details: **Add your own material** → a sheet with three rows: **A file** (PDF or picture) · **From your photos** · **Take a photo** (phones and tablets only; hidden where there is no camera). Choosing a PowerPoint or Keynote file: "Learning Studio opens slides as PDF. In PowerPoint: File → Export → PDF. In Keynote: File → Export To → PDF. Then add the PDF here." A picture gets one crop-and-turn screen (**Use this** · Retake/Choose another), then opens.

**Where it shows.**
- On the step, under the text: a quiet row "Your material · 2" that opens a list (name, "3 marks", when added). Nothing is shown when there is none.
- Lesson details: a section "Your material" with the same list across the lesson's steps.
- Library: **Papers and your material**, with a filter Papers · Yours · All; each of yours shows the lesson and step it belongs to.

**The reader**, opened from a lesson, is the paper reader (§7.9) with a bar at the top: "For step 9 of L01 · **Back to the lesson**". Back returns to the same step and scroll position.

| | Compact (phone) | Medium (iPad portrait) | Expanded (iPad landscape, laptop) |
|---|---|---|---|
| Material | full screen | full screen | left, beside the teacher |
| Teacher | bottom sheet, half and full | bottom sheet or side column if ≥ 840 | right column (§7.9.5) |
| Marks list | sheet from the toolbar | sheet | rail, folded by default |

**Marking a picture.** Toolbar: Mark · Note · Turn · (Ask). **Mark** then drag draws a rectangle with four handles; on touch, press and hold then drag, so one-finger scrolling still pans. A marked region shows a small menu: **Ask about this** · **Add a note** · **Pin** · **Remove**. Keyboard: `M` starts a mark in the centre, arrows move it, Shift+arrows resize it, Enter confirms, Esc cancels. Minimum region 24 × 24 points on screen. Each mark is numbered in the corner in reading order; the number is what the teacher's replies refer to ("the part you marked, 2").

**Asking, by what the model can do.**

| Situation | What the learner sees |
|---|---|
| PDF with text, any model | As §7.9.5: the passage or page text goes; chip "About: page 4 · your selection". |
| Picture or image-only page, model **can** look | Chip "About: the part you marked, 2" with a thumbnail of exactly what will be sent. First time per provider on the internet: the consent sheet (below). |
| Picture, model **cannot** look | Under the reply box: "This model can't look at pictures. Mark a part and type what it says, or choose a model that can in Settings." **Type what it says** opens a note on the mark; that text is then what the teacher gets, with "You typed this from the picture." |
| Not checked | "I haven't checked whether this model can look at pictures." **Check now** (sends a built-in test picture, a few seconds) · **Settings**. |
| No model, or offline with a model on the internet | Marking, notes and pins all work. Ask is off with the usual line (§7.7). Nothing is queued. |

**Consent sheet for pictures** (once per provider, unless "don't ask again" is left off): title "Send this picture to <Provider>?"; the crop, at the size it will be sent; "This picture and your question are sent to <Provider>. Pictures can show faces, names and other people's writing. Nothing else from your photos is sent."; **Send** (filled) · **Not now**; checkbox "Don't ask again for pictures to <Provider>". Settings → Teacher → What is sent lists "Pictures you mark: ask each time / allowed for <Provider>", with **Stop allowing**.

**Settings → Teacher → the model's row** gains "Can look at pictures: Yes / No / Not checked" with **Check** and a manual override.

**Files in step** (slice 11s, R32.10).
- *Another device, file on its way:* the page area shows the name, the marks list works, and "Not on this device yet. 12 MB." with **Get it now** (filled). On Wi-Fi this state lasts only until the sync's second step finishes; a thin progress line under the toolbar shows "Getting 3 files · 18 of 34 MB".
- *File too large or switch off:* "This file isn't on this device. **Add it again**", which accepts only the same file ("That's a different file. Add it as new material instead?"). On the device that has it: "84 MB. Too large to keep in step, so it stays on this device."
- *The once-only sheet* after the upgrade or at setup: title "Keep your PDFs and pictures in step?"; "23 files, 310 MB will be uploaded to your private repository yourname/my-learning. 2 files are over 50 MB and stay on this device."; **Upload** · **Upload on Wi-Fi only** · **Keep files on this device**. On compact it is a full-height sheet with the three choices stacked; the default button is the Wi-Fi one on phones and tablets and Upload on laptops.
- *Settings → Sync* gains: switch **Keep PDFs and pictures in step**; switch **Use mobile data for files** (phones and tablets with mobile data only); "Files kept in step: 310 MB of 4 GB" and "On this device: 640 MB".
- *Sync status* (§7.11) reads "In step · 2 files waiting for Wi-Fi" when that is the case; it is never an error.
- *Delete confirmation* adds: "GitHub keeps a copy in your repository's history. To remove it for good, delete the repository on GitHub."
- *What is kept in step* sheet: PDF files and pictures move to the *Kept in step* column ("up to 50 MB each").

**Screen readers.** Material row: "Your material, 2 items, button". A picture: "Photo, added 3 January, 2 marks"; each mark is a focusable item "Mark 2, upper right, note: the chain rule step", with the same four actions. A picture has no text to read: the app says so once ("This picture has no text the app can read. Notes on your marks are read instead.") and never invents a description. A description by the model is only ever a reply the learner asked for.

**Removing.** Remove from this step (keeps the material and its marks) · Delete the material (asks; removes the file, its marks, its notes and its thread on this device and, at the next sync, from the repo; pictures and notes it removes are listed first).

### 7.13 Maths, figures and demos (R33, increment 12)

**Maths.** Inline maths sits on the text baseline at the text size, in the text colour, and wraps with the line only at spaces around it (a formula itself never breaks; one wider than the line moves to its own scrolling row at inline size). A display formula is centred in its own row with 8 points above and below; if wider than the column it scrolls sideways within the row, with a fade on the cut edge, and is reachable by keyboard (arrow keys scroll it when focused). Long-press or right-click a formula: **Copy as LaTeX** · **Copy as text** (the spoken form). Selecting text across a formula copies its source between dollar signs.

- While a reply streams, an open `$` shows as typed; the formula snaps to typeset when it closes. Height changes are made without moving the text above.
- Cannot typeset: the source with its delimiters as typed, in the code style, nothing else. No red text, no "error". The full list of where the source shows is R33.1.
- Single-line labels (list titles, chips, buttons, notifications, search results) show the formula as readable Unicode worked out by the core ("J_ij = ∂f_i/∂x_j"), never its source. A card's title and column heads are typeset, not labels in this sense.
- The learner's own messages are typeset by the same rules.
- Notes and topic pages: typeset when reading; tapping Edit shows the source. The note editor gets no maths keyboard in these slices.
- Dark and high-contrast themes: maths takes the text colour; no images are involved.
- Screen readers: one item per formula, label = the spoken form, hint "maths"; read aloud uses the same words. Display formulas are their own stop.
- Compact: the same, with the sideways scroll doing more work; nothing shrinks below the learner's text size.

**Figures** are cards (§7.8) with a title row, the drawing, and a foot row: **Show the numbers** on a chart (**Hide the numbers** once open) or **Show as text** on a diagram (**Hide the text**), then **Ask about this**. A grid is already a table, so it has only **Ask about this**. Titles, column heads and slider names are typeset like any other line.

Keyboard order inside a figure: the drawing, then its buttons, then whatever follows.

| Card | Drawn as | Compact | Screen reader |
|---|---|---|---|
| Plot | axes with at most 5 ticks each, up to 4 lines told apart by colour **and** dash pattern, labels at line ends where they fit, else a legend below. A series of given points (40 or fewer) has a dot at every point; a formula line has sparse markers only when there is another line to tell it from. Marks are dots or dashed rules with short names, on a second row where two would collide | full width, 4:3; legend below | `alt`, then "Line chart, 2 lines, x from −3 to 3", then the table from Show the numbers (at most 12 rows per line, evenly spaced) |
| Diagram | boxes and arrows laid out by the app (flow left to right, or top to bottom when narrow; tree; stacked layers) | top to bottom, scrolls inside the card if taller than 60% of the screen, ending between two layers with a fade on the side that hides more | `alt`, then "5 parts", then "Tokens goes to Embedding…" in edge order |
| Grid | a table with optional highlighted cells (a border and a tint, never colour alone) | scrolls sideways inside the card past 4 columns | read as a table with row and column headers; highlighted cells say "highlighted" |

Touching or hovering a line shows the value at that point ("x 1.5, tanh 0.91"); with the keyboard, focus the plot and use the arrow keys to step along a line, Tab to change line. Figures never animate on their own. A figure the core rejected simply is not there; the reply's words stand.

**Demos** are a figure with a panel of up to 3 sliders (beside it when the card is at least 560 wide, below otherwise). Each slider: label, value, min and max at the ends; drag, arrow keys (one step), Page Up/Down (ten steps), and a **Reset**. Under the figure, one sentence about the current setting, updated as the slider moves and announced politely (not more than once a second) to screen readers. Reduce Motion: the figure redraws when the slider is released rather than while it moves. "Ask about this" puts a chip "About: Softmax temperature demo · temperature 0.5" above the message box, with **Remove**; the words are the core's, go with the next message only, and stay visible on the sent message.

**Course pages.** The same cards in authored steps look the same but carry no "from the teacher" mark. With no model, authored maths, figures and demos all work; only "Ask about this" is off.

**Words.** "Show the numbers" · "Hide the numbers" · "Show as text" · "Hide the text" · "Ask about this" · "About: …" · "Remove" · "Copy as LaTeX" · "Reset". "This figure couldn't be drawn." is **not** used: a bad figure is dropped silently and logged for the developer panel.

## 8. Copy

Voice: plain, second person, no exclamation marks, no praise inflation. Sentence case everywhere. "Gap" never "weakness"; "review" never "remedial"; "check" for questions inside lessons; "lesson" for a lecture; "teacher", never "AI", "bot", "assistant" or "tutor"; "model" for the language model and always by its name where known. The teacher says "I" sparingly and never claims feelings.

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
- Reset progress: "This deletes your progress, questions, conversations and reviews for this course on this device. Type the course title to confirm."
- Clear conversation: "Clear the conversation for this lesson? Your questions, reviews and progress are not affected." **Clear** / **Cancel**

### 8.6 Model failures (teacher voice, `from the course`)
Offline: "I can't reach the model while you're offline. Your message is saved, and I'll carry on from the course." · Key rejected: "<Provider> rejected the key. Check it in Settings." · Rate-limited: "<Provider> is rate-limiting right now." **Try again** · Timeout: "<Model> did not answer in time." **Try again** · Unreachable local: "Can't reach <host>:<port>. Is the server running?" **Try again** · Other: "The model could not answer (<status>)." **Try again**.

### 8.7 Privacy

Settings → About: "Your progress, answers, questions, conversations and notes stay on this device and in your own device backups, unless you turn on a teacher model or sync. There is no account. The app downloads course files from GitHub, and papers from the address you give. If you turn on a teacher model, what you write in a lesson or a paper is sent to that model together with the page you are on; the exact destination is shown where you set it up. If you agree, your topic pages and notes for the lesson or paper go with it. If you set up sync, your progress, answers, topic pages and notes are kept in your own private GitHub repository. Video links open in YouTube, outside this app."

Line under **Use this model**, and the basis of each reply's tag:

| Kind, host class | Copy |
|---|---|
| From the course only | "Nothing you write leaves this device." |
| Claude | "What you write in a lesson or a paper, with the page you are on, is sent to Anthropic using your key." |
| OpenAI | "What you write in a lesson or a paper, with the page you are on, is sent to OpenAI using your key." |
| Gemini | "What you write in a lesson or a paper, with the page you are on, is sent to Google using your key." |
| OpenRouter | "What you write in a lesson or a paper, with the page you are on, is sent to OpenRouter, which passes it to the provider of the model you chose." |
| Local, this device | "Stays on this device. Nothing you write leaves this device." |
| Local, your network | "Sent to <host> on your network and nowhere else. The connection is not encrypted." (omit the last sentence for https) |
| Local or custom, internet | "Sent to <host>. Learning Studio does not know who runs that server." |

**What is sent?** (link beside each): "Sent to the model: what you wrote; the text of the page you are on; once you have tried its checks, the teacher's notes and worked examples for it; which of its checks you have not tried, by topic only; the lesson's concept names, marking any with an open gap or in review; your open reviews, missed checks and last question in this lesson; what the on-device check found; and this page's recent conversation. Never sent: the wording, choices, answer keys or explanations of checks you have not tried; the key idea of a prediction you have not committed; your notes; other pages' conversations; mastery scores; or anything that identifies you or this device."

**Voice.** The first-use lines for speech are in §6.6.8; they are shown before the microphone is requested and in Settings → Voice.

### 8.8 The scripted teacher's lines

`{…}` are filled by the core. Lines are joined with a space; R22.1 gives the order and the 3-sentence limit. Concept titles are bold. Every line is a sentence the teacher could say aloud; none is a label.

| Rule | Line |
|---|---|
| Re-entry | "Picking up at step {k} of {N}: {title}." |
| + last activity | "Last time you got the check on {concept} right." · "Last time you missed the check on {concept}." · "Last time you asked "{question, ≤ 80 chars}"." · "Last time you made a prediction here." |
| Open gap on this step | "This step leans on {concept}, and your review of it is still open." · (already named in the line before) "This step leans on it, and that review is still open." The page's own line does not name that concept again. |
| Media kinds, break | `notes_md` / `body_md` verbatim |
| First page of a lesson, first visit | "Lesson {n}: {short_title}. About {duration_min} minutes in {g} parts, with a break in the middle. Stop whenever you like; I'll keep your place." (", with a break in the middle" only when the lesson has a break step) |
| After a fully answered check page | "Both right." / "All {t} right." / "{r} of {t} on that check." (t = 1: "Right." / "That one got away.") |
| First step of an objective group (any kind) | "The next part has one goal: {objective text}" (a text over 20 words stops at its first ";", ":" or ", and ") |
| Reading, new concepts | "This is where you meet {A}, {B} and {C}." (+ " and {n} more" beyond three) then, by where they are checked: "The check right after this covers what is new here." / "I'll check you on it at step {k}." / nothing |
| Reading, revisits | "This comes back to {A}, which you have met before." / "This comes back to {A} and {B}, which you have met before." |
| Authored line spoken by the teacher | verbatim, with "ask the tutor" → "ask me"; a note written as a title ("A short …") becomes "This {video\|animation\|diagram} is a short …" |
| Paper | "This one is a paper: {resource title}. Read for the claim; the details can wait." (a book: "This one is from a book: …"). Directly after another paper step: "Another paper, on the same question: {title}." when both serve the same objectives, else "One more paper: {title}." ("One more reading: {title}." for a book) |
| Quiz | "Let's see what stuck on {A}: one quick check." / "Let's see what stuck on {A} and {B}: {n} quick checks." ({A}, {B}: what the checks are on; "{A}, {B} and {n} more" beyond two) + when an earlier answer added a check not yet tried: "Your answers added one follow-up." |
| Exercise | First lab of a lesson: "Now you build it. Lab: {title}, about {est_min} minutes in class." Later ones: "Lab {k} of {n}: {title}, about {est_min} minutes in class." |
| Review stop | "You asked "{question}". Here is the short way back to {concept}." · (warm-up) "Before we start: a warm-up on {concept}, from your question in {Lnn}." · (gate) "Before we start: a quick check on {concept}." · (finished) "You finished this review of {concepts}. On we go." · (closed by later checks) "Your later checks covered this review of {concepts}. On we go." {concepts} names what is still open; all of them once done. |
| Recap facts | "You worked through {d} of {N} steps." + one of: "You tried {a} of {t} checks and got {r} right on the first try." (a ≥ 1) / "You did not try any of the {t} checks." (a = 0) + "{o} gap opened, {c} closed." (omitted when both are 0) + "{m} reviews are scheduled; the first is due {when}." (omitted when 0) |
| Gap closed (in place) | "That closes your gap on {concept}." |

| Dock state | Prompt |
|---|---|
| Prediction not committed | "A guess is fine. Being wrong here is useful." |
| Passive step | "Take your time. Tell me when you're ready, or if this loses you." |
| Quiz, unanswered | "Have a go at the checks above." |
| Quiz, all answered | "{r} of {t}. On we go." (all right) / "{r} of {t}. The explanations above are worth a second read." |
| Exercise | "Mark it when you have run the tests. You can carry on meanwhile." |
| Next page is a review stop | "Next is a short review of {concept}, added from your question." |
| Review stop | "Do this now, or come back to it?" |
| Recap, nothing skipped | "That is the lesson." |
| Recap, checks skipped | "That is the lesson. You skipped {c} checks; they take about {m} minutes and tell me what to bring back." + quick reply **Do the checks** |
| Recap, only labs or other steps open | "That is the lesson. {e} labs are still open; do them at a computer when you can." |

L01 examples, no model, first visit:

| Page | The teacher's line |
|---|---|
| S01 Orientation | "Lesson 1: JAX, autodiff, tokens and napkin math. About 120 minutes in 4 parts, with a break in the middle. Stop whenever you like; I'll keep your place." |
| S04 reading | "This is where you meet **Pytrees & tree_map**, **Explicit PRNG keys (split / fold_in)** and **vmap: automatic batching**. The check right after this covers what is new here." |
| S06 lab, after 2 of 2 on S05 | "Both right. Now you build it. Lab: Pytree parameter surgery and a memory budget, about 10 minutes in class." |
| S07 video | "The next part has one goal: Define the Jacobian of a vector function, compute J·v with `jax.jvp` … If partial derivatives themselves feel unfamiliar, ask me now: that is the fastest fix." (objective, then `notes_md` with the substitution) |
| S12 break | "Three minutes away from the screen. When you come back, ask me one thing that is still fuzzy; the earlier you ask, the better the next hour fits you." |
| S23 reading | "This comes back to **Operation counting for matmuls (FLOPs, Big-O)**, which you have met before." |
| Today, end reached, 4 checks and 4 labs open | "You reached the end of L01. Next is L02: Transformer forward pass in pure JAX. You skipped 4 checks (about 8 min); doing them tells me what to bring back later. 4 labs are still open; do them at a computer when you can." → **Start L02** · Do the 4 checks · 8 min · Review first · 2 min |

| Today | Line |
|---|---|
| First run | "This course is {n} lessons of about two hours each. I lead; you predict, read, check and build. We start with L01: {short_title}." |
| Mid-lesson | "Welcome back. You stopped at step {k} of {N} in {Lnn}, on "{title}"." |
| Waiting, both | "Two things are waiting: {d} questions are due (about {m} min), and your review of {concept} is still open ({m2} min)." |
| Waiting, one | "{d} questions are due (about {m} min)." / "Your review of {concept} is still open ({m2} min)." |
| Remaining | "After that, {r} minutes of this lesson remain." / "{r} minutes of this lesson remain." |
| Between lessons | "You finished {Lnn}. Next is {Lmm}: {short_title}." |
| End of lesson, steps open | "You reached the end of {Lnn}. Next is {Lmm}: {short_title}." + "You skipped {c} checks (about {m} min); doing them tells me what to bring back later." (c ≥ 1) + "{e} labs are still open; do them at a computer when you can." (e ≥ 1) + "{o} other steps are unread." (o ≥ 1) |
| Complete | "You have finished the course. Reviews will keep what you learned." |

### 8.9 Lines that use what the teacher knows (R30)

Placeholders are filled by the app. Counts in C1–C3 are all the learner's answers given without help in that subject, not a recent window. Time away is "<n> days" below 14 days and "<n> weeks" from 14. The same lines are used by the plugin's companion skill.

| Id | When | Line |
|---|---|---|
| F1 | Fluency question | "This lesson leans on <Subject>. Where are you with it?" |
| F2 | Answered `new` or `some` | "Thanks. I'll take it from the start." |
| F3 | Answered `working` or `fluent` | "Thanks. I'll offer each check first, and the explanation is there whenever you want it." |
| A1 | Today, away ≥ 21 days, a refresher waiting | "Welcome back. It's been <time>. <Lxx> builds on <Topic>, which you last used on <date>. <m> minutes on it first will make the lesson easier." |
| A2 | Today, a refresher waiting | "<Lxx> builds on <Topic>, which you haven't used since <date>." |
| O1 | Lesson opening, the refresher | "This lesson builds on <Topic>, which you haven't used for <time>. Want <m> minutes on it first?" |
| O2 | Lesson opening, recurring mix-up | "<Topic> has caught you more than once. It comes back in this lesson, so I'll slow down there." |
| O3 | Lesson opening, starting depth `working`/`fluent` | "You know <Subject>, so I'll offer each check first." |
| S1 | Check first | "You know this area, so try the check first?" |
| S2 | Check first, right | "You have this. The explanation is folded below if you want it." |
| S3 | One more check | "One more on <Topic> before we move on; it's still settling." |
| S4 | Returned topic (14 days or more, and likely forgotten) | "Quick one first: this step builds on <Topic>, which hasn't come up for <time>." |
| V1 | Verdict: still there | "Still there after <time>. On we go." |
| V2 | Verdict: faded | "It had faded a little and came back quickly. Here is the short version, then on we go." |
| V3 | Verdict: lost | "This one has gone for now, which is normal after <time>. I've put a <m>-minute refresher on your list." |
| V4 | Verdict: never settled | "This didn't settle the first time round: right on the day, not since. I've put a refresher on your list." |
| W1 | A step builds on a topic that has gone wrong lately (a state, not a verdict) | "<Topic> has gone wrong on <k> days, the last on <date>. I've put a refresher on your list." |
| C1 | Sure, before the reveal (nudge) | "Before I show it: what makes you sure? I'm asking because <HW> of <H> sure answers in <Subject> were wrong." |
| C2 | Sure and wrong | "Not this time. In <Subject>, <HW> of <H> sure answers were wrong, so it's worth a second look before you commit here." |
| C3 | Unsure and right | "Right. You marked it unsure, and <LR> of <L> unsure answers in <Subject> were right. You know more here than you're marking." |
| M1 | Said more than shown (once) | "You told me <declared phrase> <Subject>. So far <r> of <F> answers here were right without help, so I'll explain in full for now. That changes as soon as the answers do." |
| M2 | Said less than shown (once) | "You told me <declared phrase> <Subject>. <r> of <F> answers were right without help, so I'll stop over-explaining and offer checks first." |
| H1 | Lost me, caption | "this has helped before" |
| N-plan | Recap (nudge) | "When will you come back to this? Picking a time now makes it easier to do." **Tomorrow** · **In 3 days** · **Not sure** |
| N-one | Today with three or more things waiting (nudge) | "There's a lot waiting. If you do one thing, do this one, because <Lxx> needs it." |
| P1 | Consent | "May <Provider> read your topic pages and notes for the lesson you're in? It helps it answer in your terms. Without it, <Provider> still gets what I've worked out about these topics, but none of your words." |

Declared phrases: `new` "was new to you:" · `some` "you'd only met" · `working` "you use" · `fluent` "you could teach".

**Sentences the scripted teacher writes on a topic page** (each ends with its footnote; dates are the events' dates):
- Return: "Came back after <time> on <date>: <right first time | wrong first, right after the bridge | wrong again after the bridge>. <Still there | Faded, not lost | Gone for now>."
- Mix-up: "Wrong when sure on <date> and <date>."
- What helps: "<Kind of help> was followed by a right answer <h> times out of <u>."
- Settled: "Right first time on <k> different days, the last on <date>."

Words never used about the learner anywhere: weak, poor, bad at, slow, overconfident, underconfident, careless, lazy, beginner, expert, gifted, struggling, behind, streak. Internal names (`shaky`, `fading`, `weak`, `lost`, `developing`) never reach the screen except through the lines above. Shown fluency is always worded "getting started", "knows the basics", "uses it well", "deep"; declared fluency keeps the learner's own four choices.

Privacy copy additions (§8.7): Settings → About gains "With a teacher model, what the app has worked out about the topics of your lesson is sent with your message. Your topic pages and notes for that lesson are sent only to a model on this device, or to a provider you have said yes to. See and change this under Your topics."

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
| Teacher | IBM Plex Sans | 16 / 24 (Today greeting 18 / 28; in the panel 15 / 22, as are the learner's bubbles) | 400 | Everything the teacher says; scales with the reading-size setting |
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
| `accent` | The teacher mark; course actions: the move-on reply, Continue, links, current step, selection | `#0B5D54` 7.3 | `#6FC7B4` 9.0 |
| `on-accent` | Text on filled accent (figure is against `accent`) | `#FFFFFF` 7.8 | `#0A1F1C` 8.6 |
| `accent-tint` | Continue block, selected row, key idea | `#DCEDE9` | `#17332F` |
| `mark` | The learner's own: replies, predictions, notes, reviews added for them | `#8A5200` 6.0 | `#E0B15A` 9.1 |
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
| Course / teacher / learner | no rule, serif / teacher mark, sans, source / on the page 3 px `mark` rule + tint, sans; in the panel a `mark-tint` bubble at the trailing side | header text where needed ("Key idea", "You predicted") |

In greyscale and for all common colour-vision deficiencies every state above remains distinguishable by shape, fill or weight.

### 9.4 Space, shape, elevation
Grid 4: `4 8 12 16 24 32 48 64`. Page margins: 16 compact, 32 otherwise. Section spacing 32; between paragraphs per §9.1; list rows separated by a 1 px `rule`, not by gaps or boxes. Radius: 4 (code, chips, fields, buttons), 12 (top corners of bottom sheets), 0 elsewhere. Elevation: none on the page; sheets and the docked Ask panel get a 1 px `rule` edge, and floating sheets one soft shadow (`0 4 24`, 12 % black). Icons: outlined, 1.5 px stroke, 24 box (20 in dense rows), from a single bundled set; every icon-only control has a tooltip (pointer) and a semantics label.
Targets: touch ≥ 48×48 with ≥ 8 between adjacent targets; pointer ≥ 32×32. The dock row, choice rows and chapter rows are ≥ 56 high.

### 9.5 Motion
| Use | Duration, curve |
|---|---|
| Press, selection, toggle | 120 ms, ease-out |
| Step change | 120 ms cross-fade; no slide |
| Sheets, panels, outline, disclosure, gate collapse | 200 ms, ease-out (in), 160 ms ease-in (out) |
| Spine current-bar move | 200 ms, ease-in-out |
| Progress | Determinate bars only; indeterminate only for Load models, Test and the wait for a model's first token (a three-dot pulse) |

Nothing moves on its own: no autoplay, no auto-advance, no animated illustrations, no celebration. With reduced motion (OS setting): all of the above become instant (0 ms) except determinate progress; a model's streamed text appears in sentence chunks instead of a moving caret.

## 10. Accessibility

- **Text scale.** Layouts are tested at OS scale 200 % × reading size +4 at 360 wide. At ≥ 160 %: the dock stacks to two rows (Previous + field, then full-width move-on reply) and its quick replies wrap; choice rows grow; the meta line wraps; the bottom bar keeps icons and drops to single-line labels with ellipsis; the rail drops labels. Nothing is clipped, truncated titles get a full-text semantics label, and the Code/Table viewers honour the scale.
- **Screen readers.** Headings: step title is the page's level-1 heading; in-content headings follow. Landmarks: navigation, main, complementary (outline, conversation, margin). Reading order: spine → title → teacher's line → material → margin → dock (Previous, prompt, move-on) → teacher panel (header, thread, chips, message box). The panel is a complementary landmark labelled "Conversation with your teacher"; the thread is a log whose new messages are announced once, when complete, not token by token; step dividers are level-2 headings; each card is a group named by its title ("Check from the lesson", "Jacobian matrix, gap"); the scroll button is "Jump to newest"; the sheet's detents are reachable as the adjustable actions "Half" and "Full" and by the header buttons, never by drag alone. Each teacher turn is announced with its source ("Teacher, from the course: …"; "Teacher, llama3.2: …"); learner turns as "You: …". Spine label per §5.2. Maths is read as the Unicode text; code blocks are announced "Code, Python, 12 lines" and are navigable by line. Diagrams use `alt`; animations offer the transcript as their text alternative, announced as available. Gate placeholder: "Content hidden until you predict or skip." Live regions: quiz verdict, on-device verdict line, a model reply when it completes (not per token), download completion, "Step 10 of 27, Check".
- **Keyboard.** Every action is reachable with Tab/Shift+Tab, activates with Enter or Space, and has a visible focus ring. Sheets trap focus and return it to their opener; the teacher panel does not trap, except at the full detent. Panel order: header, thread (one tab stop; `↑`/`↓` move between messages, `End` jumps to the newest, `Enter` enters a message's cards and actions), chips, message box. Shortcuts (§11) are inactive while a text field has focus, except those with `Ctrl/⌘` and `Esc`.
- **Contrast and colour.** Tokens per §9.2; §9.3 guarantees non-colour cues. Disabled controls keep ≥ 3:1 and say why in a tooltip or adjacent text where it is not obvious.
- **Motion and time.** §9.5. The break timer never expires anything. No time limits anywhere.
- **Pointer and touch.** No action requires a gesture: every swipe, pinch, long-press and drag has a button or menu equivalent (sheet close buttons, zoom +/−, row ⋯ menu, viewer font size buttons).

## 11. Keyboard shortcuts (keys modifier)

| Keys | Action | Where |
|---|---|---|
| `→` / `←` | Move on (the dock's move-on reply) / Previous | Lesson, field not focused |
| `/` or `R` | Focus the message box (opens the panel if needed) | Lesson |
| `Ctrl/⌘+\` | Open or collapse the teacher panel | Lesson |
| `Ctrl/⌘+Shift+←` / `→` | Panel wider / narrower | Lesson, expanded |
| `Enter` / `Shift+Enter` | Send / new line | Message box |
| `L` | That lost me | Lesson, when offered |
| `Esc` / `Shift+Esc` | Leave the message box, then close the panel (narrow), sheet, viewer, Focus / panel to full (narrow) | Anywhere |
| `.` | Stop a streaming reply | Lesson |
| `M` | Talk: start or end a voice session; `Esc` stops speech first | Lesson, where voice exists (§6.6) |
| `O` | Outline open/close | Lesson |
| `F` | Focus on/off | Lesson, expanded |
| `Space` / `K`, `J` / `;` | Play/pause, back / forward 5 s | Animation step |
| `1–4` or `A–D` | Select choice | Page or session with one unanswered question in view; otherwise the focused question |
| `T` | Try again | Question |
| `Ctrl/⌘+Enter` | Commit prediction; save note | Gate, note |
| `Ctrl/⌘+1 / 2 / 3 / 4` | Today / Course / Review / Concepts | Anywhere |
| `Ctrl/⌘+F` | Focus search | Concepts |
| `Ctrl/⌘+,` | Settings | Anywhere |
| `Ctrl/⌘ +` / `−` / `0` | Reading size up / down / default | Anywhere |
| `?` | Shortcut list (sheet) | Anywhere |

Single-key shortcuts are inactive while any text field has focus. Tooltips on pointer hover show the shortcut after the label.

## 12. iPad, split view, landscape

- **iPad full screen, landscape**: expanded. Portrait: medium. Touch targets stay ≥ 48 regardless of class; with a trackpad the pointer rules add hover and tooltips, and with a keyboard §11 applies.
- **Split View / Slide Over / Stage Manager**: the class follows the window. 1/3 split and Slide Over are compact (the full phone layout); 1/2 is compact on 11-inch, medium on 13-inch; 2/3 is medium. Dragging the divider re-lays out live with no reload: the outline pane becomes a sheet (closed), the teacher panel keeps its thread, scroll position and draft and takes the placement of the new class (right-hand sheet ↔ bottom sheet at half), the margin column folds inline at its anchors, the playing animation keeps playing.
- **Beside a terminal or notebook** (the expected laptop and iPad use): at compact width on desktop the player is fully usable; R8.2's commands appear only in expanded, so at narrower desktop widths the exercise shows the file path and the note "Widen the window to see the commands."
- **Phone landscape** (medium + short): §5.1 short layout. Intended for animations, diagrams, wide code and tables; the Code/Table viewers and diagram zoom use the full screen with a single ✕. The teacher panel is a trailing side sheet at 50 % so the keyboard does not cover the page.
- **Safe areas**: content respects notches and the home indicator; the dock and bottom bar extend their background under the home indicator with controls above it.
- **Desktop window minimum**: 320×480. Window size and position are restored on launch.

## 13. Component inventory

Kept as built: `Spine` (full, mini), `OutlineList`, `MarkdownLite` (`CodeBlock`, `DataTable`, viewers), `MediaFrame`, `QuizQuestion`, `ConfidencePicker`, `ReviewStop`, `ExercisePanel`, `SeverityMark`, `MasteryLadder`, `TierLadder`, `NeighbourDiagram`, `OwnBlock` (learner voice container), `AdaptiveScaffold`, `LayoutInfo`.

Changed: `ActionBar` → kept for On my own pace and as the row inside `ReplyDock`; `PredictionGate` → teacher-voiced prompt, self-rating, feedback slot; `AskContainer`/`AskPanel` and `ConversationDrawer` → `TeacherPanel` (right-hand sheet or bottom sheet) with the result widgets re-housed in the `Result` card; `ReplyDock` → `LessonDock` (Previous, prompt, Ask bar on narrow, move-on) with its field removed; `StepView` gains `TeacherLine` and drops `notes_md` under media; `ResumeBar` removed; shell gains the Today destination.

New: `TeacherMark`, `TeacherLine` (mark + text + source; no rule), `LessonDock`, `AskBar`, `TeacherPanel` (`PanelHeader`, `Thread` on our own list: `LearnerBubble`, `TeacherMessage`, `StepDivider`, `DayDivider`, `MessageActions`, `ScrollToNewest`; `SuggestionChips`; `MessageBox` with Send/Stop/microphone and the voice state row), the card catalog registered with `genui` (`ResultCard`, `LostMeCard`, `CheckCard`, `StepLinkCard`, `ConceptCard`, `FigureCard`, `StepsCard`, `CompareCard`, `CodeCard`, `ReviewOfferCard`, `LimitCard`, `FailureCard`), `TodayPage`, `ProviderSetup` (kind picker, form, host-class line, test result), `TranscriptPage`. `flutter_chat_ui` supplies list virtualisation, keyboard handling and scroll anchoring only; every visible part is ours, drawn with §9 tokens.

Each takes size class and modifiers from `LayoutInfo`; none reads screen size or platform itself.
