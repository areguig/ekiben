# Ekiben redesign proposal

Companion to `REVIEW.md`. Mockups: `mockups/*.html` (options per surface, light and dark, labelled sample data), screenshots in `mockups/shots/`. The owner picks per surface in `CHOICES.md`; this document describes the recommended combination and the rules every option shares.

How it was made: `/impeccable init` → PRODUCT.md; `critique` and native `audit` → REVIEW.md; new-work with the anonymous concept roll (surface scope, Operate mode, no sign-in, telemetry off). The roll dealt three of my seven panel structures: stacked cards (lead), a single-card carousel and complication tiles. Challengers came from the Impeccable catalogue. Orienteering map was competitive. Ticket wallet, acetate manual, design-annual plate, vertical feed and type specimen were declined. The lead chose the stacked-cards lead with five adjustments, then the owner set the binding rule: keep the bento soul. The declined challengers left three disciplines in the result:
- "Show what remains" (ticket wallet) → the summary line.
- "Only what needs you is raised" (acetate manual) → the status edge.
- Hairline discipline inside a card (design-annual plate).

---

## Point of view

**Ekiben is your own bento: compartments you packed, read in one glance.** The redesign doesn't make it a status monitor. It makes the box trustworthy:
- one line on top tells you whether anything needs you;
- a compartment that needs you says so in words;
- everything else stays exactly where you put it, in your colours, as rich as you made it.

Calm comes from stability and honesty, not from hiding content.

Three rules carry it:
1. **Yours first.** Order, groups, titles, icons and per-card colour are the user's. The app never reorders, recolours or collapses a card on its own.
2. **Say it, don't just tint it.** Status is a word with a dot or symbol, never colour alone. "Fine" means live, current and healthy; nothing else is counted as fine.
3. **Pack, don't stretch.** A single value doesn't need 175 px. Rich content keeps its room.

## Card anatomy and states

One anatomy everywhere (panel, dashboard, add preview, pin menu header).

