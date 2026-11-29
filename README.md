# Ekiben

A small status hub in your Mac's menu bar, for anyone. A stock price, open GitHub issues, a YouTube channel, a team's Kubernetes cluster, a backup, a build, a local model server: anything you want to keep an eye on becomes a widget. Add one from a short form, write a small script, or ask the agent you already use.

*Ekiben* (駅弁) is the bento sold at Japanese train stations: grab what you need on the way.

Website: **https://areguig.github.io/ekiben/**

<p align="center">
  <img src="docs/panel-light.png" width="330" alt="The Ekiben panel with made-up widgets: a summary line saying Backup is 3 days old, a Home group with This Mac's CPU, memory and disk rings, Backup overdue and Homelab all up, and a Work group with pull requests and CI">
  &nbsp;
  <img src="docs/panel-dark.png" width="330" alt="The same panel in dark mode">
</p>
<p align="center">
  <img src="docs/window-light.png" width="680" alt="The Ekiben window: a sidebar with Widgets, Inbox, Add Widget and Settings, and the widgets laid out in groups with the same summary line on top">
</p>

## What it does

- **A bento of your widgets.** One menu bar icon opens a panel of your widgets, in your order and groups, with your icons and colours. A summary line on top names what needs you. The same widgets fill the Widgets page of Ekiben's window.
- **Sizes.** Each widget is Automatic (half a row while it is short, the whole row when it has more to show), Small (the value and one line, the rest in Details) or Wide (always the whole row).
- **Groups.** Put widgets in groups ("Work", "Home"), collapse a group, and choose which groups the panel shows.
- **Pins.** Pin any widget to the menu bar as its own item. In its editor, **Show** picks what the pin says: Automatic, the main value, or one of its rows, rings or tiles.
- **Alert levels.** Per widget, choose which statuses get your attention: errors and warnings (the default), errors only, or never. Approval and script failures always show.
- **Rich content.** A widget can show a value with a unit and a sparkline, a state with its status, a progress bar, rows, tiles, up to four rings, and buttons. See [the widget output](#widget-output) below.
- **Buttons you allow once.** A widget can have buttons such as Start, Stop or Restart, each shown only in the statuses you list. The first press asks you to allow that exact command.
- **An inbox.** Cron jobs, scripts and agents report "done", "failed" or "look at this" with one command. Notifications open the report.
- **Ready-made widgets you can edit.** Stock quote, GitHub count, YouTube channel, Kubernetes health and Claude usage are templates: a short form plus one readable script in your Ekiben folder. Change them, or copy one to make your own.
- **Any agent.** Claude Code, Codex, Copilot CLI, omp and opencode connect from the **Agents** page over MCP. Any other agent can follow the local guide. Small models work too: the guide is short and every error says how to fix it.
- **Dependable.** A failing widget keeps its last good data, labelled with its age, and its Details say why it failed. Sampling pauses during sleep and picks up again on wake and when the network returns. Scripts are limited in number, time and output. Warnings about shortened script output stay hidden unless you turn them on for that widget.
- **Update check.** Once a day Ekiben asks GitHub whether a newer release exists, and shows a link in General and the panel. It sends no identifiers and downloads nothing. Turn it off or check now in **General**.
- **Native and calm.** SwiftUI, system colours and SF Symbols. A widget names a status, never a colour, so everything matches.

## You stay in charge

- A script or button command runs only after you approve it, and again after any change to it or to a file it runs. Agents can't approve.
- Agents read only the widgets you mark as readable (this Mac's system widgets by default). Inbox reading is a separate switch in **Agents**. Widget and inbox text reaches agents marked as untrusted data.
- API keys stay in your Keychain. A widget names a key; it never contains it.
- The local server listens on `127.0.0.1` only, behind a token. Web sources can reach this Mac and your tailnet only; public APIs go through scripts you approve.
- Widgets, scripts and pushed state are plain files in `~/.config/ekiben`.

## Install

Requires a Mac with Apple silicon and macOS 15 or later.

1. Download `Ekiben-vX.Y.Z.dmg` from [Releases](https://github.com/areguig/ekiben/releases/latest).
2. Open it, then drag Ekiben to Applications.

Release builds are signed with a Developer ID and notarized by Apple. The release page lists each disk image's SHA-256 checksum.

To build from source instead, see [Develop](#develop). Maintainers: [docs/RELEASING.md](docs/RELEASING.md).

## First steps

1. Open Ekiben. Click its menu bar icon or press **⌥⌘E** to show the panel.
2. Click **Add Your First Widget**, pick one from the library, fill its form and click **Add**. A template that runs a script waits for your **Approve**.
3. Right-click a widget, or use its **…** menu, to edit, pin, pause, refresh or see its details.
4. To let an agent build widgets, open **Agents** in the window (see below).

## Everyday use

The panel has **⌘N** to add a widget, **⌘R** to refresh all, **⌘Z** to undo the last widget edit, **⌘,** for settings, and **Esc** to close. Change or turn off the shortcut in **General**. If the menu bar icon is hidden (behind the notch, for example), the shortcut still works, and opening Ekiben again from Spotlight shows the panel.

Turn on notifications in **General**; macOS asks for permission then. New failures, finished jobs (`busy` → `ok`, or progress reaching 1) and new inbox reports can notify; nothing is sent for what was already true at launch. A widget can opt out in its editor.

Links open places and refresh widgets, for example from Shortcuts: `ekiben://open`, `ekiben://widgets`, `ekiben://inbox`, `ekiben://add`, `ekiben://settings`, `ekiben://edit/<id>`, `ekiben://details/<id>` and `ekiben://refresh/<id>`. Links never press a widget's buttons.

## Connect an agent

Open Ekiben's window (**… → Open Ekiben** in the panel), go to **Agents**, pick your agent and click **Preview Setup…**. You see the exact file and entry that change; **Connect** adds only Ekiben's entry and keeps a backup. Agents talk to Ekiben through the bundled `ekiben-cli mcp` bridge, so no token is written into their settings.

For any other agent on this Mac, **Copy Prompt** gives one line that points it to Ekiben's local guide (`~/.config/ekiben/guide.md`, also served at `http://127.0.0.1:7650/guide.md`).

Then ask: *"Add a widget with the open issues of owner/repo"*, *"Show my build's progress in Ekiben"*, *"Why is my disk so full?"*.

Ekiben can also start an agent itself: the "Describe a widget" box at the top of Add Widget, and **Ask Agent to Fix** on a broken widget. That agent is Claude Code by default, or a custom command set in **Agents**. It gets Ekiben's tools only, and any script it writes still needs your approval.

The server listens on `127.0.0.1:7650` only (`EKIBEN_PORT` changes the port). The MCP reference is in the guide: the `guide` tool with `{"topic":"reference"}`.

## Inbox

Report from a script or cron job; the app must be running:

```sh
echo '{"title":"Backup finished","severity":"success","source":"nightly","dedupKey":"backup-2026-11-28"}' \
  | /Applications/Ekiben.app/Contents/MacOS/ekiben-cli report --json -
```

(Use the path where Ekiben.app is installed.) `severity` is `info`, `success`, `warning` or `error`; `body` and an `http(s)` `link` are optional. Sending the same `source` and `dedupKey` again doesn't add a second report. Agents use the MCP `report` tool, and other programs can `POST /inbox` with the token. Agents can read the inbox only if you turn that on in **Agents**.

## Widgets

A widget is a JSON file in `~/.config/ekiben/widgets/<id>.json`. Add one from the library, edit it in its editor or by hand, or let an agent do it. Changes show within a second.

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
| `command` | Runs a program (argv, no shell). It prints one schema v1 object. Needs your approval. |
| `http` | GETs a URL on this Mac or your tailnet. It returns schema v1, or any JSON mapped with `"map": {"value": "$.queue.length"}`. |
| `push` | Nothing is polled. Agents call `set_state`, scripts `POST /state/<id>`. |
| `system` | CPU, memory, disk, thermal, or all of them as rings. |
| `openai` | An OpenAI-compatible model server: stopped, starting, ready or generating, plus speed and context when the server reports them (MTPLX, llama.cpp). |

Optional fields:

| Field | What it does |
|---|---|
| `icon`, `accent` | An SF Symbol, and one of `blue`, `green`, `orange`, `purple`, `pink`, `teal`, `gray`. |
| `every` | Seconds between samples, 2 to 86400 (default 10). |
| `group`, `order` | The group it shows in, and its place (lower first). |
| `size` | `auto` (default), `small` or `wide`. |
| `pinned`, `pinShows` | Pin it to the menu bar; `pinShows` is a reported label or `"Main value"`, left out for Automatic. |
| `alerts` | `all` (default), `errors` or `never`. Set in the editor; agents can't change it. |
| `showWarnings` | Show warnings about shortened output on the widget (off by default). |
| `paused`, `notify`, `staleAfter` | Stop automatic sampling; opt out of notifications with `false`; mark data stale after these seconds. |
| `credentials` | Environment variable → name of a key saved in **Keys**. |
| `actions` | Buttons: `[{"id": "restart", "label": "Restart", "command": [...], "when": ["ok"]}]`. `when` lists the statuses in which the button shows. |

Whether agents can read a widget is set in its editor only. Manual refresh still works while paused. Polled widgets become stale after three refresh intervals or 30 seconds, whichever is longer; push widgets show the age of the last push and become stale only when `staleAfter` is set.

Undo restores widget files and scripts changed by the last operation, as long as nothing changed them since. It never reverses commands, remote effects or approvals.

### Widget output

Schema v1. Every field is optional except `v`:

```json
{
  "v": 1,
  "status": "busy",
  "state": "Running tests",
  "value": 42, "unit": "°C",
  "spark": [38, 40, 42],
  "progress": 0.75, "progressLabel": "9 / 12",
  "rows": [{ "label": "Failures", "value": "0", "status": "ok" }],
  "tiles": [{ "label": "Up", "value": "12/12" }],
  "gauges": [{ "label": "CPU", "value": 0.34 }],
  "pin": "42°"
}
```

`status` is one of `ok`, `warn`, `error`, `busy`, `muted`. `title`, `subtitle` and `icon` can also change what the widget shows. At most 12 rows, 4 tiles and 4 gauges; `progress` and gauge values go from 0 to 1. Text that's too long is shortened with "…" and lists that are too long keep their first items (spark keeps its newest 120), so a long title never blanks a widget; Details and `validate_output` say what was shortened. Wrong types, a missing `v`, or an unknown status or field are errors. The guide's reference (`guide` with `{"topic":"reference"}`) lists every limit.

Push from anywhere:

```sh
curl -H "Authorization: Bearer $(cat ~/.config/ekiben/token)" \
     --data '{"v":1,"state":"Deploying","progress":0.4}' http://127.0.0.1:7650/state/deploy
```

### Templates

Ready-made widgets live in `~/.config/ekiben/templates/<id>/`: a `template.json` that declares the form (fields, choices, key references, refresh interval) and a `run.js` script run by macOS (`osascript -l JavaScript`), so nothing else needs installing. Edit them or add your own folder in the same format; they appear in the library. App updates never overwrite a template you changed: a newer version is kept aside and the library says so.

## Develop

Tests build with Swift 6.2 (Xcode 26) or newer. Building the app with `scripts/build-app.sh` needs Swift 6.4 (Xcode 27) or newer, so the bundled templates are found after install.

```sh
git clone https://github.com/areguig/ekiben && cd ekiben
scripts/build-app.sh            # builds ~/Applications/Ekiben.app
open ~/Applications/Ekiben.app
swift test                      # core, MCP and app logic tests
scripts/e2e.sh                  # runs the real app on a throwaway folder, drives it over MCP and HTTP, saves UI snapshots
```

`Ekiben --home <folder> --port <n> --snapshot <folder>` runs on another data folder and port, saves PNGs of the UI (panel, every page of the window, editor and details), then quits. Add `--no-menu-bar` for isolated tests: no menu bar items and no global shortcut. Debug builds and instances with a custom data folder are labelled in the menu bar and panel.

| Module | Role |
|---|---|
| `EkibenCore` | Widget and output formats, validation, stores, approvals, Keychain references, templates, the inbox, the polling engine, the update check. No UI. |
| `EkibenMCP` | The MCP tools and the local HTTP server. |
| `EkibenCLI` | `ekiben-cli`: inbox reports from scripts and the stdio bridge for agents. |
| `Ekiben` | The SwiftUI menu bar app. |

[Roadmap](docs/ROADMAP.md)

## License

MIT
