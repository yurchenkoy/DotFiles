#!/usr/bin/env bash
# bootstrap.sh — the one thing to remember on a new machine. `bash bootstrap.sh --help`
# has the whole way for a Mac, Arch Linux and an Ubuntu server, bare or running.
#
# On a running system it installs what setup.sh needs, clones the repo and runs it. Safe
# to run again: every step looks first and does only what is missing.
#
# bash, and old bash at that (3.2), because it is what every fresh system has; a new Mac
# has nothing newer. Download it, then run it: piped into bash, the script itself would be
# the standard input that its questions read their answers from.
#
# Everything is inside functions, and the only call is the last line. A download that was
# cut off therefore does nothing at all, wherever it was cut.
set -u

REPO_URL="https://github.com/yurchenkoy/DotFiles"
TARBALL_URL="https://codeload.github.com/yurchenkoy/DotFiles/tar.gz"
BREW_INSTALLER_URL="https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh"
AUR_URL="https://aur.archlinux.org"

usage() {
  cat <<'EOF'
bootstrap.sh — takes a machine from nothing to the state of the DotFiles repo.

  bash bootstrap.sh [--profile desktop|server] [--dir DIR] [--ref REF] [--yes] [--dry-run]
      set up the system that is running now; run it again at any time
  bash bootstrap.sh install [--dry-run] [--ref REF]
      from a live medium: install the operating system (Arch or Ubuntu server)
  bash bootstrap.sh seed DIR [--ref REF]
      fill the second stick (named CIDATA) that the Ubuntu install needs

  --profile  desktop or server; without it setup.sh decides (a Mac is always desktop)
  --dir      where the repo goes (default ~/Documents/DotFiles). A checkout that is
             already in use is found by itself and never pulled or reset
  --ref      branch or tag for a first clone, and for the parts install and seed download
  --yes      do not ask about the link plan and the Mac settings
             (pacman, paru and sudo still ask)
  --dry-run  show what would be done; change nothing

  The line to start with, on any system that runs (called THE LINE below):
    curl -fsSLO https://raw.githubusercontent.com/yurchenkoy/DotFiles/main/bootstrap.sh && bash bootstrap.sh

── A Mac ───────────────────────────────────────────────────────────────────────────
Bare, or to start over (by hand; Apple has no command for it):
  1. Save what is not in git: documents, wallpapers, licences.
  2. System Settings > General > Transfer or Reset > Erase All Content and Settings.
     It keeps macOS and removes everything else. If that is not offered: start in
     Recovery (Apple silicon: hold the power button), erase, reinstall macOS.
  3. Go through the setup assistant and log in.
Running:
  4. Open Terminal, connect to the network, paste THE LINE.
     It installs Homebrew (which brings git), clones the repo, runs setup.sh and
     scripts/macos-defaults. Homebrew asks for your password and for Return.
  5. Do what the script lists at the end, then log out and in.

── Arch Linux ──────────────────────────────────────────────────────────────────────
Bare (this erases the disk you choose; UEFI, Secure Boot off):
  1. On any computer, download the ISO and its SHA-256 from https://archlinux.org/download/
     and compare. They must be equal, else download again:
       Mac:    shasum -a 256 archlinux-*x86_64.iso
       Linux:  sha256sum archlinux-*x86_64.iso
  2. Write the ISO to a USB stick with balenaEtcher (https://etcher.balena.io): choose the
     file, choose the stick, look at its name and size twice, Flash.
  3. Boot the machine from the stick. Wi-Fi:  iwctl station wlan0 connect "NAME"
  4. Type THE LINE with `install` at the end:  ... && bash bootstrap.sh install
     Add --dry-run to see every command first. The disk's name is typed in full.
  5. Take the stick out, reboot, log in. Wi-Fi again:  nmtui
Running:
  6. bootstrap.sh          (the installer put it in /usr/local/bin; else THE LINE)
  7. Do what the script lists at the end, then reboot into the desktop.

── Ubuntu server (26.04) ───────────────────────────────────────────────────────────
Bare (this erases the disk you choose; unplugging the data disks first is safest):
  1. On any computer, download the live-server ISO and SHA256SUMS from
     https://releases.ubuntu.com/26.04/ and compare. They must be equal:
       Mac:    shasum -a 256 ubuntu-*-live-server-amd64.iso
       Linux:  sha256sum ubuntu-*-live-server-amd64.iso
  2. Write the ISO to a USB stick with balenaEtcher (https://etcher.balena.io): choose the
     file, choose the stick, look at its name and size twice, Flash.
  3. Format a second small stick as FAT with the name CIDATA (Mac: Disk Utility, Erase,
     format "MS-DOS (FAT)"), and fill it:
       bash bootstrap.sh seed /Volumes/CIDATA       (Linux: the folder it is mounted on)
  4. Boot the machine with both sticks in. When the installer says that it waits, press
     Ctrl-Alt-F2 and type the one command it shows. The disk's name is typed in full.
  5. Back on the first screen (Ctrl-Alt-F1), answer the installer's own question with yes.
     It restarts by itself when it is done: take the sticks out then, and log in.
Running:
  6. bootstrap.sh          (the installer put it in /usr/local/bin; else THE LINE)
  7. Do what the script lists at the end, then log out and in.
  8. No SSH key given at the install? From your own computer:  ssh-copy-id USER@SERVER
     and then on the server, to switch password login off:
       echo 'PasswordAuthentication no' | sudo tee /etc/ssh/sshd_config.d/10-no-password.conf
       sudo systemctl reload ssh
EOF
}

# ── output, with the same marks as setup.sh ───────────────────────────────────────────
GREEN=$'\033[0;32m'; CYAN=$'\033[0;36m'; YELLOW=$'\033[1;33m'; RED=$'\033[0;31m'; DIM=$'\033[2m'; RESET=$'\033[0m'
say()   { printf '%s\n' "$*"; }
step()  { say ""; say "${CYAN}── $1 ──${RESET}"; }
ok()    { say "  ${GREEN}✔${RESET}  $1"; }
warn()  { say "  ${YELLOW}⚠${RESET}  $1"; }
would() { say "  ${YELLOW}would${RESET} $1"; }
todo()  { TODO[${#TODO[@]}]="$1"; }
# A problem does not stop the run; it is repeated at the end, and the exit code is 1.
problem() { say "  ${RED}✖${RESET}  $1"; PROBLEMS[${#PROBLEMS[@]}]="$1"; }
# stop <exit code> <message>...: nothing after this can work, or nothing may be done.
stop() {
  local code="$1" line; shift
  printf '  %s✖%s  %s\n' "$RED" "$RESET" "$1" >&2; shift
  for line in "$@"; do printf '     %s\n' "$line" >&2; done
  exit "$code"
}
try_help() { stop 2 "$1 (try: bash bootstrap.sh --help)"; }

# act <command...>: every command that changes something on this machine goes through
# here, so --dry-run prints it and cannot run it.
act() {
  if [ "$DRY_RUN" = 1 ]; then would "run: $*"; return 0; fi
  "$@"
}

# ── small helpers ─────────────────────────────────────────────────────────────────────
have() { command -v "$1" >/dev/null 2>&1; }
is_root() { [ "$(id -u)" = 0 ]; }

# real_path <path>: where it ends up after every symlink; fails when nothing is there.
# (readlink -f is missing on older versions of macOS.)
real_path() {
  local p="$1" target dir n=0
  while [ -L "$p" ]; do
    n=$((n + 1)); [ "$n" -le 40 ] || return 1
    target="$(readlink "$p")" || return 1
    case "$target" in /*) p="$target" ;; *) p="$(parent "$p")/$target" ;; esac
  done
  if [ -d "$p" ]; then (CDPATH='' cd -P -- "$p" && pwd -P); return; fi
  [ -e "$p" ] || return 1
  dir="$(CDPATH='' cd -P -- "$(parent "$p")" && pwd -P)" || return 1
  printf '%s\n' "${dir%/}/${p##*/}"
}
parent() { case "$1" in /*/*|[!/]*/*) printf '%s\n' "${1%/*}" ;; /*) printf '/\n' ;; *) printf '.\n' ;; esac; }

is_checkout() { [ -e "$1/.git" ] && [ -f "$1/setup.sh" ]; }

# One temporary directory for all downloads and builds, removed however the script ends.
make_tmp() {
  [ -z "$TMP" ] || return 0
  TMP="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-bootstrap.XXXXXX")" || stop 1 "could not make a temporary directory"
  trap 'rm -rf "$TMP"' EXIT
}

# ask <question>: yes only when "y" is typed (or with --yes); no input means no.
ask() {
  local answer=""
  [ "$YES" = 0 ] || return 0
  printf '  %s [y/N] ' "$1"
  read -r answer || say ""
  case "$answer" in y|Y|yes) return 0 ;; *) return 1 ;; esac
}

# ── which system this is ──────────────────────────────────────────────────────────────
# SYSTEM: macos | arch | ubuntu | unknown. A relative of Arch or Ubuntu is "unknown" on
# purpose: nothing here was written for it.
# MEDIUM: yes on the live medium of that system, where only `install` makes sense.
find_system() {
  local id=""
  SYSTEM=unknown; MEDIUM=no
  case "$(uname -s)" in
    Darwin) SYSTEM=macos ;;
    Linux)
      [ -r "$ROOT/etc/os-release" ] &&
        id="$(sed -n "s/^ID=[\"']\{0,1\}\([A-Za-z0-9._-]*\).*/\1/p" "$ROOT/etc/os-release")"
      case "$id" in
        arch)   SYSTEM=arch;   [ -d "$ROOT/run/archiso" ]  && MEDIUM=yes ;;
        ubuntu) SYSTEM=ubuntu; [ -d "$ROOT/cdrom/casper" ] && MEDIUM=yes ;;
      esac ;;
  esac
  return 0
}

# ── install and seed: hand over to the files in install/ ──────────────────────────────
# find_parts <file>: sets PARTS to a directory that has install/<file>: the checkout this
# script is in, or else a download of the repo. A tarball and not a clone, because the
# Arch live medium has no git.
find_parts() {
  if [ -f "$SELF_DIR/install/$1" ]; then PARTS="$SELF_DIR"; return 0; fi
  local ref="${REF:-main}"
  have curl || stop 1 "curl is missing, and install/ is not next to this script."
  say "  ${DIM}downloading the repo ($ref) to a temporary directory${RESET}"
  make_tmp
  PARTS="$TMP/repo"
  curl -fsSL -o "$TMP/repo.tar.gz" "$TARBALL_URL/$ref" ||
    stop 1 "could not download $TARBALL_URL/$ref" "Is the network up, and does that branch or tag exist? Then run this again."
  mkdir "$PARTS" && tar -xzf "$TMP/repo.tar.gz" -C "$PARTS" --strip-components=1 ||
    stop 1 "the download of the repo could not be unpacked. Run this again."
  [ -f "$PARTS/install/$1" ] || stop 1 "the repo at '$ref' has no install/$1."
}

cmd_install() {
  if [ "$MEDIUM" = no ] && [ "$DRY_RUN" = 0 ]; then
    stop 2 "This is an installed system, not the live medium of Arch or Ubuntu server. Nothing was done." \
      "To set up this system:      bash bootstrap.sh" \
      "To install a bare machine:  bash bootstrap.sh --help"
  fi
  find_parts "$SYSTEM.sh"
  # Run as a plain child: it asks its questions on this terminal.
  if [ "$DRY_RUN" = 1 ]; then bash "$PARTS/install/$SYSTEM.sh" --dry-run
  else bash "$PARTS/install/$SYSTEM.sh"; fi
}

cmd_seed() {
  find_parts seed.sh
  bash "$PARTS/install/seed.sh" "$SEED_DIR"
}

# ── the running system ────────────────────────────────────────────────────────────────
check_network() {
  step "network"
  # A fresh system may lack curl; the package manager then says it if there is no network.
  if ! have curl; then warn "curl is not installed yet, so the network was not checked"; return 0; fi
  if curl -fsS --head --max-time 20 -o /dev/null https://github.com; then ok "github.com answers"; return 0; fi
  if [ "$DRY_RUN" = 1 ]; then warn "github.com does not answer; a real run would stop here"; return 0; fi
  case "$SYSTEM" in
    macos)  stop 1 "github.com does not answer." "Connect to a network (Wi-Fi menu), then run this again." ;;
    arch)   stop 1 "github.com does not answer." "Wi-Fi:  nmtui   (with NetworkManager)   or   iwctl station wlan0 connect \"NAME\"" "Then run this again." ;;
    ubuntu) stop 1 "github.com does not answer." "Look with:  ip address ; networkctl      Settings: /etc/netplan" "Then run this again." ;;
  esac
}

find_brew() {
  local b
  have brew && return 0
  # ROOT is empty except in the tests, where this Mac's own Homebrew must not be found.
  for b in "$ROOT/opt/homebrew/bin/brew" "$ROOT/usr/local/bin/brew"; do
    [ -x "$b" ] && { eval "$("$b" shellenv)"; return 0; }
  done
  return 1
}

base_tools() {
  step "base tools"
  case "$SYSTEM" in
    macos)  base_macos ;;
    arch)   base_arch ;;
    ubuntu) base_ubuntu ;;
  esac
  hash -r
}

