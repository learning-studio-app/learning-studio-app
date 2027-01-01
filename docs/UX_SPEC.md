# Learning Studio app: UX specification

Companion to [REQUIREMENTS.md](REQUIREMENTS.md); `R…` refers to it. All sizes are logical pixels. Copy in "quotes" or `code style` under a **Copy** heading is exact.

## 1. Character

Learning with a teacher who has the course open in front of you both. The page is what the teacher is showing; the dock under it is where you answer. It is not a chat log and not a reader with an assistant beside it: the teacher's voice sits at the top of every page, the authored material fills the page, and the learner moves on by replying.

Warm paper, ink, hairline rules. Lists and running text, not cards. Three voices, told apart by typeface and a rule, never by bubbles or avatars:

| Voice | Set in | Marked by |
|---|---|---|
| **The course** (authored material) | Reading serif on paper | Nothing. It is the page. |
| **The teacher** | UI sans, `ink` | 2 px `accent` rule at the leading edge, and a source tag: `from the course`, `on-device check`, or the model's name |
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

Top to bottom, every page: spine → step title → **teacher's line** → **the material** → (end of page) → **dock**.

**Compact**
```
┌────────────────────────────────────┐
│ ‹  L01 · JAX, autodiff, tokens…  ⋮ │ top bar 48: back · lesson · menu (Outline, Pace, Add note, Lesson details)
│ ▮▮▮▮▮▮▮▮▯▯▯ · ▯▯▯▯▯▯▯▯▯▯▯▯▯▯▯      │ spine 28
│ 9 of 27 · 0:34–0:39 · Reading      │ meta 20 (+ " · 2 replies" when the page has a thread)
├────────────────────────────────────┤
│ From the Jacobian to JVP, VJP and  │ step title (serif)
│ grad: one worked example           │
│ ▏This is where you meet            │ teacher's line (sans, accent rule)
│ ▏Computational graphs. The check   │   from the course
│ ▏right after this covers it.       │
│                                    │
│ One function, three objects. Take  │ the material (serif), as authored
│ f(x, y) = …                        │
│▕ code block, edge to edge         ▏│
├────────────────────────────────────┤
│ ▏Take your time. Tell me when      │ dock: teacher's prompt + quick replies
│ ▏you're ready.       That lost me  │   (always visible)
│ ‹  [ Reply or ask…        ] Continue › │ dock row 64 + safe area: previous · field · move-on
└────────────────────────────────────┘
```
Top bar and spine scroll away with content and return on any upward scroll; the dock row never hides.

**Medium**: as compact with rail 72, 32 side margins, reading column `min(680, width − 64)` centred; the dock spans the column. Outline is a left side sheet (320, scrim).

**Expanded**
```
┌────┬──────────────┬──────────────────────────────────────────────────────┐
│rail│ OUTLINE 280  │ ▮▮▮▮▮▮▮▮▯▯▯ · ▯▯▯▯▯▯▯▯▯   9 of 27 · 0:34–0:39 · Reading │
│ 80 │ A JAX model  │──────────────────────────────────────────────────────│
│    │  ✓ 1 Orient… │ Step title                               ┆ margin 240 │
│    │ B Jacobians  │ ▏Teacher's line                          ┆ notes,     │
│    │  ● 9 From t… │ Material, column max 680                 ┆ why this   │
│    │  ◇ review 6m │ …                                        ┆            │
│    │    10 Check… │──────────────────────────────────────────┘            │
│    │              │ ▏Take your time. Tell me when you're ready.  That lost me│
│    │              │ ‹ Previous  [ Reply or ask…            ]  Continue ›   │ dock, column width
└────┴──────────────┴──────────────────────────────────────────────────────┘
```
- Content width `Wc` = window − rail − outline (if open). Reading column = `min(680, Wc − 64)`, left-aligned to a 32 margin when the margin column shows, else centred. The dock and the conversation drawer are exactly as wide as the reading column and aligned with it: there is no side chat panel at any size.
- Margin column (240, 24 gutter) shows when `Wc ≥ 1008`; otherwise its items render inline at their anchor.
- Outline toggles with its button or `O`; width 280.
- **Focus** (`F`): hides rail and outline, centres the column.
- Media frames may exceed the reading column up to `min(960, Wc − 64)`.

