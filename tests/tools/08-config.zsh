# Static checks on the configs the tools depend on. Nothing here starts a compositor.
source "$TESTS/lib-tools.zsh"
new_case linux            # tests/lib.zsh: fake $HOME + repo copy, for theme-apply and the manifest

# 1. every new script parses, and is shellcheck-clean where shellcheck exists.
TOOL_SCRIPTS=(lock-suspend clip-menu ocr-region screenrec fz-emoji fz-pass fz-vpn fz-keys)
for s in $TOOL_SCRIPTS; do
  [[ -x "$REPO/scripts/$s" ]] || fail "scripts/$s is not executable"
  bash -n "$REPO/scripts/$s" || fail "scripts/$s does not parse"
done
bash -n "$REPO/configs/waybar/scripts/recording.sh" || fail "recording.sh does not parse"
if whence -p shellcheck >/dev/null; then
  OUT="$(shellcheck "$REPO"/scripts/${^TOOL_SCRIPTS} "$REPO/configs/waybar/scripts/recording.sh" "$TESTS"/tools/stubs/* 2>&1)" \
    || fail "shellcheck findings"
  OUT=""
fi

# 2. each one is deployed to ~/.local/bin, where the binds, wlogout and waybar look for it.
m="$(manifest)"
for s in $TOOL_SCRIPTS; do
  print -r -- "$m" | grep -qxF -- "link"$'\t'"$H/.local/bin/$s"$'\t'"$R/scripts/$s" || fail "no manifest record for $s"
  grep -rqF -- ".local/bin/$s" "$REPO/configs/hypr" "$REPO/configs/wlogout" "$REPO/configs/waybar" \
    || grep -qF -- "bin .. \"$s\"" "$REPO/configs/hypr/binds.lua" \
    || [[ $s == fz-vpn ]] || fail "$s is deployed but nothing calls it"
done
grep -qF 'bin .. "fz-vpn"' "$REPO/configs/hypr/binds.lua" && fail "fz-vpn must not be bound (D-008)"

# 3. hyprlock.conf uses only colours theme-apply generates, sources the generated file,
#    and holds no hex colour of its own.
run "$R/scripts/dotfiles-distribute" --yes
run "$R/scripts/theme-apply"
assert_rc 0 "theme-apply"
gen="$H/.config/hypr/hyprlock-colors.conf"
[[ -f "$gen" ]] || fail "theme-apply did not write hyprlock-colors.conf"
lock="$REPO/configs/hypr/hyprlock.conf"
grep -qx 'source = ~/.config/hypr/hyprlock-colors.conf' "$lock" || fail "hyprlock.conf does not source the generated colours"
for var in $(grep -v '^[[:space:]]*#' "$lock" | grep -oE '\$[a-z_]+' | sort -u); do
  [[ $var == '$font' ]] && continue
  grep -q "^\\$var = rgb(" "$gen" || fail "hyprlock.conf uses $var, which theme-apply does not define"
done
grep -v '^[[:space:]]*#' "$lock" | grep -nE 'rgba?\(|#[0-9a-fA-F]{6}' && fail "hard-coded colour in hyprlock.conf"
[[ "$(grep -c '{' "$lock")" == "$(grep -c '^}' "$lock")" ]] || fail "unbalanced braces in hyprlock.conf"

# 4. wlogout: every line is JSON; Lock is guarded, Sleep goes through lock-suspend.
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  print -r -- "$line" | jq -e . >/dev/null 2>&1 || fail "wlogout layout line is not JSON: $line"
done < "$REPO/configs/wlogout/layout"
assert_eq "lock action" "$(jq -r 'select(.label == "lock") | .action' "$REPO/configs/wlogout/layout")" "pidof hyprlock || hyprlock"
assert_eq "sleep action" "$(jq -r 'select(.label == "suspend") | .action' "$REPO/configs/wlogout/layout")" '$HOME/.local/bin/lock-suspend'

# 5. no idle timers anywhere (decision: manual lock only).
grep -rnE 'hypridle|swayidle|idle_inhibitor' "$REPO/configs" "$REPO/scripts" "$REPO/packages" | grep -v '^[^:]*:[0-9]*:[[:space:]]*\(#\|--\|//\)' \
  && fail "an idle daemon or idle module is referenced"

# 6. the Hyprland config (with the generated palette) verifies, where Hyprland exists.
if whence -p Hyprland >/dev/null; then
  OUT="$(Hyprland --verify-config -c "$H/.config/hypr/hyprland.lua" 2>&1)"
  [[ "$OUT" == *"config ok"* ]] || fail "Hyprland --verify-config"
  OUT=""
fi
