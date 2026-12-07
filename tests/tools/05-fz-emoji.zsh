# fz-emoji: tracked list → fuzzel → wtype (or the clipboard without wtype).
source "$TESTS/lib-tools.zsh"
tools_case
S="$REPO/scripts/fz-emoji"; DATA="$REPO/scripts/emoji.txt"
stub_fuzzel; stub_clipboard; stub_wtype

# The data file: a header of "# " lines, then "<emoji><2 spaces><name>" and nothing else.
bad="$(grep -v '^# ' "$DATA" | grep -vnE '^[^ ]+  [^ ].*$' || true)"
[[ -z "$bad" ]] || fail "malformed emoji.txt lines: ${bad[1,200]}"
(( $(grep -vc '^# ' "$DATA") > 1500 )) || fail "emoji.txt is suspiciously short"

# 1. a plain emoji is typed; the clipboard is not touched.
fuzzel_script 0 '  grinning face$'
trun "$S"
assert_rc 0
assert_eq "typed" "$(<"$T/typed")" "😀"
not_called '^wl-copy'; not_called '^notify-send'
# The menu gets the emoji, not the header; the keycap "#" row (starts with #) survives.
grep -q '^# ' "$T/fuzzel.stdin.1" && fail "header lines reached the menu"
grep -q '  keycap: #$' "$T/fuzzel.stdin.1" || fail "keycap # row was filtered out with the header"

# 2. a multi-codepoint (ZWJ) emoji and a flag keep every codepoint.
reset_calls; fuzzel_script 0 '  woman biking$'
trun "$S"
assert_eq "typed" "$(<"$T/typed")" "$(grep '  woman biking$' "$DATA" | sed 's/  .*//')"
reset_calls; fuzzel_script 0 '  flag: Norway$'
trun "$S"
assert_eq "typed" "$(<"$T/typed")" "🇳🇴"

# 3. Escape: nothing.
reset_calls; fuzzel_script
trun "$S"
assert_rc 0
not_called '^wtype'; not_called '^wl-copy'

# 4. without wtype the emoji is copied and a notification says so.
reset_calls; unstub wtype; fuzzel_script 0 '  red heart$'
trun "$S"
assert_rc 0
assert_eq "clipboard" "$(<"$T/clipboard")" "❤️"
called '^notify-send -a emoji -t 2000 Emoji copied '
