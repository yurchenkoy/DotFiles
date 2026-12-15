# Desktop notes (Linux, Hyprland)

The package lists are `packages/arch.txt` (official repos) and `packages/aur.txt` (AUR);
`./setup.sh` installs from them.

Non-obvious things that cost time to work out. Each one is a decision you can accidentally undo.

**Hyprland's config is Lua.** 0.56 demoted hyprlang `.conf` to legacy; 0.57 drops it.

- The palette is a Lua module (`require("colors")`), emitted by `theme-apply`. hyprlock is a
  separate binary and still parses its own `.conf`.
- Check edits with `Hyprland --verify-config -c ~/.config/hypr/hyprland.lua` — no compositor needed.
- The format is picked at startup: switching needs a full logout/login, not `hyprctl reload`.
- `movetoworkspacesilent` is `hl.dsp.window.move({ workspace = n, follow = false })`. `silent` is
  not a valid key, and unknown keys inside a dispatcher's table are dropped *without error*, so a
  port that writes `silent = true` quietly follows the window. The same trap: `action = "set"`
  means *toggle* for `float`, `pin` and `group.lock` (they take `enable` / `disable` / `toggle`).
- Scripted dispatches need the new form: `hyprctl dispatch 'hl.dsp.focus({ workspace = 3 })'`.
  `hl.dsp.exec_raw` is not a legacy escape hatch despite upstream suggestions — it execs a binary.
- **`MOD3` must be uppercase.** The Lua key parser rejects `Mod3`, silently binding nothing.
- **`group_aware = true` on `hl.dsp.window.move` merges** a window into a group rather than
  swapping the two. This is the legacy `movewindoworgroup`; established by A/B test.
- **Fullscreen "accordion" needs two options.** `binds.movefocus_cycles_fullscreen` only makes
  `Caps+h/l` pick the next window of the workspace instead of a neighbour; the window you land on
  is fullscreen only with `misc.on_focus_under_fullscreen = 1`. With the default (2) the first
  press drops fullscreen.
- **Floating, in `actions.lua`** (each of these was found by test, not by reading the wiki):
  - Un-floating re-tiles under the *mouse pointer* unless another tiled window has focus at that
    moment, so the code focuses an anchor window, tiles, and focuses back.
  - `hl.dsp.layout("preselect l|r|u|d")` chooses only before/after: without
    `dwindle.preserve_split` the tile's shape decides left/right versus top/bottom.
  - `hl.dsp.window.alter_zorder` simulates a mouse move and hands focus to whatever is under the
    pointer. Floating a window already raises it; do not add the dispatcher back.
  - The `window.move_to_workspace` event fires before the window has its new monitor and
    position; work that needs them is deferred with a 1 ms `hl.timer`.
  - A tag set by a *rule* on a later title change does not re-run the rules that match on that
    tag; a tag set by the *dispatcher* does. Hence the late-title PiP handler sets `+pip` itself.
  - The groupbar's "active" colours mean "the tab with keyboard focus". A group you are not in
    shows every tab as inactive; no option marks its current tab.
- `hyprctl binds -j` reports a Lua bind's action as `dispatcher="HL.Dispatcher(<name>)"` (or
  `"function: 0x…"` for a Lua function, a different address on every start) with an opaque `arg`
  id, so bind *actions* cannot be diffed textually. Trigger fields (modmask/key/flags) and the
  `description` still can.

**Waybar is `waybar-git` (AUR), not `extra/waybar`.** Waybar 0.15.0 sent the legacy dispatch
string for workspace click and scroll, which Hyprland's Lua config manager rejects; the fix landed
upstream in `IPC::dispatch`. This desktop moved to `waybar-git` for it and `packages/aur.txt`
keeps it there. Arch's `extra/waybar` has since reached 0.16.0 (checked 2026-12-07), so going
back to the packaged build is possible; it has not been tried here.

⚠ Verify by *release*, never by grepping the source: the call sites in `workspace.cpp` still read
as legacy even in a fixed tree, because the translation happens below them in `backend.cpp`. That
mistake has already been made once.


**`hyprland-guiutils`** provides Hyprland's optional Qt dialogs (config-error popup, update
screens). It is in `packages/arch.txt`; without it Hyprland nags at startup.