**Short modifier** (height < 480): top bar, spine and meta collapse into one 40 row; the dock becomes a 56-wide vertical strip on the trailing edge (Previous, Reply, move-on; each 56×56); Reply opens the conversation as a trailing side sheet at 50 % width; media fits the remaining height.

**On my own pace** (R4.9): no teacher's line; the dock row is `‹ Previous · Ask · Next ›` and shows no prompt.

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

The dock replaces a "Next" bar: the learner moves on by answering the teacher.

| Part | Spec |
|---|---|
| Previous | Icon button `‹` (48; the word "Previous" in expanded). Disabled on the first page. |
| Reply field | Single line, grows to 5; placeholder "Reply or ask…"; send button appears with the first character; `Enter` sends with a hardware keyboard, `Shift+Enter` new line; on touch the keyboard's send key sends. 4000 max. |
| Move-on reply | The only filled (`accent`) control on the screen, trailing. Labels per R22.2: "Continue", "Skip checks" (outlined, not filled), "Review · 6 min" (outlined in `mark`), "Finish lesson". Absent while a prediction is uncommitted. |
| Teacher's prompt | One or two lines above the row, teacher voice, with the other quick replies (text buttons, max 2) at its trailing end; wraps under on compact. |

- The prompt line and its quick replies are always visible above the row, from the moment the page opens: the learner can always see what the teacher expects next and can always say **That lost me** without scrolling. One line on compact (the prompt truncates with an ellipsis before the quick reply does; full text on focus); up to two lines otherwise. Height 36 compact, 44 otherwise.
- Moving on: 120 ms cross-fade, scroll to top (or the saved offset when returning), focus to the step title, title and teacher's line announced. There is no horizontal swipe between pages.
- While a model reply is streaming the field stays usable (the message queues, shown greyed above the field with ✕ to withdraw) and the send button is replaced by **Stop**.
- With touch, tapping the field raises the keyboard and the dock rides on it; at least 35 % of the page stays visible.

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

### 5.11 Why this does not become a chat log

- **One page at a time.** The conversation belongs to a page. Moving on closes it; nothing from step 3 is above you at step 9.
- **The material is never inside a message.** Readings, figures, animations, checks and labs render on the page at full width with their own components. The teacher's line is at most 3 sentences; model replies are capped (R23.4).
- **A page's thread is short by construction.** It lives in the drawer (§6), not in the column; the column does not grow when you talk.
- **History is by place, not by time.** Going back to a page shows its thread; the lesson transcript (§7.8) is grouped by step.

## 6. Conversation

### 6.1 The drawer

The conversation for the current page is a drawer that rises from the dock, in every size class: same widget, same width as the dock (full width on compact, column width otherwise), never a side panel (except under the short modifier, §5.1).

| Detent | Height | When |
|---|---|---|
| Closed | Dock only | Default. Meta line shows "· n replies" if the page has a thread; tapping it opens the drawer. |
| Open | As tall as the newest exchange needs (the learner's message, the teacher's reply, its attachments and quick replies), min 120, max 46 % of window height; older turns scroll inside | Opens automatically when the learner sends a message or taps a quick reply that produces a teacher turn, and grows as a reply streams. A two-line answer therefore covers two lines of page, not half of it. The page above stays visible and scrollable. |
| Full | 92 % | Drag up, or `Shift+Esc`; for long replies and for answering an inline check. |

Header 40: "Step 9 · conversation", ✕ (`Esc`). Non-modal: no scrim, focus is not trapped. The dock row is the drawer's footer. Moving on closes it. Drag handle on touch; resize buttons (▴ ▾) with a pointer.

### 6.2 Anatomy of a thread

Oldest at top, newest at the bottom above the dock; opening scrolls to the newest.
```
 ▍what is a Jacobian?                                               (learner voice)
 ▏◑ Jacobian matrix · gap · reviewed in this lesson                 (teacher voice) on-device check
 ▏Short explanation  For f: ℝⁿ → ℝᵐ the Jacobian J(x) is the m×n matrix …   More
 ▏Added after this step: a 4 min bridge and 2 checks (+6 min). Added to L04: a 3 min warm-up.
 ▏[ Go to review ]   Keep reading
 ▏A Jacobian collects every partial derivative of a vector function …▌        Claude Opus 5.6 · Stop
 ▏                                               1,240 in · 182 out tokens
```
- Teacher turns: text in UI label size +1 (15/22), markdown-lite allowed (inline code, bold, lists, code blocks with Copy); source tag right-aligned under the turn in UI small `ink-3`.
- Learner turns: their text, `mark` rule and tint, no name.
- Attached to a teacher turn, when present: an on-device result (§6.3), an inline check (the §5.7 component, header "Check from the lesson"), a step link (text button "Go to step 7 · The Jacobian matrix"), quick replies.
- Usage footer on model turns: "1,240 in · 182 out tokens" or "tokens unknown"; for a `this device` host append " · on this device"; a currency figure only if the server sent one.
- Quick replies under the newest teacher turn only (max 3): after a model answer **Explain it differently**; after That lost me the concept choices; after an on-device no-match **Choose a concept**, **Set up a model**.

