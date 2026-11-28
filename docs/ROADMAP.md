# Ekiben roadmap

2026-11-28. Based on two research passes: what users ask for in similar apps
(SwiftBar, xbar, Stats, iStat Menus, Ice, Raycast, Hammerspoon, One Thing) and what agent-focused menu bar apps
do (CodexBar, Claude Status Bar, Nudgy, AgentBar and others). Efforts are for one developer who knows the code,
tests included. These are plans, not promises: finish **Now**, use it, then pick from **Next** by what hurts.

**Direction.** A small, dependable status hub for your jobs, agents and services, set up by you or your agent.
One panel, optional pins, plain files, and command sources and actions need your approval.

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
| N1 | **You can always reach it.** Windows open in front; the panel, hotkey and links work in Full Screen, on other Spaces, small, notched and external displays; a way back when macOS hides the icon (behind the notch or another app). Tested on the installed app. | The Settings bug you hit. [SwiftBar missing icon, 12 +1](https://github.com/swiftbar/SwiftBar/issues/442), [Ice display-aware behaviour, 68](https://github.com/jordanbaird/Ice/issues/223). | 1–3 days |
| N2 | **Current data without draining the Mac.** Recover after sleep and offline with backoff; keep the last good sample with its age; cap parallel scripts and captured output; measure idle, open-panel and overnight use. | [xbar after lock, 14](https://github.com/matryer/xbar/issues/807), [SwiftBar wake race](https://github.com/swiftbar/SwiftBar/issues/540), [Raycast process leak, 10](https://github.com/raycast/extensions/issues/26420), [polling storm](https://github.com/raycast/extensions/issues/19140), [CodexBar "bloated", 37 reactions](https://github.com/steipete/CodexBar/issues/1364). | 3–5 days + overnight soak |
| N3 | **When a source fails, it says how to fix it.** A details view per card: what runs, approval, exit reason or timeout, last success, bounded output, a copyable report without secrets. | [SwiftBar environment questions](https://github.com/swiftbar/SwiftBar/discussions/432), [Python across machines](https://github.com/swiftbar/SwiftBar/discussions/305). | 2–4 days |
| N4 | **A useful card in minutes.** Tested recipes with forms and a preview: a local model or service, an agent job, a review or build queue through an installed CLI. Then **Claude usage limits** from its [documented status-line data](https://code.claude.com/docs/en/statusline), where available, and a separate Codex adapter once a supported data source is verified. A missing window shows "unavailable", never zero; no browser cookies or repeated login prompts. | [PR monitor workflow](https://news.ycombinator.com/item?id=26512460), [local AI/MCP services](https://github.com/swiftbar/SwiftBar/discussions/552); usage meters are the busiest agent menu bar niche (CodexBar and ~10 similar apps). | 2–4 days |

**Done when:** no window opens out of reach; stale and failing cards look different from healthy ones; wake
recovery and cancellation work; resource use stays flat over a night. Numbers come from measuring this build first.

## Next: less attention, less setup

Pick one or two, in this order unless real use says otherwise.

| | What you get | Why (evidence) | Effort |
|---|---|---|---|
| X1 | **Agent sessions at a glance.** A built-in card fed by Claude Code and Codex hooks: each session as Working, Needs permission, Done or Idle, with project and branch; a dot on the menu bar icon when one needs you, a notification, and "Go" to its terminal. Uses each provider's supported events, marks stale or disconnected sessions, keeps your existing hooks and removes only Ekiben's own. "Go" only where the terminal supports a deep link. First slice: one provider, with project, state, freshness and jump. | Several independently built session monitors show an active niche ([Claude Status Bar](https://github.com/m1ckc3s/claude-status-bar), [Nudgy](https://github.com/Hamma111/nudgy), [AgentBar](https://github.com/jreed91/agentbar), [ClaudeDot](https://github.com/poorfish/ClaudeDot)…); that is supply, not measured demand, so validate with Ekiben users. Ekiben is a natural home: agents already talk to it. | 4–6 days for the first slice |
| X2 | **Show me what needs me.** First slice: search, groups and an attention filter in the panel; pins shown always, only when busy, or only on warning/error. Second slice: a combined pin that holds several values, and display styles per pin (text, symbol, mini bar). | [Ice conditional items, 68](https://github.com/jordanbaird/Ice/issues/62), [Stats combined view, 17](https://github.com/exelban/stats/issues/1084), [SwiftBar quiet output](https://github.com/swiftbar/SwiftBar/issues/39); Stats offers 14 menu bar styles, iStat Menus a combined item. | 3–5 days per slice |
| X3 | **What happened while I was away.** A short inbox of finished and failed jobs with time, source and a link to the log; notifications open the item; marked as seen. | [Action-done notification](https://github.com/matryer/xbar/issues/741), [notification snooze](https://github.com/matryer/xbar/issues/463). | 3–5 days |
| X4 | **Look into a number.** Opt-in history (24 h) with an expanded graph, units and times; alerts on a threshold held for a while, with a cooldown and a "recovered" note. | [Stats history, 13](https://github.com/exelban/stats/issues/1194), [threshold alerts](https://github.com/exelban/stats/issues/1124); iStat Menus' per-metric rules. | 5–8 days |
| X5 | **Reuse and share my setup.** X5a: export and import selected widgets and their scripts as one local file, with a readable preview; reusable typed parameters and per-account credential references for several cards from one template (unique ids already work). X5b: opening `ekiben://add?src=` shows an import preview only; nothing is saved, enabled or run until you confirm. Bounded download size, checked source and redirects, origin and exact changes shown, no tokens or approvals, fresh approval for every command, and fetched text never treated as shell or agent instructions. | [Ice export, 27](https://github.com/jordanbaird/Ice/issues/326), [xbar folder sync](https://github.com/matryer/xbar/issues/748); CodexBar's top feature request is several accounts of one provider; xbar and SwiftBar share plugins as one self-describing file. | 3–5 days each for X5a and X5b |
| X6 | **Fits my automation.** Shortcuts actions (read state, open, refresh, set pushed state). App Intents need metadata extraction and bundle integration, so first a small spike to verify the build path; typed parameters and Keychain references for credentials. | [Stats Shortcuts, 5](https://github.com/exelban/stats/issues/1569), [Ice + Raycast, 25](https://github.com/jordanbaird/Ice/issues/501). | 4–8 days |

## Later: only with real demand

- **Always-visible cards:** first a detachable panel window, then desktop widgets (WidgetKit needs an Xcode target
  and can't poll live). [Stats desktop request, 16](https://github.com/exelban/stats/issues/1626). 3–5 days, then 1–2 weeks.
- **Run some xbar/SwiftBar plugins** through a limited adapter, keeping approval. 1–2 weeks; full compatibility is open-ended.
- **A reviewed recipe catalog**, after X5. Reviewed entries, not a free-for-all marketplace.
- **More hardware sensors.** Fan control and privileged helpers stay out.
- **Translations** of the interface.

## Open questions

1. First audience: your own agent and local-service setup, or developers in general? The evidence supports
   starting with the former.
2. History or inbox first (X3 vs X4)? Decide from which you actually miss.
3. Portable to your other Macs, to a team, or neither?
4. What counts as "light"? Measure the current build with your real widgets first.
