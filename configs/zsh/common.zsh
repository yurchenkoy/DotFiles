export EDITOR="nvim"
export VISUAL="nvim"
export MANPAGER="nvim +Man!"   # read man pages in nvim (K / Ctrl-] follows page refs)

# Claude's Ctrl+G (configs/nvim/bin/claude-draft). "view" (the default, also when unset):
# the conversation view in Claude's place, and Ctrl+G in Claude while its view is up
# brings Claude back; ⌘G still gives the prompt. "prompt": the prompt in a Neovim beside
# Claude, as ⌘G. For one try: CLAUDE_DRAFT_CTRL_G=prompt claude
export CLAUDE_DRAFT_CTRL_G=view

# Proton Pass desktop app's SSH agent (serves keys while the vault is unlocked).
# This covers terminals on both OSes; on Linux, hyprland.lua sets it for GUI apps.
# On a Linux machine without Proton Pass (a server), an agent that is already set stays:
# it is the forwarded one of ssh -A or of `rex forward ssh-agent`, and Rex gives every
# terminal a socket of its own that a new value here would cut off. Not on a Mac: launchd
# always sets one there, and it is not the one with the keys.
if [[ "$OSTYPE" == darwin* || -z "${SSH_AUTH_SOCK:-}" || -e "$HOME/.ssh/proton-pass-ssh-agent.sock" ]]; then
  export SSH_AUTH_SOCK="$HOME/.ssh/proton-pass-ssh-agent.sock"
fi

# zsh chooses its line-editor keymap from $EDITOR/$VISUAL: because "nvim"
# contains the substring "vi", zsh would otherwise default to VI mode at the
# prompt (main -> viins). That splits editing into insert/command modes, adds an
# ESC-disambiguation delay to the arrow keys, and leaves Tab undefined in vicmd.
# Force emacs-style editing explicitly. (This does not affect nvim as the editor.)
bindkey -e

# Plugin source paths come from the OS fragment ($ZSH_PLUGIN_*): os-linux.zsh / os-macos.zsh.

# --- .NET global tools (csharp-ls, dotnet-ef) ---
# The macOS installer adds a literal "~/.dotnet/tools" to PATH via /etc/paths.d,
# which nothing expands, so the tools are not found without this.
export PATH="$HOME/.dotnet/tools:$PATH"

# --- Python related ---
# (macOS aliased python -> python3.11; on Arch the system `python` is the current
# release, so no alias is needed.)
export PATH="$HOME/.local/bin:$PATH"
WORK_VENVS="$HOME/Documents/PythonEnvs"

activate() {
  if [ -z "$1" ]; then
    echo "Usage: pythonenv <env-name>"
    return 1
  fi

  local env_path="$WORK_VENVS/$1"

  if [ ! -d "$env_path" ]; then
    echo "Environment not found: $env_path"
    return 1
  fi

  source "$env_path/bin/activate"
}

