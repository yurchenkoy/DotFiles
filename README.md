# DotFiles

Cross-platform dotfiles (macOS + Arch Linux). Live config paths are **symlinks into this repo**,
so there is one copy of every file and a repo edit is live immediately. One command,
`./setup.sh`, takes a machine to the state the repo describes: a new one, or one that already
has an older version of this setup.

## Layout

```
configs/<tool>/          one folder per tool, both OSes together
  zsh/                   zshrc (entry) · common.zsh · os-linux.zsh · os-macos.zsh
  ghostty/               config (shared, entry) · config-linux · config-macos
  hypr/ waybar/ nvim/ …  the rest: one folder, one or more files
packages/                arch.txt · aur.txt · Brewfile · zsh-plugins.txt (pinned commits)
scripts/                 dotfiles-distribute · dotfiles-collect · theme-apply · wallpaper-init,
                         and the desktop tools (fz-* menus, clip-menu, screenrec, …)
scripts/lib/config-map.zsh   the manifest: what gets deployed where
setup.sh                 the entry point
tests/                   tests/run: deploy and script tests (fake $HOME, stubs)
tests/ux/                tests/ux/run: the Hyprland config in a nested compositor
docs/desktop-notes.md    why the Linux desktop is configured the way it is
```

Where a tool differs by OS, the variants sit next to each other with a `-linux` / `-macos`
suffix. zsh picks its file when the shell starts; Ghostty cannot, so the manifest links the
right one.

## Managed configs

| Tool | OS | Live path |
|---|---|---|
| zsh | both | `~/.zshrc` only. It reads its fragments from the repo, next to itself |
| starship / fsh / nvim / rex | both | `~/.config/...` |
| git | both | `~/.config/git/config` (shared); `~/.gitconfig` is per-machine, untracked — gh writes there |
| ghostty | both | mac: `~/Library/Application Support/com.mitchellh.ghostty/`, linux: `~/.config/ghostty/` (`config` + `config-os`) |
| clangd | both | mac: `~/Library/Preferences/clangd/`, linux: `~/.config/clangd/` |
| karabiner / aerospace | macOS | `~/.config/...` |
| alfred | macOS | not linked: Alfred's preferences folder is `configs/alfred` (see Setup — a Mac) |
| xremap / hypr / waybar / mako / fuzzel / wlogout / theme | Linux | `~/.config/...` (desktop, see below) |
| `dotfiles-distribute`, `dotfiles-collect`, `deploy-datahub` | both | `~/.local/bin/` |
| `theme-apply`, `wallpaper-init` | Linux | `~/.local/bin/` |
| `fz-audio`, `fz-bluetooth`, `fz-wifi`, `fz-emoji`, `fz-keys`, `fz-pass`, `fz-vpn`, `clip-menu`, `ocr-region`, `screenrec`, `lock-suspend` | Linux | `~/.local/bin/` |

Every live path is a symlink into this repo, except records marked `copy` in the manifest
(none today). The full list is `DOTFILES_RECORDS` in `scripts/lib/config-map.zsh`: that file is the
source of truth, this table is a summary.

## Setup — a fresh Arch Linux machine
Needs `git`, `zsh` and `sudo`, plus `paru` for the AUR packages
(`sudo pacman -S --needed git zsh base-devel`, then build paru from the AUR).

1. `git clone https://github.com/yurchenkoy/DotFiles ~/Documents/DotFiles && cd ~/Documents/DotFiles`
   (any location works: the scripts find the repo from their own path).
2. `./setup.sh`

   It installs the packages in `packages/arch.txt` (`sudo pacman -S --needed`) and
   `packages/aur.txt` (`paru -S --needed`), shows the link plan and asks before applying it,
   checks out the pinned zsh plugins, runs `theme-apply` and applies the fsh theme. Then it
   prints what it cannot do.
3. Do the printed steps: enable greetd (see tuigreet below), make zsh the login shell, Proton
   Pass (see Commit signing), `gh auth login` — answer **Yes** to "Authenticate Git with your
   GitHub credentials?".
4. Log in to Hyprland.

`theme-apply` is **required, not cosmetic**: it generates the colour fragments every desktop
config pulls in. Without `~/.config/hypr/colors.lua` Hyprland does not start at all
(`require("colors")` is a hard error), which is why `setup.sh` runs it.

