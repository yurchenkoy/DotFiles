#!/usr/bin/env zsh
# config-map.zsh — the deploy manifest. Sourced by setup.sh and scripts/dotfiles-*, not run.
#
# Record format: os|mode|source|target
#   os     : all | linux | linux-desktop | macos
#            linux-desktop is Linux with the profile "desktop" (df_profile below): the
#            Hyprland desktop and everything that only makes sense in front of a screen.
#            "linux" would be any Linux, servers included; no record needs it today.
#   mode   : link | copy
#   source : path inside the repo; a file or a directory (the scripts look, you don't say)
#   target : live path
#
# LINK is the rule: the live path is a symlink into the repo, so there is one copy of
# every config and a repo edit is live at once. COPY is only for apps that save by
# writing a temp file and renaming it over the target, which replaces a symlink with a
# regular file and silently detaches the config from the repo; `dotfiles-collect` pulls
# such records back into the repo. No record uses it today. Alfred is not in this list:
# its own preferences-folder setting points at configs/alfred (see the README).
#
# What is deployed is exactly this list. A link the list stops claiming is removed on
# the next `dotfiles-distribute` run, so renaming or deleting a record needs no cleanup.

# df_os: linux | macos. DOTFILES_OS overrides detection (the tests use it).
df_os() {
  case "${DOTFILES_OS:-}" in
    linux|macos) print -r -- "$DOTFILES_OS"; return 0 ;;
    "") ;;
    *) print -u2 -r -- "DOTFILES_OS must be 'linux' or 'macos', not '$DOTFILES_OS'"; return 1 ;;
  esac
  [[ "$(uname)" == Darwin ]] && print -r -- macos || print -r -- linux
}

# Where the profile chosen for this machine is remembered: one word. Written by
# dotfiles-distribute together with its state.
df_profile_file() { print -r -- "${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/profile"; }

# df_profile [os]: desktop | server. The first that is set decides: DOTFILES_PROFILE (what
# `setup.sh --profile` sets), the remembered file, then what the machine looks like. A value
# that is neither word is an error, never a guess: a wrong one adds or removes a desktop.
df_profile() {
  local os="${1:-}" value="" from="" file state
  [[ -n "$os" ]] || os="$(df_os)" || return 1
  file="$(df_profile_file)"; state="${file:h}/deployed"
  if [[ -n "${DOTFILES_PROFILE:-}" ]]; then value="$DOTFILES_PROFILE"; from="the profile"
  elif [[ -e "$file" ]]; then value="$(<"$file")"; from="the profile in $file"
  elif [[ "$os" == macos ]] || whence -p pacman >/dev/null; then value=desktop
  # A machine deployed before profiles existed keeps its desktop. The state file alone does
  # not say so: a server has one too.
  elif [[ -r "$state" ]] && grep -qF -- $'\t'"$HOME/.config/hypr"$'\t' "$state"; then value=desktop
  else value=server; fi
  case "$value" in
    desktop) ;;
    server) [[ "$os" != macos ]] || { print -u2 -r -- "  ✖  a Mac is always a desktop; the profile 'server' is for Linux"; return 1; } ;;
    *) print -u2 -r -- "  ✖  $from must be 'desktop' or 'server', not '$value' (./setup.sh --profile desktop|server sets it)"; return 1 ;;
  esac
  print -r -- "$value"
}

typeset -g GHOSTTY_MAC="$HOME/Library/Application Support/com.mitchellh.ghostty"