### 6.3 On-device result

Shown as a teacher turn tagged `on-device check` for every free-text message and every lost-me choice. Order: verdict line → short explanation → what changed → actions.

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
**Short explanation**: the concept's `remedial_bridge_summary`, collapsed to 4 lines with "More". **Actions**: gap cases → **Go to review** (filled inside the drawer) and **Keep reading**; other cases none.
When a model's `@@concept` changes the plan, a second on-device result follows the model's reply, headed "Plan updated" (or "No change").

### 6.4 That lost me

Teacher turn, `from the course`: "This step leans on a few earlier ideas. Which one feels shaky?" then up to 4 concept buttons (title + mastery ladder or gap circle), **None of these**, and with a model **Explain it differently**. Choosing a concept adds the learner turn "<Concept>" and its on-device result. **None of these** → "Then tell me what is unclear, in your own words." and focus to the field. With no candidates only that last line is shown.

### 6.5 Model replies

- First token wait: three-dot pulse after the source tag; no spinner over the page. Text streams in place; the drawer does not auto-scroll once the learner has scrolled up.
- **Stop** ends the stream; the turn keeps what arrived, tagged "stopped".
- Failure: one teacher line per §8.6 with **Try again**; the on-device result above it is unaffected.
- After the reply limit (R23.8): "That is 40 model replies in this lesson. Keep using the model here?" **Keep going** / **Course only for now**.
- Fallen back after three errors: "The model is not responding. I'll carry on from the course." **Try the model again**.
- Disagreement with a graded check: the model explains; a fixed line follows, `from the course`: "The answer key is the course's and stays as graded."

### 6.6 Voice

Voice is the same conversation, spoken. It adds one control (**Talk**), one strip (the voice strip) and nothing else: no voice screen, no avatar, no waveform. Absent on Linux. Requirements: R27.

#### 6.6.1 Where Talk lives

| | Compact (phone) | Medium (iPad portrait) | Expanded (iPad landscape, laptop) |
|---|---|---|---|
| Talk control | Microphone icon inside the reply field's trailing end (48 target). With text in the field it gives way to Send. | Icon button between the field and the move-on reply. | Same, with the label "Talk"; `M` toggles it. |
| Voice strip | Replaces the teacher's prompt line in the dock while a session runs (same height, one line). | Same, up to two lines. | Same. |
| Conversation drawer | Unchanged. The dock, and so Talk and the strip, stay below it at every detent. A spoken reply opens the drawer exactly as a typed one does (sized to the exchange, §6.1). | | |
| Teacher's line | A small speaker button at its trailing end reads that line once (no session needed). | | |

Talk is outlined when idle and tinted `mark` with the word of its state next to it when a session runs; the move-on reply stays the only filled `accent` control. Talk is not shown on Today, Course, Review (the review session reuses the lesson dock and so has it) or Settings.

#### 6.6.2 The voice strip

```
 ● Listening…   "why does reverse mode need"                 [ End ]
 ● Sending · Cancel   "why does reverse mode need only one pass"
 … Thinking                                                  [ End ]
 ▸ Speaking · tap to interrupt                               [ End ]
 ‖ Paused while the clip plays                    [ Resume ] [ End ]
```
- The state word is always present; the mark before it is decoration. The learner's words appear live, in learner voice, truncated from the front on one line.
- **Sending · Cancel** shows for 1 s as a determinate bar under the strip (no bar with reduced motion: the word alone). Speaking again restarts listening with the text kept; **Cancel** moves the text into the reply field for editing.
- A command is acknowledged in the strip for 1 s ("Heard: next") and then acted on; it leaves no message in the thread.
- Tapping anywhere on the strip while **Speaking** stops the speech and starts listening.
- When a session ends by itself the strip shows the reason for 4 s, then the teacher's prompt returns: "Voice ended: nobody spoke." · "Voice ended when you left the app." · "Voice ended: the microphone is in use elsewhere."