## Setup — a Mac
1. Install Homebrew.
2. `git clone https://github.com/yurchenkoy/DotFiles ~/Documents/DotFiles && cd ~/Documents/DotFiles`
3. `./setup.sh` — runs `brew bundle` on `packages/Brewfile`, deploys the links, applies the fsh
   theme.
4. Do the printed steps: the one-time `chmod go-w` on Homebrew's share directories, Proton Pass,
   `gh auth login` (answer **Yes** to the Git credentials question), and Alfred (below).

**Alfred.** Alfred reads its settings straight from the repo: in Alfred, Settings → Advanced →
Set preferences folder → `configs/alfred` in this clone. Tracked are the preferences, the themes
and two own workflows (Command CheatSheet, Ghostty); `.gitignore` keeps out what Alfred keeps per
Mac (`preferences/local/`: the hotkey and the selected theme, set by hand on each Mac), Alfred
Remote's pages and any other workflow (Gallery workflows, such as Notes, are installed from the
Gallery). A changed setting shows up in `git status`. To track a new workflow of your own, add a
`!` line for its folder next to the others in `.gitignore`.

## Setup — a machine that already has an older version
`git pull && ./setup.sh`. The same command migrates: links that point at paths the repo no
longer has are repointed or removed, and anything real that is in the way is moved to the
backup directory. `./setup.sh --dry-run` shows the plan first.

## setup.sh
```
./setup.sh                 packages → links → zsh plugins → theme → fsh theme → what is left
./setup.sh --dry-run       show what every step would do; change nothing
./setup.sh --check         only report link drift; exit 1 if there is any
./setup.sh --no-packages   skip the package step
./setup.sh --yes           do not ask before applying the link plan
```
Re-running is safe: every step looks first and does only what is missing. (pacman and paru
still ask their own questions when they have something to install.)

**zsh plugins.** On Arch, `zsh-autosuggestions` and `zsh-completions` are packages. `fzf-tab` and
`fast-syntax-highlighting` exist only in the AUR as unpinned `-git` builds, so `setup.sh` checks
them out at the commits listed in `packages/zsh-plugins.txt`, under
`~/.local/share/zsh/plugins/`. To update one, change its commit there and re-run `./setup.sh`.
On macOS all four are Homebrew formulae.

## Commit signing
Commits and tags are always signed with an SSH key held in a Proton Pass vault. The public key
is inline in `configs/git/gitconfig`; Proton Pass's SSH agent supplies the private half.
Per machine: install Proton Pass, enable its SSH agent, keep the vault unlocked. Nothing else.

Signing is fail-closed: if the agent is unreachable or the vault is locked, the commit fails
(e.g. `Couldn't get agent socket?`) instead of going out unsigned. Unlock Proton Pass; this
recurs after reboots.

The key is on GitHub as a **Signing** key (once per account, not per machine), which is what
makes commits show as Verified.

