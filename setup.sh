#!/usr/bin/env zsh
# setup.sh — the one command that takes a machine to the state this repo describes.
# Safe to re-run at any time: every step looks first and only does what is missing.
#
#   1. packages     Arch: packages/arch.txt (pacman) + packages/aur.txt (paru)
#                   macOS: packages/Brewfile (brew bundle)
#   2. links        scripts/dotfiles-distribute: deploy the manifest, remove stale links
#   3. zsh plugins  Linux: the pinned checkouts in packages/zsh-plugins.txt
#   4. theme        Linux: scripts/theme-apply (Hyprland does not start without it)
#   5. fsh theme    fast-theme XDG:tokyodark, when the theme cache is missing or old
#   6. prints what it cannot do: the steps that need root, a login or a GUI
#
# Usage: ./setup.sh [--check | --dry-run] [--no-packages] [--yes]
#   --check        report link drift only (dotfiles-distribute --check); exit 1 on drift
#   --dry-run      show what every step would do; change nothing
#   --no-packages  skip step 1
#   --yes          do not ask before applying the link plan
set -uo pipefail

REPO_DIR="${0:A:h}"
source "$REPO_DIR/scripts/lib/config-map.zsh"

CHECK=0; DRY_RUN=0; PACKAGES=1; YES=0
for a in "$@"; do
  case "$a" in
    --check)       CHECK=1 ;;
    --dry-run)     DRY_RUN=1 ;;
    --no-packages) PACKAGES=0 ;;
    --yes)         YES=1 ;;
    -h|--help)     sed -n '2,/^set -uo/{/^set -uo/d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
    *) print -u2 -r -- "  ✖  unknown flag: $a (try --help)"; exit 2 ;;
  esac
done
(( CHECK && DRY_RUN )) && { print -u2 -r -- "  ✖  --check and --dry-run are separate modes; pick one"; exit 2; }
OS="$(df_os)" || exit 2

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
say "${CYAN}═══ DotFiles setup ($OS) ═══════════════════════${RESET}"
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
if (( ! PACKAGES )); then
  step "packages"; say "  ${DIM}skipped (--no-packages)${RESET}"
elif [[ "$OS" == linux ]]; then
  step "packages (pacman + AUR)"
  if (( ! $+commands[pacman] )); then
    warn "pacman not found: the package lists are for Arch. Install their contents by hand."
    TODO+=("install the packages in packages/arch.txt and packages/aur.txt with this distro's tools")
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

# ── 4. desktop theme (Linux) ──────────────────────────────────────────────────
if [[ "$OS" == linux ]]; then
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
  [[ "${${SHELL:-}:t}" == zsh ]] || TODO+=("make zsh the login shell: chsh -s \"\$(command -v zsh)\"")
  TODO+=(
    "greetd: sudo systemctl enable greetd, and the tuigreet command in /etc/greetd/config.toml (README → tuigreet theme)"
    "Proton Pass: enable its SSH agent and unlock the vault (commit signing)"
    "gh auth login (answer Yes to \"Authenticate Git with your GitHub credentials?\")"
    "optional: a wallpaper at ~/Pictures/Wallpapers/tokyonight.jpg (otherwise a solid colour)"
  )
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
