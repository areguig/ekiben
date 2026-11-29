# Choices for the owner

Each surface has 2–3 options as static HTML in `mockups/<surface>-<a|b|c>.html`. They follow your Mac's light or dark setting, use labelled sample data and are self-contained. Screenshots of both appearances are in `mockups/shots/<name>-light.png` and `-dark.png`.

What every option keeps, by the owner's rule: the cards are your own compartments (your order, groups, titles, icons and per-card colour); rich content stays (sparklines, gauges, progress, rows, actions); calm, native, made for a glance. What every option adds: a summary line that names what needs you; on a card that needs you, a status word with a dot and a status-tinted edge, with its marks in the status colour; honest counts ("fine" means live, current and healthy); stable card positions; and the merged stale / failure / keyboard rules. Options that drifted toward a generic status list (plain rows for healthy cards, a numbered alert list over a grid, a table dashboard) were dropped. So was a separate tabbed Settings window, which contradicts the one-window decision.

## 1. Panel and pins

| Option | What it is | Keeps from today's look |
|---|---|---|
| **A** `panel-a.html` | One column of compartments, summary on top. Single values become one-line compartments. Pins: the card's symbol + value. | The single column and stacking, every card a coloured compartment, the big numbers and sparklines on rich cards, the gauge rings, the Work group header. |
| **B** `panel-b.html` | A bento grid: single values pack two to a row; rich cards (gauges, builds, jobs) keep the full width. Summary on top. Pins: a dot in the card's colour + value. | Every compartment with its colour, big number and sparkline (even in half cells), full-width rich cards exactly as today, group headers. |
| **C** `panel-c.html` | One column of colour-washed compartments; the summary sits at the bottom as the lid. Pins combine into one item. | One column, all rich content, and more of your colour than today (the whole compartment is tinted). |

**Recommendation: B, with A's pin style.** It is the most literally *ekiben*: a packed box of your own compartments. About twice as many single values fit before the panel scrolls, which answers the owner's "must still work with 20+ cards", and rich cards lose nothing. The summary stays on top because the glance reads top-down and the panel can scroll. For pins, the card's own symbol + value (A) beats a colour dot (B): it reads in a monochrome menu bar and for colour-blind users, and each pin says which card it is. C's combined pin is a good later option (roadmap X3) but hides identity at small widths. *If half-cell truncation bothers the owner in real use, A is the safe fallback; both share one card anatomy.*

## 2. Widgets dashboard, Edit, JSON and Details

The Edit inspector (live, template fields first, Advanced holding script, JSON, agent access and Remove) and the Details pane (one plain sentence first) are the same in all three; the options vary the dashboard.

| Option | What it is | Keeps from today's look |
|---|---|---|
| **A** `widgets-a.html` | A bento grid at window size (3 columns, wide cards span 2), groups as headers. | Today's grid of full compartments in your order and groups, with your colours and rich content; selection ring; inspector beside it. |
| **B** `widgets-b.html` | The panel, larger, in one centred column. | Exactly the panel's look, so setup and glance match one to one. |
| **C** `widgets-c.html` | One column per group, like trays in the box; drag between trays to regroup. | The compartments themselves; groups become more visible than today. |

**Recommendation: A.** It is today's dashboard made denser and consistent with panel B (same bento rule: single values half, rich cards wide). It keeps the window useful as an always-open dashboard, which the owner said happens. B wastes width; C breaks past three or four groups.

## 3. Add Widget

| Option | What it is | Keeps from today's look |
|---|---|---|
| **A** `add-widget-a.html` | Library page (popular first, plain lines, filter chips) with the form and a real preview in the inspector; **Add and Allow** for bundled templates. | Today's library tiles and inspector form, the accent swatches, the live preview card and the menu bar pin preview. |
| **B** `add-widget-b.html` | A three-step sheet over your widgets; the preview shows the new compartment among yours. | The template forms and swatches; your dashboard stays visible underneath. |
| **C** `add-widget-c.html` | Add from the panel itself; the empty panel offers four compartments to pack. | The panel as home, compartments in their colours from the first second. |