**Polkit agent.** GUI privilege prompts need an authentication agent running in the session.
`autostart.lua` walks a candidate list instead of one hardcoded path and starts the first that
exists; `hyprpolkitagent` (in `packages/arch.txt`) is the one used on Arch. With none installed
the autostart fails silently and the prompts never appear.

**Distro-dependent paths, resolved at runtime rather than hardcoded:** `zsh-autosuggestions` sits
in `/usr/share/zsh/plugins/zsh-autosuggestions/` on Arch and `/usr/share/zsh-autosuggestions/` on
some other distros (`configs/zsh/os-linux.zsh` tries both, and `common.zsh` guards the `source` —
unguarded it errors on every shell start); `xremap` is `/usr/bin/xremap` from the AUR package on
Arch, with a hand-placed `/usr/local/bin/xremap` as the fallback `autostart.lua` also accepts.

**fuzzel** is the launcher (`Super+Space`) and the dmenu front-end for wrapper scripts.

- `fuzzel --dmenu </dev/null` is a config check. It always exits 1 on empty input, so look for an
  `err:` line on stderr naming the bad key, not at the exit code.
- Colours are `rrggbbaa` with **no** `#`; fonts use fontconfig `family:size=N`. mako below wants
  the opposite of both.
- `width` is in characters, `lines` in lines, not pixels.
- `namespace` is set explicitly so the blur `hl.layer_rule` matches. Keep the two in sync.
- **It is layer-shell only**, so `hyprctl activewindow` never reports it and **xremap cannot match
  it**. xremap still rewrites keys typed into it, using the rules of the window focused before it
  opened. Its `[key-bindings]` section binds every form a Mac chord can arrive in: the GUI rewrite
  (e.g. `Shift+Home` for Cmd+Backspace), the terminal rewrite (`Control+u`), and the raw chord.
  XKB names there: `Mod4`=Super, `Mod1`=Alt; `Super` and `Mod3` are rejected.

**xremap** gives Mac keybindings (`configs/xremap/config.yml`); the config's header lists the blocks.

- `--watch=config` did not reliably pick up edits, so restart xremap after changing the config. The
  running instance's errors aren't visible. To check a change, load it into a second instance
  pointed at a device that doesn't exist:
  `xremap --device /nonexistent ~/.config/xremap/config.yml`. `Unknown key` means a bad name;
  `No device was selected!` means the config parsed.
- The first matching keymap entry wins, so app-specific blocks (e.g. Brave) sit above the generic
  Super→Ctrl block.
- Started with `--mouse` so Cmd+click can become Ctrl+click. xremap then grabs the mouse and
  re-emits its events. If pointer or scroll behaviour ever looks off, drop `--mouse` in
  `autostart.lua` and the two `BTN_LEFT` lines in the config first.
- Cmd+Backspace can't see a selection, so with text selected it doesn't delete just the selection
  as on macOS.

**mako** handles notifications: one INI plus a generated colour fragment.

- Per-source styling is the point: `notify-send -a <name>` matches an `[app-name=<name>]` block.
  Criteria match top to bottom and the **last** match wins per option.
- No notification-centre UI. `makoctl history`/`restore` is a buffer that only drains one at a
  time, so the waybar badge counts `makoctl list` instead.
- `makoctl list`/`history` need `-j` for JSON, and return a plain array.

## Waybar: clicks and modules

**Clicks on volume, Bluetooth, network.** Left click runs a fuzzel menu (`scripts/fz-audio`,
`fz-bluetooth`, `fz-wifi`, linked into `~/.local/bin`); right click runs
`waybar/scripts/popup-toggle.sh`, which opens the GTK app or closes it if it is already open.

- The menus pass `--keyboard-focus=on-demand`, so a click on any window dismisses them. The
  launcher keeps fuzzel's default exclusive focus, and so does the Wi-Fi password prompt: a stray
  click must not drop a half-typed password.
- A click on the bar is not a focus change, so the left clicks go through
  `waybar/scripts/menu-toggle.sh NAME CMD`: the same icon again closes the open menu, another
  of the three icons closes it and opens its own. The open menu is recorded as `NAME PGID` in
  `$XDG_RUNTIME_DIR/waybar-menu`; each menu runs in its own process group (`setsid`), so its
  fuzzel is found there. The password prompt is never closed this way. A click on the empty
  desktop still does not close a menu: Hyprland reports no event for it.
