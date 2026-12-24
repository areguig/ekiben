# Ekiben reference

Usage, widget files, script output and local integrations. For installation, see the [README](../README.md); for release builds, see [Releasing](RELEASING.md).

Ekiben’s menu bar panel and its window show the same widgets. The window contains Widgets, Inbox, Add Widget, General, Keys and Agents. Widgets keep their order and can be grouped, collapsed, pinned or given a size.

## You stay in charge

- A script or button command runs only after you approve it, and again after any change to it or to a file it runs. Agents can't approve.
- Agents read only the widgets you mark as readable (this Mac's system widgets by default). Inbox reading is a separate switch in **Agents**. Widget and inbox text reaches agents marked as untrusted data.
- API keys stay in your Keychain. A widget names a key; it never contains it.
- Control requests to the local server require a token; it listens on `127.0.0.1` only. Web sources can reach this Mac and your tailnet only; public APIs go through scripts you approve. The one exception is the built-in Weather widget, which sends its city, typed by you or set by your agent, to Open-Meteo.com.
- Widgets, scripts and pushed state are plain files in `~/.config/ekiben`.

## First steps

1. Open Ekiben. Click its menu bar icon or press **⌥⌘E** to show the panel.
2. The panel starts as an empty box. Tap a place (This Mac, Calendar, Weather, and Claude Code where it is installed, else Reminders) and its widget appears there. **Hide the Empty Places** ends this; **All Widgets…** opens the library, where a template that runs a script waits for your **Approve**.
3. Right-click a widget, or use its **…** menu, to edit, pin, pause, refresh or see its details.
4. For any other widget, ask your agent at the bottom of the box. Ekiben asks Claude Code itself; with another agent connected, ask it in its own window. With none, **Connect an Agent** lists the ones it supports, those on this Mac first (see below).

## Everyday use

The menu bar icon is three tiles, one over two, when nothing needs you. They are packed the other way while a job runs. One tile becomes a small dot for a new report, an orange ball when something needs you, or a red tile out of place when something failed. Point at it to read what. It moves for a moment when that changes, then stays still; turn the movement off in **General**. It never moves with Reduce Motion or Low Power Mode on.

The panel has **⌘N** to add a widget, **⌘R** to refresh all, **⌘Z** to undo the last widget edit, **⌘,** for settings, and **Esc** to close. Change or turn off the shortcut in **General**. If the menu bar icon is hidden (behind the notch, for example), the shortcut still works, and opening Ekiben again from Spotlight shows the panel.

Turn on notifications in **General**; macOS asks for permission then. Allowed warning/error transitions, approval or execution problems, finished jobs (`busy` → `ok`, or progress reaching 1) and new inbox reports can notify; nothing is sent for what was already true at launch. A widget can opt out in its editor. Source warnings require `alerts=all`; source errors require `all` or `errors`. Completion notices require `all`. Approval, script changes, failed execution/timeouts and rejected output bypass that level; pause, global permission and the per-widget notification switch still apply.

Links open places and refresh widgets, for example from Shortcuts: `ekiben://open`, `ekiben://widgets`, `ekiben://inbox`, `ekiben://add`, `ekiben://settings`, `ekiben://edit/<id>`, `ekiben://details/<id>` and `ekiben://refresh/<id>`. Links never press a widget's buttons.

## Display and attention

- **Automatic size** uses half a row when the content fits: at most three rows and two rings, no tiles, subtitle or progress, and no row text that would be cut off. Small shows a value/state and one line; other content is in Details. Wide always takes the row. Approval and execution problems keep enough space to be readable; actionable source errors widen too.
- **Groups** can be collapsed, and the panel can hide selected groups. Its summary counts hidden groups separately.
- **Summary:** one or two widgets that need you are named in one line. From three on, each gets a line with its reason, errors first, then in widget order; click one to go to its widget. The widgets keep their order.
- **Pins** show one value, without rotation. `pinShows` selects a reported label or `Main value`. Automatic prefers the script’s `pin`, then the worst error/warning among gauges, rows and tiles, then the main value and unit, then state. Ties keep report order. If a selected label disappears, it falls back to Automatic. Pin text is limited to 24 characters; labels shorten before the chosen value. Repeated labels select the first match: main value, gauges, rows, tiles.
- **Alert levels** (`all`, `errors`, `never`) filter source-reported attention. Quieted warning/error widgets count as `quiet`, not `fine`; their own colours and words remain, and pins use neutral marks. Approval, script changes and execution/output failures remain actionable. The existing pause and notification opt-out rules still apply.
- **Failures and freshness:** the last successful data stays visible with its real age after a failed run. Freshness advances on every successful sample, even if the value is unchanged. Sampling pauses during sleep and recovers on wake and after the network returns. Command concurrency, duration and captured output are bounded.
- **Updates:** once a day Ekiben checks GitHub for a newer release and says so in General. It sends no identifiers and downloads nothing on its own. Update… opens Sparkle's window with the release notes; installing needs another click, and Sparkle installs only an update signed with Ekiben's release key. It can send one notification per new version when global notifications are enabled. Disable the check or use Check Now in General. When a newer version is installed over the running one (`brew upgrade`, a copy over the app), the panel says **Ekiben X.Y.Z is installed · Restart** instead; Restart quits and opens the installed app, with nothing to download.

## Connect an agent

Setup supports Claude Code, Codex, Copilot CLI, omp and opencode. Open Ekiben's window (**… → Open Ekiben** in the panel), go to **Agents**, pick your agent and click **Preview Setup…**. You see the exact file and entry that change; **Connect** adds only Ekiben's entry and keeps a backup. Agents talk to Ekiben through the bundled `ekiben-cli mcp` bridge, so no token is written into their settings. Connect works only from an Ekiben in Applications (`/Applications` or `~/Applications`), so agents never point at a copy that gets deleted. When an agent's Ekiben entry runs another copy's `ekiben-cli`, or one that's gone, its row says so and **Repair** changes only that command, keeping its arguments, environment and on/off state; a file where that can't be done without touching other bytes gets the exact change to make by hand.

For any other agent on this Mac, **Copy Prompt** gives one line that points it to Ekiben's local guide (`~/.config/ekiben/guide.md`, also served at `http://127.0.0.1:7650/guide.md`).

Then ask: *"Add a widget with the open issues of owner/repo"*, *"Show my build's progress in Ekiben"*, *"Why is my disk so full?"*.

Ekiben can also start an agent itself: the "Describe a widget" box at the top of Add Widget, and **Ask Agent to Fix** on a broken widget. That agent is Claude Code by default, or a custom command set in **Agents**. It uses Ekiben's tools and can write scripts; those scripts still need your approval.

The server listens on `127.0.0.1:7650` only (`EKIBEN_PORT` changes the port). If another app holds the port, Ekiben says so in Settings and keeps trying, so it comes up as soon as the port frees. MCP, pushed state and inbox submissions require the token in `~/.config/ekiben/token`; `/health` and `/guide.md` are readable without it, on loopback only. The MCP reference is in the guide: the `guide` tool with `{"topic":"reference"}`.

## Inbox

Report from a script or cron job; the app must be running. Clicking a notification opens its report:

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
  "source": { "type": "command", "command": ["/bin/sh", "~/.config/ekiben/scripts/gpu-temp.sh"] }
}
```

| Source | What it does |
|---|---|
| `command` | Runs a program (argv, no shell). It prints one schema v1 object. Needs your approval. |
| `http` | GETs a URL on this Mac or your tailnet. It returns schema v1, or any JSON mapped with `"map": {"value": "$.queue.length"}`. |
| `push` | Nothing is polled. Agents call `set_state`, scripts `POST /state/<id>`. |
| `system` | Set `metric` to `cpu`, `memory`, `disk`, `thermal` or `overview` (rings). `overview` reports an error when memory or disk is at least 90 % full; a busy CPU is at most a warning, from 90 %. |
| `openai` | An OpenAI-compatible model server: stopped, starting, ready or generating, plus speed and context when the server reports them (MTPLX, llama.cpp). |
| `calendar` | Built in, read with EventKit after macOS asks once. `"show": "events"` (the default) shows what's on now, how many events are left today, and the next ones today and tomorrow. `"show": "reminders"` shows reminders due today, overdue ones first with a warning. `"calendars": ["Work"]` limits it to calendars or lists by name. Never shared with agents unless you turn that on. |
| `claude` | Built in. Lists this Mac's Claude Code sessions with `claude agents --json`: those waiting for you first, longest wait on top, then what is running, just finished or idle. A session also counts as running while a background script it started is. Click a session to go to it: its own tab in Herdr, the app it runs in elsewhere, or a new terminal window for a background session with no window. Ekiben never answers for you. When Claude ends its turn with a question, or opens a question menu, the session counts as waiting and the card shows the question. For that Ekiben reads the end of the session's conversation file on this Mac; the question stays in memory and is never saved or sent. A question without a question mark isn't noticed, and one left for over a day is no longer shown, unless its menu is still open. A hook or a finished script that wakes Claude up doesn't answer it: only you do. Other wait times count from when Ekiben first sees them ("5+ min" when it was already waiting). A background session that was blocked before Ekiben looked and is over a day old is only counted. Never shared with agents unless you turn that on. |
| `weather` | Built in. `"city": "Paris"` (or `"Paris, Texas"` when several cities share the name) shows the temperature and when rain or snow starts or stops in the next 12 hours, in your Mac's units. The city goes to [Open-Meteo.com](https://open-meteo.com/), which needs no account; its answer is reused for 5 minutes. An agent can set the city, but reads neither it nor the weather unless you share the widget. |

Required fields: `id` (1–40 lowercase letters, digits or hyphens, starting with a letter or digit), `title` (1–40 characters) and `source`. `source.command` is an argv array: name the program first; shell syntax is not interpreted. For shell scripts, invoke `/bin/sh` explicitly or make the script executable. `source.timeout` is 0.5–60 seconds (default 10). HTTP maps support schema-v1 text/number fields, not nested arrays.

Optional fields:

| Field | What it does |
|---|---|
| `agents` | Whether agents can read the widget: only `system` sources by default. User-only through MCP. |
| `icon`, `accent` | An SF Symbol, and one of `blue`, `green`, `orange`, `purple`, `pink`, `teal`, `gray`. |
| `every` | Seconds between samples, 2 to 86400 (default 10). |
| `group`, `order` | The group (1–30 characters), and its place (lower first). `preset` records which template/preset made it. |
| `size` | `auto` (default), `small` or `wide`. |
| `pinned`, `pinShows` | Pin it to the menu bar; `pinShows` is a reported label (1–40 characters) or `"Main value"`, left out for Automatic. |
| `alerts` | `all` (default), `errors` or `never`. Set in the editor; agents can't change it. |
| `showWarnings` | Show shortening notes in Details (off by default). Copied reports and MCP replies always retain them. |
| `paused`, `notify`, `staleAfter` | Stop automatic sampling; opt out of notifications with `false`; mark data stale after these seconds. |
| `credentials` | Environment variable → name of a key saved in **Keys**. |
| `actions` | Buttons: `[{"id": "restart", "label": "Restart", "command": [...], "when": ["ok"]}]`. `when` lists the statuses in which the button shows. |

The `agents` field controls whether agents can read a widget: by default only `system` widgets are readable. Agents cannot set or change `agents` or `alerts` through MCP; updates preserve the owner’s stored settings. Manual refresh still works while paused. Polled widgets become stale after three refresh intervals or 30 seconds, whichever is longer; push widgets show the age of the last push and become stale only when `staleAfter` is set.

Undo restores widget files and scripts changed by the last operation, as long as nothing changed them since. It never reverses commands, remote effects or approvals.

## Widget output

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

`status` is one of `ok`, `warn`, `error`, `busy`, `muted`, and the top-level one decides what Ekiben does:

- `ok`: fine. `busy`: working, nothing to do. `muted`: off on purpose.
- `warn`: worth a look. The card keeps its size and can join the panel summary.
- `error`: blocked or broken, you need to act.

A nearly full quota (90 % used, requests still succeed) is `warn`; an exhausted one (requests blocked) is `error`. In the panel, an actionable error takes the full row and is listed in the summary ahead of warnings. An error isn't actionable while the widget is paused or when its alert level (`alerts`) is `never`; with `errors`, warnings stop asking for attention but errors still do (see alert levels).

`title`, `subtitle` and `icon` can also change what the widget shows. At most 12 rows, 4 tiles and 4 gauges; `progress` and gauge values go from 0 to 1. Text that's too long is shortened with "…" and lists that are too long keep their first items (spark keeps its newest 120), so a long title never blanks a widget. Blank text (empty or only spaces) in a top-level field counts as not sent. Only the shortened text is kept in stored output. Details shows shortening notes only when `showWarnings` is true; copied reports and MCP replies always include them. `get_widget` keeps reporting the note until fresh output replaces it. Wrong types, a missing `v`, or an unknown status or field are errors. The guide's reference (`guide` with `{"topic":"reference"}`) lists every limit.


### Output fields and limits

| Field | Type and limit |
| --- | --- |
| `v` | Required; `1`. |
| `status` | `ok`, `warn`, `error`, `busy` or `muted`. |
| `state`, `title`, `icon`, `progressLabel` | Text, at most 60 characters each. `icon` is an SF Symbol name. |
| `subtitle` | Text, at most 120 characters. |
| `value` | A number or text; stored text is limited to 24 characters. |
| `unit` | Text, at most 16 characters. Percent units join without a space: `63% used`. |
| `pin` | Text, at most 24 characters. Used first by Automatic pin selection. |
| `spark` | Up to 120 points, oldest first: numbers, or `{"t", "v"}` objects where `t` is Unix seconds. Longer lists keep the newest 120. |
| `progress` | A number from 0 to 1. |
| `rows` | Up to 12 `{label, value, status?}` objects; label 40 characters, value 60. |
| `tiles` | Up to 4 `{label, value, status?}` objects; label 40 characters, value 60. |
| `gauges` | Up to 4 `{label, value, status?}` objects; label 20 characters, numeric value from 0 to 1. |

Give `spark` times when they matter: `"spark": [{"t": 1796500000, "v": 18.9}, {"t": 1796503600, "v": 19.4}]`. Hovering a point then shows its local time (with the date when it isn't today), and points are spaced by time, so gaps show. Times must not go back, and a list is either all numbers or all points.

Rows and tiles accept text or numeric values; `status` uses the same five words everywhere. Overlong rows, tiles and gauge lists keep their first items. Overlong text ends in `…`. Wrong structure, wrong types, missing `v`, unknown statuses and unknown fields are errors rather than shortening warnings.

Push from another local program (the widget must already use the `push` source):

```sh
{ printf 'Authorization: Bearer '; cat ~/.config/ekiben/token; printf '\n'; } |
  curl --header @- --header 'Content-Type: application/json' \
       --data '{"v":1,"state":"Deploying","progress":0.4}' http://127.0.0.1:7650/state/deploy