**Recommendation: A, plus C's first-run panel.** A is the complete path for every template (keys, choices, preview) and stays close to today. C's empty panel ("Pack your first compartment", four coloured choices) is the best first five seconds; each choice opens A with that template selected. B is slower for anyone adding several cards.

*"Add and Allow" needs the owner's OK.* It records the same approval as today's Approve button, but on the Add click, and only for a bundled, unmodified template; the script is one click away (Show Script). If the owner prefers a separate step, A still works: the button says "Add", and the new card opens on its approval.

## 4. Inbox

| Option | What it is | Keeps from today's look |
|---|---|---|
| **A** `inbox-a.html` | List and detail; reading marks it read; Remove Read; a link to the card that sent it. | The list, severity symbols, relative times, link buttons, context menus. |
| **B** `inbox-b.html` | One list, capped to a readable width; reports expand in place. | Almost exactly today's inbox. |
| **C** `inbox-c.html` | Unread reports also appear as a compartment in the panel. | The window list; adds the inbox to the glance. |

**Recommendation: A.** Long reports and links need room, and the window already uses the inspector pattern. C is tempting for the glance, but it spends panel space that belongs to the user's cards, and a chatty script could crowd them; the header's "3 new" button already covers it.

## 5. Settings and Agents

| Option | What it is | Keeps from today's look |
|---|---|---|
| **A** `settings-a.html` | Grouped pages; Agents is a list (one row per agent: installed, connected, one button); Connect opens a sheet with the exact file change and backup; one "Describe a card uses" picker. General gains section titles and loses Quit; Keys say which cards use them. | One window with sidebar pages, grouped forms, footers, preview-before-connect. |
| **B** `settings-b.html` | Agents as a guided setup: pick, review, try (a real first request and a connection test). | Same pages and the same connect sheet. |

**Recommendation: A, borrowing B's "Try it" row** after a successful connection (it carries the roadmap's open "connection test"). Agents are a secondary path for this audience, so the page should be a calm list, not a wizard that stays on screen after setup.

## Cross-surface decisions taken by the review

- **Panel Ask box: removed.** It cost ~90 pt of every glance, said "Claude Code" to people who don't use it, and duplicated what connected agents do. "Describe a card…" stays in Add Widget when an agent is installed.
- **Per-card colour stays** (owner decision). Status overrides it only on a card that needs you, and always comes with a word.
- **App icon and menu bar glyph:** keep `takeoutbag.and.cup.and.straw` with its one dot; an app-icon concept (a lacquered station bento from above, one compartment lit) is in REDESIGN.md.

- **Script warnings: quiet by default.** `showWarnings: true` opts one widget into orange shortening notes in Details. Missing/false hides them there; copied reports and MCP diagnostics always retain them. Agents may set this field.

- **Pin value: one stable choice.** `pinShows` is an optional reported label (or `Main value`); absent/disappearing labels use Automatic. The native editor picker lists the main value, gauges, rows and tiles. Automatic prefers the script's pin, then an error before a warning among named values (ties keep report order), then main value, then state. Text is limited to 24 characters, with no rotation. Agents may set this field. Repeated labels select the first match (main, gauges, rows, tiles); sources should use unique labels.

- **Alert level is the owner’s choice.** `alerts: all|errors|never` (missing = all) filters only source-reported warning/error attention. Muted statuses count as `quiet`, never `fine`; their widget retains its status and colours, while its pin uses a neutral status mark. Approval/script changes, failed execution/timeouts and rejected output remain actionable at every level. Existing pause and notification permission/opt-out gates still apply. Errors-only and Never suppress completion notices too. MCP cannot set or change this field, just as for `agents`; add defaults to all and update preserves the owner’s stored choice.