#### 6.6.3 Captions

- Teacher speech: the text being spoken is the text on screen (teacher's line, question, explanation, thread reply). The voice strip shows the sentence being spoken; the page does not scroll by itself.
- Learner speech: live in the strip; final text lands where typing would put it (thread message, prediction box, or a selected choice).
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
- Split View and rotation (§12): the session continues; the strip re-lays out.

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

| Situation | What shows (strip or under the field; never a dialog) |
|---|---|
| Microphone or speech permission denied | "Microphone access is off. You can still type." **Open Settings** |
| No recogniser, or no English recognition on this device | Talk is absent. The speaker button and Read aloud still work. Settings → Voice: "This device can't turn speech into text." |
| Recognition needs a connection and there is none | "Speech recognition needs a connection on this device. You can still type." |
| Nothing heard in one listen | Spoken and shown: "I didn't hear anything." Listens once more, then the session ends (§6.6.2). |
| A choice word was expected and not heard | "I didn't catch a letter. Say A, B, C or D, or tap one." Nothing is selected. |
| Speaking failed | The text stays on screen; no message. |
| The model fails mid-session | §8.6 line, spoken; the session continues from the course. |

#### 6.6.10 Screen readers and motion

With VoiceOver or TalkBack running: the app itself does not speak and there are no sessions; Talk is labelled "Dictate" and puts one utterance into the reply field without sending. Otherwise: Talk's label is "Talk with the teacher" and its value is the state word; state changes are announced politely; the strip is a live region. Reduced motion: no pulse, no level meter, no progress bar under **Sending**.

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

Settings → About: "Your progress, answers, questions, conversations and notes stay on this device and in your own device backups. There is no account, and the app does not upload them. The app downloads course files from GitHub. If you turn on a teacher model, what you write in a lesson is sent to that model together with the page you are on; the exact destination is shown where you set it up. Video links open in YouTube, outside this app."

Line under **Use this model**, and the basis of each reply's tag:

| Kind, host class | Copy |
|---|---|
| From the course only | "Nothing you write leaves this device." |
| Claude | "What you write in a lesson, with the page you are on, is sent to Anthropic using your key." |
| OpenAI | "What you write in a lesson, with the page you are on, is sent to OpenAI using your key." |
| Gemini | "What you write in a lesson, with the page you are on, is sent to Google using your key." |
| OpenRouter | "What you write in a lesson, with the page you are on, is sent to OpenRouter, which passes it to the provider of the model you chose." |
| Local, this device | "Stays on this device. Nothing you write leaves this device." |
| Local, your network | "Sent to <host> on your network and nowhere else. The connection is not encrypted." (omit the last sentence for https) |
| Local or custom, internet | "Sent to <host>. Learning Studio does not know who runs that server." |

**What is sent?** (link beside each): "Sent to the model: what you wrote; the text of the page you are on; once you have tried its checks, the teacher's notes and worked examples for it; the lesson's concept names, with labels for how well you know them; your open reviews, missed checks and last question in this lesson; what the on-device check found; and this page's recent conversation. Never sent: answer keys or explanations of checks you have not tried; the key idea of a prediction you have not committed; your notes; other pages' conversations; mastery scores; or anything that identifies you or this device."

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
| Teacher | IBM Plex Sans | 16 / 24 (Today greeting 18 / 28; in the drawer 15 / 22) | 400 | Everything the teacher says; scales with the reading-size setting |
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
| `accent` | The teacher's rule; course actions: the move-on reply, Continue, links, current step, selection | `#0B5D54` 7.3 | `#6FC7B4` 9.0 |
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
| Course / teacher / learner | no rule, serif / 2 px rule, sans, source tag / 3 px rule + tint, sans | header text where needed ("Key idea", "You predicted") |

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
- **Screen readers.** Headings: step title is the page's level-1 heading; in-content headings follow. Landmarks: navigation, main, complementary (outline, conversation, margin). Reading order: spine → title → teacher's line → material → margin → dock prompt → replies → field. Each teacher turn is announced with its source ("Teacher, from the course: …"; "Teacher, llama3.2: …"); learner turns as "You: …". Spine label per §5.2. Maths is read as the Unicode text; code blocks are announced "Code, Python, 12 lines" and are navigable by line. Diagrams use `alt`; animations offer the transcript as their text alternative, announced as available. Gate placeholder: "Content hidden until you predict or skip." Live regions: quiz verdict, on-device verdict line, a model reply when it completes (not per token), download completion, "Step 10 of 27, Check".
- **Keyboard.** Every action is reachable with Tab/Shift+Tab, activates with Enter or Space, and has a visible focus ring. Sheets trap focus and return it to their opener; the conversation drawer does not trap. Shortcuts (§11) are inactive while a text field has focus, except those with `Ctrl/⌘` and `Esc`.
- **Contrast and colour.** Tokens per §9.2; §9.3 guarantees non-colour cues. Disabled controls keep ≥ 3:1 and say why in a tooltip or adjacent text where it is not obvious.
- **Motion and time.** §9.5. The break timer never expires anything. No time limits anywhere.
- **Pointer and touch.** No action requires a gesture: every swipe, pinch, long-press and drag has a button or menu equivalent (sheet close buttons, zoom +/−, row ⋯ menu, viewer font size buttons).

## 11. Keyboard shortcuts (keys modifier)

| Keys | Action | Where |
|---|---|---|
| `→` / `←` | Move on (the dock's move-on reply) / Previous | Lesson, field not focused |
| `/` or `R` | Focus the reply field | Lesson |
| `Enter` / `Shift+Enter` | Send / new line | Reply field |
| `L` | That lost me | Lesson, when offered |
| `Esc` / `Shift+Esc` | Close drawer, sheet, viewer, Focus / drawer to Full | Anywhere |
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
- **Split View / Slide Over / Stage Manager**: the class follows the window. 1/3 split and Slide Over are compact (the full phone layout); 1/2 is compact on 11-inch, medium on 13-inch; 2/3 is medium. Dragging the divider re-lays out live with no reload: the outline pane becomes a sheet (closed), the conversation drawer keeps its detent, thread and draft at the new width, the margin column folds inline at its anchors, the playing animation keeps playing.
- **Beside a terminal or notebook** (the expected laptop and iPad use): at compact width on desktop the player is fully usable; R8.2's commands appear only in expanded, so at narrower desktop widths the exercise shows the file path and the note "Widen the window to see the commands."
- **Phone landscape** (medium + short): §5.1 short layout. Intended for animations, diagrams, wide code and tables; the Code/Table viewers and diagram zoom use the full screen with a single ✕. The conversation is a trailing side sheet at 50 % so the keyboard does not cover the page.
- **Safe areas**: content respects notches and the home indicator; the dock and bottom bar extend their background under the home indicator with controls above it.
- **Desktop window minimum**: 320×480. Window size and position are restored on launch.

## 13. Component inventory

Kept as built: `Spine` (full, mini), `OutlineList`, `MarkdownLite` (`CodeBlock`, `DataTable`, viewers), `MediaFrame`, `QuizQuestion`, `ConfidencePicker`, `ReviewStop`, `ExercisePanel`, `SeverityMark`, `MasteryLadder`, `TierLadder`, `NeighbourDiagram`, `OwnBlock` (learner voice container), `AdaptiveScaffold`, `LayoutInfo`.

Changed: `ActionBar` → kept for On my own pace and as the row inside `ReplyDock`; `PredictionGate` → teacher-voiced prompt, self-rating, feedback slot; `AskContainer`/`AskPanel` → `ConversationDrawer` (one container, three detents) reusing the result widgets as `EngineResultTurn`; `StepView` gains `TeacherLine` and drops `notes_md` under media; `ResumeBar` removed; shell gains the Today destination.

New: `TeacherLine` (text + source tag; accent rule), `ReplyDock` (prompt, quick replies, field, move-on, stop), `ConversationDrawer`, `ThreadView` (`TeacherTurn`, `LearnerTurn`, `EngineResultTurn`, `InlineCheck`, `StepLink`, `UsageFooter`), `LostMePicker`, `TodayPage`, `ProviderSetup` (kind picker, form, host-class line, test result), `TranscriptPage`.

Each takes size class and modifiers from `LayoutInfo`; none reads screen size or platform itself.
