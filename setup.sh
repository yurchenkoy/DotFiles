#!/usr/bin/env zsh
# setup.sh — the one command that takes a machine to the state this repo describes.
# Safe to re-run at any time: every step looks first and only does what is missing.
#
#   1. packages     Arch: packages/arch.txt (pacman) + packages/aur.txt (paru)
#                   Ubuntu: packages/ubuntu.txt (apt) + packages/releases.txt (pinned
#                   downloads), and Rex on a server
#                   macOS: packages/Brewfile (brew bundle)
#   2. links        scripts/dotfiles-distribute: deploy the manifest, remove stale links
#   3. zsh plugins  Linux: the pinned checkouts in packages/zsh-plugins.txt
#   4. theme        Linux desktop: scripts/theme-apply (Hyprland does not start without it)
#   5. fsh theme    fast-theme XDG:tokyodark, when the theme cache is missing or old
#   6. prints what it cannot do: the steps that need root, a login or a GUI
#
# Usage: ./setup.sh [--profile desktop|server] [--check | --dry-run] [--no-packages] [--yes]
#   --profile P    what this Linux machine is: "desktop" gets everything, "server" only the
#                  shell, git, editor and Rex. Remembered, so it is needed once; a machine
#                  that was never told is a desktop on Arch or when it already has one, else
#                  a server. Going from desktop to server removes the desktop links.
#   --check        report link drift only (dotfiles-distribute --check); exit 1 on drift
#   --dry-run      show what every step would do; change nothing
#   --no-packages  skip step 1
#   --yes          do not ask before applying the link plan
# Exit: 0 ok · 1 a step did not complete (--check: drift) · 2 bad usage · 3 link plan declined
set -uo pipefail

REPO_DIR="${0:A:h}"
source "$REPO_DIR/scripts/lib/config-map.zsh"

CHECK=0; DRY_RUN=0; PACKAGES=1; YES=0
while (( $# )); do
  case "$1" in
    --profile)
      [[ -n "${2:-}" ]] || { print -u2 -r -- "  ✖  --profile needs a value: desktop or server"; exit 2; }
      DOTFILES_PROFILE="$2"; shift ;;
    --check)       CHECK=1 ;;
    --dry-run)     DRY_RUN=1 ;;
    --no-packages) PACKAGES=0 ;;
    --yes)         YES=1 ;;
    -h|--help)     sed -n '2,/^set -uo/{/^set -uo/d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
    *) print -u2 -r -- "  ✖  unknown flag: $1 (try --help)"; exit 2 ;;
  esac
  shift
done
(( CHECK && DRY_RUN )) && { print -u2 -r -- "  ✖  --check and --dry-run are separate modes; pick one"; exit 2; }
OS="$(df_os)" || exit 2
# Exported, so that dotfiles-distribute deploys for the profile decided here. It is also the
# one that remembers it, once the links are in place.
PROFILE="$(df_profile "$OS")" || exit 2
export DOTFILES_PROFILE="$PROFILE"

(( CHECK )) && exec "$REPO_DIR/scripts/dotfiles-distribute" --check

GREEN=$'\033[0;32m'; CYAN=$'\033[0;36m'; YELLOW=$'\033[1;33m'; RED=$'\033[0;31m'; DIM=$'\033[2m'; RESET=$'\033[0m'
say()  { print -r -- "$@"; }
step() { say ""; say "${CYAN}── $1 ──${RESET}"; }
ok()   { say "  ${GREEN}✔${RESET}  $1"; }
warn() { say "  ${YELLOW}⚠${RESET}  $1"; }
would() { say "  ${YELLOW}would${RESET} $1"; }
typeset -a TODO=()        # manual steps to print at the end
PROBLEMS=0                # steps that did not complete
problem() { say "  ${RED}✖${RESET}  $1"; PROBLEMS=$(( PROBLEMS + 1 )); }

say ""
say "${CYAN}═══ DotFiles setup ($OS, $PROFILE) ═══════════════════════${RESET}"
say "  ${DIM}repo: $REPO_DIR${RESET}"
(( DRY_RUN )) && say "  ${YELLOW}DRY RUN${RESET} ${DIM}nothing will be changed${RESET}"

# read_list <file>: one entry per line, `#` comments and blank lines dropped.
read_list() {
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%\#*}"; line="${line//[[:space:]]/}"
    [[ -n "$line" ]] && print -r -- "$line"
  done < "$1"
  return 0
}