- Rows are chosen by index (`fuzzel --index`), never by parsing the row text back, so odd SSIDs
  and device names are safe. Devices come first and the actions (rescan, radio/adapter off,
  pair) last, so Enter on the preselected row never switches anything off.
- `fz-wifi` tries a saved profile or an open network first and asks for a password only when
  NetworkManager says one is needed. `nmcli device wifi connect` accepts the password as an
  argument only, so it is visible in the process list to your own processes for the seconds the
  call runs; it is never written to a file by the script. A failed attempt's half-made profile is
  deleted (only profiles created during that run). Enterprise (802.1X) networks are handed to
  nm-connection-editor.
- `fz-bluetooth` only handles paired devices; pairing needs a passkey agent, so that row opens
  blueman. `fz-audio` only picks the default device; volume is on scroll, per-app volume in
  pavucontrol.
- The GTK apps are placed by the `bar-popup` rules in `hypr/rules.lua` (tag by class, one rule
  on the tag: float, 720x520, top-right under the bar, pinned). nm-connection-editor is matched
  with its English title `Network Connections` so its edit dialogs are left alone; under another
  UI language that title, and the one in Waybar's `on-click-right`, need changing.

**Modules.**

- `group/media` (now playing) is `scripts/media.sh` twice: `custom/media`, a play icon, and
  `custom/media-title`, which slides out on hover. Both are shown only while some player is
  Playing; paused, stopped or no player hides them. It asks `playerctl -a metadata` every 2 s.
  Not Waybar's built-in `mpris` module: it kept the last title and a playing icon after a
  browser tab with a video was closed (Brave then reports Stopped with no title).
  `playerctl --follow` is no way out either: it prints nothing when the metadata goes empty.
- `group/hardware` is a drawer: `cpu` is always shown, `memory` and `custom/gpu` slide out to
  its left on hover, so nothing to the right of it moves.
- `custom/updates` counts `checkupdates` (pacman-contrib; syncs a private database copy, never
  the system one) plus `paru -Qua`, hourly. Hidden when there is nothing to update or
  `checkupdates` is missing; when the check fails it keeps the last count, dimmed. Click runs
  `paru` in a terminal.
- `custom/weather` asks wttr.in every 30 minutes and caches the answer in
  `~/.cache/waybar-weather.json`; offline it shows the cache for up to three hours (dimmed), then
  hides. Put a city on the first line of `~/.config/waybar/weather-location` (untracked);
  without that file wttr.in guesses the place from the public IP address, which is wrong behind
  a VPN. Either way the request reveals that IP address to wttr.in, as any web request does.
- Signals in use (`pkill -RTMIN+N waybar`): 7 language, 8 notifications, 10 updates, 11 Bluetooth.
- Glyphs in the new module definitions and scripts are written as `\uXXXX` escapes, so a tool
  that strips private-use characters cannot silently empty a module.