# Homebrew's installer brings Apple's Command Line Tools too, and with them git.
# `xcode-select -p` fails when they are missing; asking git itself would open a dialog.
base_macos() {
  if find_brew && xcode-select -p >/dev/null 2>&1; then ok "Homebrew and the Command Line Tools"; return 0; fi
  if [ "$DRY_RUN" = 1 ]; then would "download and run Homebrew's installer: $BREW_INSTALLER_URL"; return 0; fi
  make_tmp
  curl -fsSL -o "$TMP/brew-install.sh" "$BREW_INSTALLER_URL" ||
    stop 1 "could not download Homebrew's installer." "Run this again."
  say "  Homebrew's installer asks for your password and shows what it will do."
  # On this terminal and without NONINTERACTIVE: the Command Line Tools can take longer
  # than sudo remembers the password, and only the interactive installer asks again.
  env -u NONINTERACTIVE -u CI /bin/bash "$TMP/brew-install.sh" ||
    stop 1 "Homebrew's installer did not finish." "Read its last lines, then run this again."
  find_brew || stop 1 "Homebrew's installer finished, but brew is not where it should be." "Run this again."
  ok "Homebrew and the Command Line Tools installed"
  # setup.sh gets brew from this script; new shells get it from this file.
  [ -e "$ROOT/etc/paths.d/homebrew" ] || [ -x "$ROOT/usr/local/bin/brew" ] ||
    todo "Homebrew is not on the PATH of new shells: echo /opt/homebrew/bin | sudo tee /etc/paths.d/homebrew"
}

