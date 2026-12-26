# DotFiles

Cross-platform dotfiles (macOS, Arch Linux, Ubuntu server). Live config paths are **symlinks into
this repo**, so there is one copy of every file and a repo edit is live immediately. One script,
`bootstrap.sh`, takes a machine from nothing to the state the repo describes; on a machine that has
the repo, `./setup.sh` brings it up to date.

## Layout

```
configs/<tool>/          one folder per tool, both OSes together
  zsh/                   zshrc (entry) · common.zsh · os-linux.zsh · os-macos.zsh
  ghostty/               config (shared, entry) · config-linux · config-macos
  hypr/ waybar/ nvim/ …  the rest: one folder, one or more files
packages/                arch.txt · arch-nvidia.txt · aur.txt · Brewfile · ubuntu.txt ·
                         releases.txt (pinned downloads) · zsh-plugins.txt (pinned commits)
scripts/                 dotfiles-distribute · dotfiles-collect · theme-apply · wallpaper-init,
                         system-setup (Arch) · macos-defaults,
                         and the desktop tools (fz-* menus, clip-menu, screenrec, …)
scripts/lib/config-map.zsh   the manifest: what gets deployed where
bootstrap.sh             a new machine: start here
install/                 the operating system install behind `bootstrap.sh install` and `seed`
setup.sh                 packages, links, plugins and themes on a machine that has the repo
tests/                   tests/run: deploy and script tests (fake $HOME, stubs)
tests/ux/                tests/ux/run: the Hyprland config in a nested compositor
tests/vm/                tests/vm/run: bootstrap.sh in a throwaway Ubuntu machine
docs/desktop-notes.md    why the Linux desktop is configured the way it is
```

Where a tool differs by OS, the variants sit next to each other with a `-linux` / `-macos`
suffix. zsh picks its file when the shell starts; Ghostty cannot, so the manifest links the
right one.

## Managed configs

| Tool | Where | Live path |
|---|---|---|
| zsh | everywhere | `~/.zshrc` only. It reads its fragments from the repo, next to itself |
| starship / fsh / nvim / rex | everywhere | `~/.config/...` |
| git | everywhere | `~/.config/git/config` (shared); `~/.gitconfig` is per-machine, untracked — gh writes there |
| ghostty | desktops | mac: `~/Library/Application Support/com.mitchellh.ghostty/`, linux: `~/.config/ghostty/` (`config` + `config-os`) |
| clangd | desktops | mac: `~/Library/Preferences/clangd/`, linux: `~/.config/clangd/` |
| karabiner / aerospace | macOS | `~/.config/...` |
| alfred | macOS | not linked: Alfred's preferences folder is `configs/alfred` (see After the script) |
| xremap / hypr / waybar / mako / fuzzel / wlogout / theme | Linux desktop | `~/.config/...` (desktop, see below) |
| `dotfiles-distribute`, `dotfiles-collect`, `deploy-datahub` | everywhere | `~/.local/bin/` |
| `theme-apply`, `wallpaper-init` | Linux desktop | `~/.local/bin/` |
| `fz-audio`, `fz-bluetooth`, `fz-wifi`, `fz-emoji`, `fz-keys`, `fz-pass`, `fz-vpn`, `clip-menu`, `ocr-region`, `screenrec`, `lock-suspend` | Linux desktop | `~/.local/bin/` |

Every live path is a symlink into this repo, except records marked `copy` in the manifest
(none today). The full list is `DOTFILES_RECORDS` in `scripts/lib/config-map.zsh`: that file is the
source of truth, this table is a summary.

## Setup — a new machine
One script to remember, `bootstrap.sh`. On a system that runs, paste this and answer what it asks:

```
curl -fsSLO https://raw.githubusercontent.com/yurchenkoy/DotFiles/main/bootstrap.sh && bash bootstrap.sh
```

