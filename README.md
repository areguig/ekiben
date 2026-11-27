# Ekiben

A menu bar for macOS that your AI agents can fill. Ask Claude Code, Codex or any MCP client to *"add my local model's speed to the menu bar"* and the card appears. Nothing to code, nothing to restart.

*Ekiben* (駅弁) is the bento sold at Japanese train stations: grab what you need on the way.

<p align="center">
  <img src="docs/panel-light.png" width="330" alt="The Ekiben panel: CPU, an agent job with progress, a local model server and system gauges">
  &nbsp;
  <img src="docs/panel-dark.png" width="330" alt="The same panel in dark mode">
</p>

- **One icon, a panel of cards.** Pin any card as its own menu bar item when you want it at a glance.
- **Agents build it.** Type *"add my GitLab MRs with CI status"* in the panel's **Change this panel** box and your agent (Claude Code by default) builds the widget. Any MCP client can add, change and check widgets.
- **Any source.** A script in any language, a JSON URL on your Mac or tailnet, state pushed by an agent, built-in system stats, or an OpenAI-compatible model server.
- **One output format.** Sources print a small JSON object (schema v1). Invalid output shows as an error, never as half a card.
- **You stay in charge.** A command runs only after you click **Approve**, and again after any change to it. Agents can't approve.
- **Native and calm.** SwiftUI, system colours and SF Symbols. Widgets name a status, never a colour, so everything matches.

## Install

Requires macOS 15 and Swift 6.2 (Xcode 26).

```sh
git clone https://github.com/areguig/ekiben && cd ekiben
scripts/build-app.sh            # builds ~/Applications/Ekiben.app
open ~/Applications/Ekiben.app
```

## Connect an agent

Open Ekiben's menu (`…`) and choose **Copy MCP Setup for Claude Code**, then paste it in a terminal. For other agents, **Settings → Copy JSON Config**. The server listens on `127.0.0.1:7650` only, behind a token (`EKIBEN_PORT` changes the port).

Then just ask: *"Add a widget for my GPU temperature"*, *"Show my build's progress in Ekiben"*. Agents read the `guide` tool for the formats.

## Widgets

A widget is a JSON file in `~/.config/ekiben/widgets/<id>.json`. Edit it by hand, add one from a preset (**+**), or let an agent do it. Changes show within a second.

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

`status` is one of `ok`, `warn`, `error`, `busy`, `muted`. The `guide` MCP tool has the full reference.

Push from anywhere:

```sh
curl -H "Authorization: Bearer $(cat ~/.config/ekiben/token)" \
     --data '{"v":1,"state":"Deploying","progress":0.4}' http://127.0.0.1:7650/state/deploy
```

## Develop

```sh
swift test          # unit tests
scripts/e2e.sh      # runs the real app on a throwaway folder, drives it over MCP and HTTP, saves UI snapshots
```

`Ekiben --home <folder> --port <n> --snapshot <folder>` runs on another data folder and port, and saves PNGs of the UI, then quits.

| Module | Role |
|---|---|
| `EkibenCore` | Widget and output formats, validation, stores, approvals, sources, the polling engine. No UI. |
| `EkibenMCP` | The MCP tools and the local HTTP server. |
| `Ekiben` | The SwiftUI menu bar app. |

## License

MIT
