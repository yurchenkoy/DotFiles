# Static checks on the Waybar config: it parses, every module the bar lists exists,
# every script a module names is there and executable, and colours come from the palette.
source "$TESTS/lib-waybar.zsh"
W="$REPO/configs/waybar"
strip() { sed 's|^[[:space:]]*//.*$||' "$1" }       # the configs only use whole-line comments

for f in config.jsonc modules-custom.jsonc; do
  strip "$W/$f" | jq -e 'type == "object"' >/dev/null || fail "$f does not parse as JSON once comments are stripped"
done
cfg="$( { strip "$W/config.jsonc"; strip "$W/modules-custom.jsonc" } | jq -s '.[0] * .[1]')"
q() { print -r -- "$cfg" | jq -r "$@" }

# Every module listed in the bar or in a group is defined (tray needs no definition).
for m in $(q '[."modules-left", ."modules-center", ."modules-right", (to_entries[] | select(.key | startswith("group/")) | .value.modules)] | flatten[]'); do
  [[ "$(q --arg m "$m" 'has($m)')" == true ]] || fail "module '$m' is listed but not defined"
done
[[ "$(q '."modules-right" | index("idle_inhibitor")')" == null ]] || fail "idle_inhibitor is not wanted (decision D-008)"

# Scripts named by exec / on-click*: tracked, executable, and bash that parses.
typeset -A map=('~/.config/waybar/' "$W/" '$HOME/.config/waybar/' "$W/" '~/.local/bin/' "$REPO/scripts/")
n=0
for cmd in "${(@f)$(q '.[] | objects | to_entries[] | select(.key | test("^(exec|on-click)")) | .value')}"; do
  word="${cmd%% *}"
  for prefix target in "${(@kv)map}"; do
    [[ "$word" == "$prefix"* ]] || continue
    file="$target${word#$prefix}"; n=$(( n + 1 ))
    [[ -f "$file" && -x "$file" ]] || fail "'$word' (in: $cmd) is not an executable file in the repo: $file"
    bash -n "$file" || fail "does not parse: $file"
  done
done
(( n >= 10 )) || fail "only $n script references found; the check is not looking at the config"

# Commands in ~/.local/bin only exist if the manifest deploys them.
for s in fz-wifi fz-bluetooth fz-audio; do
  grep -Fq "\"linux-desktop|link|scripts/$s|\$HOME/.local/bin/$s\"" "$REPO/scripts/lib/config-map.zsh" || fail "no manifest record for $s"
done

# A left click on a menu's icon goes through the toggle helper, so a second click closes it.
for m in network wireplumber custom/bluetooth; do
  [[ "$(q --arg m "$m" '.[$m]."on-click"')" == "~/.config/waybar/scripts/menu-toggle.sh "* ]] \
    || fail "$m: left click does not go through menu-toggle.sh"
done
[[ "$(q 'has("mpris")')" == false ]] || fail "the built-in mpris module is back (it kept stale titles)"

# One real-time signal per module.
dups="$(q '[.[] | objects | .signal // empty] | group_by(.) | map(select(length > 1) | .[0]) | @json')"
[[ "$dups" == "[]" ]] || fail "signal numbers used twice: $dups"

# Colours: palette names only in the stylesheet, and none at all in the new scripts.
# (selector ids like #cpu are taken out first; what is left with a # is a colour)
hex="$(sed -E 's/#(waybar|workspaces|window|clock|tray|wireplumber|network|memory|cpu|mpris|hardware|custom-[a-z]+)//g' "$W/style.css" | grep -nE '#[0-9a-fA-F]{3,8}|rgba?\(' || true)"
[[ -z "$hex" ]] || fail "hard-coded colour in style.css: $hex"
for name in $(grep -oE '@[a-z_]+' "$W/style.css" | sort -u); do
  [[ "$name" == @import ]] && continue
  grep -Eq "^[[:space:]]*${name#@}=|\"${name#@}\"|define-color ${name#@} " "$REPO/scripts/theme-apply" "$REPO/configs/theme/tokyonight.conf" \
    || fail "style.css uses $name, which the palette does not define"
done
hex="$(grep -nE '#[0-9a-fA-F]{6}\b' "$REPO"/scripts/fz-{wifi,bluetooth,audio} "$W"/scripts/{popup-toggle,menu-toggle,media,updates,weather}.sh || true)"
[[ -z "$hex" ]] || fail "hard-coded colour in a script: $hex"

# What the scripts call must be installable from the package lists.
for pkg in jq playerctl pacman-contrib networkmanager bluez-utils wireplumber fuzzel libnotify pavucontrol blueman nm-connection-editor; do
  grep -Eq "^$pkg([[:space:]]|\$)" "$REPO/packages/arch.txt" || fail "$pkg is not in packages/arch.txt"
done