```

## Templates

Stock quote, GitHub count, YouTube channel, Kubernetes health and the AI usage templates (Claude, Codex, Copilot) are editable templates. They live in `~/.config/ekiben/templates/<id>/`: a `template.json` that declares the form (fields, choices, key references, refresh interval) and a `run.js` script run by macOS (`osascript -l JavaScript`). macOS supplies that runner; individual templates may also need a provider CLI such as `gh` or `kubectl`. Edit them or add your own folder in the same format; they appear in the library. App updates never overwrite a template you changed: a newer version is kept aside and the library says so.

The AI usage templates show the window you choose as a percentage, every window as a ring, and when it resets. The fullest window sets the colour. When no reading exists they say **Unavailable** or **Sign in again**, with what to do, and never show 0%. Claude usage reads the limits Claude Code passes to your status line command, captured to a file. Codex usage reads the limits Codex writes to its session logs in `~/.codex/sessions`; neither reads a token or sends anything. Copilot usage asks GitHub with your `gh` login, through the allowance endpoint Copilot's editors use, which GitHub does not document.

## Develop

Tests build with Swift 6.2 (Xcode 26) or newer. Building the app with `scripts/build-app.sh` needs Swift 6.4 (Xcode 27) or newer, so the bundled templates are found after install.

```sh
git clone https://github.com/areguig/ekiben && cd ekiben
scripts/build-app.sh            # builds ~/Applications/Ekiben.app
open ~/Applications/Ekiben.app
swift test                      # core, MCP and app logic tests
scripts/e2e.sh                  # runs the real app on a throwaway folder, drives it over MCP and HTTP, saves UI snapshots
```

Coverage and mutation testing:

```sh
swift test --enable-code-coverage && scripts/coverage.py    # line coverage per module against scripts/coverage-floors.json
python3 -m unittest discover -s scripts                      # the coverage gate's own tests
muter --files-to-mutate Sources/EkibenCore/Runner.swift      # mutation testing (Muter, configured in muter.conf.yml)
```

CI fails when a module's coverage drops below its floor. When a change raises coverage, record the new floors in the same change; floors never go down. They hold CI's numbers, which its coverage step prints: another Mac or Xcode counts lines a little differently, so `scripts/coverage.py --raise` run locally can set a floor CI doesn't reach. `scripts/coverage.py --files` lists each file's coverage, to find what to test next. Before handing over a change, run Muter on the files it touched: every surviving mutant gets a test, or a note in the PR on why it changes nothing observable.

The view snapshot tests draw the panel, the window pages and a widget's panes in light and dark. Their reference images in `Tests/EkibenTests/__Snapshots__` are CI's pictures, and they are compared only on CI, where they must match pixel for pixel: another macOS build draws text a pixel apart. The release workflow runs on another runner image, so it sets `EKIBEN_SKIP_SNAPSHOT_COMPARISON=1` and only draws them. After a visual change, take the new images from the failed run's `snapshots` artifact:

```sh
gh run download <run-id> -n snapshots -D /tmp/snapshots
cp /tmp/snapshots/views/ViewSnapshots/*.png Tests/EkibenTests/__Snapshots__/ViewSnapshots/
```

`Ekiben --home <folder> --port <n> --snapshot <folder>` runs on another data folder and port, saves PNGs of the UI (panel, every page of the window, editor and details), then quits. Add `--no-menu-bar` for isolated tests: no menu bar items and no global shortcut. Debug builds and instances with a custom data folder are labelled in the menu bar and panel. `Ekiben --version` and `ekiben-cli --version` print the installed version and build, `--help` lists the options, and an unknown option prints the usage and exits with status 64; none of them starts the app.

| Module | Role |
|---|---|
| `EkibenCore` | Widget and output formats, validation, stores, approvals, Keychain references, templates, the inbox, the polling engine, the update check. No UI. |
| `EkibenMCP` | The MCP tools and the local HTTP server. |
| `EkibenCLI` | `ekiben-cli`: inbox reports from scripts and the stdio bridge for agents. |
| `Ekiben` | The SwiftUI menu bar app. |

## Name and license

*Ekiben* (駅弁) is the bento sold at Japanese train stations. The app uses SwiftUI, system colours and SF Symbols. Licensed under [MIT](../LICENSE).