base_arch() {
  # pacman -T prints what is missing. The output is package names, so it may be split.
  local missing
  missing="$(pacman -T git zsh base-devel 2>/dev/null)"
  missing="${missing//$'\n'/ }"
  if [ -z "$missing" ]; then ok "git, zsh and base-devel"; return 0; fi
  # -Syu and not -Sy: Arch does not support installing onto a half-updated system.
  # shellcheck disable=SC2086
  act sudo pacman -Syu --needed $missing || stop 1 "pacman did not finish." "Fix what it says, then run this again."
  [ "$DRY_RUN" = 1 ] || ok "installed: $missing"
}

# apt waits for the lock of an install when asked to, but never for the one of an update.
apt_update() {
  local try err
  if [ "$DRY_RUN" = 1 ]; then would "run: sudo apt-get update"; return 0; fi
  for try in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    { err="$(sudo apt-get update 2>&1 >&3)" && return 0; } 3>&1
    case "$err" in *lists/lock*) ;; *) break ;; esac
    say "  waiting for the system's own update to finish ($try of 20)"
    sleep 15
  done
  printf '%s\n' "$err" >&2
  return 1
}

base_ubuntu() {
  local p missing=""
  for p in git zsh curl ca-certificates; do
    [ "$(dpkg-query -W -f='${Status}' "$p" 2>/dev/null)" = "install ok installed" ] || missing="$missing $p"
  done
  if [ -z "$missing" ]; then ok "git, zsh, curl and ca-certificates"; return 0; fi
  # A fresh server may be busy with its automatic updates: wait for them, do not fail.
  # shellcheck disable=SC2086
  apt_update &&
    act sudo apt-get -o DPkg::Lock::Timeout=300 install -y $missing ||
    stop 1 "apt-get did not finish." "Fix what it says, then run this again."
  [ "$DRY_RUN" = 1 ] || ok "installed:$missing"
}

