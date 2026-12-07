# Desktop notes (Linux, Hyprland)

The package lists are `packages/arch.txt` (official repos) and `packages/aur.txt` (AUR);
`./setup.sh` installs from them.

Non-obvious things that cost time to work out. Each one is a decision you can accidentally undo.

**Hyprland's config is Lua.** 0.56 demoted hyprlang `.conf` to legacy; 0.57 drops it.

- The palette is a Lua module (`require("colors")`), emitted by `theme-apply`. hyprlock is a
  separate binary and still parses its own `.conf`.
- Check edits with `Hyprland --verify-config -c ~/.config/hypr/hyprland.lua` — no compositor needed.
- The format is picked at startup: switching needs a full logout/login, not `hyprctl reload`.
- `movetoworkspacesilent` has no Lua equivalent. `silent` is not a valid key, and unknown keys are
  dropped *without error* when a valid one is present, so the naive port silently follows the
  window; `binds.lua` re-focuses the previous workspace instead.
- Scripted dispatches need the new form: `hyprctl dispatch 'hl.dsp.focus({ workspace = 3 })'`.
  `hl.dsp.exec_raw` is not a legacy escape hatch despite upstream suggestions — it execs a binary.
- **`MOD3` must be uppercase.** The Lua key parser rejects `Mod3`, silently binding nothing.
- **`group_aware = true` on `hl.dsp.window.move` merges** a window into a group rather than
  swapping the two. This is the legacy `movewindoworgroup`; established by A/B test.
- `hyprctl binds -j` reports every Lua bind as `dispatcher="__lua"` with an opaque id, so bind
  *actions* cannot be diffed textually. Trigger fields (modmask/key/flags) still can.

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

- `mpris` follows the last active player (playerctld) and is hidden without one.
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