**Layer blur.** `hypr/layers.lua` has one blur rule per layer-shell namespace: `fuzzel`,
`notifications` (mako) and `waybar`. `ignore_alpha = 0.5` keeps the blur off fully transparent
pixels (rounded corners, mako's margins) and must stay below the alpha of the surface's own
background, or the blur turns off. At the current alphas (0.92 to 0.95) the blur is barely
visible; it starts to show if a background is made more transparent.

## Desktop tools

Scripts in `scripts/`, linked into `~/.local/bin` by the manifest; binds are the "Desktop tools"
block at the end of `configs/hypr/binds.lua`. Each script says what is missing in a notification
when a program it needs is not installed. `tests/run tools` exercises them with stubs.

**Lock is manual only.** `Caps+Esc`, `Super+Shift+Q` (Cmd+Shift+Q), wlogout's Lock, and wlogout's Sleep. No hypridle, no timers.

- `configs/hypr/hyprlock.conf` takes its colours from the generated `hyprlock-colors.conf`
  (`source =`). If that file is missing, hyprlock reports a config error and does not lock: run
  `theme-apply`.
- Arch's PAM locks the account for 10 minutes after 3 wrong passwords (`pam_faillock`). The lock
  screen shows the active keyboard layout for that reason, and an empty Enter does not count.
- `lock-suspend` (the Sleep button) starts hyprlock, polls `hyprctl locked` for up to 5 s, and
  suspends only after it reads `true`. If the lock never comes up it does **not** suspend and
  leaves a critical notification. A bare `systemctl suspend` in a terminal still sleeps without
  locking; covering every route would need hypridle (with no timeout listeners), which is not
  installed by decision.
- If the lock screen comes up black or slow on Nvidia, set `general { screencopy_mode = 1 }` in
  `hyprlock.conf`, or delete the `path = screenshot` line for a plain background.
- The `idle_inhibit = "fullscreen"` rule in `rules.lua` does nothing without an idle daemon. It
  is there so that adding one later does not blank a fullscreen video.

**Clipboard history** (`Caps+'`, `clip-menu`). Two `wl-paste --watch cliphist store` watchers
start with the session (`autostart.lua`).

- The database lives in RAM: `env.lua` points `CLIPHIST_DB_PATH` at the runtime directory, which
  is emptied at logout, and caps it at 100 entries. History does not survive a reboot; remove that
  one line to keep it on disk in `~/.cache/cliphist/db` (in clear text, on an unencrypted disk).
- Selecting an entry copies it; paste it yourself. `Shift+Delete` removes the highlighted entry,
  `Ctrl+Shift+Delete` clears everything after a No/Yes question.
- Password managers: a copy that carries the `x-kde-passwordManagerHint` type is never stored
  (wl-paste flags it, cliphist skips it). `fz-pass` sets it. Whether the Proton Pass app and
  browser extension set it is unknown: copy a password there, then run
  `wl-paste --list-types | grep -x x-kde-passwordManagerHint`. No output means that password is
  in the history (in RAM) until removed.

**Colour picker** (`Caps+Shift+P`): `hyprpicker -a -n -l`, lowercase hex to the clipboard.

**OCR** (`Super+Shift+2`, `ocr-region`): drag a rectangle, the text lands on the clipboard.
English only; for more, install `tesseract-data-nor` / `-rus` and set `LANGS=eng+nor+rus` in the
script. Expect to proof-read hashes and identifiers (`0`/`O`, `1`/`l`).

**Screen recording** (`Super+Shift+5`, `screenrec`): the focused monitor, H.264, 60 fps, no audio,
into `~/Videos/Recordings/`.

- First press shows "Recording starts" for a second, then the recorder runs (the notification is
  gone before the first frame). A second press stops and reports the file; a second press during
  that first second cancels. While recording, the bar shows a red `REC` pill; clicking it stops.
- `gpu-screen-recorder`, not `wf-recorder`: wf-recorder has no GPU capture path on Nvidia. Its
  helper `gsr-kms-server` is allowed to read the screen without a prompt (a file capability the
  Arch package sets at install).
- State is `$XDG_RUNTIME_DIR/screenrec/` (a lock held while recording, and the pid to signal).

**Scratchpad** (`Caps+S` show/hide, `Caps+Shift+S` send the focused window): Hyprland's native
special workspace `special:scratch`, no pyprland. A window leaves it through the usual
`Caps+Super+1…9`. It is a workspace, so windows tile in it; it stays on top when you switch workspace, until
`Caps+S` hides it.

**Emoji** (`Super+Ctrl+Space`, `fz-emoji`): the list is `scripts/emoji.txt` (Unicode 18.0, no
skin-tone variants; its header has the regeneration command). The emoji is typed into the focused
window with `wtype`, so the clipboard is untouched. Without `noto-fonts-emoji` the glyphs are boxes.

**Game mode** (`Caps+G`, `gamemode.lua`): saves the current values, then turns off animations,
blur, shadows and inactive dimming, and sets gaps to 0 and the border to 1 px; the second press
puts the saved values back. A config reload also restores and resets the toggle. `hyprctl keyword`
no longer exists in 0.57, so this is a Lua function, not a script.

**Keybind cheat-sheet** (`Caps+C`, `fz-keys`): a fuzzel list of every Hyprland bind, read
from the running compositor with `hyprctl binds -j`. Type to search; Return and Esc both just
close it.

- The text of a row is the bind's own description: `hl.bind(keys, action, { desc = "…" })`
  becomes `description` in `hyprctl binds -j`. A new bind needs a `desc`, or it is listed with
  its dispatcher name in brackets. `--verify-config` does not check the option name: a misspelt
  `descr` is accepted and ignored.
- Binds that differ only in a digit key are one row (`Caps+1…9`). Rows keep the order of
  `binds.lua`. `fz-keys --list` prints them; README's keybinding table is that output, and
  `tests/ux/scenarios/34-cheat-sheet.sh` fails when the two differ.
- xremap's Mac shortcuts are not Hyprland binds and are not in the list.

**Proton Pass** (`Caps+P`, `fz-pass`). Wraps Proton's own command-line client, `pass-cli`.

First use, once per machine:

1. Install it: it is in `packages/aur.txt` as `proton-pass-cli`. Do not install the AUR package
   that is literally named `pass-cli`; that is a different, unrelated program.
2. In a terminal run `pass-cli login`. It prints a web address; open it in a browser and sign in
   there (password, 2FA). The terminal then says it is logged in. This is a separate login from
   the Proton Pass app: the app being signed in does not sign the CLI in.
3. Check with `pass-cli vault list`: it should print your vaults.
4. CLI access needs a paid Pass plan; on a plan without it the login fails with "CLI access is
   not included in your current plan".

Then `Caps+P` lists the login items of all vaults (title · vault):

| Key | Action |
|---|---|
| `Cmd+1` | copy the username (the e-mail if there is no username) |
| `Cmd+2` | copy the password |
| `Return` | a second menu: copy password (first, so Return twice copies it), copy username, copy the current 2FA (TOTP) code, type the password into the focused window |

- `Cmd+1…9` are also Hyprland binds (browser tab 1…9), and Hyprland checks its binds before
  any client sees a key, even one holding the keyboard exclusively. So while a layer named
  `fuzzel-pass` is open, `binds.lua` switches to the submap `fz-pass`, which holds only a
  non-consuming `Esc` (it closes the menu and leaves the submap), and the `layer.closed` event
  switches back. A submap with no bind at all is not registered by Hyprland 0.57.

- A copied password or code is flagged so clipboard history skips it, and is cleared from the
  clipboard after 45 s unless something else was copied meanwhile.
- **After every reboot you must run `pass-cli login` again.** The CLI keeps its key in the
  kernel's memory, which a reboot empties (it also expires after 3 days without use). `fz-pass`
  then shows "not logged in" with that command. Proton offers a setting that stores the key in the
  desktop keyring instead (`PROTON_PASS_LINUX_KEYRING=dbus`); it is not set here, because a
  mismatch between the shell and Hyprland environments makes the CLI wipe its session.
- Nothing is cached, not even titles: every opening asks Proton's servers, so the list takes as
  long as `pass-cli item list` does.
- Passwords exist only in the script's memory and in pipes: never in a file, a command line, a
  log or a notification. The menu uses its own layer name (`fuzzel-pass`) with a rule in
  `layers.lua` that hides it from screen sharing, recordings and screenshots.

**Proton VPN** (`Caps+V`, `fz-vpn`). A menu over Proton's `protonvpn` command: connect to the
fastest server or to a country, disconnect, with the current status shown on top.

- The CLI is used, not the Proton VPN app: **the CLI refuses to run while the app is open** (the
  tray icon counts), so leave the app closed. `proton-vpn-cli` is in `packages/arch.txt`. Once
  per machine, run `protonvpn signin <your Proton username>` in a terminal (it asks for the
  password there; add `--totp` if you use an authenticator code).
- What "connected" means: your traffic goes through an encrypted tunnel to a Proton server, and
  websites see that server's address instead of yours. It shows up as a normal NetworkManager
  connection (`nmcli connection show --active`).
- Leave the kill switch off until a plain connect and disconnect have worked once. A kill switch
  blocks all traffic when the VPN drops unexpectedly; after a crash it can stay in place, and then
  Wi-Fi looks connected but nothing loads. To clear it: `protonvpn connect` then
  `protonvpn disconnect`; failing that, `nmcli connection show` and
  `nmcli connection delete <name>` for each name starting with `pvpn-`; or reboot.