# ── 1. packages ───────────────────────────────────────────────────────────────
as_root() { if (( EUID == 0 )); then "$@"; else sudo "$@"; fi; }
# apt waits for the lock of an install when asked to, but never for the one of an update,
# and a fresh server may be updating its lists by itself.
apt_update() {
  local try err
  for try in {1..20}; do
    { err="$(as_root apt-get update 2>&1 >&3)" && return 0; } 3>&1
    [[ "$err" == *lists/lock* ]] || break
    say "  waiting for the system's own update to finish ($try of 20)"
    sleep 15
  done
  print -r -- "$err" >&2
  return 1
}

# Ubuntu: what apt has.
apt_packages() {
  local p candidate
  local -a want=( ${(f)"$(read_list "$REPO_DIR/packages/ubuntu.txt")"} ) missing=() unknown=() found=()
  # DOTFILES_OS_RELEASE is for the tests, like DOTFILES_OS.
  local release="$( . "${DOTFILES_OS_RELEASE:-/etc/os-release}" 2>/dev/null; print -r -- "${ID:-unknown} ${VERSION_ID:-}")"
  # Ubuntu's versions are all NN.NN, so comparing them as text is right.
  if [[ "$release" != "ubuntu "* || "${release#ubuntu }" < 26.04 ]]; then
    warn "this is $release; the package list is only tested on Ubuntu 26.04 and later"
  fi
  for p in "${want[@]}"; do
    [[ "$(dpkg-query -W -f='${Status}' "$p" 2>/dev/null)" == "install ok installed" ]] || missing+=("$p")
  done
  if (( ${#missing[@]} == 0 )); then ok "apt: all ${#want[@]} installed"; return; fi
  if (( DRY_RUN )); then would "run: sudo apt-get update, then sudo apt-get install -y ${missing[*]}"; return; fi

  # The update comes first: without package lists apt has no candidate for anything.
  apt_update || problem "apt-get update did not finish; going on with the package lists that are there"
  # One name apt does not know would make it refuse the whole list.
  for p in "${missing[@]}"; do
    candidate="$(LC_ALL=C apt-cache policy "$p" 2>/dev/null | sed -n 's/^ *Candidate: *//p')"
    if [[ -n "$candidate" && "$candidate" != "(none)" ]]; then found+=("$p"); else unknown+=("$p"); fi
  done
  (( ${#unknown[@]} )) && problem "apt has no package named: ${unknown[*]} (is \`universe\` enabled? see: apt-cache policy ${unknown[1]})"
  (( ${#found[@]} )) || return
  say "  installing: ${found[*]}"
  # A fresh server may be busy with its automatic updates: wait for the lock.
  as_root apt-get -o DPkg::Lock::Timeout=300 install -y "${found[@]}" && ok "apt packages installed" \
    || problem "apt-get did not finish. Fix that and re-run, or skip with --no-packages."
}

# Ubuntu: the pinned downloads of packages/releases.txt, without root.
RELEASES="$HOME/.local/share/dotfiles/releases"
pinned_releases() {
  local machine name version arch url sha bin
  local -A seen=() matched=()
  machine="$(dpkg --print-architecture)"
  while read -r name version arch url sha bin; do
    [[ -z "$name" || "$name" == \#* ]] && continue
    seen[$name]=1
    [[ "$arch" == "$machine" ]] || continue
    matched[$name]=1
    unpack_release "$name $version" "$RELEASES/$name-$version" "$url" "$sha" "$bin" \
      && link_release "$name $version" "$RELEASES/$name-$version/$bin"
  done < "$REPO_DIR/packages/releases.txt"
  for name in "${(@k)seen}"; do
    [[ -n "${matched[$name]:-}" ]] || problem "$name: packages/releases.txt has no build for $machine"
  done
}
# unpack_release <label> <dir> <url> <sha256> <binary>: fails when <dir> does not hold the
# release afterwards. It is moved into place whole, so <dir> is complete or not there.
unpack_release() {
  local label="$1" dir="$2" url="$3" sha="$4" bin="$5" tmp sum
  if [[ -x "$dir/$bin" ]]; then ok "$label"; return 0; fi
  if (( DRY_RUN )); then would "download $label from $url into $dir"; return 0; fi
  mkdir -p "$RELEASES" && tmp="$(mktemp -d "$RELEASES/.new.XXXXXX")" || { problem "$label: cannot write to $RELEASES"; return 1; }
  {
    curl -fsSL --retry 2 -o "$tmp/archive" "$url" || { problem "$label: could not download $url. Re-run ./setup.sh later."; return 1; }
    sum="$(sha256sum "$tmp/archive")"; sum="${sum%% *}"
    if [[ "$sum" != "$sha" ]]; then
      problem "$label: wrong checksum, nothing installed. $url has $sum, packages/releases.txt says $sha"; return 1
    fi
    mkdir "$tmp/new" && tar -xzf "$tmp/archive" -C "$tmp/new" && [[ -x "$tmp/new/$bin" ]] \
      || { problem "$label: the archive did not unpack to $bin"; return 1; }
    rm -rf "$dir" && mv "$tmp/new" "$dir" || { problem "$label: could not move it to $dir"; return 1; }
    ok "$label downloaded, checksum right"
  } always { rm -rf "$tmp"; }
}
# link_release <label> <binary>: into ~/.local/bin, unless something of the user's is there.
link_release() {
  local link="$HOME/.local/bin/${2:t}"
  [[ -L "$link" && "$(readlink "$link")" == "$2" ]] && return
  if [[ -e "$link" || -L "$link" ]] && [[ "$(readlink "$link")" != "$RELEASES"/* ]]; then
    problem "$1: $link is not from here, so it was left alone; move it away and re-run"
  elif (( DRY_RUN )); then would "link $link to it"
  else mkdir -p "${link:h}" && ln -sfn "$2" "$link" && ok "linked $link"; fi
}

# Ubuntu installs fd as `fdfind`, because another package had the name first.
fd_name() {
  local link="$HOME/.local/bin/fd" fdfind
  rehash
  [[ -e "$link" ]] || (( $+commands[fd] )) && return
  if (( DRY_RUN )); then would "link $link to fdfind"; return; fi
  fdfind="$(whence -p fdfind)" || return     # not installed: apt_packages said so
  mkdir -p "${link:h}" && ln -sfn "$fdfind" "$link" && ok "linked $link to fdfind"
}

# A server is worked on through Rex, reached over SSH: a server of the user's own that
# listens on nothing but a socket, starts at boot and outlives the login.
REX_INSTALLER="https://pkgs.superlogical.com/rex/install.sh"
# Ubuntu has another program of that name, a Perl tool that calls itself (R)?ex.
other_rex() { [[ "$(rex -v </dev/null 2>&1)" == *'(R)?ex'* ]]; }
rex_at_boot() {
  systemctl --user is-enabled --quiet rex.socket 2>/dev/null &&
    [[ "$(loginctl show-user "$USERNAME" --property=Linger --value 2>/dev/null)" == yes ]]
}
rex_server() {
  local tmp rc
  rehash
  if (( ! $+commands[rex] )); then
    if (( DRY_RUN )); then would "run $REX_INSTALLER (adds Rex's apt repository), then rex server install"; return; fi
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/rex-install.XXXXXX")" || { problem "Rex: no temporary directory"; return; }
    # To a file first: a download that breaks off must not run half a script.
    curl -fsSL --retry 2 -o "$tmp/install.sh" "$REX_INSTALLER" && sh "$tmp/install.sh"; rc=$?
    rm -rf "$tmp"
    (( rc == 0 )) || { problem "Rex was not installed (see above). Re-run ./setup.sh to try again."; return; }
    rehash
    (( $+commands[rex] )) || { problem "Rex's installer finished, but there is no \`rex\` on the PATH"; return; }
  fi
  if other_rex; then
    problem "\`rex\` is Ubuntu's unrelated package (R)?ex, not the terminal. Remove it (sudo apt-get remove rex) and re-run; if it comes back, see: apt-cache policy rex"
    return
  fi
  if rex_at_boot; then ok "Rex runs at boot"
  elif (( DRY_RUN )); then would "run: rex server install"
  elif ! rex server install; then problem "\`rex server install\` failed (see above): Rex does not start at boot"
  elif rex_at_boot; then ok "Rex runs at boot"
  else problem "\`rex server install\` finished, but Rex would not start at boot. Try: sudo loginctl enable-linger $USERNAME"; fi
}

if (( ! PACKAGES )); then
  step "packages"; say "  ${DIM}skipped (--no-packages)${RESET}"
elif [[ "$OS" == linux ]] && (( ! $+commands[pacman] && $+commands[apt-get] )); then
  step "packages (apt + pinned releases)"
  apt_packages
  pinned_releases
  fd_name
  [[ "$PROFILE" == server ]] && { step "Rex"; rex_server; }
elif [[ "$OS" == linux ]]; then
  step "packages (pacman + AUR)"
  if (( ! $+commands[pacman] )); then
    warn "neither pacman nor apt-get found: the package lists are for Arch and Ubuntu. Install their contents by hand."
    TODO+=("install the packages in packages/arch.txt and packages/aur.txt with this distro's tools")
  elif [[ "$PROFILE" == server ]]; then
    # Both lists are the desktop's. Ubuntu is the server this repo knows.
    warn "the Arch lists are for a desktop, so nothing was installed for this server"
    TODO+=("install the part \"shell and CLI\" of packages/arch.txt by hand")
  else
    # pacman -T prints the entries nothing installed satisfies (it knows `provides`,
    # so waybar-git counts as waybar). It exits non-zero when it prints any.
    native=( ${(f)"$(read_list "$REPO_DIR/packages/arch.txt")"} )
    missing=( ${(f)"$(pacman -T "${native[@]}" 2>/dev/null)"} )
    if (( ${#missing[@]} == 0 )); then ok "official: all ${#native[@]} installed"
    elif (( DRY_RUN )); then would "run: sudo pacman -S --needed ${missing[*]}"
    else
      say "  installing: ${missing[*]}"
      if (( EUID == 0 )); then pacman -S --needed "${missing[@]}"; else sudo pacman -S --needed "${missing[@]}"; fi \
        && ok "official packages installed" \
        || { problem "pacman did not finish. Fix that and re-run, or skip with --no-packages."; }
    fi

    aur=( ${(f)"$(read_list "$REPO_DIR/packages/aur.txt")"} )
    missing=( ${(f)"$(pacman -T "${aur[@]}" 2>/dev/null)"} )
    if (( ${#missing[@]} == 0 )); then ok "AUR: all ${#aur[@]} installed"
    elif (( ! $+commands[paru] )); then
      warn "paru not found, so these AUR packages were not installed: ${missing[*]}"
      TODO+=("install paru (https://aur.archlinux.org/packages/paru: needs base-devel, then git clone + makepkg -si), then re-run ./setup.sh")
    elif (( DRY_RUN )); then would "run: paru -S --needed ${missing[*]}"
    else
      say "  installing from the AUR: ${missing[*]}"
      paru -S --needed "${missing[@]}" && ok "AUR packages installed" \
        || { problem "paru did not finish. Fix that and re-run, or skip with --no-packages."; }
    fi
  fi
else
  step "packages (Homebrew)"
  # A fresh Mac has brew installed but not on PATH yet.
  if (( ! $+commands[brew] )); then
    for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
      [[ -x "$b" ]] && { path=("${b:h}" $path); break; }
    done
  fi
  if (( ! $+commands[brew] )); then
    problem "Homebrew not found. Install it, then re-run ./setup.sh:"
    say '       /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"'
  elif brew bundle check --file="$REPO_DIR/packages/Brewfile" >/dev/null 2>&1; then
    ok "Brewfile: everything installed"
  elif (( DRY_RUN )); then would "run: brew bundle --file=$REPO_DIR/packages/Brewfile"
  else
    brew bundle --file="$REPO_DIR/packages/Brewfile" && ok "Brewfile installed" \
      || { problem "brew bundle did not finish. Fix that and re-run, or skip with --no-packages."; }
  fi
fi

# ── 2. links ──────────────────────────────────────────────────────────────────
dist_flags=()
(( DRY_RUN )) && dist_flags+=(--dry-run)
(( YES ))     && dist_flags+=(--yes)
"$REPO_DIR/scripts/dotfiles-distribute" "${dist_flags[@]}"
rc=$?
if (( rc == 3 )); then say ""; say "  Stopped: the link plan was not applied, so the later steps were not run."; exit 3
elif (( rc != 0 )); then say ""; say "  ${RED}✖${RESET}  dotfiles-distribute failed (exit $rc); the later steps were not run."; exit 1
fi

step "per-machine files"
# ~/.gitconfig must be a plain file, not a symlink, so gh and `git config --global`
# write there instead of into the repo's tracked config (~/.config/git/config).
if [[ -e "$HOME/.gitconfig" ]]; then ok "per-machine git config: ~/.gitconfig"
elif (( DRY_RUN )); then would "create an empty ~/.gitconfig"
else touch "$HOME/.gitconfig" && ok "created per-machine git config: ~/.gitconfig"; fi
# activate / venv (zsh) keep their virtualenvs here.
VENV_DIR="$HOME/Documents/PythonEnvs"
if [[ -d "$VENV_DIR" ]]; then ok "python venv home: $VENV_DIR"
elif (( DRY_RUN )); then would "create $VENV_DIR"
else mkdir -p "$VENV_DIR" && ok "created python venv home: $VENV_DIR"; fi

# ── 3. zsh plugins (Linux) ────────────────────────────────────────────────────
if [[ "$OS" == linux ]]; then
  step "zsh plugins (pinned)"
  PLUG="$HOME/.local/share/zsh/plugins"
  while read -r name url sha; do
    [[ -z "$name" || "$name" == \#* ]] && continue
    dir="$PLUG/$name"
    # Explicit --git-dir/--work-tree: git must never go looking for a repository in a
    # parent directory and act on that one instead.
    pg() { git --git-dir="$dir/.git" --work-tree="$dir" -c advice.detachedHead=false "$@" </dev/null; }
    if [[ -d "$dir/.git" ]]; then
      cur="$(pg rev-parse --verify -q HEAD 2>/dev/null)"
      if [[ "$cur" == "$sha" ]]; then ok "$name at ${sha[1,12]}"
      elif (( DRY_RUN )); then would "move $name from ${cur[1,12]:-nothing} to ${sha[1,12]}"
      elif pg fetch -q --depth=1 "$url" "$sha" && pg checkout -q --detach "$sha"; then
        ok "$name moved to ${sha[1,12]}"
      else problem "$name: could not check out $sha in $dir (offline, or local changes in the way)"; fi
    elif [[ -e "$dir" ]]; then
      problem "$name: $dir exists but is not a git checkout; move it away and re-run"
    elif (( DRY_RUN )); then would "clone $name at ${sha[1,12]} into $dir"
    elif mkdir -p "$dir" && git init -q "$dir" </dev/null && pg remote add origin "$url" \
         && pg fetch -q --depth=1 "$url" "$sha" && pg checkout -q --detach "$sha"; then
      ok "$name cloned at ${sha[1,12]}"
    else problem "$name: could not clone $url at $sha (offline?). Re-run ./setup.sh later."; fi
  done < "$REPO_DIR/packages/zsh-plugins.txt"
fi

# ── 4. desktop theme (Linux desktop) ──────────────────────────────────────────
if [[ "$OS" == linux && "$PROFILE" == desktop ]]; then
  step "desktop theme"
  if (( DRY_RUN )); then would "run scripts/theme-apply (writes the colour fragments under ~/.config)"
  else "$REPO_DIR/scripts/theme-apply" | sed 's/^/  /' || problem "theme-apply failed: Hyprland will not start without ~/.config/hypr/colors.lua"; fi
fi

# ── 5. fast-syntax-highlighting theme ─────────────────────────────────────────
step "fsh theme"
# Runs in a clean zsh: load the plugin the way the shell config does, then let
# fast-theme regenerate its cache, but only when the cache is missing or older than
# the tracked theme. Exit 10: nothing to do. Exit 11: plugin not installed.
fsh_theme() {
  zsh -f -c '
    source "$1" || exit 11
    [[ -r "$ZSH_PLUGIN_FSH" ]] || exit 11
    source "$ZSH_PLUGIN_FSH" || exit 11
    ini="${XDG_CONFIG_HOME:-$HOME/.config}/fsh/tokyodark.ini"
    cur="$FAST_WORK_DIR/current_theme.zsh"
    [[ -e "$cur" && ! "$ini" -nt "$cur" ]] && exit 10
    [[ "$2" == dry ]] && exit 0
    fast-theme -q XDG:tokyodark
  ' zsh "$REPO_DIR/configs/zsh/os-$OS.zsh" "$1" 2>/dev/null
}
if (( DRY_RUN )); then
  fsh_theme dry; rc=$?
  case $rc in 10) ok "tokyodark theme cache is current" ;; 0) would "run: fast-theme XDG:tokyodark" ;;
    *) would "run: fast-theme XDG:tokyodark (once the plugin is installed)" ;; esac
else
  fsh_theme run; rc=$?
  case $rc in
    0)  ok "applied tokyodark (fast-theme XDG:tokyodark)" ;;
    10) ok "tokyodark theme cache is current" ;;
    11) problem "fast-syntax-highlighting is not installed, so its theme was not applied" ;;
    *)  problem "fast-theme XDG:tokyodark failed (exit $rc)" ;;
  esac
fi

# ── 6. what is left ───────────────────────────────────────────────────────────
if [[ "$OS" == linux ]]; then
  # bootstrap.sh does these two itself, right after this script.
  [[ "${${SHELL:-}:t}" == zsh || -n "${DOTFILES_BOOTSTRAP:-}" ]] || TODO+=("make zsh the login shell: chsh -s \"\$(command -v zsh)\"")
  [[ "$PROFILE" == desktop && -z "${DOTFILES_BOOTSTRAP:-}" ]] && TODO+=(
    "greetd: sudo systemctl enable greetd, and the tuigreet command in /etc/greetd/config.toml (README → tuigreet theme)"
  )
  if [[ "$PROFILE" == desktop ]]; then TODO+=(
    "Proton Pass: enable its SSH agent and unlock the vault (commit signing)"
    "gh auth login (answer Yes to \"Authenticate Git with your GitHub credentials?\")"
    "optional: a wallpaper at ~/Pictures/Wallpapers/tokyonight.jpg (otherwise a solid colour)"
  )
  else TODO+=(
    "gh auth login (answer Yes to \"Authenticate Git with your GitHub credentials?\")"
    "commits here are signed with the key of the computer you come from: run \`rex forward ssh-agent\` there, or connect with ssh -A. Without the key: git config --global commit.gpgsign false"
  ); fi
else
  TODO+=(
    "chmod go-w \"\$(brew --prefix)/share\" \"\$(brew --prefix)/share/zsh-completions\"   (once; silences compinit's insecure-directories warning)"
    "Proton Pass: enable its SSH agent and unlock the vault (commit signing)"
    "gh auth login (answer Yes to \"Authenticate Git with your GitHub credentials?\")"
  )
  # Alfred is not a record: its own preferences-folder setting points at the repo. It
  # names the bundle it uses in prefs.json ("current"); say nothing once that is ours.
  alfred_prefs="$HOME/Library/Application Support/Alfred/prefs.json"
  alfred_bundle="$REPO_DIR/configs/alfred/Alfred.alfredpreferences"
  alfred_current=""
  [[ -r "$alfred_prefs" ]] && command -v jq &>/dev/null &&
    alfred_current="$(jq -r '.current // empty' "$alfred_prefs" 2>/dev/null)"
  # Compared resolved: either path may run through a symlink (/tmp, a linked clone).
  if [[ -z "$alfred_current" || "${alfred_current:A}" != "${alfred_bundle:A}" ]]; then
    TODO+=("Alfred: Settings → Advanced → Set preferences folder → $REPO_DIR/configs/alfred (once per Mac); then set the hotkey and theme there, which Alfred keeps per Mac")
  fi
fi
step "left for you (needs root, a login or a GUI; skip what is already done)"
for t in "${TODO[@]}"; do say "  •  $t"; done
# Generated files from the old configs/{common,linux,macos} layout are not tracked, so
# git leaves them behind when the tree moves.
for d in "$REPO_DIR"/configs/{common,linux,macos}; do
  [[ -d "$d" ]] && say "  •  leftover from the old layout, safe to delete: rm -r ${(q-)d}"
done

say ""
if (( PROBLEMS )); then say "  ${RED}$PROBLEMS step(s) did not complete${RESET}: see ✖ above, then re-run ./setup.sh."; exit 1; fi
(( DRY_RUN )) && { say "  ${GREEN}Dry run finished.${RESET} Nothing was changed."; exit 0; }
say "  ${GREEN}Done.${RESET} Open a new shell (or: exec zsh) to pick up shell changes."
