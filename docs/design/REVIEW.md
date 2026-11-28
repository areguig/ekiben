# Ekiben design review (second opinion)

Method: design review only (detector not applicable, native platform). `/impeccable critique` Assessment A run in this context against `critique-rubric.md`, then `/impeccable audit` (native) against the Apple platform reference read through the macOS HIG. Sources: `Sources/Ekiben/*.swift` at 4dadd65, `review-screens/*.png` (offscreen snapshots) and `review-screens/live/*.png` (real captures). Product truth: `PRODUCT.md` (written by `init` from the owner's recorded decisions).

Out of scope, already being fixed on another branch, so not re-reported: stale cards dimmed with an age stamp, missing status shown as OK, red for every failure, gauge status spoken to VoiceOver, keyboard selection on the dashboard. Snapshot artefacts (glass buttons, the dark detail column) are not defects.

Severity: **P0** blocks the task · **P1** major, fix before 1.0 · **P2** minor, next pass · **P3** polish.

---

## Scores at a glance

### Design health (Nielsen, whole app)

| # | Heuristic | Score | Key issue |
|---|---|---|---|
| 1 | Visibility of system status | 2 | The panel never says "all fine" or "2 need you" in one line; pins don't say which card they are |
| 2 | Match system / real world | 2 | `Runs /usr/bin/osascript -l JavaScript …/run.js {"symbol":"IBM"}`, "schema-v1", "MCP set_state", "Kind: system" on default paths |
| 3 | User control and freedom | 3 | Undo, Revert and kept drafts are good; Remove sits first in the editor bar with no confirmation |
| 4 | Consistency and standards | 2 | Accent colours reuse the status colours; pin and pause apply instantly from a menu but wait for Save in the editor |
| 5 | Error prevention | 3 | Approval gate, live JSON checks, drafts kept across pages |
| 6 | Recognition rather than recall | 2 | Icon is typed as an SF Symbol name; compact mode hides in a menu; a ticker can only be changed in JSON |
| 7 | Flexibility and efficiency | 3 | Shortcuts, links, CLI, JSON, MCP |
| 8 | Aesthetic and minimalist design | 2 | Every card at full size, an always-on Ask box, a 15-row sidebar |
| 9 | Error recovery | 3 | Last good data with its age, Details with exit reason, copyable report |
| 10 | Help and documentation | 2 | Good footers; no Help menu; no "how do I get a key" on templates that need one |
| | **Total** | **24/40** | **Acceptable**: solid engine, default paths still speak developer |

### Technical audit (native)

| # | Dimension | Score | Key finding |
|---|---|---|---|
| 1 | Accessibility | 2 | Status-coloured body text (green "Ready", "0", blue "Running tests") is ~2:1 on the card fill in light mode |
| 2 | Performance | 3 | One `TimelineView` per card every 5 s and a pin menu that rebuilds its hosting view on every sample are fine at 12 cards, worth watching at 20+ |
| 3 | Appearance & theming | 3 | Semantic colours throughout; the accent palette collides with status colours |
| 4 | Platform conformance | 3 | Native controls and split view; the inspector is a modal form with a Save bar, and the main menu lacks View and Help |
| 5 | Adaptivity | 3 | Panel height budget and notch handling are careful; the window needs ~900 pt before the inspector squeezes the dashboard |
| | **Total** | **14/20** | **Good** |

**Platform conformance verdict: pass.** This reads as a Mac app, not a web port: SF Symbols only, system materials, `NavigationSplitView` + `.inspector`, grouped `Form`s, standard menus and context menus. The deviations are product-level (a Save bar in an inspector, library categories in the navigation sidebar, a custom borderless panel instead of an `NSPopover`), not costume.

### Per surface

| Surface | Glance / clarity | Plain language | Consistency | Prevention & recovery | Keyboard & a11y | Total /20 |
|---|---|---|---|---|---|---|
| 1. Panel and pins | 2 | 3 | 2 | 3 | 2 | **12** |
| 2. Widgets dashboard, Edit, JSON, Details | 2 | 1 | 2 | 3 | 3 | **11** |
| 3. Add Widget | 2 | 1 | 3 | 2 | 3 | **11** |
| 4. Inbox | 3 | 3 | 3 | 3 | 3 | **15** |
| 5. Settings: General, Keys, Agents | 3 | 2 | 2 | 3 | 3 | **13** |

Findings: **P0 0 · P1 10 · P2 23 · P3 10**.

---

## Design specificity verdict

The app is careful and calm, and almost nothing in it is Ekiben's own. With the name covered, the panel is a generic SwiftUI card stack: icon + bold title + content in a rounded fill, the same anatomy for a stock, a build and a CPU. The product's real ideas never reach the pixels:

- **"Never lie about data"** is the strongest promise in the README. In the UI it shows only on failure (and once the other branch lands, on stale). A healthy card doesn't show how fresh it is; the panel has no overall verdict.
- **"Grab what you need on the way"** (the ekiben metaphor) argues for a glance that is shorter than the current one, not longer. Today each value card spends 80–90 pt to show one number (`review-screens/live/panel-light.png`: "CPU 17 %" takes 175 px of 1320).
- **Pins**, the most-seen pixels of the product, are a checkmark and a word.

Biggest opportunity: a summary line that answers the glance, and compartments that state their status in words when they need you, while keeping each card the user's own (colour, order, rich content). See REDESIGN.md and CHOICES.md.

## What's working

1. **Trust plumbing is excellent.** Approval with the exact command, re-approval on change, last good data with its age, a Details pane with exit reason and a redacted copyable report, "Nothing changes until you click Connect" with a preview and backup. Few menu bar apps are this honest.
2. **Native discipline.** SF Symbols only, semantic colours, `Form(.grouped)`, `ContentUnavailableView`, `.inspector`, context menus that mirror the "…" menu (`WidgetCard.swift:191-217`), VoiceOver actions on cards (`WidgetCard.swift:458-473`), status names next to colour (`Theme.swift:16-36`).
3. **Copy voice.** Short, calm, specific sentences ("A stale card shows its age so you never mistake old data for live data."). The voice is right; it's the vocabulary on default paths that leaks.

---

## 1. Menu bar panel and pins

Screens: `review-screens/live/panel-light.png`, `review-screens/live/panel-dark.png`, `review-screens/panel-*.png`.
Score **12/20**. The panel is legible and well built, but it's a scroll of equal-weight cards with no verdict, and pins have no identity.

**[P1] No one-line verdict.** The header says "Ekiben · 4 widgets" (`PanelView.swift:57-62`, `98-104`). The count is the least useful fact on the screen, and "needs you" counts only approval and errors (`MainView.swift:143-149`), not warnings. The glance question, "is everything fine, and what isn't", needs reading every card.
*Fix:* replace the count with a status line, "All 9 fine · updated now" or "2 need you: Disk 91 %, Build failed". Each name jumps to its card; cards keep their position. The count counts only live, current, healthy cards, and the line also reports cards in hidden groups. *Command:* `/impeccable layout`, `/impeccable clarify`.

**[P1] Pins don't say what they are.** A pin is a status symbol plus `pin` text, and falls back to the widget *title* when the output has no `pin` field (`Pins.swift:85`). With two pins the menu bar shows "✓ test-model ✓ 28 tok/s". A checkmark is drawn for every OK pin (`Pins.swift:96-106`), so the most common state adds the most noise. The card's own icon never appears.
*Fix:* lead with the widget's symbol (template image), then the value. Show a status glyph only for warn/error/busy. Fall back to the compact value (`CompactValue.text`, `WidgetCard.swift:267-273`), never the title. *Command:* `/impeccable clarify`.

**[P1] Accent colours speak the status language.** The accent palette is blue, green, orange, purple, pink, teal, gray (`Theme.swift:39-55`), and the default is blue (`Theme.swift:54`). Status uses green, orange, red, blue (`Theme.swift:6-14`). The accent paints the card icon, sparkline and progress bar (`WidgetCard.swift:75`, `303`, `320`). So a green-accented CPU card reads "OK" (`live/panel-light.png`, CPU icon), a pink card reads "error", and every default card reads "busy". This breaks the README's own rule ("Widgets name a status, never a colour"). Per-card accent stays for 1.0 (owner decision), so the fix is to scope it, not drop it.
*Fix (revised after the owner's guidance: per-card colour is part of the product's soul):* keep the accent on the icon tile, sparkline, progress and gauges while a card is healthy. The moment a card needs you, its marks switch to the status colour, and it gains a status word with a dot and a status-tinted edge, so colour alone never carries status. A healthy card never shows a status dot, so a green accent can't pass for "OK". After 1.0, consider swapping the swatches that equal a status hue (green, orange, pink) for mint, indigo and brown. *Command:* `/impeccable colorize`.

**[P1] Status text fails contrast in light mode.** State text and row values are drawn in the raw status colour: "Ready" in `.green`, "Running tests" in `.blue`, "Failures 0" in `.green` (`WidgetCard.swift:289`, `343`). On the card fill (`.fill.quinary` over the popover material) systemGreen is about 2:1 and systemBlue about 3.6:1, under the 4.5:1 floor for 13 pt text (`live/panel-light.png`). macOS only darkens these with Increase Contrast on.
*Fix:* keep colour on the dot or symbol and set the words in `.primary` (or `.secondary` for muted). For a coloured word, use the `NSColor` dark variants via a custom `Color` with an `appearance` provider. *Command:* `/impeccable colorize`, `/impeccable audit`.

**[P2] The Ask box takes ~90 pt of every glance.** It is always rendered (`PanelView.swift:32`), with its connection line (`PanelView.swift:333-363`), even for someone who never set up an agent. It is the panel's largest control, it is pinned to the bottom, and it says "Claude Code" to someone who added a stock quote. *Decision (delegated):* remove it from the panel. Keep "Describe it" in Add Widget, shown when an agent is installed (REDESIGN.md §Ask box). *Command:* `/impeccable distill`.

**[P2] Value cards are oversized.** A card that shows one number uses a 12 pt padded header row, a 12 pt gap and a `.title` rounded number (`WidgetCard.swift:36`, `294`): 175 px for "CPU 17 %". Compact mode exists but hides in the "…" menu (`PanelView.swift:75`) and applies to all cards. At the owner's typical 5–12 cards, the panel scrolls past ~6 (`Metrics.panelMaxHeight = 640`, `Theme.swift:63`).
*Fix:* a compact compartment for single-value outputs (value on the header line, still a card in its colour), or a two-column bento for them; see `mockups/panel-a.html` and `panel-b.html`. *Command:* `/impeccable layout`.

**[P2] The "…" menu repeats the sidebar.** Nine entries (`PanelView.swift:74-84`): Compact Cards, the group filter, Refresh All, Open Widgets Folder, Open Ekiben, Inbox, Settings…, Quit. "Inbox" duplicates the header's inbox button, and "Open Widgets Folder" is a developer action on the non-developer's panel.
*Fix:* Open Ekiben, Show Groups ▸, Refresh All, Settings…, Quit; the folder moves to General. *Command:* `/impeccable distill`.

**[P2] The first-run panel speaks developer.** "Cards for your jobs, models and machines." and "CPU, a local model, a JSON URL, a script…" (`PanelView.swift:377-381`). Step 2 offers "Connect an Agent…" as an equal path (`PanelView.swift:384-386`). The owner's audience is "anyone"; the examples should be theirs: a stock, a YouTube channel, GitHub issues. *Command:* `/impeccable onboard`, `/impeccable clarify`.

**[P2] A broken widget file offers only "Ask Agent to Fix".** No Show File or Remove (`PanelView.swift:151-161`). Without an agent, the panel shows a red error with no way out. *Fix:* Show in Finder · Remove · (Ask Agent to Fix when an agent is connected). *Command:* `/impeccable harden`.

**[P3] The pin glyph floats 16 pt in from the edge.** The hover controls collapse to zero width but keep their `HStack` spacing (`WidgetCard.swift:91-113`), so the pin sits inset (`live/panel-light.png`, test-model). *Fix:* use `if showControls` or a `ZStack` overlay instead of `frame(width: 0)`.

**[P3] The header font is fixed at 15 pt** (`PanelView.swift:59`) while the cards use text styles. Use `.headline` or `.title3` so it scales with the rest.

## 2. Widgets dashboard, inspector Edit, JSON editor and Details

Screens: `review-screens/widgets-light.png`, `edit-light.png`, `details-light.png`, `live/window-light.png`.
Score **11/20**. The split view is right. The editor is a developer's form wearing a non-developer's labels.

**[P1] Template cards can't be edited from a form.** A stock card is stored as `command: ["/usr/bin/osascript", "-l", "JavaScript", ".../run.js", "{\"currency\":\"USD\",\"symbol\":\"IBM\",…}"]` (`Templates.swift:79-82`), with no record of which template made it. The editor shows that argv as "Source" (`EditView.swift:117`, `246-253`). To change IBM to AAPL, the primary user must open "Edit as JSON" and edit JSON inside a JSON string, then re-approve. The form that created the card is gone.
*Fix:* store `template` and `values` on the widget (or derive them on load) and show the template's own fields at the top of Edit. Changing a field re-builds the argv. Re-approval stays, explained as "the card's settings changed". *Command:* `/impeccable shape` (needs a core change), then `/impeccable harden`.

**[P1] The editor's vocabulary.** "Icon: cpu" in a free text field with the prompt "SF Symbol name, e.g. thermometer.medium" (`EditView.swift:54-60`). "Mark as stale after: Automatic" (`EditView.swift:86-89`). "Source: Runs /usr/bin/osascript…". "Readable by agents". These are the default path for every user.
*Fix:* an icon picker (a popover grid of ~40 curated symbols, plus search; the text field stays under "Advanced"). "Show as out of date after". Source and JSON move under one "Advanced" disclosure. *Command:* `/impeccable clarify`.

**[P2] Three commit models for the same setting.** Pin, Pause and Notify apply immediately from the card's "…" menu (`WidgetCard.swift:196-205`) and from the pin's menu (`Pins.swift:57`), but wait for **Save** in the inspector (`EditView.swift:96-99`, `161-163`). Mac inspectors apply live (Keynote, Finder Get Info, Xcode). The Save bar exists to guard JSON and source changes, which need it.
*Fix:* apply the Card, Updates and Attention sections live, each change recorded for ⌘Z. Keep Save and Revert only for Advanced (source and JSON), inside that section. *Command:* `/impeccable harden`.

**[P2] Remove is the first button in the editor bar.** It is `.large`, next to Show File, with no confirmation (`EditView.swift:152-157`). Undo exists, but the placement makes it the easiest button to hit. *Fix:* move Remove into the card's "…" menu and the inspector's Advanced section; the bar keeps Revert / Save (Advanced only). *Command:* `/impeccable harden`.

**[P2] Save errors appear at the bottom of a long form.** `if let problem { Text(problem) }` is the last row of the Form (`EditView.swift:147`), below Preview, usually off screen when Save fails. *Fix:* show it in the bar next to Save, or as an alert sheet attached to the inspector. *Command:* `/impeccable harden`.

**[P2] Preview duplicates the selected card.** In the window the card is already visible and highlighted beside the inspector (`edit-light.png`); the Preview section (`EditView.swift:139-145`) repeats it and pushes Advanced further down. *Fix:* show Preview only when the source changed and not yet saved. *Command:* `/impeccable distill`.

**[P2] Single-value cards stretch to 440 pt.** The adaptive grid (`MainView.swift:104`) gives every card the same column, so "CPU 17 %" sits in a 760 px wide box with the number in the corner, and the test-model card floats alone in a column (`widgets-light.png`). *Fix:* let row-sized cards flow at a smaller minimum (220 pt), or render the dashboard as a list with a details column. See REDESIGN.md §Window. *Command:* `/impeccable layout`.

**[P2] The Edit / Details segmented control is a tab bar inside an inspector.** That's fine, but Details repeats "Edit…" in its own footer (`DetailsView.swift:94`) and the other footer has "Show File" (`EditView.swift:157`): two footers with overlapping buttons. *Fix:* one inspector toolbar row with the segmented control, plus Refresh Now and Copy Report in Details only. *Command:* `/impeccable distill`.

**[P3] The "Edited" capsule** is hard-coded orange at 0.2 (`MainView.swift:73-74`), the warn colour, on a card that has no problem. Use `.secondary` text on `.fill.tertiary`.

**[P3] Details "Took 0 ms" for system sources** (`details-light.png`). Hide timing rows for built-in sources.

## 3. Add Widget (library, template forms, preview)

Screens: `review-screens/add-light.png`, `stock-quote-light.png`, `youtube-channel-light.png`.
Score **11/20**. This is the first-run path for the primary user, and it opens on developer presets in developer language.

**[P1] The grid leads with developer presets.** All Widgets opens on System, Local model server, Agent job, JSON from a URL, Custom script, Claude usage, then GitHub count and Kubernetes. Stock quote and YouTube are below the fold (`add-light.png`). The order is the built-in list then templates (`model.presets`); nothing ranks for the audience.
*Fix:* a short "Popular" row first (Stock quote, YouTube channel, GitHub count, This Mac), then categories. "Custom" and "Jobs" (script, push, URL) go last under "Build your own". *Command:* `/impeccable onboard`, `/impeccable layout`.

**[P1] Preset descriptions are jargon.** "Any program that prints one schema-v1 JSON object.", "Progress that an agent or a script pushes (MCP set_state or POST /state/<id>).", "Uses gh auth login, or an optional GH_TOKEN Keychain reference.", "Requires an API key reference; trading date is shown. Currency is a display label, not conversion." (`add-light.png`, `stock-quote-light.png`). *Fix:* one plain line per preset ("The latest price of a stock, once a day."); move the technical notes into the form's footer. *Command:* `/impeccable clarify`.

**[P1] The template preview can't show the card.** Templates are command sources, and `engine.preview` reports that commands need approval (`Engine.swift:294-297`, `Library.swift:165-169`). So after filling Symbol and Key, the preview shows "Needs your approval to run", never the price. The preview is the reassurance a non-developer needs before committing. Then **Add Widget** selects the new card in the **Details** pane (`Library.swift:194`), which opens on "Kind: command, Approval: Needed".
*Fix:* treat **Add** on a bundled or unchanged template as the user's approval, said on the button: "Add and Allow". The template's script is shown one click away, and the approval is recorded exactly as today. Then run the preview once with that consent ("Preview" button, so nothing runs while typing). After adding, select the card in **Edit**, or close the library and flash the new card in the dashboard. Custom scripts keep the separate approval step. *Command:* `/impeccable onboard`, `/impeccable harden`.

**[P2] "Key: Choose… / New…" with no help.** The Stock quote form needs an Alpha Vantage key but never says where to get one (`stock-quote-light.png`). *Fix:* templates declare a `help` URL for each credential; the form shows "Get a free key at alphavantage.co" as a link under the picker. *Command:* `/impeccable clarify`.

**[P2] Field labels come from parameter names.** `param.name.replacingOccurrences("_", " ").capitalized`, with only "url" special-cased (`Library.swift:216-218`), so `api_key` shows as "Api Key". Templates have no `label`. *Fix:* add `label` to the template schema; keep the derived label as the fallback.

**[P2] The Ask box sits above the choices.** "Or describe it: …" opens with "Or" before anything to choose from (`Library.swift:28`, `add-light.png`). *Fix:* below the grid, or as the last tile, "Describe a card…", shown only when an agent is installed.

**[P2] Eight categories for about 12 presets live in the window sidebar** (`MainView.swift:16-21`), pushing Settings to row 12 of 15. Most categories hold one preset. *Fix:* one sidebar row, "Add Widget"; categories become a segmented filter or section headers inside the library. *Command:* `/impeccable layout`.

**[P3] The selected preset tile uses a 2 pt accent border** (`Library.swift:84`) while the selected dashboard card uses the same treatment (`Theme.swift:77-78`). Selection in a grid on macOS is a filled accent background (`.selection` style) or the system focus ring. Minor, but the double ring reads as "error" in the gray offscreen snapshots.

## 4. Inbox

Screens: `review-screens/inbox-light.png`, `inbox-dark.png`.
Score **15/20**. The strongest surface: a plain list with relative times, severity symbols, context menus and a link button. Keep it.

**[P2] The empty state is a CLI command.** "`ekiben-cli report --json -` or the MCP tool `report`." (`InboxView.swift:37`). The non-developer sees a shell line as the explanation. *Fix:* "When a script, a scheduled job or an agent finishes something, it can leave a note here." plus a "How to report…" link that opens the README section. *Command:* `/impeccable clarify`.

**[P2] Clicking a row marks it read, and there is no detail.** `onTapGesture` marks read (`InboxView.swift:190`); the body expands only by clicking the text (`InboxView.swift:173-175`). On a 2000 px wide window the rows are one line each, with the time pinned 1500 px from the title (`inbox-light.png`). *Fix:* a list + detail split (the inspector pattern the Widgets page already uses), or cap the row width at ~720 pt. Mark read on selection. *Command:* `/impeccable layout`.

**[P3] The unread dot is on the trailing edge** (`InboxView.swift:182-184`); Mail and Messages put it leading, where the eye starts the row.

**[P3] Only "Mark All as Read" is in the toolbar** (`InboxView.swift:64-66`). Add "Remove Read" so the list can be kept short without one-by-one context menus.

## 5. Settings: General, Keys, Agents

Screens: `review-screens/general-light.png`, `keys-light.png`, `agents-light.png`.
Score **13/20**. Grouped forms, honest footers. Agents carries two pickers named "Agent" and a wall of paths.

**[P1] Two "Agent" pickers on one page.** "Connect Your Agent → Agent: Claude Code" (`SettingsPages.swift:319-323`) and "The agent behind 'Ask' → Agent: Claude Code" (`SettingsPages.swift:233-237`) are different settings with the same label, 1000 px apart (`agents-light.png`). With the Ask box removed from the panel (§1), the second section moves to Add Widget's "Describe it" settings, or becomes "Use for 'Describe a card': [Connected agent ▾]". *Command:* `/impeccable distill`, `/impeccable clarify`.

**[P2] The connect flow doesn't say what's already connected.** The picker defaults to Claude Code (`SettingsPages.swift:311`), whatever is installed. "Already set up" appears only after Preview Setup (`SettingsPages.swift:336-338`). "Agents seen: None in the last few minutes" is the only status.
*Fix:* a list, one row per supported agent: name · Installed / Not found · Connected / Not connected · [Connect…] / [Disconnect…]. Preview opens as a sheet from the row, with the same diff and backup copy. This also hosts the roadmap's open "connection test" and "clean removal". *Command:* `/impeccable layout`, `/impeccable onboard`.

**[P2] The copy-prompt shows raw temp paths in monospace** (`SettingsPages.swift:199-206`, `agents-light.png`: three lines of `/var/folders/…`). The prompt is for pasting, not reading. *Fix:* show the button and a one-line description; the full text goes in a disclosure or the copy's tooltip.

**[P2] "Server: Listening on http://127.0.0.1:30099/mcp"** is the Status section's first row (`agents-light.png`). For the primary user, "Ekiben is ready for agents" is the fact; the URL belongs in a secondary line or the help tag.

**[P2] Quit Ekiben is a button inside General's Version card** (`SettingsPages.swift:76-80`, `general-light.png`). Quit lives in the app menu (⌘Q) and the panel's "…" menu. *Fix:* remove it; keep Version as a plain row with "Check for Updates" later. *Command:* `/impeccable distill`.

**[P3] General's first section has no header**, so "Open Ekiben at login" floats above "Keyboard" (`general-light.png`). Title it "Startup".

**[P3] The Keyboard footer is a run-on paragraph** of five shortcuts and the notch caveat (`SettingsPages.swift:51`). Split it: the shortcuts as a short list in the Help menu, the notch sentence as the footer.

**[P3] Keys is right.** Empty state, Add…, a footer that says where keys live. The only gap is that a key doesn't say which cards use it. Add "Used by: Stock quote" to each row.

---

## Cross-cutting

**[P2] No View or Help menu** (`EkibenApp.swift:85-110`). Mac users look for Refresh (⌘R) under View, and for "Ekiben Help" and "Keyboard Shortcuts" under Help. The Window menu also lacks "Bring All to Front". Add View (Refresh All ⌘R, Show Sidebar, Show Inspector ⌥⌘I, Compact Cards) and Help (Ekiben Help, Widget Format, Report an Issue).

**[P2] Status colour is the only highlight system.** Selection, drop target and "asked by agent" all use a 2 pt accent ring (`Theme.swift:77-78`). With accent = blue = busy, a selected busy card is a blue ring around blue content.

## Patterns and systemic issues

- **Developer vocabulary on default paths** (library, editor, inbox empty state, agents): 9 findings. A plain-language pass over every string a non-developer meets first, with technical detail moved to footers, Details and Advanced.
- **Colour has two jobs** (status and accent) drawn from the same seven system hues: 4 findings.
- **One card size for every output**: 3 findings (panel length, dashboard stretch, compact hidden).
- **Save-gated inspector next to instant menus**: 3 findings.

## Persona red flags

**Mina (primary user, non-developer, wants AAPL and her YouTube channel in the menu bar).** Opens Add Widget: the first six tiles are System, Local model server, Agent job, JSON from a URL, Custom script, Claude usage. Scrolls, finds Stock quote. "Key: Choose…": what key? No link. Gets one, fills it, preview says "Needs your approval to run". Clicks Add; lands on Details: "Kind: command · Approval: Needed". Finds the card with an orange "This widget runs a script" and an `osascript` line. Next week she wants MSFT instead: Edit shows "Source: Runs /usr/bin/osascript …". **Abandons at the approval step or at the ticker change.**

**Jordan (first-timer).** First panel: "Your menu bar, packed your way · Cards for your jobs, models and machines." Jobs and models aren't his. The "Ask Claude Code…" box at the bottom implies he needs Claude Code. Icon field wants an SF Symbol name.

**Sam (VoiceOver, keyboard only).** Cards expose labels and actions (good). Light-mode status words fail contrast for low vision. The panel's hover controls are focusable but invisible until focused (`WidgetCard.swift:110-113`), which is fine. The accent swatches are plain buttons with names (good). The pin's menu hosts a SwiftUI card inside an `NSMenu` (`Pins.swift:43-58`); its Approve and Remove buttons are very likely not reachable by menu keyboard navigation (custom NSMenu views take no key focus; verify on device).

**Alex (power user, scripts and agents).** Well served: ⌘N/⌘R/⌘Z, links, JSON, CLI. Friction: the Save bar for a pin toggle, no ⌥⌘I for the inspector, and the Ask box being Claude-only unless configured.

## Minor observations

- The panel's 2 pt highlight ring (asker touched, drop target) is the same as selection in the window.
- Sparkline on a 0–100 % metric autoscales to min/max (`Components.swift:69-76`): a CPU jitter from 16 to 18 % draws as a cliff.
- `GaugeRing` text is fixed at 11 pt (`Components.swift:119`).
- "Ready" for a model server and "OK" for status overlap: fine, but the card should never also show a green checkmark next to the green word.

## Questions to consider

- What if a healthy card were one line, and only a card that needs you got the full card?
- What if the pin were the product's signature, the card's icon plus its value, designed with the same care as the panel?
- Does a non-developer ever need to see the word "script" before something has gone wrong?

---

## Recommended actions

1. **[P1] `/impeccable shape`**: template cards remember their template and values; Edit shows the template's fields; "Add and Allow" with a real preview.
2. **[P1] `/impeccable layout`**: summary line, compact compartments for single values, stable positions.
3. **[P1] `/impeccable clarify`**: pin content (icon + value), plain library and editor language, an icon picker, credential help links.
4. **[P1] `/impeccable colorize`**: status overrides accent on cards that need you, status word and edge, readable status text.
5. **[P2] `/impeccable distill`**: remove the panel Ask box, the "…" menu repeats, Quit in General, duplicate footers, the second Agent picker.
6. **[P2] `/impeccable harden`**: live inspector with ⌘Z, Save errors next to Save, Remove out of the bar, a broken file's Remove / Show File.
7. **[P2] `/impeccable onboard`**: first-run panel and the "Popular" library row.
8. **`/impeccable polish`** last.
