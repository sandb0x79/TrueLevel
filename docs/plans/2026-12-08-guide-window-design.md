# Guide window redesign (design pass, 2026-12-08)

Status: proposed, awaiting Gregg's answers to the questions below. Repo head 0.17.5 (c5fb9b4).
Goal: the main window (`UI/Frame.lua`, lines fed by `Core/Display.lua`) reads at a glance: what to do now, what is next, and everything else out of the way until asked for.

## 1. Inventory (measured from code)

The window is a fixed chain of 15 FontStrings anchored top to bottom (`UI:create`, Frame.lua 200-382). An empty string has zero height, so a line "appears" when its builder returns text. Default size 300 x 118 (`Progress.getFrameSize`), content width 258 px (`Display.contentWidth`), height clamped to 96..420 (`Display.frameSizeBounds`); `fitHeight` sums the lines and clamps.

| # | Element | Source | Shown when | How often |
|---|---|---|---|---|
| 1 | Title (14pt, gold) | `Util.stepTitle` | a step exists | always |
| 2 | Meta (12) | `Display.kindLabel` + optional + npc | a step exists | always |
| 3 | Where (13, no wrap) | `Display.whereHint` | step has `where` | nearly always |
| 4 | Travel (11, wraps) | `result.travel` from `Planner.travelAdvice` | not on taxi and a leg is advised | when the pick is in another zone or a flight helps |
| 5 | Body (13, wraps) | `step.text` + `Display.stepNote` | a step exists | always, 1 to 3 lines |
| 6 | Objectives (13, one per line) | `Display.objectiveLines` | kind `complete` and quest in log | most of the time while questing; 1 to 5 lines |
| 7 | Targets (11, no wrap) | `Targeting.line`, max 4 names | current or next step is kill/loot | most `complete` steps |
| 8 | Next (11, no wrap) | `Display.nextHint` | `showNext` (default on) and `result.next` | nearly always |
| 9 | Pick up (11, wraps) | `Display.pickupHint(pickups, 3)` | any in-zone accept step not current and not deferred (Planner 3247) | common in hubs; list is unbounded, shows 3, no "+N" |
| 10 | Later (11, no wrap) | `Display.laterHint` | over-level quests deferred | common from the 20s |
| 11 | Out of the way (11, no wrap) | `Display.awayHint` | other-zone leftovers in the log | common from the 30s |
| 12 | Reminders block (11, wraps, one FontString) | `Display.reminderLines`: log full, crowded, train, set hearth, vendor (up to 4: repair, ammo, food, water), class quests (max 2, `CLASS_LINE_LIMIT`), mount (level 30 until riding) | each piece on its own condition | at 30 to 39 the mount line is always there; train after most even levels |
| 13 | Party block (11, wraps) | `Party.windowLines`: header, one per member (max 4), "Shared" (1), "They need" (max 3) | grouped with Party sync on | 0 solo; up to 9 lines in a full group |
| 14 | Skipped (N) (11, click) | `Display.skippedLine` | any skip in this guide | sticky once you skip |
| 15 | Timer (11, no wrap) | `Timer.footerLine` | `showTimer` (default on) | always |
| 16 | Button row + progress bar | Frame.lua 388-463 | always | always |
| 17 | Undo button (top right) | `App:undoVisible` | 10 s after a skip | rare |

Off-window but related: waypoint arrow with its own objective text (`showArrowObjective`), Target button, Hearth button, title tooltip (`Display.tooltipLines`: why, chain, later).

Busy case, solo at level 35: 3 header + 2 travel + 3 body + 4 objectives + targets + next + 2 pick up + later + away + reminders (log full, crowded, train 2, hearth, 3 vendor, 2 class, mount = 11) + skipped + timer = 32 lines; in a full group add 9. At about 14 px per small line plus about 105 px of fixed chrome, 420 px holds roughly 22 lines. Past that, `fitHeight` stops growing and the FontStrings (frame has no `SetClipsChildren`) spill over the button row. The screenshot's "about ten same-weight lines" is the typical case, not the worst.

Found while measuring (fix in slice 1): `self.fonts` omits travel, train/reminders, party and skipped, so Font scale does not resize them. Targets, Next, Later, Away and Timer do not wrap and truncate silently at 258 px.

Live data: the SavedVariables (`WTF/.../Sandbox-Mcstabbin/SavedVariables/TrueLevel.lua`, level 35, Stranglethorn Vale) store settings, skips and timer, but no per-render line counts, so frequencies above are condition-based. Settings there: `showNext`, `showTimer` on; frame at default width.

## 2. Layout approaches

Mockups are 50 columns, about 258 px of content at 11pt. Quest names are stand-ins for the screenshot's (only its description reached this pass); the line kinds, order and counts match it.