## Linux desktop (Hyprland — TokyoNight)
TokyoNight Storm, deployed by symlink. The non-obvious decisions are written down in
`docs/desktop-notes.md`.
- **Theme generator** — `configs/theme/tokyonight.conf` is the master palette; `scripts/theme-apply` templates each app's color fragment (Hyprland `colors.lua`, Waybar `colors.css`, hyprlock `hyprlock-colors.conf`, fuzzel `colors.ini`, mako `colors`). Edit one hex, re-run `theme-apply`.
- **Waybar** — mac-menu-bar layout: workspaces + a now-playing icon (hover for the title; shown only while something plays), centered clock w/ scrollable calendar + weather, and right-side modules (tray, pending updates, volume, multi-device Bluetooth w/ battery, network, CPU, language switcher, notification bell, power). Hovering CPU slides out RAM and GPU temp. Icons need **Symbols Nerd Font** (the Mono variants squish glyphs); it is in `packages/arch.txt`.
- **Bar clicks** — on volume, Bluetooth and network a **left click** opens a small fuzzel menu under the bar (`fz-audio`: default output/input; `fz-bluetooth`: connect/disconnect paired devices; `fz-wifi`: join/leave Wi-Fi). Esc, a click on a window, or a second click on the same icon closes it; a click on another of the three icons switches to its menu. A **right click** opens the full app (pavucontrol, blueman, nm-connection-editor) floating under the bar; the same click closes it again. Details in [`docs/desktop-notes.md`](docs/desktop-notes.md).
- **Wallpaper** — `swaybg`, started by `scripts/wallpaper-init`, which falls back to a solid palette colour when the slot is empty. The image is **not** tracked — back up `~/Pictures/Wallpapers/` yourself.
- **Power and lock** — `wlogout` (Lock/Sleep/Reboot/Shutdown), bound to the Waybar power button and `Caps+Super+Esc`. `Caps+Esc` or `Super+Shift+Q` (Cmd+Shift+Q) locks at once (`hyprlock`, themed from the palette through `configs/hypr/hyprlock.conf`). Sleep runs `scripts/lock-suspend`: it locks first and suspends only once the session reports locked. Locking is manual by decision: no idle daemon, no timers.
- **Notifications** — `mako`, with per-source styling matched on app name (`notify-send -a <name>`). Right-click the Waybar bell for do-not-disturb, middle-click to clear.
- **Keyboard** — `xremap` gives Mac keybindings in GUI apps and terminals; details in `docs/desktop-notes.md` → xremap.
- **Launcher** — `fuzzel` (`Super+Space`), also the dmenu front-end for `fz-*` wrapper scripts. Validate edits with `fuzzel --dmenu </dev/null` (look for an `err:` line; the exit code is always 1). xremap can't match a layer-shell surface and keeps applying the previous window's rules, so the launcher's own `[key-bindings]` cover each rewritten form.
- **Screenshots** — `grim`/`slurp`/`swappy` (`Super+Shift+4` region, `Super+Shift+3` full → `~/Pictures/Screenshots` + clipboard).
- **Desktop tools** — small scripts in `scripts/`, linked into `~/.local/bin`, each on one chord. What each needs, its limits and the first-login steps for Proton Pass are in `docs/desktop-notes.md` → Desktop tools.

  | Chord | What it does | Needs |
  |---|---|---|
  | `Caps+Esc` / `Super+Shift+Q` | lock the screen | `hyprlock` |
  | `Caps+'` | clipboard history: Return copies the entry, `Shift+Del` removes it, `Ctrl+Shift+Del` clears all (`clip-menu`) | `cliphist` |
  | `Caps+Shift+P` | colour picker: click a pixel, hex goes to the clipboard | `hyprpicker` |
  | `Super+Shift+2` | text in a region → clipboard, OCR (`ocr-region`) | `tesseract`, `tesseract-data-eng` |
  | `Super+Shift+5` | start / stop recording the focused monitor → `~/Videos/Recordings` (`screenrec`) | `gpu-screen-recorder` |
  | `Caps+S` / `Caps+Shift+S` | scratchpad: show or hide it / send the focused window into it | — |
  | `Super+Ctrl+Space` | emoji picker, types the emoji (`fz-emoji`) | `wtype`, `noto-fonts-emoji` |
  | `Caps+G` | game mode: animations, blur, shadows, dimming and gaps off; again to restore | — |
  | `Caps+P` | Proton Pass: pick a login; `Cmd+1` copies the username, `Cmd+2` the password, Return opens the other actions (2FA code, type the password) (`fz-pass`) | `proton-pass-cli` (AUR), a one-time `pass-cli login` |
  | `Caps+V` | Proton VPN: status, connect to the fastest server or a country, disconnect (`fz-vpn`) | `proton-vpn-cli`, a one-time `protonvpn signin`; the Proton VPN app must not be open |
  | `Caps+C` | keybind cheat-sheet: every Hyprland bind with its description, type to search (`fz-keys`) | — |

- **Bluetooth labels** — Waybar shows each device's alias; rename with `bluetoothctl` → `set-alias <label>` (per machine, stored by BlueZ).

### Keybindings