# venv — manage Python virtualenvs under $WORK_VENVS.
#   venv -c <name> [python]   create        venv -r <name>   remove (with confirm)
#   venv -l                   list          venv -h          help
# [python] is the interpreter to build it from (python3.13, /path/to/python3, …).
# Default python3.11 (Brewfile's python@3.11), else python3 — not plain python3 first:
# on macOS that is Apple's 3.9 in /usr/bin, ahead of Homebrew on PATH.
venv() {
  local name="$2"
  # Reject anything that would escape $WORK_VENVS (slashes, ..).
  local _bad_name='name must be a bare env name (no / or ..)'

  case "$1" in
    -l|--list)
      echo "Root: $WORK_VENVS"
      local d found=0
      for d in "$WORK_VENVS"/*(/N); do        # (/) dirs only, (N) no-match => empty
        [ -f "$d/bin/activate" ] || continue  # only real venvs
        echo "  ${d:t}  ($(sed -n 's/^version[_info]* = //p' "$d/pyvenv.cfg" | head -1))"
        found=1
      done
      [ "$found" -eq 0 ] && echo "  (no environments yet)"
      ;;

    -c|--create)
      [ -z "$name" ] && { echo "Usage: venv -c <env-name> [python]"; return 1; }
      case "$name" in */*|..) echo "venv: $_bad_name"; return 1;; esac
      local env_path="$WORK_VENVS/$name"
      if [ -d "$env_path" ]; then
        echo "Environment already exists: $env_path"
        return 1
      fi
      local py="$3"
      if [ -z "$py" ]; then
        (( $+commands[python3.11] )) && py=python3.11 || py=python3
      fi
      (( $+commands[$py] )) || [ -x "$py" ] || { echo "venv: no interpreter '$py'"; return 1; }
      mkdir -p "$WORK_VENVS"
      "$py" -m venv --upgrade-deps "$env_path" || return 1
      echo "Created $env_path with $("$env_path/bin/python" --version) — run: activate $name"
      ;;

    -r|--remove)
      [ -z "$name" ] && { echo "Usage: venv -r <env-name>"; return 1; }
      case "$name" in */*|..) echo "venv: $_bad_name"; return 1;; esac
      local env_path="$WORK_VENVS/$name"
      if [ ! -f "$env_path/bin/activate" ]; then
        echo "Not a virtualenv: $env_path"
        return 1
      fi
      local reply
      read -r "reply?Remove $env_path? [y/N] "
      case "$reply" in
        y|Y) rm -rf "$env_path" && echo "Removed $env_path" ;;
        *)   echo "Cancelled." ;;
      esac
      ;;

    ""|-h|--help)
      print -r -- "Usage: venv <command>
  -c, --create <name> [python]
                        create a new virtualenv (default python3.11, else python3)
  -r, --remove <name>   delete an existing virtualenv (asks first)
  -l, --list            list environments under \$WORK_VENVS"
      ;;

    *)
      echo "venv: unknown option '$1' (try: venv -h)"
      return 1
      ;;
  esac
}

# --- END ---

# --- ESP-IDF ---
# get_idf [version-name] — activate an ESP-IDF install made by EIM (default v6.1) in
# this shell, so idf.py, the RISC-V toolchain and OpenOCD are on PATH. nvim does not
# need it: esp-idf.lua activates ESP-IDF itself when an ESP-IDF project file is opened.
# Sources EIM's activation script when it is found; otherwise falls back to
# `eim shell`, which opens a nested shell (leave it with `exit`).
get_idf() {
  local name="${1:-v6.1}" script
  # brace expansion, not a (tools/|) glob group: zsh rejects / inside glob groups
  script=( $HOME/.espressif/{tools/,}activate_idf_${name}*.sh(N) )
  if (( $#script )); then
    source "$script[1]" && echo "ESP-IDF $name active ($script[1])"
  elif (( $+commands[eim] )); then
    eim shell "$name"
  else
    echo "get_idf: no EIM activation script for $name under ~/.espressif, and no eim"
    return 1
  fi
}

# --- Aliases ---
alias ls='eza'

# --- Initialize Completions ---
# zsh-completions ships extra completion functions in its src/ dir; add it to
# fpath before compinit so they're picked up.
fpath=("$ZSH_COMPLETIONS_FPATH" $fpath)
autoload -Uz compinit
compinit

# Case-insensitive completion (lowercase matches Uppercase)
zstyle ':completion:*' matcher-list 'm:{a-z}={A-Z}' 'm:{a-zA-Z}={A-Za-z}'

# --- Remove / from WORDCHARS (deletion stops at path separators) ---
WORDCHARS='*?_-.[]~=&;!#$%^(){}<>'

# Cmd+Backspace sends ^U (xremap on Linux, Ghostty's default on macOS). zsh's emacs
# default is kill-whole-line; rebind so it deletes only left of the cursor, as in a
# macOS text field.
bindkey '^U' backward-kill-line


# ─────────────────────────────────────────────────────────────
# LS_COLORS  (Tokyo Dark+ palette)
# ─────────────────────────────────────────────────────────────
export LS_COLORS="\
di=1;38;5;111:\
ln=38;5;107:\
so=38;5;117:\
pi=38;5;179:\
ex=1;38;5;107:\
bd=38;5;179;1:\
cd=38;5;179;1:\
su=38;5;210;1:\
sg=38;5;210;1:\
tw=38;5;111;1:\
ow=38;5;111:\
st=38;5;141:\
or=38;5;210;4:\
mi=38;5;210;4:\
*.tar=38;5;210:\
*.tgz=38;5;210:\
*.zip=38;5;210:\
*.gz=38;5;210:\
*.bz2=38;5;210:\
*.xz=38;5;210:\
*.7z=38;5;210:\
*.rar=38;5;210:\
*.dmg=38;5;210:\
*.iso=38;5;210:\
*.py=38;5;111:\
*.js=38;5;179:\
*.ts=38;5;111:\
*.jsx=38;5;179:\
*.tsx=38;5;111:\
*.sh=38;5;107:\
*.zsh=38;5;107:\
*.bash=38;5;107:\
*.json=38;5;152:\
*.yaml=38;5;152:\
*.yml=38;5;152:\
*.toml=38;5;152:\
*.env=38;5;179:\
*.md=38;5;189:\
*.txt=38;5;189:\
*.pdf=38;5;141:\
*.png=38;5;117:\
*.jpg=38;5;117:\
*.jpeg=38;5;117:\
*.gif=38;5;117:\
*.svg=38;5;117:\
*.mp4=38;5;179:\
*.mov=38;5;179:\
*.mp3=38;5;179:\
*.flac=38;5;179:\
*.go=38;5;117:\
*.rs=38;5;210:\
*.c=38;5;152:\
*.cpp=38;5;152:\
*.h=38;5;152:\
*.html=38;5;141:\
*.css=38;5;141:\
*.scss=38;5;141:\
*.sql=38;5;117:\
*.lock=38;5;60:\
*.log=38;5;60:\
*.tmp=38;5;60:\
*.bak=38;5;60:\
"


# --- Load fzf-tab ---
source "$ZSH_PLUGIN_FZF_TAB"

# Init zoxide
eval "$(zoxide init zsh)"   # or bash

# >>> prj: project picker, Ctrl+P. It opens on the projects: git top levels whose notes/README.md
# declares "Notes standard: v1", shown by folder name. TAB switches to the code repos (every other
# repo under ~/Documents, depth 5) and back; the prompt says which list is shown. Both lists put
# zoxide's order first, then the rest alphabetically. Enter goes to the folder.
# PRJ_ROOT (default ~/Documents) and PRJ_FZF_OPTS (extra fzf options) are for the tests.

# _prj_rank <zoxide list> <folder>...: the folders, those zoxide knows first in its order, then the rest
_prj_rank() {
  local z=$1; shift
  (( $# )) || return 0
  print -rl -- "$@" | Z="$z" awk 'BEGIN { n = split(ENVIRON["Z"], zl, "\n") }
    { item[$0] = 1; order[++m] = $0 }
    END { for (i = 1; i <= n; i++) if ((zl[i] in item) && !done[zl[i]]++) print zl[i]
          for (i = 1; i <= m; i++) if (!done[order[i]]++) print order[i] }'
}

# _prj_lists <projects file> <code repos file>: write both lists
_prj_lists() {
  local repos r z
  local -a proj code
  repos=$(find "${PRJ_ROOT:-$HOME/Documents}/" -maxdepth 5 -name ".git" -type d 2>/dev/null \
          | sed 's|/.git$||; s|//*|/|g' | sort)
  for r in ${(f)repos}; do
    if command grep -qs 'Notes standard: v1' "$r/notes/README.md"; then proj+=("$r"); else code+=("$r"); fi
  done
  z=$(zoxide query -l 2>/dev/null)
  _prj_rank "$z" "${proj[@]}" > "$1"
  _prj_rank "$z" "${code[@]}" > "$2"
}

prj() {
  local dir tmp pf cf
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/prj.XXXXXX") || return 1
  pf="$tmp/projects"; cf="$tmp/code"
  _prj_lists "$pf" "$cf"
  dir=$(fzf --tiebreak=index \
            --delimiter '/' \
            --with-nth -1 \
            --height '~40%' \
            --min-height 5 \
            --border rounded \
            --margin '0,49%,0,0' \
            --prompt " project> " \
            --pointer "▶" \
            --color "border:#89b4fa,prompt:#cba6f7,pointer:#f38ba8" \
            --bind "tab:transform:[ \"\$FZF_PROMPT\" = ' project> ' ] && echo \"change-prompt( repo> )+reload(cat '$cf')\" || echo \"change-prompt( project> )+reload(cat '$pf')\"" \
            ${(Q)${(z)PRJ_FZF_OPTS:-}} < "$pf")
  rm -r "$tmp"
  [ -n "$dir" ] && cd "$dir"
}
# <<< prj

bindkey -s '^p' 'prj\n'   # Ctrl+P triggers it (zsh)

# >>> desk: the plan desk (a board of the open notes of every project under the notes standard)
# in a Neovim of its own. `desk`: the project of the current folder, else all projects;
# `desk all`; `desk NAME`: that project. q on the board quits that Neovim (when no file is
# open in it). A project named `all` cannot be asked for by name (`desk all` is every
# project). The desk is ~/Documents/Projects/Productivity/plan-desk, loaded by the Neovim
# configuration (nvim/lua/plugins/plan-desk.lua) through its spec.lua; without that file desk
# says what is missing and returns 1; more than one argument: a usage line and 2. DESK_DIR
# (the folder) and DESK_NVIM (the Neovim command) are for the tests.
# Experimental, off unless the desk's claude_here is on (for one try: PLAN_DESK_CLAUDE_HERE=1
# desk): `C` and Enter on the board write a hand-over file (PLAN_DESK_HANDOVER, a name of this
# run's own) and quit Neovim; desk then runs `claude PROMPT` at the project root in this same
# pane and, when Claude ends (also by Ctrl+C or a failure), starts the desk again on the same
# filter and card. The file: four lines, the root, the prompt, the filter, the card's note. It
# is read only when it is a plain file of the owner's, not a link, and is removed before
# anything runs (a file that cannot be removed ends desk). Its folder is one only the owner
# can use: TMPDIR (private on macOS), else, when TMPDIR is unset or the shared /tmp,
# XDG_RUNTIME_DIR or ~/.cache; the desk makes that folder when it hands over, so with the
# setting off desk starts no process to make it. PLAN_DESK_HANDOVER reaches the desk's Neovim
# and its children, PLAN_DESK_QUERY and PLAN_DESK_CARD a later Claude and its children; only
# the desk reads them.
desk() {
  local dir=${DESK_DIR:-$HOME/Documents/Projects/Productivity/plan-desk} how
  local t=${${TMPDIR:-}%/} h root prompt query card rc
  [[ -z $t || $t == /tmp || $t == /private/tmp ]] && t=${XDG_RUNTIME_DIR:-$HOME/.cache}
  h=$t/desk-handover.$$.$RANDOM.${(%):-%D{%s}}
  if (( $# > 1 )); then
    print -u2 -r -- "usage: desk [all|NAME]"
    return 2
  fi
  if [[ ! -d $dir ]]; then
    print -u2 -r -- "desk: no plan desk at $dir (no such folder)"
    return 1
  fi
  if [[ ! -r $dir/spec.lua ]]; then
    print -u2 -r -- "desk: no plan desk at $dir (no spec.lua in it)"
    return 1
  fi
  case ${1:-} in
    '')  how='cwd = true' ;;
    all) how='all = true' ;;
    *)   how='project = vim.env.PLAN_DESK_PROJECT' ;;
  esac
  while true; do
    PLAN_DESK_PROJECT=${1:-} PLAN_DESK_HANDOVER="$h" ${(Q)${(z)DESK_NVIM:-nvim}} \
      -c "lua require('plan_desk').open({ standalone = true, $how })" ||
      { rc=$?; [[ -e "$h" || -L "$h" ]] && rm -f -- "$h" 2>/dev/null; return $rc; }
    [[ -f "$h" && ! -L "$h" && -O "$h" && -s "$h" ]] || return 0
    # Claude in this pane: read without eval, the file gone before Claude starts.
    { IFS= read -r root; IFS= read -r prompt; IFS= read -r query; IFS= read -r card } < "$h"
    if ! rm -- "$h" 2>/dev/null; then
      print -u2 -r -- "desk: the hand-over file $h cannot be removed; desk ends"
      return 1
    fi
    # Ctrl+C that ends Claude brings the desk back instead of ending desk.
    setopt localoptions localtraps
    trap : INT
    if [[ ! -d "$root" ]]; then
      print -u2 -r -- "desk: claude could not be started (no folder $root); the desk again"
    elif [[ $prompt == -* ]]; then
      print -u2 -r -- "desk: claude not started (the prompt starts with -); the desk again"
    elif ! whence claude >/dev/null; then
      print -u2 -r -- "desk: claude could not be started (not found); the desk again"
    else
      ( builtin cd -q -- "$root" && claude "$prompt" )
      rc=$?
      (( rc == 126 || rc == 127 )) &&
        print -u2 -r -- "desk: claude could not be started (exit $rc); the desk again"
    fi
    local -x PLAN_DESK_QUERY=$query PLAN_DESK_CARD=$card
    how='query = vim.env.PLAN_DESK_QUERY, card = vim.env.PLAN_DESK_CARD'
  done
}
# <<< desk

# ─────────────────────────────────────────────────────────────
# fzf-tab settings  (Tokyo Dark+ palette)
# ─────────────────────────────────────────────────────────────

# Disable sort when completing `git checkout`
zstyle ':completion:*:git-checkout:*' sort false

# Enable group support via descriptions
zstyle ':completion:*:descriptions' format '[%d]'

# Feed LS_COLORS into completion list (enables per-extension coloring)
zstyle ':completion:*' list-colors ${(s.:.)LS_COLORS}

# Force zsh not to show completion menu, letting fzf-tab capture it
zstyle ':completion:*' menu no

# Preview directory contents with eza when completing cd
zstyle ':fzf-tab:complete:cd:*' fzf-preview 'eza -1 --color=always $realpath'

# Core fzf color flags — Tokyo Dark+ palette
# NOTE: No --bind=tab:accept here — Tab is handled by our custom widget below
zstyle ':fzf-tab:*' fzf-flags \
  --color=fg:#c0caf5 \
  --color=fg+:#ffffff \
  --color=bg:#24283b \
  --color=bg+:#38478e \
  --color=hl:#7AA2F7 \
  --color=hl+:#7DCFFF \
  --color=info:#c0caf5 \
  --color=border:#414868 \
  --color=prompt:#7AA2F7 \
  --color=pointer:#7AA2F7 \
  --color=marker:#9ECE6A \
  --color=spinner:#7AA2F7 \
  --color=header:#565f89 \
  --color=preview-fg:#c0caf5 \
  --color=preview-bg:#1d1f2d \
  --color=gutter:#24283b

# Switch group using `<` and `>`
zstyle ':fzf-tab:*' switch-group '<' '>'

# Use Enter to accept fzf-tab selection (Tab is reserved for suggestion-to-slash)
zstyle ':fzf-tab:*' fzf-bindings 'enter:accept'


# ---- Prompt (Starship) ----
eval "$(starship init zsh)"

# ---- Load Fast Syntax Highlighting (must come after FAST_HIGHLIGHT_STYLES) ----
# Persist the custom theme (tokyodark) in a stable XDG dir rather than inside the
# git-cloned plugin dir, so it survives a plugin re-clone. `fast-theme XDG:tokyodark`
# reads ~/.config/fsh/tokyodark.ini and writes current_theme.zsh here.
source "$ZSH_PLUGIN_FSH"

# ─────────────────────────────────────────────────────────────
# Auto Suggestion Settings
# ─────────────────────────────────────────────────────────────
ZSH_AUTOSUGGEST_STRATEGY=(history completion)
ZSH_AUTOSUGGEST_HISTORY_IGNORE_CASE=1

# ── Accept suggestion up to next / (Tab) ──
# If a suggestion is visible: accept up to the next path separator.
# If no suggestion: open fzf-tab completion picker (Shift+Tab does the same).
_accept_suggestion_to_slash() {
  # No suggestion visible: fall through to the fzf-tab completion picker.
  if [[ -z "$POSTDISPLAY" ]]; then
    zle fzf-tab-complete
    return
  fi
  # Accept the suggestion up to (and including) the next path separator, and
  # keep the remainder visible as a live preview of the rest of the path.
  local suggestion="$POSTDISPLAY"
  if [[ "$suggestion" == */* ]]; then
    LBUFFER+="${suggestion%%/*}/"
    POSTDISPLAY="${suggestion#*/}"
  else
    LBUFFER+="$suggestion"
    POSTDISPLAY=""
  fi
  # Both highlighters must be refreshed by hand, in this order. This widget's
  # name starts with "_", so neither fast-syntax-highlighting nor zsh-
  # autosuggestions wraps it -- nothing recolors the line automatically, so
  # without these calls the change wouldn't show until the next ordinary
  # keystroke (the "color only updates when I press space" bug).
  #   1. _zsh_highlight: fast-syntax recolors the accepted text -- e.g. a valid
  #      path turns pink+underline. It rebuilds region_highlight from the buffer
  #      and therefore drops the suggestion's gray, so it must come first.
  #   2. _zsh_autosuggest_highlight_apply: re-adds the gray over the remaining
  #      preview (and keeps the plugin's highlight bookkeeping in sync).
  _zsh_highlight
  _zsh_autosuggest_highlight_apply
}

zle -N _accept_suggestion_to_slash
bindkey '^I' _accept_suggestion_to_slash        # Tab

# ── Accept full autosuggestion (Right Arrow) ──
_accept_or_forward_char() {
  if [[ -n "$POSTDISPLAY" ]]; then
    zle autosuggest-accept   # accept the whole suggestion into the buffer
    _zsh_highlight           # fast-syntax recolors it now (valid path -> pink+underline),
                             # instead of waiting for the next keystroke
  else
    zle forward-char
  fi
}

zle -N _accept_or_forward_char
bindkey '^[[C' _accept_or_forward_char
bindkey '\eOC'  _accept_or_forward_char

# ── Open fzf-tab picker (Shift+Tab) ──
bindkey '^[[Z' fzf-tab-complete                 # Shift+Tab


# ---- Load zsh-autosuggestions (must be last) ----
# Guarded: the path is distro-dependent (see os-linux.zsh), and an unguarded
# source here errors on every single shell start when it is wrong.
[[ -r "${ZSH_PLUGIN_AUTOSUGGEST:-}" ]] && source "$ZSH_PLUGIN_AUTOSUGGEST"
