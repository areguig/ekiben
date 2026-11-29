# Smooth-scroll measurement tools

Build the driver once: `swiftc -O drive/main.swift -o drive/drive` (needs Accessibility for the terminal).
Prepare data: `cp -R ~/.config/ekiben /tmp/ek-perf-home` (approvals.json included), then
`cp ticker.json /tmp/ek-perf-home/widgets/` for the per-update test. Binaries: copy `.build/release/Ekiben` and
`.build/release/Ekiben_EkibenCore.bundle` into one folder per build to compare.

- `cheap.sh <binary> <label> [runs]` (MODES=wip): main-thread busy ms from `sample` over 10 s of scripted scrolling,
  Widgets window (w), with the inspector open (i), panel (p). No Instruments.
- `idle.sh <binary> <label>`: CPU over 60 s idle with the window open and with the panel open, then main-thread busy ms
  while the ticker widget gets 5 pushes/s for 20 s.
- `hitch-final.sh <binary> <label>`: one Animation Hitches recording of the window scroll, read, then deleted together
  with `$TMPDIR/instruments*.ktrace`. Refuses under 30 GB free or while another xctrace runs. Run one at a time.
- `frames.py`, `children.py`: what a `sample` file's main thread spent its time in.

Never use `xctrace --launch` for Ekiben: it starts the installed app's binary. Attach to the pid.