`Caps` is Caps Lock (Hyper), `Super` is the Cmd key. `Caps+C` shows this list on screen
(`scripts/fz-keys`): it is read from the running compositor, and the text comes from the `desc`
of each bind in `configs/hypr/binds.lua`. ``Caps+` `` is the key left of Z on the ISO layout.
The Mac shortcuts xremap provides inside apps (`Super+C` and so on) are not Hyprland binds and
are not listed.

<!-- keys:begin — the rows of `fz-keys --list`; tests/ux/scenarios/34-cheat-sheet.sh compares them -->
| Chord | What it does |
|---|---|
| `Caps+H` | Focus left |
| `Caps+L` | Focus right |
| `Caps+K` | Focus up |
| `Caps+J` | Focus down |
| `Caps+Super+H` | Move window left |
| `Caps+Super+L` | Move window right |
| `Caps+Super+K` | Move window up |
| `Caps+Super+J` | Move window down |
| `Caps+1…9` | Workspace 1…9 |
| `Caps+Super+1…9` | Send window to workspace 1…9 |
| `Super+Space` | App launcher |
| `Caps+Return` | Terminal |
| `Super+Q` | Close window |
| `Super+W` | Close window |
| `Caps+/` | Split: flip direction |
| `Caps+,` | Tabs: group / ungroup |
| `Caps+F` | Fullscreen |
| `Caps+Space` | Float / tile window |
| `Caps+Alt+Space` | Float / tile whole workspace |
| `Caps+O` | Pop-out: toggle |
| `Caps+-` | Shrink window |
| `Caps+=` | Grow window |
| `Caps+[` | Tabs: previous |
| `Caps+]` | Tabs: next |
| `Caps+Super+,` | Tabs: move window out |
| `Caps+.` | Tabs: lock / unlock |
| `` Caps+` `` | Workspace to next monitor |
| `Super+L` | Address bar (sends Ctrl+L) |
| `Super+H` | History, Brave only (sends Ctrl+H) |
| `Super+1…9` | Tab 1…9 (sends Ctrl+1…9) |
| `Caps+Super+Esc` | Power menu |
| `Super+Shift+4` | Screenshot: region |
| `Super+Shift+3` | Screenshot: whole screen |
| `Caps+Esc` | Lock screen |
| `Super+Shift+Q` | Lock screen |
| `Caps+'` | Clipboard history |
| `Caps+Shift+P` | Colour picker |
| `Super+Shift+2` | OCR: region to clipboard |
| `Super+Shift+5` | Screen recording: start / stop |
| `Caps+S` | Scratchpad: show / hide |
| `Caps+Shift+S` | Scratchpad: send window |
| `Super+Ctrl+Space` | Emoji picker |
| `Caps+G` | Game mode: toggle |
| `Caps+P` | Proton Pass: pick a login |
| `fz-pass: Esc` | Proton Pass menu: close |
| `Caps+V` | Proton VPN: connect / disconnect |
| `Caps+C` | Keys: this list |
<!-- keys:end -->

### tuigreet theme (privileged)

The login greeting is themed via greetd's config. Edit `/etc/greetd/config.toml` and add a
TokyoNight `--theme` string + greeting to the existing greeter `command`. IMPORTANT: keep the
existing `--cmd start-hyprland` (the session wrapper) and `--asterisks` flags — only ADD the
`--greeting`/`--theme` options:

    command = "tuigreet --time --remember --asterisks --greeting 'Welcome back' --theme 'border=blue;text=cyan;prompt=magenta;time=blue;action=blue;button=magenta;container=black;input=white' --cmd start-hyprland"

Then restart greetd: `sudo systemctl restart greetd` (this kills the current session — do it from a
TTY or on next reboot). Do NOT change `--cmd start-hyprland` to bare `Hyprland`: `start-hyprland`
is the wrapper that sets up the session environment.

## Daily workflow
Edit the config in this repo — it *is* the live file. Then:
```
git add -A && git commit -m 'update configs' && git push
```
`dotfiles-distribute` (the link step of `setup.sh`, also usable alone) only needs re-running
after adding, moving or removing a record, or after pulling such a change on another machine.

```
dotfiles-distribute              # show the plan, ask, apply. Nothing to do → does nothing
dotfiles-distribute --yes        # apply without asking
dotfiles-distribute --dry-run    # show the plan, touch nothing
dotfiles-distribute --check      # exit 1 if anything is missing, wrong, dangling or stale
dotfiles-collect                 # only `copy`-mode records (none today) + the Brewfile
```

What a run guarantees:
- every record for this OS is deployed;
- **no stale links**: a symlink into this repo that no record claims is removed, whether it
  comes from a record you deleted or renamed or from an older layout of the repo. Only
  symlinks are ever deleted;
