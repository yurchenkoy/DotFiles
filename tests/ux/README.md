# UX tests for the Hyprland config

Each scenario starts its own **window-less nested Hyprland**, loads the repo's real
`hyprland.lua` into it, opens a few terminal windows, presses the config's own key chords on a
virtual keyboard and asserts on what the compositor reports. Nothing appears on your desktop
and the session you are sitting in is never sent a command.

## Run

```sh
tests/ux/run                    # every scenario in scenarios/, about 2 min
tests/ux/run 04-groups 06-float-toggle
tests/ux/run path/to/draft.sh   # any scenario file
tests/ux/run --list
tests/ux/run --binds            # every chord the config binds, sorted, with file:line
```

It works from any directory. Output per check is `ok` / `FAIL`, then a leak check, then a
summary. Exit status: `0` all ok, `1` a check failed, `2` the rig itself broke, `3` the leak
check failed, `77` skipped (not inside a Wayland session, or Hyprland / foot / grim / jq /
python3 / dbus-run-session is missing).

| Variable | Meaning | Default |
|---|---|---|
| `UX_OUT` | base output dir | a new `mktemp -d` dir, printed at the end |
| `UX_SHOTS` | screenshots, `<scenario>-<step>.png` | `$UX_OUT/shots` |
| `UX_RESULTS` | one Markdown report per scenario | `$UX_OUT/results` |
| `UX_HOME` | the sandbox `HOME` the nested session runs with | `$UX_OUT/home` |
| `UX_REFS` | reference screenshots for `shot_ref` | `tests/ux/refs` (none checked in) |
| `UX_CONFIG` | the `hyprland.lua` to test | `configs/hypr/hyprland.lua`, else `configs/linux/hypr/hyprland.lua` |
| `KEEP=1` | keep `$UX_OUT/logs/<scenario>/` (Hyprland log, events, stub calls); always kept on failure | off |
| `UX_TIMEOUT` | seconds a polled check may take | 3 |
| `RIG_ANIM=1` | leave animations on (screenshots then need care) | off |

A report keeps everything below its `<!-- UX notes … -->` line when the scenario is re-run, so
hand-written observations survive.

Needs: Hyprland, hyprctl, foot, grim, jq, python3 (stdlib only) with libxkbcommon,
dbus-run-session. Optional: ImageMagick (`shot_ref`), tesseract (`ocr_contains`); without them
those checks are skipped with a note.

## How it works

- `run` finds the repo from its own path, generates `colors.lua` from the tracked palette
  (`tokyonight.conf`) into `$UX_OUT/gen`, and runs each scenario through `lib/scenario.sh`.
- `lib/rig.sh` starts Hyprland with `env -i`, a private runtime dir
  (`/run/user/$UID/uxrNNNNN`, short because of the 108-byte socket path limit), the sandbox
  `HOME`, its own D-Bus session and `PATH=lib/stubs:/usr/local/bin:/usr/bin`. The parent
  compositor is used only as a GPU handle: the nested output on it is disabled and a headless
  1280x720 output `RIG-1` is created instead.
- `lib/entry.lua` is the config Hyprland is given. It `dofile`s the real `hyprland.lua` after
  putting the generated colours and the config's own directory on `package.path` (so `require`
  of sibling modules resolves), drops every `hyprland.start` handler (no xremap, waybar, mako,
  wallpaper-init, polkit agent), records every `hl.bind`, then forces the monitors, turns
  animations and XWayland off.
- `lib/vkbd.py` is a virtual keyboard that uploads the same keymap the config sets up and
  sends evdev keycodes, so `capslock+comma` goes through the same path as the real keys
  (Caps Lock is Hyper = MOD3). `lib/events.py` records the event socket.
- `lib/stubs/` shadows programs binds run (`ghostty`, `fuzzel`, `wlogout`, `grim`, `slurp`,
  `swappy`, `wl-copy`, `pkill`, `systemctl`, …). A stub appends its command line to
  `stub-calls.log`; that log is what `expect_stub` asserts on.

## Writing a scenario

A scenario is a bash fragment in `scenarios/NN-name.sh`. It is sourced after the nested
instance is up (one empty workspace, monitor `RIG-1`, config already checked for errors) and
needs no setup or teardown code. Copy `scenarios/04-groups.sh` as a template.

```bash
# shellcheck shell=bash
#: Kind: asserts.            <- "#:" lines become the report's "What it covers"
#: What the scenario is about, in user terms.

win a                        # a foot window, class ux.a, title "a"; waits until it is mapped
win b "Long title"
step "Caps+,: the window becomes a group"      # a heading for the checks below
key capslock+comma                             # press a chord (linux KEY_* names, lower-case)
expect_win "b is grouped" b '(.grouped | length) == 1'
shot 01-grouped                                # screenshot -> $UX_SHOTS/<scenario>-01-grouped.png
```