It installs what `setup.sh` needs, clones the repo to `~/Documents/DotFiles` (`--dir` for another
place), runs `setup.sh` and then the parts that are not about the home directory. It looks first at
every step, so running it again is safe: it continues where something was missing.
`--dry-run` shows everything and changes nothing. A checkout that `~/.zshrc` already points into is
used as it is, never pulled, reset or replaced by a second one.

From a bare machine it starts on any other computer, with this line. It only prints the whole way,
step by step for each system, and leaves the script in the folder for the USB sticks:

```
curl -fsSLO https://raw.githubusercontent.com/yurchenkoy/DotFiles/main/bootstrap.sh && bash bootstrap.sh --help
```

- **Mac** — macOS is erased and set up by hand (System Settings → General → Transfer or Reset);
  Apple has no command for it. The script takes over at the first login: Homebrew, the repo,
  `setup.sh`, then `scripts/macos-defaults` (Dock, Finder, typing and window settings; it shows
  what differs and asks once). Some things only a person may allow, such as Accessibility; the
  script lists them at the end.
- **Arch Linux** — download the ISO, compare its checksum and write it to a USB stick with
  balenaEtcher. In the live system, the first line above with ` install` at its end installs Arch on
  one disk (GPT, systemd-boot, ext4, no encryption, UEFI only). After the reboot, `bootstrap.sh` again:
  packages, paru and the AUR, the repo, `setup.sh`, then `scripts/system-setup` (services, the
  tuigreet login screen, keyboard access for xremap, the Nvidia driver).
- **Ubuntu server** (26.04) — the ISO goes onto a stick in the same way. A second small stick,
  formatted as FAT with the name CIDATA, is filled with `bash bootstrap.sh seed /Volumes/CIDATA`.
  With both in the machine, Ubuntu's installer waits and shows the one command that asks the
  questions. Only the chosen disk is used; other disks stay as they are. After the reboot, `bootstrap.sh`
  again: a server gets the shell, git, Neovim, the command-line tools and Rex, and no desktop.

**The disk.** `install` erases one disk. It never runs on macOS. It shows every disk with what is on
it, takes the name only when it is typed in full, shows it again and wants `ERASE <name>`. Disks that
are in use, hold the live system, hold a part of something that reaches over to another disk (RAID,
LVM, btrfs, Windows Storage Spaces), or that the Ubuntu installer could take for another one cannot
be chosen. Still: unplug the disks you want to keep.

**Not run on real hardware yet.** The install parts are tested with stand-ins only (see Tests).
Try them on a machine or a virtual machine that has nothing to lose first. A virtual disk needs a
serial for the Ubuntu install (QEMU: `serial=test1`), and the machine UEFI for Arch.

### After the script
It prints what is left. On Arch: Proton Pass (see Commit signing), `gh auth login` — answer **Yes**
to "Authenticate Git with your GitHub credentials?" — and a reboot into Hyprland. On a Mac also Rex
(no Homebrew cask), Karabiner's permissions, and Alfred:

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
The part of `bootstrap.sh` that needs no more than a clone; also what to run after a pull.
```
./setup.sh                 packages → links → zsh plugins → theme → fsh theme → what is left
./setup.sh --dry-run       show what every step would do; change nothing
./setup.sh --check         only report link drift; exit 1 if there is any
./setup.sh --no-packages   skip the package step
./setup.sh --yes           do not ask before applying the link plan
./setup.sh --profile P     desktop or server; remembered, so once is enough
```
Re-running is safe: every step looks first and does only what is missing. (pacman and paru
still ask their own questions when they have something to install.)

**Profiles.** A Linux machine is a `desktop` or a `server`; a Mac is always a desktop. A machine
that was never told is a desktop on Arch, or when it already has the Hyprland config, and else a
server. The choice is kept in `~/.local/state/dotfiles/profile`. Changing a desktop to a server
removes the desktop's links (the plan shows them and asks); the installed packages stay.

