# Ekiben

A small, dependable status hub in your Mac's menu bar. A stock price, open GitHub issues, a YouTube channel, a team's Kubernetes cluster, a build, a local model server: any number or state you care about becomes a widget. Set it up from a form, or ask the agent you already use (*"add my local model's speed to Ekiben"*) and the widget appears.

*Ekiben* (駅弁) is the bento sold at Japanese train stations: grab what you need on the way.

<p align="center">
  <img src="docs/panel-light.png" width="330" alt="The Ekiben panel: CPU, a local model server, system gauges and a Work group with a job in progress">
  &nbsp;
  <img src="docs/panel-dark.png" width="330" alt="The same panel in dark mode">
</p>
<p align="center">
  <img src="docs/window-light.png" width="680" alt="The Ekiben window: a sidebar with widgets, inbox, library and settings, the widgets dashboard, and a widget's editor">
</p>

- **One icon, a panel of widgets.** Pin any widget as its own menu bar item. Group widgets ("Work", "Home"), collapse groups, and choose which groups the panel shows.
- **One window for the rest.** Your widgets as a dashboard with an editor and a details view beside them, the widget library, the inbox, keys and settings, in one window with a sidebar.
- **Any source.** A script in any language, a JSON URL on your Mac or tailnet, state pushed by a script or agent, built-in system stats, or an OpenAI-compatible model server.
- **Ready-made widgets you can edit.** Stock quote, GitHub count, YouTube channel, Kubernetes health and Claude usage are templates: a short form plus one readable script in your Ekiben folder. Change them, or copy one to make your own.
- **An inbox for your scripts.** Cron jobs, scripts and agents report "done", "failed" or "look at this" with one command; notifications open the report.
- **Any agent.** Claude Code, Codex, Copilot CLI, omp and opencode connect from the Agents page, and any other agent can follow the local guide. Small models work too: the guide is short and every error says how to fix it.
- **You stay in charge.** A command runs only after you click **Approve**, and again after any change to it. Agents can't approve, and they read only the widgets you mark as readable (this Mac's system widgets by default). API keys stay in your Keychain.
- **Dependable.** A failing widget keeps its last good data, labelled with its age, and says why it failed in its details. Sampling pauses during sleep and recovers on wake and when the network returns. Scripts are limited in number and output.
- **Release notices.** Checks GitHub once a day for a newer version, with a link in General and the panel. Turn checks off or check manually in General. No identifiers are sent, and nothing is downloaded or installed.
- **Native and calm.** SwiftUI, system colours and SF Symbols. Widgets name a status, never a colour, so everything matches.

## Install

Requires macOS 15 and Swift 6.2 (Xcode 26).

```sh
git clone https://github.com/areguig/ekiben && cd ekiben
scripts/build-app.sh            # builds ~/Applications/Ekiben.app
open ~/Applications/Ekiben.app
```

## Connect an agent

Open Ekiben's window (**… → Open Ekiben** in the panel), go to **Agents**, pick your agent and click **Preview Setup…**. You see the exact file and entry that change; **Connect** adds only Ekiben's entry and keeps a backup. Agents talk to Ekiben through the bundled `ekiben-cli mcp` bridge, so no token is written into their settings.

For any other agent on this Mac, **Copy Prompt** gives one line that points it to Ekiben's local guide (`~/.config/ekiben/guide.md`, also served at `http://127.0.0.1:7650/guide.md`).

Then just ask: *"Add a widget with the open issues of owner/repo"*, *"Show my build's progress in Ekiben"*, *"Why is my disk so full?"*. The server listens on `127.0.0.1:7650` only, behind a token (`EKIBEN_PORT` changes the port).

The panel's **Ask** box starts an agent CLI directly (Claude Code by default, or a custom command in **Agents**).

## Everyday use

Click Ekiben's menu bar icon or press **⌥⌘E** to show the panel. Change or disable the shortcut in **General**. The panel has **⌘N** to add a widget, **⌘R** to refresh all, **⌘Z** to undo the last widget edit, **⌘,** for settings, and **Esc** to close. If the menu bar icon is hidden (behind the notch, for example), the shortcut still works, and opening Ekiben again from Spotlight shows the panel.

Enable notifications in **General**; macOS asks for permission then. New failures, finished jobs (`busy` → `ok`, or progress reaching 1) and new inbox reports can notify; nothing is sent for what was already true at launch. Turn a widget off in its editor or set `"notify": false`.

Links open places and refresh widgets, for example from Shortcuts: `ekiben://open`, `ekiben://widgets`, `ekiben://inbox`, `ekiben://add`, `ekiben://settings`, `ekiben://edit/<id>`, `ekiben://details/<id>` and `ekiben://refresh/<id>`. Links never run action buttons.

## Inbox

