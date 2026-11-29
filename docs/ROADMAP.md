# Ekiben roadmap

2026-11-28. Based on two research passes: what users ask for in similar apps
(SwiftBar, xbar, Stats, iStat Menus, Ice, Raycast, Hammerspoon, One Thing) and what agent-focused menu bar apps
do (CodexBar, Claude Status Bar, Nudgy, AgentBar and others). Efforts are for one developer who knows the code,
tests included. These are plans, not promises: finish **Now**, use it, then pick from **Next** by what hurts. Items marked *built* are in the app; the rest are plans.

**Direction.** A small, dependable status hub for anyone on a Mac: any number or state you care about (a stock,
open GitHub issues, a YouTube channel, a team's Kubernetes cluster, a build, a local service), set up from a form
or by the agent you already use. One panel, optional pins, plain files, and command sources and actions need your
approval. Ekiben is not an agent tool: agents are one way to build cards, not what the cards are about.

**Rules every item keeps.**
- Sampling and actions stay separate: retries, links and imports may refresh or show, never run an action.
- Approval gates command execution; approved scripts run as you and are not network-sandboxed. Keep external
  content out of control instructions, and enforce any promised read, write or network limits in the execution
  layer. Imported content can't create approvals or trigger actions. Design against the
  ["lethal trifecta"](https://simonwillison.net/2025/Jun/16/the-lethal-trifecta/): private data, untrusted content
  and a way out, combined in one automatic step.
- New credential fields use Keychain references. The local MCP token stays a private file. Exports and diagnostics
  leave out credentials, tokens and approvals.
- Cheap to run. Resource cost and reliability are recurring, highly reacted-to complaints about similar apps;
  useful feature requests rank high too.

## Now: make what exists dependable

| | What you get | Why (evidence) | Effort |
|---|---|---|---|
| N1 | **You can always reach it.** *(built)* Windows open in front; the panel, hotkey and links work in Full Screen, on other Spaces, small, notched and external displays; a way back when macOS hides the icon (behind the notch or another app). Still to check on real hardware: keyboard focus when a window opens from the panel, Full Screen, and notched and external displays. | Windows opening behind the current app. [SwiftBar missing icon, 12 +1](https://github.com/swiftbar/SwiftBar/issues/442), [Ice display-aware behaviour, 68](https://github.com/jordanbaird/Ice/issues/223). | 1–3 days |
| N2 | **Current data without draining the Mac.** *(built)* Recover after sleep and offline with backoff; keep the last good sample with its age; cap parallel scripts and captured output; measure idle, open-panel and overnight use. | [xbar after lock, 14](https://github.com/matryer/xbar/issues/807), [SwiftBar wake race](https://github.com/swiftbar/SwiftBar/issues/540), [Raycast process leak, 10](https://github.com/raycast/extensions/issues/26420), [polling storm](https://github.com/raycast/extensions/issues/19140), [CodexBar "bloated", 37 reactions](https://github.com/steipete/CodexBar/issues/1364). | 3–5 days + overnight soak |
| N3 | **When a source fails, it says how to fix it.** *(built)* A details view per card: what runs, approval, exit reason or timeout, last success, bounded output, a copyable report without secrets. | [SwiftBar environment questions](https://github.com/swiftbar/SwiftBar/discussions/432), [Python across machines](https://github.com/swiftbar/SwiftBar/discussions/305). | 2–4 days |
| N4 | **A useful card in minutes, for anyone.** *(built)* Tested recipes with a form and a preview, usable without an agent: a stock quote (from a verified provider with documented access and delay), GitHub issue or PR counts (`gh`), YouTube channel statistics (API key as a Keychain reference), Kubernetes health (`kubectl`, chosen context and namespace), a local service, a job. Public APIs go through approved command recipes; the built-in HTTP source stays local and tailnet only. Claude usage limits stay an optional recipe. Missing or limited data shows "unavailable", never zero. | Personal dashboards are the common use of xbar and SwiftBar plugins (stocks, weather, GitHub, CI); [PR monitor workflow](https://news.ycombinator.com/item?id=26512460), [local AI/MCP services](https://github.com/swiftbar/SwiftBar/discussions/552). | 3–5 days |
| N5 | **Know when there's a new version.** Once a day Ekiben asks GitHub for the latest release and compares versions; a newer one shows one notification per version and a line in General and the panel with a link to the release page. Off switch and "Check Now" in General. It never downloads or installs anything; one-click updates (Sparkle) can come later. | Users stay on old builds when nothing tells them; needed from the first release, since a build without it can't announce the next. | 1–2 days |

**Done when:** no window opens out of reach and windows take keyboard focus; stale and failing cards look different from healthy ones; wake
recovery and cancellation work; resource use stays flat over a night. Numbers come from measuring this build first.

## Redesign: your own bento, made trustworthy

Chosen 2026-11-28 from two design reviews (`docs/design/`: review, proposal, options per screen as HTML mockups).
It keeps what Ekiben is: your own compartments in your order and groups, with your icons, colours and rich content.
It adds a summary line that names what needs you, honest counts, and a packed layout.

| | What you get | Effort |
|---|---|---|
| R0 | **Quick wins.** Status words readable (colour on the dot), status overrides a card's colour only when it needs you, pins show the card's symbol and value, the Ask box leaves the panel, plain empty states. The stale, failure, gauge and keyboard fixes are already *built*. | 2–3 days |
| R1 | **The glance.** Summary line in the panel and the window (counts by state, hidden groups, jump links); bento layout: single values two to a row, rich cards full width, positions stable. | 4–6 days |
| R2 | **A form, not a file.** Template cards remember their template and values and edit as a form; icon picker; plainer library; Add and Allow for unmodified bundled templates. | 6–9 days |
| R3 | **The rest of the window.** Inbox list and detail, Agents as a list with a connection test, Keys show which cards use them, first-run panel. | 5–7 days |

R0 and R1 come before the first release: they change what every screenshot shows. R2 and R3 follow.

## Next: less attention, less setup

In this order unless real use says otherwise.

| | What you get | Why (evidence) | Effort |
|---|---|---|---|
| X1 | **An inbox scripts can write to.** *(built)* Cron jobs, scripts and agents report "finished", "failed" or "look at this" with one command (`ekiben-cli report`, bundled in the app, or an authenticated local `POST /inbox`, or the MCP `report` tool). Items keep their time, source and a link; notifications open the item; marked as seen. No widget needed first. Report text is data: it can't approve or run anything. Cloud CI can't reach this Mac without a tunnel you set up. | [Action-done notification](https://github.com/matryer/xbar/issues/741), [notification snooze](https://github.com/matryer/xbar/issues/463). | 3–5 days |
| X2 | **Connect the agent you already use.** *(built)* One guide, the same as a local file and at `http://127.0.0.1:<port>/guide.md`, and a one-line prompt to paste into any agent ("Read … and follow it to use Ekiben"). A Connect page sets up Ekiben's MCP entry for Claude Code, Codex, Copilot CLI, omp and opencode: preview, merge only Ekiben's entry, keep a backup. Agents connect through the bundled `ekiben-cli mcp` bridge, so their settings hold no token. Still open: a connection test, clean removal, and whether the in-panel ask box stays. | Users ask their agent for a card today; each harness has its own config format. | 3–5 days |
| X3 | **Organize and focus.** *(first slice built)* A `group` on each widget ("Work", "Home", "Servers"), shown as collapsible sections in the panel and the window, collapsed state remembered; a picker in the panel to show all groups or only some (work / personal). Later: groups follow macOS Focus, after the App Intents check (X6). Then pins shown always, only when busy, or only on warning/error; a combined pin and per-pin display styles. | [Ice conditional items, 68](https://github.com/jordanbaird/Ice/issues/62), [Stats combined view, 17](https://github.com/exelban/stats/issues/1084), [SwiftBar quiet output](https://github.com/swiftbar/SwiftBar/issues/39). | 2–4 days, then 3–5 days |
| X3b | **Choose what agents can read.** *(built)* Agents can already read cards ("why is my disk so full?"). A per-card and per-group "share with agents" switch: this Mac's system cards on by default, web, script and pushed cards off until you turn them on; inbox sharing separate. Every card and inbox text an agent gets is marked as untrusted data. The agent setup page shows what will be readable. This controls Ekiben's replies; it doesn't sandbox an agent that can read your files anyway. | Card text can carry injected instructions (issue titles, web pages): the "lethal trifecta" rule above. | 2–3 days |
| X3c | **Works with small models too.** *(built)* Building a card from a template needs no code: pick a template, fill its fields. Every error names the field, the allowed values and a corrected call. A short guide with copy-paste examples. A scored test of real tasks (template card, custom script card, pushed job state, inbox report, "why is disk high", recovering from a bad field) run with a small model (DeepSeek V4.1 Flash through omp); what fails gets fixed in Ekiben. | Ekiben should work with any agent, not only the strongest models. | 2–4 days |
| X4 | **Reuse and share my setup.** X4a: export and import selected widgets and their scripts as one local file, with a readable preview, to move to another Mac or give to a teammate; reusable typed parameters and per-account credential references. X4b: opening `ekiben://add?src=` shows an import preview only; nothing is saved, enabled or run until you confirm. Bounded download size, checked source and redirects, origin and exact changes shown, no tokens or approvals, fresh approval for every command, and fetched text never treated as shell or agent instructions. | [Ice export, 27](https://github.com/jordanbaird/Ice/issues/326), [xbar folder sync](https://github.com/matryer/xbar/issues/748); xbar and SwiftBar share plugins as one self-describing file. | 3–5 days each |
| X5 | **Look into a number.** Opt-in history (24 h) with an expanded graph, units and times; alerts on a threshold held for a while, with a cooldown and a "recovered" note. | [Stats history, 13](https://github.com/exelban/stats/issues/1194), [threshold alerts](https://github.com/exelban/stats/issues/1124); iStat Menus' per-metric rules. | 5–8 days |
| X6 | **Fits my automation.** Shortcuts actions (read state, open, refresh, report to the inbox). App Intents need metadata extraction and bundle integration, so first a small spike to verify the build path. | [Stats Shortcuts, 5](https://github.com/exelban/stats/issues/1569), [Ice + Raycast, 25](https://github.com/jordanbaird/Ice/issues/501). | 4–8 days |

## Later: only with real demand

- **Always-visible cards:** first a detachable panel window, then desktop widgets (WidgetKit needs an Xcode target
  and can't poll live). [Stats desktop request, 16](https://github.com/exelban/stats/issues/1626). 3–5 days, then 1–2 weeks.
- **Run some xbar/SwiftBar plugins** through a limited adapter, keeping approval. 1–2 weeks; full compatibility is open-ended.
- **A reviewed recipe catalog**, after X4. Reviewed entries, not a free-for-all marketplace.
- **More hardware sensors.** Fan control and privileged helpers stay out.
- **Translations** of the interface.
- **An agent sessions card** (Working, Needs permission, Done) as a recipe on top of the inbox and pushed state,
  not a built-in feature.

## Decided (2026-11-28)

1. Audience: anyone on a Mac, not only developers. Agents (Claude Code, Codex, Copilot CLI, omp, opencode) are a
   way to build cards.
2. Inbox before history.
3. Portability and sharing are wanted, after the inbox and agent connection.
4. "Light" is measured on the current build first.
5. Provider cards (stock, YouTube, GitHub, Kubernetes, Claude usage) are editable template files, not app code;
   only generic sources are built in.
6. One Ekiben window with a sidebar (widgets, library, inbox, settings), plus the menu bar panel for a glance.
7. Any agent must be able to use Ekiben, including small models.

## Open questions

None right now. (The panel ask box: removed in R0; "Describe a widget…" stays in Add Widget.)
