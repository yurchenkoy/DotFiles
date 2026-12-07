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