# Sets DIR. The checkout that the live configs already point into always wins: a second
# clone would have setup.sh repoint every link of this machine to it.
find_checkout() {
  local live
  live="$(real_path "$HOME/.zshrc")" || live=""
  case "$live" in
    */configs/zsh/zshrc) live="${live%/configs/zsh/zshrc}"; is_checkout "$live" || live="" ;;
    *) live="" ;;
  esac
  if [ -n "$live" ]; then
    if [ -n "$DIR_ASKED" ] && ! [ "$DIR_ASKED" -ef "$live" ]; then
      stop 2 "This machine already uses the checkout $live (~/.zshrc points into it)." \
        "Nothing was done. Run this without --dir to use it. To move to $DIR_ASKED instead," \
        "clone there yourself and run its ./setup.sh: that repoints the links."
    fi
    DIR="$live"; WHY="~/.zshrc points into it"
  elif [ -n "$DIR_ASKED" ]; then DIR="$DIR_ASKED"; WHY="--dir"
  elif is_checkout "$SELF_DIR"; then DIR="$SELF_DIR"; WHY="this script is in it"
  else DIR="$HOME/Documents/DotFiles"; WHY="the default place"
  fi
}

get_checkout() {
  step "the repo"
  if is_checkout "$DIR"; then
    ok "using $DIR as it is ($WHY); not pulled"
    say "     ${DIM}for the newest version: git -C $DIR pull${RESET}"
    [ -z "$REF" ] || warn "--ref $REF is only for a first clone and was not used"
    return 0
  fi
  if [ -e "$DIR" ] && ! { [ -d "$DIR" ] && [ -z "$(ls -A "$DIR")" ]; }; then
    stop 1 "$DIR exists but is not a checkout of the repo." "Move it away or give another place with --dir, then run this again."
  fi
  if [ -n "$REF" ]; then act git clone --branch "$REF" "$REPO_URL" "$DIR"
  else act git clone "$REPO_URL" "$DIR"; fi || stop 1 "git could not clone $REPO_URL." "Run this again."
  [ "$DRY_RUN" = 1 ] && return 0
  is_checkout "$DIR" || stop 1 "the clone in $DIR has no setup.sh. Is --ref right?"
  ok "cloned to $DIR"
}