**Packages.** Arch: `packages/arch.txt` (pacman) and `packages/aur.txt` (paru). Mac:
`packages/Brewfile`. Ubuntu: `packages/ubuntu.txt` (apt), and `packages/releases.txt` for the two
programs Ubuntu has too old or broken, Neovim and `gh`: a fixed version from the maker's release
page, checked against the SHA-256 in that file and unpacked under
`~/.local/share/dotfiles/releases/`. They do not update by themselves: change the version and the
checksums there and re-run `./setup.sh`. On a server, Rex comes from its own apt repository and
runs at boot as your user, reached over SSH; nothing else is opened to the network.

**theme-apply** is **required, not cosmetic**, on the Linux desktop: it generates the colour
fragments every desktop config pulls in. Without `~/.config/hypr/colors.lua` Hyprland does not start
at all (`require("colors")` is a hard error), which is why `setup.sh` runs it.

**zsh plugins.** On Arch, `zsh-autosuggestions` and `zsh-completions` are packages; Ubuntu has only
the first, and a server does without the second. `fzf-tab` and `fast-syntax-highlighting` exist only
in the AUR as unpinned `-git` builds, so on Linux `setup.sh` checks them out at the commits listed in
`packages/zsh-plugins.txt`, under `~/.local/share/zsh/plugins/`. To update one, change its commit
there and re-run `./setup.sh`. On macOS all four are Homebrew formulae.

## Commit signing
Commits and tags are always signed with an SSH key held in a Proton Pass vault. The public key
is inline in `configs/git/gitconfig`; Proton Pass's SSH agent supplies the private half.
Per machine: install Proton Pass, enable its SSH agent, keep the vault unlocked. Nothing else.

Signing is fail-closed: if the agent is unreachable or the vault is locked, the commit fails
(e.g. `Couldn't get agent socket?`) instead of going out unsigned. Unlock Proton Pass; this
recurs after reboots.

A server has no Proton Pass. Bring the agent along from the machine you sit at, with `ssh -A` or, in
Rex, `rex forward ssh-agent`; or switch signing off for that server only:
`git config --global commit.gpgsign false` (it goes to the untracked `~/.gitconfig`).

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

The login greeting is themed via greetd's config. `scripts/system-setup` writes the line below when the file
still has Arch's default command, and leaves any other alone. By hand: edit `/etc/greetd/config.toml` and add a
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
- every record for this OS and profile is deployed;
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
   `os|mode|source|target`: `os` is `all`, `macos`, `linux-desktop` (Linux with the
   desktop profile) or `linux` (servers too); `mode` is `link` (or `copy`);
   `source` is the path in the repo, a file or a whole directory; `target` is the live path.
   ```
   "all|link|configs/foo/foo.toml|$HOME/.config/foo/foo.toml"
   "linux-desktop|link|configs/bar/config-linux|$HOME/.config/bar/config"
   ```
3. `dotfiles-distribute`.

Renaming or removing a config is the same edit in reverse; the next run removes the old link.
A new package goes into `packages/arch.txt`, `packages/aur.txt`, `packages/Brewfile` or `packages/ubuntu.txt`.

## Tests
Three suites. None touches the real home, clipboard or the desktop you are sitting at, and only the
last uses the network.

```
tests/run                  # deploy + script tests, a few seconds, runs anywhere
tests/run migrate check    # only the cases whose name contains one of the words
tests/ux/run               # the Hyprland config in a nested compositor, about 3 min
tests/ux/run 04-groups     # only these scenarios; --list names them, --binds prints the bind table
tests/vm/run ubuntu        # bootstrap.sh in a real Ubuntu machine that is thrown away; needs Lima, about 10 min
```

**`tests/run`** needs no desktop. `tests/deploy` runs `setup.sh` and the `dotfiles-*` scripts
against fake `$HOME` directories and a copy of the repo, with `pacman`, `paru`, `sudo` and `brew`
replaced by stubs and no network. The cases with `bootstrap` in their name do the same for
`bootstrap.sh`, `system-setup`, `macos-defaults` and the operating system installs: disks, installers
and settings are all stand-ins, so they show that the right commands are given for the right disk, not
that a machine boots. `tests/tools` runs the desktop-tool scripts with every desktop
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