typeset -ga DOTFILES_RECORDS=(
  # --- zsh: one link. zshrc finds its fragments (os-linux.zsh / os-macos.zsh,
  #     common.zsh) next to its own real path and picks the OS file at runtime.
  "all|link|configs/zsh/zshrc|$HOME/.zshrc"

  # --- ghostty: `config` holds the shared settings and ends with
  #     `config-file = config-os`. Ghostty resolves that against the directory of the
  #     live file, not the symlink's target, and cannot branch on the OS, so the per-OS
  #     file is linked next to it under the one name.
  "linux-desktop|link|configs/ghostty/config|$HOME/.config/ghostty/config"
  "linux-desktop|link|configs/ghostty/config-linux|$HOME/.config/ghostty/config-os"
  "macos|link|configs/ghostty/config|$GHOSTTY_MAC/config"
  "macos|link|configs/ghostty/config-macos|$GHOSTTY_MAC/config-os"

  # --- single files ---
  # ~/.gitconfig is NOT deployed: it is the untracked per-machine file (setup.sh creates it).
  "all|link|configs/git/gitconfig|$HOME/.config/git/config"
  "all|link|configs/starship/starship.toml|$HOME/.config/starship.toml"
  # fsh: only the theme SOURCE is tracked; the generated current_theme.zsh / *.zwc
  # caches next to it are written by `fast-theme XDG:tokyodark` (setup.sh runs it).
  "all|link|configs/fsh/tokyodark.ini|$HOME/.config/fsh/tokyodark.ini"
  # clangd user config: rules for ESP-IDF sources under ~/.espressif (esp-idf.lua in nvim)
  "linux-desktop|link|configs/clangd/config.yaml|$HOME/.config/clangd/config.yaml"
  "macos|link|configs/clangd/config.yaml|$HOME/Library/Preferences/clangd/config.yaml"
  # superfile: config + custom theme only. Linking config.toml is safe: spf rewrites it only on
  # --fix-config-file, writing through the link. The theme/ dir also holds the ~20 bundled themes
  # spf re-extracts on upgrade, so only our theme file is linked into it.
  "linux-desktop|link|configs/superfile/config.toml|$HOME/.config/superfile/config.toml"
  "linux-desktop|link|configs/superfile/theme/tokyo-dark-plus.toml|$HOME/.config/superfile/theme/tokyo-dark-plus.toml"
  "macos|link|configs/superfile/config.toml|$HOME/Library/Application Support/superfile/config.toml"
  "macos|link|configs/superfile/theme/tokyo-dark-plus.toml|$HOME/Library/Application Support/superfile/theme/tokyo-dark-plus.toml"

  # --- whole directories ---
  # Rex terminal config (Lua); dir-linked so files init.lua require()s stay in the repo
  "all|link|configs/rex|$HOME/.config/rex"
  # linked, so the plugin manager's lazy-lock.json lands in the repo (tracked, wanted)
  "all|link|configs/nvim|$HOME/.config/nvim"

  # --- macOS only ---
  "macos|link|configs/karabiner/karabiner.json|$HOME/.config/karabiner/karabiner.json"
  "macos|link|configs/aerospace/aerospace.toml|$HOME/.config/aerospace/aerospace.toml"

  # --- Linux desktop: master palette + one folder per app ---
  #   theme-apply's generated fragments land in the repo for directory records
  #   (gitignored) and stay live-only for file records.
  "linux-desktop|link|configs/xremap/config.yml|$HOME/.config/xremap/config.yml"
  "linux-desktop|link|configs/theme/tokyonight.conf|$HOME/.config/theme/tokyonight.conf"
  "linux-desktop|link|configs/hypr|$HOME/.config/hypr"
  "linux-desktop|link|configs/waybar|$HOME/.config/waybar"
  "linux-desktop|link|configs/wlogout|$HOME/.config/wlogout"
  # FILE records so their generated colour fragments never enter the repo
  "linux-desktop|link|configs/fuzzel/fuzzel.ini|$HOME/.config/fuzzel/fuzzel.ini"
  "linux-desktop|link|configs/mako/config|$HOME/.config/mako/config"

  # --- commands on $PATH (~/.local/bin) ---
  "all|link|scripts/dotfiles-distribute|$HOME/.local/bin/dotfiles-distribute"
  "all|link|scripts/dotfiles-collect|$HOME/.local/bin/dotfiles-collect"
  "all|link|scripts/deploy-datahub|$HOME/.local/bin/deploy-datahub"
  "linux-desktop|link|scripts/theme-apply|$HOME/.local/bin/theme-apply"
  "linux-desktop|link|scripts/wallpaper-init|$HOME/.local/bin/wallpaper-init"
  # Waybar click menus (fuzzel over nmcli / bluetoothctl / wpctl)
  "linux-desktop|link|scripts/fz-wifi|$HOME/.local/bin/fz-wifi"
  "linux-desktop|link|scripts/fz-bluetooth|$HOME/.local/bin/fz-bluetooth"
  "linux-desktop|link|scripts/fz-audio|$HOME/.local/bin/fz-audio"
  # desktop tools: Hyprland binds, wlogout and waybar call these by ~/.local/bin path.
  # fz-emoji reads scripts/emoji.txt through its own real path, so that file needs no link.
  "linux-desktop|link|scripts/lock-suspend|$HOME/.local/bin/lock-suspend"
  "linux-desktop|link|scripts/clip-menu|$HOME/.local/bin/clip-menu"
  "linux-desktop|link|scripts/ocr-region|$HOME/.local/bin/ocr-region"
  "linux-desktop|link|scripts/screenrec|$HOME/.local/bin/screenrec"
  "linux-desktop|link|scripts/fz-emoji|$HOME/.local/bin/fz-emoji"
  "linux-desktop|link|scripts/fz-pass|$HOME/.local/bin/fz-pass"
  "linux-desktop|link|scripts/fz-vpn|$HOME/.local/bin/fz-vpn"
  "linux-desktop|link|scripts/fz-keys|$HOME/.local/bin/fz-keys"
)

# df_each <callback> [os] [profile]: calls `callback mode source target` for every record
# that applies to <os> with <profile> (default: this machine's), in manifest order.
df_each() {
  local cb="$1" os="${2:-}" profile="${3:-}" rec r_os mode source target
  [[ -n "$os" ]] || os="$(df_os)" || return 1
  [[ -n "$profile" ]] || profile="$(df_profile "$os")" || return 1
  for rec in "${DOTFILES_RECORDS[@]}"; do
    IFS='|' read -r r_os mode source target <<< "$rec"
    [[ "$r_os" == all || "$r_os" == "$os" || "$r_os" == "$os-$profile" ]] || continue
    "$cb" "$mode" "$source" "$target"
  done
}