# Sets KIND, the profile setup.sh will use. The checkout's own df_profile answers, so the
# rule is written down once; without a checkout (a dry run) or with one from before the
# profiles, the default is repeated here.
find_profile() {
  local rc=10
  if [ "$SYSTEM" = macos ]; then KIND=desktop; return 0; fi
  if [ -n "$PROFILE" ]; then KIND="$PROFILE"; return 0; fi
  if have zsh && [ -f "$DIR/scripts/lib/config-map.zsh" ]; then
    KIND="$(zsh -fc 'source "$1" || exit 1; (( $+functions[df_profile] )) || exit 10; df_profile' zsh "$DIR/scripts/lib/config-map.zsh")"
    rc=$?
  fi
  if [ "$rc" = 10 ]; then
    KIND="${DOTFILES_PROFILE:-}"
    if [ -z "$KIND" ]; then if [ "$SYSTEM" = arch ]; then KIND=desktop; else KIND=server; fi; fi
    rc=0
  fi
  case "$rc:$KIND" in
    0:desktop|0:server) return 0 ;;
    *) stop 2 "the profile must be desktop or server." "Give it with --profile, or correct DOTFILES_PROFILE or ~/.local/state/dotfiles/profile." ;;
  esac
}

# paru, for the AUR packages of the desktop. The ready-made paru-bin is tried first. It can
# be older than the installed pacman and then does not start, although pacman installs it
# without a word; building paru here always fits.
paru_works() { have paru && paru --version >/dev/null 2>&1; }
build_aur() {
  local build="$TMP/$1"
  git clone -q "$AUR_URL/$1.git" "$build" && (cd "$build" && makepkg -si)
}
get_paru() {
  step "paru (AUR)"
  if paru_works; then ok "paru"; return 0; fi
  if [ "$DRY_RUN" = 1 ]; then would "build and install paru-bin from the AUR (makepkg -si), or paru if that does not start"; return 0; fi
  make_tmp
  if ! have paru; then
    build_aur paru-bin || warn "paru-bin could not be installed"
    hash -r
    if paru_works; then ok "paru installed (paru-bin)"; return 0; fi
  fi
  warn "building paru from source, because there is no paru that starts; this takes a while"
  say "     When pacman asks whether to remove paru-bin, answer y."
  build_aur paru; hash -r
  paru_works || stop 1 "paru could not be installed." "Read the lines above, then run this again."
  ok "paru installed (built from source)"
}

