# Ekiben

**Your menu bar, packed your way.** Tell your agent what you want to see. It builds the widget.

Ekiben is a Mac menu bar app: click its icon and a small panel shows your own numbers and statuses. No agent? Pick a ready-made widget and fill in a short form.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark.png">
  <img src="docs/panel-light.png" width="372" alt="Ekiben’s menu bar panel: a summary saying Claude Code waits for you, a card with its question and a second session running, a Home group (system rings, solar, homelab), and a strip listing the widgets below.">
</picture>

## Install

Apple silicon · macOS 15 or later.<br>
Download and open the [latest DMG](https://github.com/areguig/ekiben/releases/latest).<br>
Drag Ekiben to Applications, then open it.<br>
Or with Homebrew: `brew install --cask areguig/tap/ekiben`<br>
New versions install from the app: **Update…** in Settings › General, one click and a relaunch.

Installed from the DMG and want Homebrew to manage it? `brew install --cask --adopt areguig/tap/ekiben` takes over the app you have, whatever its version, and leaves it in place. Homebrew then counts it as the current cask version, so `brew upgrade --cask areguig/tap/ekiben` brings later releases; to bring an older copy up to date now, use **Update…** in Settings › General. Only to replace the app bundle with the cask's version on purpose, use `--force` instead of `--adopt` (your widgets and settings stay in `~/.config/ekiben`).<br>
Homebrew 7 asks once to trust the cask when you install it by its full name, as above. With the short name `ekiben`, trust it first: `brew trust --cask areguig/tap/ekiben`.

## What a widget can show

- A value, state, trend or progress bar.
- Rows, tiles and rings.
- Buttons you approve.
- The Claude Code sessions waiting for you, with their question. Click one to go to it.
- Pin a value to the menu bar, choose a size, organize groups and set alert levels.

See [widgets on the website](https://ekiben.hacklee.dev/#widgets).

## Add a widget

The first time, Ekiben opens an empty box to fill: this Mac, your calendar, your reminders and, if you use it, Claude Code, one click each. After that, open the panel with **⌥⌘E**, then **Add Widget**:

- **Template:** pick one and fill in its form: your calendar and reminders, your Claude Code sessions, Claude, Codex or Copilot usage, a stock, a GitHub count, a YouTube channel, Kubernetes, your Mac.
- **Agent:** connect yours in **Agents**, then ask it for a widget.
- **Script:** choose **Custom script** and point it at a script that prints one JSON object:

```sh
#!/bin/sh
printf '%s\n' '{
  "v": 1, "value": 42, "unit": "items",
  "state": "Ready", "status": "ok"
}'
```

Save it as `widget.sh`; enter `/bin/sh /path/to/widget.sh` in the form.

## Privacy and approval

- Scripts and buttons need approval. Changed commands or script files ask again; agents cannot approve.
- Agents read only shared widgets (system widgets by default). Inbox sharing is separate; source text is marked untrusted.
- Widgets and scripts are local files, keys stay in Keychain, and local control connections require a token.

[Website](https://ekiben.hacklee.dev/) · [Reference](docs/REFERENCE.md) · [Roadmap](docs/ROADMAP.md) · [Releasing](docs/RELEASING.md) · [MIT license](LICENSE)