Report from a script or cron job; the app must be running:

```sh
echo '{"title":"Backup finished","severity":"success","source":"nightly","dedupKey":"backup-2026-11-28"}' \
  | ~/Applications/Ekiben.app/Contents/MacOS/ekiben-cli report --json -
```

`severity` is `info`, `success`, `warning` or `error`; `body` and an `http(s)` `link` are optional. Sending the same `dedupKey` again doesn't add a second report. Agents use the MCP `report` tool, and other programs can `POST /inbox` with the token. Agents can read the inbox only if you turn that on in **Agents**.

## Widgets

A widget is a JSON file in `~/.config/ekiben/widgets/<id>.json`. Edit it by hand, add one from the library (**+**), or let an agent do it. Changes show within a second.

```json
{
  "id": "gpu",
  "title": "GPU",
  "icon": "thermometer.medium",
  "every": 30,
  "source": { "type": "command", "command": ["~/.config/ekiben/scripts/gpu-temp.sh"] }
}
```

| Source | What it does |
|---|---|
| `command` | Runs a program (argv, no shell). It prints one schema-v1 object. Needs your approval. |
| `http` | GETs a URL on this Mac or your tailnet. It returns schema v1, or any JSON mapped with `"map": {"value": "$.queue.length"}`. |
| `push` | Nothing is polled. Agents call `set_state`, scripts `POST /state/<id>`. |
| `system` | CPU, memory, disk, thermal, or all of them as gauges. |
| `openai` | An OpenAI-compatible model server: stopped, starting, ready or generating, plus speed and context when the server reports them (MTPLX, llama.cpp). |

Optional widget fields include `group` (the section it shows in), `paused` (stop automatic sampling), `notify` (opt out with `false`), `staleAfter` (positive seconds), `pinned`, `order` (lower first) and `credentials` (environment variable → name of a key saved in **Keys**). Whether agents can read a widget is set in its editor only. Manual refresh still works while paused. Polled widgets become stale after three refresh intervals or 30 seconds, whichever is longer; push widgets show the last push age and only become stale when `staleAfter` is set. Successful unchanged samples still count as fresh.

Undo restores widget JSON and scripts changed during the recorded operation only when they still match the version recorded after the edit. It skips later edits and never reverses commands, remote effects, or approval grants.

Output, schema v1. Every field is optional except `v`:

```json
{
  "v": 1,
  "status": "busy",
  "state": "Running tests",
  "value": 42, "unit": "°C",
  "spark": [38, 40, 42],
  "progress": 0.75, "progressLabel": "9 / 12",
  "rows": [{ "label": "Failures", "value": 0, "status": "ok" }],
  "gauges": [{ "label": "CPU", "value": 0.34 }],
  "pin": "42°"
}
```

`status` is one of `ok`, `warn`, `error`, `busy`, `muted`. Text that's too long is shortened with "…" and lists that are too long keep their first items (spark keeps its newest), so a long title never blanks a card; Details and `validate_output` say what was shortened. Wrong types, a missing `v` or an unknown status or field are still errors. The `guide` MCP tool (`{"topic":"reference"}`) lists every limit.

### Templates

Ready-made widgets live in `~/.config/ekiben/templates/<id>/`: a `template.json` that declares the form (fields, choices, key references, refresh interval) and a `run.js` script run by macOS (`osascript -l JavaScript`), so nothing else needs installing. Edit them or add your own folder in the same format; they appear in the library. App updates never overwrite a template you changed: a newer version is kept aside and the library says so.

Push from anywhere:

```sh
curl -H "Authorization: Bearer $(cat ~/.config/ekiben/token)" \
     --data '{"v":1,"state":"Deploying","progress":0.4}' http://127.0.0.1:7650/state/deploy
```

## Develop

```sh
swift test          # core, MCP and application workflow tests
scripts/e2e.sh      # runs the real app on a throwaway folder, drives it over MCP and HTTP, saves UI snapshots
```

`Ekiben --home <folder> --port <n> --snapshot <folder>` runs on another data folder and port, and saves PNGs of the UI (panel, every page of the window, editor and details), then quits.

| Module | Role |
|---|---|
| `EkibenCore` | Widget and output formats, validation, stores, approvals, Keychain references, templates, the inbox, the polling engine. No UI. |
| `EkibenMCP` | The MCP tools and the local HTTP server. |
| `EkibenCLI` | `ekiben-cli`: inbox reports from scripts and the stdio bridge for agents. |
| `Ekiben` | The SwiftUI menu bar app. |

## License

MIT

Debug builds and instances using a custom data folder are labelled in the menu bar and panel; their tooltip names the folder. For isolated tests or evaluations, pass `--no-menu-bar` alongside `--home` and `--port` to suppress all menu bar items and the global panel shortcut.