run_setup() {
  local rc cmd
  step "setup.sh"
  cmd=("$DIR/setup.sh")
  [ -z "$PROFILE" ]   || cmd=("${cmd[@]}" --profile "$PROFILE")
  [ "$YES" = 0 ]      || cmd=("${cmd[@]}" --yes)
  if [ "$DRY_RUN" = 1 ]; then
    if ! is_checkout "$DIR" || ! have zsh; then would "run: ${cmd[*]}"; return 0; fi
    cmd=("${cmd[@]}" --dry-run)
  fi
  DOTFILES_BOOTSTRAP=1 "${cmd[@]}"; rc=$?
  case "$rc" in
    0) ;;
    # Something in it did not work, but it did all it could. One package that does not
    # build must not keep the rest of the machine from being set up.
    1) problem "setup.sh: a step did not complete (see its ✖ lines above)" ;;
    2) stop 2 "setup.sh did not accept its options." "If the checkout is old: git -C $DIR pull, then run this again." ;;
    3) stop 3 "The link plan was not applied, so nothing after it was done." "Run this again when you want it." ;;
    *) stop 1 "setup.sh ended early (exit $rc)." "Run this again." ;;
  esac
}

# run_part <script> <what for> [option...]: a script of the checkout that follows setup.sh.
run_part() {
  local part="$DIR/scripts/$1" what="$2" rc; shift 2
  step "$what"
  if [ ! -f "$part" ]; then
    if [ "$DRY_RUN" = 1 ] && ! is_checkout "$DIR"; then would "run: $part"; return 0; fi
    problem "$part is missing: the checkout is older than this script. git -C $DIR pull, then run this again."
    return 0
  fi
  [ "$DRY_RUN" = 0 ] || set -- "$@" --dry-run
  "$part" "$@"; rc=$?
  case "$rc" in
    0) ;;
    3) say "  left as it is, as you asked. Later: $part" ;;
    *) problem "$what: not complete (see above). Run this again, or only $part" ;;
  esac
}

login_shell() {
  local user entry shell="" s
  step "login shell"
  user="$(id -un)"
  entry="$(getent passwd "$user")"
  case "${entry##*:}" in */zsh) ok "zsh"; return 0 ;; esac
  # Only a shell listed in /etc/shells may be a login shell.
  for s in /usr/bin/zsh /bin/zsh; do
    if grep -qx "$s" "$ROOT/etc/shells" 2>/dev/null; then shell="$s"; break; fi
  done
  if [ -z "$shell" ]; then
    if [ "$DRY_RUN" = 1 ]; then would "make zsh the login shell, once it is installed"
    else problem "zsh is not in /etc/shells, so it was not made the login shell"; fi
    return 0
  fi
  if act sudo chsh -s "$shell" "$user"; then
    [ "$DRY_RUN" = 1 ] || ok "zsh, from the next login"
  else problem "the login shell could not be changed: sudo chsh -s $shell $user"; fi
}

list_manual() {
  local t
  case "$SYSTEM:$KIND" in
    macos:*)
      todo "Rex: install it from https://www.superlogical.com/rex (there is no Homebrew cask)"
      todo "Claude Code (the claude command) and the sign-ins: Claude, VS Code, Spotify, App Store"
      todo "Karabiner: allow its background services, Input Monitoring, Accessibility and driver extension when it asks"
      todo "Accessibility for AeroSpace, Alfred and Scroll Reverser (System Settings > Privacy & Security)"
      todo "login items and the default browser (System Settings > General, Desktop & Dock)"
      todo "log out and in once, so that every changed setting applies" ;;
    arch:desktop)
      todo "Rex, if you use it here: https://www.superlogical.com/rex"
      todo "reboot: the login screen, the graphics driver and the keyboard remapping start with the system" ;;
    *) todo "log out and in once, so that zsh is your shell" ;;
  esac
  step "also left for you (skip what is already done)"
  for t in "${TODO[@]}"; do say "  •  $t"; done
}