**Header row** (always): icon tile (22 pt, rounded 6, the card's colour at 16 % behind the glyph in the full colour) · title (13 semibold) · context (11.5 secondary, e.g. "at close", "main") · right side: a value (compact form), a badge (freshness or context), or a status word.

**Body** (only when the output has it), unchanged in spirit from today:
- big value (26 bold, rounded digits, unit in secondary)
- sparkline in the card's colour, with a light fill
- state line with dot
- progress label and bar in the card's colour
- rows grid
- gauge rings
- action buttons

**Sizes** (the system picks, the user can override per card later):
- *Compact*: single value or single state, no progress, no actions, no rows, not busy. Value on the header line; in the bento panel these take a half cell with the big value below the title.
- *Full*: everything else (rich content, busy, progress, actions) and **any card that needs you**.

**States**
| State | Treatment |
|---|---|
| Healthy | Your colour on tile and marks. No status dot. |
| Busy | Status word "Running" / the output's state, with a busy dot; progress in your colour. |
| Warning / error | Full card; status word + dot on the header's right; edge tinted with the status colour; marks that carry the problem (the Disk ring, the bar) switch to the status colour; the error text in mono secondary; actions (Try Again, Details). Red for every failure (merged rule). |
| Needs approval | Full card; "Needs your OK" word; Show Script · Remove · Approve. |
| Stale | Merged rule: dimmed content, "Stale · 12 min" badge; never counted as fine. |
| Paused | Dimmed, "Paused" badge; not counted as fine. |
| Waiting / no data yet | "Waiting for the first update", secondary; not counted. |
| Missing status | Merged rule: not shown as OK. |

**Colour.** Per-card colour stays (owner decision for 1.0) on the tile and marks. Status overrides it only on a card that needs you, and always comes with a word. Status text uses `.primary`; colour sits on dots, symbols, edges and marks, which fixes the light-mode contrast finding. After 1.0, consider swapping the swatches that equal a status hue (green, orange, pink) for mint, indigo and brown.

## Panel (recommended: bento compartments, `mockups/panel-b.html`)

- **Header:** Ekiben · inbox button ("3 new", only when there are new reports) · + · ⋯ (Open Ekiben, Show Groups ▸, Refresh All, Settings…, Quit).
- **Summary line** (the signature), states:
  - something needs you: "**Build** failed · **Disk** 91 %", right side "6 fine · 1 running". Names are links that scroll to and flash the card; more than two becomes "Build, Disk and 2 more". The line is tinted by the worst status.
  - nothing needs you: "6 fine", right side "1 out of date · 1 paused". If every visible card is fine: "All 9 fine · updated now".
  - hidden groups: their problems are counted and named ("1 needs you in Home, a hidden group · Show"); otherwise a quiet "Home is hidden · Show" after the list.
  - no cards: no summary (first run).
- **Compartments** in the user's order. Single values pack two to a row; full cards take the row. Group headers keep the chevron and count, plus a status dot when collapsed and something inside needs you.
- **Stable positions:** nothing moves when its status changes; the summary's links do the finding.
- **Ask box: removed** (REVIEW §1). "Describe a card…" lives in Add Widget when an agent is installed.
- **Size:** width 372 as today; height up to the screen budget, with the bottom fade when it scrolls.
- **Keyboard:** ↑↓ move between compartments; Return opens Details; Space refreshes; ⌘N, ⌘R, ⌘Z, ⌘, and Esc as today.

## Pins (`mockups/panel-a.html` style)

- **Content:** the card's SF Symbol (template) + its value: `pin` text → compact value → state, never the title. About 10 characters maximum, monospaced digits.
- **Status:** OK adds nothing; warn and error add a coloured symbol before the value; busy adds a dotted ring; stale dims the value.
- **Menu:** native `NSMenu` items, no hosted SwiftUI card. A header item shows the title, value and "updated 2 min ago"; then Refresh Now, Show in Ekiben, Edit Widget…, Unpin. A failing pin leads with Try Again and Details…. Every item is reachable by arrow keys and VoiceOver.
- **Ekiben's own item:** `takeoutbag.and.cup.and.straw` kept as a template image, with one dot when anything needs you.
- **Later (roadmap X3):** one combined pin (`panel-c.html`), and pins shown only when busy or failing.

## Window

**Sidebar:** Widgets (attention badge) · Inbox (unread) · Add Widget · Settings: General, Keys, Agents. The library categories leave the sidebar and become chips inside Add Widget.

**Menus:** adds View (Refresh All ⌘R, Show Sidebar, Show Inspector ⌥⌘I, Compact Cards) and Help (Ekiben Help, Keyboard Shortcuts, Widget Format, Report an Issue); Window gains Bring All to Front.

**Widgets** (recommended `widgets-a.html`): the same summary line on top, plus a short form of it as the toolbar subtitle ("2 need you · 6 fine"). A three-column bento of compartments under group headers; wide cards (gauges) span two. Clicking selects a card and opens the inspector.
- **Inspector › Edit, applied live with ⌘Z.**
  - Template fields first (Symbol, Currency, API key + "Get a free key").
  - Card: Title, Icon (a picker of curated symbols, not a text field), Colour, Group.
  - Updates: Refresh, Paused.
  - Menu bar and notifications: Pin, Notify.
  - **Advanced**, collapsed:
    - Runs and Script (Show in Finder).
    - Readable by agents.
    - The JSON editor, which keeps Valid / Revert / Save JSON.
    - Duplicate, Show File, Remove Widget….
  - Changing a template field or the source asks once to run the updated script, as today.
- **Inspector › Details:** one plain sentence first ("Failed 6 min ago. The script exited with code 1 after 4.2 s. It last worked 2 h ago; the card shows that data, dimmed."). Then Last attempt, What it printed, Source and Approved. Bottom: Copy Report ▾ · Refresh Now.

**Add Widget** (recommended `add-widget-a.html`): search in the toolbar; filter chips (All, Money, Video, Development, This Mac, Local AI, Build your own); sections Popular → Development and servers → Build your own. "Describe a card…" is the last tile when an agent is installed. Each tile has a plain one-line description.
- The form beside the grid has three parts:
  - the template's fields, with key help links;
  - "Make it yours" (Title, Colour, Group, Pin);
  - Preview: runs once on request and shows the real compartment and the pin.
- **Add and Allow** for bundled, unmodified templates. It is the same approval record as Approve, made by an explicit click on a button that says so, with Show Script beside it; needs the owner's OK (CHOICES §3). Custom scripts add first and ask on the card.
- After adding, the card is selected in Widgets with Edit open, not Details.

**Inbox** (recommended `inbox-a.html`): list with a leading unread dot, severity symbol, title, source and time. Selecting a report shows it in the detail column and marks it read. Detail: title, source · time · severity, body, link button, "Show card" when a card sent it, Copy and Remove. Toolbar: Mark All as Read, Remove Read, search. Empty state in plain words with "How scripts report…".

**Settings** (recommended `settings-a.html`):
- **General:** Startup, Keyboard (+ Keyboard Shortcuts…), Notifications (cards, inbox), Files (Ekiben folder · Open), About (version). Quit is removed.
- **Keys:** each key shows which cards use it, and "Not used".
- **Agents:**
  - A list of the supported agents: installed or not found, connected or not, one button.
  - Connect opens a sheet with the file, the diff, the backup and what the agent can read.
  - After connecting, a "Try it" row with a sample request and a connection test (from `settings-b.html`).
  - What agents can read: Cards "3 of 9 · Choose…", Inbox.
  - Other agents: Copy Prompt; "Describe a card uses: Claude Code ▾".
  - "Ekiben is ready for agents on this Mac · Server details".

## First run (`add-widget-c.html`, first frame)

The empty panel asks "Pack your first compartment" and offers four coloured choices in the user's language: Stock price, YouTube, GitHub, Timer. Below them, "Browse all…" and a quiet "Use an AI agent? Connect it". Each choice opens Add Widget with that template selected. The first card lands highlighted with "Added. Pin it with right-click, or add another with +." There is no setup screen and no agent required.

## App icon (`mockups/app-icon.html`)

A concept: a lacquered station bento seen from above, in a red lid. Its four compartments hold a sparkline, a green dot, a note and "42", which are the app's own cards. At 16 pt only the lid colour, two compartments and the dot survive. It needs a designer pass at every size before shipping. The menu bar glyph stays the SF Symbol.

## Phased plan

Efforts are for one developer who knows the code, tests included, in the roadmap's style.

| Phase | What | Files | Effort |
|---|---|---|---|
| **0. Quick wins** | Status words in `.primary`, colour on dots and marks; status overrides accent on cards that need you; pin content (symbol + value, no title fallback, no OK checkmark) and native pin menu items; remove the panel Ask box and the duplicated "…" entries; fix the pin-glyph inset; Quit out of General; plain empty-state and first-run copy | `WidgetCard.swift`, `Components.swift`, `Theme.swift`, `Pins.swift`, `PanelView.swift`, `SettingsPages.swift`, `InboxView.swift` | 2–3 days |
| **1. The glance** | Summary line (counts by state, hidden groups, jump links) in panel and dashboard; compact compartments; the bento layout in the panel and dashboard; group status dot when collapsed; panel arrow-key navigation | `PanelView.swift`, `MainView.swift`, `Groups.swift`, new `Summary.swift` | 4–6 days |
| **2. A form, not a file** | Widgets remember `template` and `values` (EkibenCore); Edit shows template fields; live inspector with ⌘Z; icon picker; Advanced section; library order, copy, chips, labels and key-help links in the template schema; Preview on request; after Add → Edit; Add and Allow (with the owner's OK) | `EkibenCore/Templates.swift`, `Widget.swift`, `EditView.swift`, `Library.swift`, `MainView.swift`, bundled `template.json` files | 6–9 days |
| **3. The rest of the window** | Inbox list and detail; Agents list with connect sheet and connection test; Keys "used by"; View and Help menus; first-run panel | `InboxView.swift`, `SettingsPages.swift`, `Credentials.swift`, `EkibenApp.swift`, `PanelView.swift` | 5–7 days |
| **After 1.0** | Accent palette without status hues; combined pin and conditional pins (X3); app icon production; per-card size override | | |

Each phase ends with `scripts/e2e.sh` snapshots and a live capture in light and dark, plus a VoiceOver and keyboard-only pass over the panel and the Add path.

## Alternatives considered

- **Panel, one column (`panel-a.html`):** the safest fallback, the same anatomy, but fewer cards before scrolling.
- **Panel, colour-washed with the summary as a lid (`panel-c.html`):** the warmest look, but the summary is read last and tints compete with status edges.
- **Single-card carousel, complication-only tiles, rows for healthy cards, "course over terrain":** dropped. The first hides the glance. The others turn the bento into a status list (owner's rule).
- **Dashboard as one column (`widgets-b`) or trays per group (`widgets-c`):** the column wastes width; the trays break past four groups.
- **Add as a sheet (`add-widget-b`) or in the panel (`add-widget-c`):** the sheet is slower for several cards; the in-panel form is kept for first run only.
- **Inbox inline (`inbox-b`) or in the panel (`inbox-c`):** inline is the minimal change; in-panel takes your cards' space.
- **Agents as a wizard (`settings-b`):** its "Try it" step is kept; the wizard shape is not.
- **Keep the Ask box:** rejected for the panel; possible later as a ⌘K command field that appears only when an agent is connected.
- **A separate Settings window:** dropped; it contradicts the one-window decision.

## Open for the owner

1. Pick per surface in `CHOICES.md`.
2. Approve **Add and Allow**, or keep a separate Approve after adding.
3. Confirm the EkibenCore change for template memory (phase 2).