### A. Three tiers: Now, Soon, Info footer (collapsible)

```
+------------------------------------------------+
| [o] Raptor Mastery                         [x] |
|     Kill  .  Hemet Nesingwary Jr.              |
|     Stranglethorn Vale 32.1, 17.4  .  140 yd   |
|  Stranglethorn Raptor  6/10                    |
|  ------------------------------------------    |
|  Targets  Stranglethorn Raptor                 |
|  Next     Turn in  Raptor Mastery              |
|  Pick up  Bloodscalp Ears . Hunt for Yen.. +1  |
|  ------------------------------------------    |
|  Later 1 . Away 1 . Train . Mount 23/120g .    |
|  Skipped 3 . Lv 35 41m                     [+] |
|  [<][>] [x][@][*][^]  [=========---------]     |
+------------------------------------------------+
```
What moves: Now tier (title, meta, where, body, objectives) keeps today's big type. Soon tier (Targets, Next, Pick up, plus urgent reminders: log full, crowded, repair, "They need") gets a fixed muted label column and bright values. Everything else (Later, Away, train, hearth, food/water/ammo, class, mount, party members, skipped, timer) collapses into one or two grey summary lines; [+] expands it to today's full lines.
At 3x (8 pick-ups, 5 targets): Pick up stays one row, `Pick up (8)  Bloodscalp Ears . Hunt for Yenniku +6`, hover lists all 8; Targets caps at 4 names today (`Targeting.MAX_NAMES`), shown as 2 plus "+2" with hover. Soon tier is bounded at 3 rows + at most 3 urgent rows; Info is 1 to 2 rows collapsed. Busy case: about 14 lines instead of 32, so it never hits the 420 cap.
First-time user: a big step, its objective, three labelled rows, one grey line with a [+] whose tooltip says "Show details".

### B. Compact window, detail on hover

```
+------------------------------------------------+
| [o] Raptor Mastery  6/10                   [x] |
|     Stranglethorn Vale  .  140 yd              |
|     Next: Turn in Raptor Mastery          (i)7 |
|  [<][>] [x][@][*][^]  [=========---------]     |
+------------------------------------------------+
  (i) tooltip: Targets, Pick up x3, Later, Away,
  Train, Mount, Skipped, Lv 35 timer
```
What moves: everything below Next goes into one hover tooltip with a count badge. At 3x the window does not change; the tooltip grows to 20+ lines. First-time user sees a clean window but never learns pick-ups or reminders exist unless they hover.

### C. Sectioned, per-section toggles

```
+------------------------------------------------+
| [o] Raptor Mastery                         [x] |
|     Stranglethorn Vale 32.1, 17.4  .  140 yd   |
|  Stranglethorn Raptor  6/10                    |
|  ROUTE                                         |
|   Next: Turn in Raptor Mastery                 |
|   Later (37): Panther Mastery                  |
|   Out of the way: Bloodscalp Insight (Duskwood)|
|  NEARBY                                        |
|   Targets: Stranglethorn Raptor                |
|   Pick up: Bloodscalp Ears . Hunt for Yenniku  |
|     . Tiger Mastery                            |
|  REMINDERS                                     |
|   New spells at your class trainer             |
|   Mount: 23g / 120g, on track for 40           |
|  SESSION   Skipped (3)  .  Lv 35: 41m          |
|  [<][>] [x][@][*][^]  [=========---------]     |
+------------------------------------------------+
```
What moves: same lines, grouped under four headers, each section switchable in Settings. At 3x it grows by the headers (four more lines) and still overflows 420 unless sections are turned off. First-time user sees everything plus headers.

**Recommendation: A**, borrowing B's hover tooltip for overflow detail ("+N" rows). B lost because pick-ups and urgent reminders are things the player acts on while moving, and hover is a poor read in motion or combat. C lost because headers add height to the problem it is meant to fix and push the hierarchy decision into Settings instead of making it.

## 3. TrueLevel versus a quest tracker

TrueLevel owns what no tracker knows: which step, why, where, what to grab nearby, what to kill, what comes next, and the reminders (train, hearth, vendor, mount, log full). A tracker (Questie's, or Blizzard's watch frame) owns objective counts across many quests. Under the standalone rule (no Dependencies line, `standalone_spec` forbids naming another addon outside the `Core/Coexist.lua` name table), TrueLevel must still show the current step's own objectives, because with no tracker installed the player would otherwise have no count. So: show objectives for the current step only, compact, and never become a multi-quest tracker. When Questie is loaded, the existing Coexist login line offers a toggle to hide TrueLevel's objective lines, the same pattern as `autoquest` and `pins`. Default stays on.

## 4. Rulings (real forks only)