cmd_run() {
  local p
  [ "$MEDIUM" = no ] || stop 2 "This is the live medium: whatever is set up here is gone after a reboot. Nothing was done." \
    "To install the system on this machine:  bash bootstrap.sh install" \
    "The whole way:                          bash bootstrap.sh --help"
  # makepkg refuses root, and everything here belongs to a user's home.
  ! is_root || stop 2 "Do not run this as root. Log in as your own user; it asks for sudo when it needs it."
  [ "$SYSTEM:$PROFILE" != macos:server ] || stop 2 "A Mac is always 'desktop'; there is no server profile for it."
  find_checkout

  say ""
  say "${CYAN}═══ DotFiles bootstrap ($SYSTEM) ═══════════════════════${RESET}"
  [ "$DRY_RUN" = 0 ] || say "  ${YELLOW}DRY RUN${RESET} ${DIM}nothing will be changed${RESET}"
  check_network
  base_tools
  get_checkout
  find_profile
  say "     profile: $KIND"
  # After the clone, because the checkout knows the profile, and a server needs no AUR.
  if [ "$SYSTEM:$KIND" = arch:desktop ]; then get_paru; fi
  run_setup
  case "$SYSTEM:$KIND" in
    arch:desktop) run_part system-setup "system services, login screen, drivers" ;;
    macos:*) if [ "$YES" = 1 ]; then run_part macos-defaults "Mac settings" --yes; else run_part macos-defaults "Mac settings"; fi ;;
  esac
  [ "$SYSTEM" = macos ] || login_shell
  list_manual

  say ""
  if [ "${#PROBLEMS[@]}" -gt 0 ]; then
    say "  ${RED}Not everything worked:${RESET}"
    for p in "${PROBLEMS[@]}"; do say "  ${RED}✖${RESET}  $p"; done
    say "  Run this again when that is fixed; it continues with what is missing."
    return 1
  fi
  if [ "$DRY_RUN" = 1 ]; then say "  ${GREEN}Dry run finished.${RESET} Nothing was changed."
  else say "  ${GREEN}Done.${RESET}"; fi
}

main() {
  local a self
  COMMAND=run; PROFILE=""; DIR_ASKED=""; REF=""; YES=0; DRY_RUN=0; SEED_DIR=""
  TMP=""; DIR=""; WHY=""; KIND=""; PARTS=""
  TODO=(); PROBLEMS=()
  # The tests point /etc, /run, /sys, /dev and /opt somewhere else with this one variable.
  # Never as root: a value left in the environment would make the checks look at a made-up
  # machine while the commands change the real one.
  ROOT="${DOTFILES_TEST_ROOT:-}"

  for a in "$@"; do case "$a" in -h|--help) usage; return 0 ;; esac; done
  case "${1:-}" in install|seed) COMMAND="$1"; shift ;; esac
  if [ -n "$ROOT" ] && is_root; then stop 2 "DOTFILES_TEST_ROOT is only for the tests and is refused for root."; fi
  find_system
  if [ "$COMMAND:$SYSTEM" = install:macos ]; then
    stop 2 "install erases a disk and never runs on macOS. Nothing was done." \
      "How to make the sticks for another machine, or start over with a Mac:  bash bootstrap.sh --help"
  fi

  while [ $# -gt 0 ]; do
    case "$COMMAND:$1" in
      run:--profile|run:--dir|*:--ref)
        [ -n "${2:-}" ] || try_help "$1 needs a value"
        case "$1" in --profile) PROFILE="$2" ;; --dir) DIR_ASKED="$2" ;; --ref) REF="$2" ;; esac
        shift ;;
      run:--yes) YES=1 ;;
      run:--dry-run|install:--dry-run) DRY_RUN=1 ;;
      *:-*) try_help "unknown option for this command: $1" ;;
      seed:*) [ -z "$SEED_DIR" ] || try_help "seed takes one folder"; SEED_DIR="$1" ;;
      *) try_help "unknown command: $1" ;;
    esac
    shift
  done
  case "$PROFILE" in ""|desktop|server) ;; *) try_help "--profile must be desktop or server, not '$PROFILE'" ;; esac
  case "$REF" in -*) try_help "--ref must be a branch or a tag, not '$REF'" ;; esac
  case "$DIR_ASKED" in ""|/*) ;; *) DIR_ASKED="$PWD/$DIR_ASKED" ;; esac
  [ "$COMMAND" != seed ] || [ -n "$SEED_DIR" ] || try_help "seed needs the folder of the stick, for example /Volumes/CIDATA"

  [ "$SYSTEM" != unknown ] || stop 2 "This script knows macOS, Arch Linux and Ubuntu, and this is none of them. Nothing was done."
  self="$(real_path "${BASH_SOURCE[0]}")" || self="$PWD/bootstrap.sh"
  SELF_DIR="$(parent "$self")"
  "cmd_$COMMAND"
}

# In braces, so that a last line that was cut is a syntax error and not a shorter command.
{ main "$@"; exit $?; }