- a real file or directory sitting where a record belongs is **moved, not deleted**, to
  `~/.local/state/dotfiles/backup/<timestamp>/<its path under ~>`. No `.bak` files next to the
  configs;
- what was deployed is recorded in `~/.local/state/dotfiles/deployed`.

Links into a *different* checkout of this repo are left alone unless a record claims their path.

**Linked, not copied.** `copy` mode is only for apps that save by writing a temp file and renaming
it over the target — that turns the symlink into a real file and detaches it from the repo.
No record needs it today (Alfred uses its own preferences-folder setting instead). If a tracked
file ever becomes a real file after using an app's GUI, that app needs `copy` too. For a `copy` record, `dotfiles-collect` takes the live version
into the repo; `dotfiles-distribute` puts the repo's version live when the two differ (the live
one goes to the backup directory first).

**Generated files.** `theme-apply` writes its colour fragments next to the configs that include
them — which, with directory symlinks, means inside this repo. They are listed in `.gitignore`.

## Adding a new config
1. Put it in `configs/<tool>/`. If it differs by OS, add both variants with `-linux` / `-macos`
   suffixes.
2. Add a record to `DOTFILES_RECORDS` in `scripts/lib/config-map.zsh`, in the form
   `os|mode|source|target`: `os` is `all`, `linux` or `macos`; `mode` is `link` (or `copy`);
   `source` is the path in the repo, a file or a whole directory; `target` is the live path.
   ```
   "all|link|configs/foo/foo.toml|$HOME/.config/foo/foo.toml"
   "linux|link|configs/bar/config-linux|$HOME/.config/bar/config"
   ```
3. `dotfiles-distribute`.

Renaming or removing a config is the same edit in reverse; the next run removes the old link.
A new package goes into `packages/arch.txt`, `packages/aur.txt` or `packages/Brewfile`.

## Tests
Two suites. Neither touches the real home, clipboard, network or the desktop you are sitting at.

```
tests/run                  # deploy + script tests, a few seconds, runs anywhere
tests/run migrate check    # only the cases whose name contains one of the words
tests/ux/run               # the Hyprland config in a nested compositor, about 3 min
tests/ux/run 04-groups     # only these scenarios; --list names them, --binds prints the bind table
```

**`tests/run`** needs no desktop. `tests/deploy` runs `setup.sh` and the `dotfiles-*` scripts
against fake `$HOME` directories and a copy of the repo, with `pacman`, `paru`, `sudo` and `brew`
replaced by stubs and no network. `tests/tools` runs the desktop-tool scripts with every desktop
program stubbed (fuzzel, the clipboard, notifications, the recorder, the Proton CLIs with fake
data), and checks among other things that `fz-pass` leaves a secret nowhere but the clipboard, and
that Sleep never suspends an unlocked session. `tests/waybar` does the same for the bar's click
menus and module scripts (nmcli, bluetoothctl, wpctl, curl and the rest are stubs). macOS paths are
covered through `DOTFILES_OS=macos`. Set `DOTFILES_TEST_SANDBOX=<dir>` to keep the sandboxes for
inspection (default: a temp dir, removed on success). Needs zsh, git, bash and jq; shellcheck and
Hyprland are used when present.

**`tests/ux/run`** needs a running Hyprland session: start it from a terminal inside one. Over SSH,
on a TTY or in CI there is no Wayland display, and it exits 77 ("skipped"). Each scenario starts its
own window-less nested Hyprland with the repo's `hyprland.lua`, a sandbox `$HOME` and stubbed
programs, presses the config's key chords on a virtual keyboard with the real keymap, and asserts on
what the compositor reports (focus, tiles, floats, tabs, the bind table, the menus). The session it
is started from is only used as a GPU handle and is never sent a command; a leak check at the end
confirms nothing was left behind. Extra packages it needs: `foot`, `grim`, `jq`, `python`;
`imagemagick` and `tesseract` are optional. Details, the safety model and how to write a scenario:
[`tests/ux/README.md`](tests/ux/README.md).

## Refreshing the Brewfile (macOS)
`dotfiles-collect` does it, or by hand: `brew bundle dump --force --file=packages/Brewfile`

Note this **overwrites** the file from what is currently installed, so a manually added entry
(e.g. `proton-pass`) disappears if that app is not installed on the machine doing the dump.