1. Layout is A (three tiers, collapsible Info footer). Reasons in section 2.
2. The window renders from one pure model, `Display.windowModel(result, world, opts)`, returning ordered rows `{ key, tier, label, text, detail, step }`. Rejected: keep 15 named FontStrings and add tier logic in Frame.lua (every release adds a FontString, the fonts table already drifted, and nothing is testable without frames). Rejected: a generic widget/section framework (one renderer, no second implementation, so no seam).
3. Frame.lua renders rows from a small pool of FontStrings (created on demand, reused), not one per line kind. This also removes the 420 px spill, because the model, not the frame, bounds the row count.
4. Tier assignment is data: a table in Display mapping each row key to `now`, `soon` or `info`, with an `urgent` flag that lifts an info row into Soon (log full, crowded, repair below threshold, "They need"). Adding a line is one table row.
5. Lists never drop silently: a row shows the first items plus "+N" and its `detail` (the full list) becomes the hover tooltip. Applies to Pick up, Targets, Away, Later, class quests.
6. Objectives are shown for the current step only; a new Coexist feature `objectives` (key `showObjectives`, default true) is listed on the Questie row. No other addon name appears outside Coexist.

## 5. Open questions for Gregg

Decided 2026-12-08: Gregg accepted layout A and the recommended answer (yes) to all six questions below.

1. Info footer collapsed by default (one grey summary line with [+]), state remembered per account? Recommended: yes.
2. Urgent reminders (quest log full, crowded, repair below threshold, party "They need") jump to the Soon tier even when the footer is collapsed? Recommended: yes.
3. "Later" and "Out of the way" move into the Info footer as counts ("Later 1 . Away 1") with the full text on hover and in the expanded footer? Recommended: yes.
4. With Questie loaded, the Coexist login line also offers "hide TrueLevel objective counts", default still shown? Recommended: yes.
5. Party member lines move into the Info footer ("Party 2" collapsed), keeping "They need" in Soon per question 2? Recommended: yes.
6. Font sizes stay as today for Now (13 to 14) and Soon (11), with Info at 10 and grey? Recommended: yes.
   Amended 2026-12-08 (0.17.27): Gregg overrode the grey for Info rows only. Each Info row now has its own colour (`color` in `Display.ROW_TIERS`) and, expanded, a coloured bullet; sizes are unchanged.

## 6. Build slices

Each slice is one builder, demoable in game, gated by `luajit tests/run.lua`. Prefactoring first.

**S0. Window model, no visible change.** Add `Display.windowModel` and the tier table (ruling 4) built from the existing hint functions; `UI:render` fills today's named FontStrings from the model by key. Add the four missing lines to `self.fonts`. Demo: window looks identical, Font scale now resizes travel, reminders, party, skipped. Seam: new `tests/window_model_spec.lua` drives `windowModel` with fixture results (idle, busy level 35 solo, full group) and asserts row keys, order, tier and that text equals today's builders. Blocked by: none.

**S1. Tiered render.** Row pool (ruling 3), divider textures between tiers, label column for Soon rows, Info rows in grey at 10pt, all Info rows still expanded. Urgent lift (ruling 4). Demo: the screenshot's state reads as three blocks. Seam: `window_model_spec` covers urgent lift; a frame spec using the `tests/wow_api.lua` `CreateFrame` mock (as `cleanup_spec` does) renders the busy fixture and asserts pooled row count and tier order. Blocked by: S0.

**S2. Collapsible Info footer.** Pure `Display.infoSummary(rows, width)` builds the one or two summary lines; [+] toggles; setting `infoCollapsed` (question 1) in `Core/Progress.lua` defaults and the Settings panel. Demo: click [+] and back. Seam: `infoSummary` unit tests for 0, 1 and 9 info rows and truncation to two lines; `window_model_spec` asserts busy fixture yields at most 14 rows collapsed. Blocked by: S1.

**S3. Overflow counts and hover detail.** Ruling 5 for Pick up, Targets, Away, Later, class quests; `pickupHint` gains a count and "+N"; hover tooltip from `detail`. Demo: a hub with 8 pick-ups shows one row and a full tooltip. Seam: `display_spec` cases at 0, 3 and 8 pick-ups and 4 targets assert text and detail length. Blocked by: S1.

**S4. Objectives coexist toggle.** Coexist feature `objectives` on the Questie row, `showObjectives` default true, model drops objective rows when off. Demo: with Questie loaded, `/tl addons` lists it and the toggle hides the counts. Seam: Coexist spec for `featureOn`/`setFeature`; `standalone_spec` stays green (negative control: it fails if "Questie" appears in Display.lua). Blocked by: S0.

Considered, not built: a debug counter of rows per tier per render (useful for live frequencies, but the S0 model makes it a one-line `/tl debug` print later; nothing needs it now). A separate compact mode (approach B) as a setting: no second user need yet.