| Helper | What it does |
|---|---|
| `win NAME [TITLE]` | open a test window and wait for it |
| `key CHORD…` | press chords: `capslock+h`, `capslock+leftmeta+3`, `leftmeta+leftshift+4`; `sleep:200` pauses |
| `fire 'MOD3 + SUPER + 3'` | run a bind's action by chord name (also Lua-function binds), without keys |
| `dsp 'hl.dsp.…'` | dispatch on the nested instance: setup shortcuts |
| `app CLASS TITLE [SH]` | a foot window with any class and title (rules that match real apps); `SH` runs in it, e.g. to change the title later |
| `gtk_app CLASS TITLE DIALOG_TITLE [MS]` | a GTK window that opens a transient child dialog after `MS` ms (`lib/gtk-dialog.py`) |
| `cursor X Y`, `add_monitor NAME`, `close_all` | pointer position, one more headless output, close every window |
| `set_monitor NAME WxH X [BAR]` | resize / place a headless output; `BAR` reserves pixels at the top like a panel |
| `expect DESC CMD JQ [SHOW]` | poll `hyprctl -j CMD` until the jq expression is true (`w("a")` selects window a) |
| `expect_win DESC NAME JQ` | the same on one test window |
| `expect_active NAME`, `expect_ws N` | focus / active workspace, polled |
| `check DESC WANT GOT` | immediate equality; use it for "nothing changed" after a `key` |
| `expect_event DESC REGEX` | an event-socket line was seen since `events_mark` |
| `expect_stub DESC REGEX` | a stubbed program was called with that command line |
| `shot STEP [OUTPUT]` | screenshot; compared with `$UX_REFS/<scenario>-STEP.png` if that exists |
| `shot_ref STEP FILE` | compare with a named reference (`magick compare -metric AE`); `UX_UPDATE_REFS=1` writes it |
| `ocr_contains DESC FILE TEXT [CROP]` | fuzzy "the text is visibly there" check |
| `note LABEL VALUE` | report an observed value without asserting on it |
| `jv CMD JQ`, `wj NAME JQ`, `geom NAME`, `active` | read values: `geom a` gives `x,y WxH` |
| `layout`, `tabs NAME`, `lua EXPR` | all windows on one line; a group's tabs in bar order; a Lua expression evaluated in the nested config (for state `hyprctl` does not report, e.g. `…group.locked`) |
| `nh …`, `nrun …` | raw `hyprctl` on the nested instance / a client inside it |
| `bind_list`, `bind_dups` | the bind table and its duplicate chords |

Rules of thumb:

- Poll, do not sleep. A `key` call returns after the compositor has handled the keys, so state
  it changes synchronously (focus, workspace, floating) can be `check`ed right away; anything
  a client has to answer (a window opening or closing) needs `expect…`.
- Say in the header whether the scenario **asserts** a requirement or **documents** what
  happens today, and `note` the observed values in the second case.
- Assert titles and state through `hyprctl -j`; use screenshots for "is it legible", and look
  at them.
- A new program in a bind gets a stub first (`ln -s _stub lib/stubs/<name>`), unless it is
  harmless inside the nest and you checked.
- Scenario variables share the shell with the rig: do not assign `P`, `T0`, `FAILS`, `CHECKS`,
  `SHOT`, `SCENARIO` or anything starting with `RIG_` / `UX_`.
- The keymap decides the key name. With `us(mac-iso)` the keysym `grave` is on the ISO key
  left of Z: press `capslock+102nd`, not `capslock+grave`.

## Safety model

The shell you start `run` from has the **live** session's `HYPRLAND_INSTANCE_SIGNATURE` and
`WAYLAND_DISPLAY`. The rig therefore never calls `hyprctl` or a client directly:

- `nh` always passes `-i <nested signature>` with the private runtime dir and refuses to run
  if that signature equals the live one or the runtime dir is not the rig's own. `nrun` starts
  clients with `env -i` and the nested socket. `vkbd.py` and `events.py` refuse to run outside
  that environment.
- From inside the nest the live sockets are not reachable: different runtime dir, different
  D-Bus session, different `HOME`.
- Autostart is dropped in `entry.lua`, and the programs it would start are stubs as well.
- Teardown always runs (EXIT/INT/TERM traps in `lib/scenario.sh`, and a second sweep in
  `run`): `hl.dsp.exit()`, then every process whose environment carries this run's
  `RIG_ID=uxrNNNNN` marker is killed **by PID**, then the runtime dir is removed. Nothing is
  ever killed by name.
- The only read of the live session is `hyprctl -j clients | jq length` before and after, for
  the leak check: client count unchanged, no `uxr*` runtime dir of this run left, no process
  with the marker left.

What is still shared with the live system: the process namespace (a bind that runs an
unstubbed `pkill`/`killall`/`systemctl` would act for real, and absolute paths such as
`/usr/bin/foo` bypass the stubs), the system bus, `/tmp`, the GPU.

## Limits

- **No xremap.** It grabs real input devices, so it never runs in the nest. The Mac-style
  rewrites (`Super+C` to `Ctrl+C`, Cmd+click) are not tested; binds are tested as Hyprland sees
  them.
- **No real apps.** Windows are `foot` terminals with a chosen class and title, plus one GTK
  helper for transient dialogs. Rules that depend on how Brave, pavucontrol and friends behave
  need a look on the real desktop.
- **No pointer input.** `cursor X Y` places the pointer (and, unlike a real mouse with
  `follow_mouse = 0`, also focuses the window under it: re-focus by dispatch afterwards).
  Clicks, drags and scrolling are not available.
- **OCR is fuzzy.** Small text needs a 5x upscale and still gets letters wrong.
- No XWayland clients, no real monitor modes (headless, 1280x720 unless `set_monitor`), no lock screen,
  suspend, idle or greeter, no animation feel or performance.
- Screenshots are pixel-identical between runs on one machine (animations are off), but depend
  on fonts and GPU, so reference images are not checked in.
- One Hyprland is started per scenario (about 0.4 s). Runs can overlap: every instance has its
  own runtime dir and marker.
