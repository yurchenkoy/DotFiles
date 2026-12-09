# clip-menu: cliphist + fuzzel. cliphist is a stub over a file "database".
source "$TESTS/lib-tools.zsh"
tools_case
S="$REPO/scripts/clip-menu"
stub_fuzzel; stub_clipboard

# cliphist stub: $T/db holds `id<TAB>preview` rows; $T/blob.<id> the full content.
stub cliphist 'case $1 in
  list) cat "$T/db" 2>/dev/null ;;
  decode) cat "$T/blob.$2" ;;
  delete) while read -r id; do sed -i "/^$id\t/d" "$T/db"; echo "deleted $id" >>"$CALLS"; done ;;
  wipe) : >"$T/db" ;;
  *) exit 2 ;;
esac'
seed() {
  printf '%s\n' \
    $'7\tit\'s "quoted"  two  spaces — naïve café ✓ 日本' \
    $'6\t[[ binary data 1 MiB png 2560x1440 ]]' \
    $'5\t<meta http-equiv="content-type" content="text/html; charset=utf-8"><img src="x.png">' \
    $'4\tfirst line of three' \
    $'3\t$HOME `id` $(id) \\n %s' > "$T/db"
  printf '%s' $'it\'s "quoted"  two  spaces — naïve café ✓ 日本' > "$T/blob.7"
  printf 'PNGDATA' > "$T/blob.6"
  printf 'first line of three\nsecond\n\nfourth after a blank\n' > "$T/blob.4"
  printf '%s' '$HOME `id` $(id) \n %s' > "$T/blob.3"
}

# 1. empty history: a notification, no menu.
trun "$S"
assert_rc 0
called '^notify-send -a clipboard -u low Clipboard history Nothing copied yet$'
not_called '^fuzzel'

# 2. Return on a text row with quotes, double spaces and unicode: exact bytes on the clipboard.
seed; reset_calls; fuzzel_script 0 '^7'
trun "$S"
assert_rc 0
cmp -s "$T/clipboard" "$T/blob.7" 2>/dev/null || [[ "$(<"$T/clipboard")" == "$(<"$T/blob.7")" ]] || fail "clipboard differs from the entry"
called '^wl-copy $'
# The menu hides the browser's html twin of an image and rewrites the image row.
grep -q $'^6\tImage  2560x1440  png  1 MiB$' "$T/fuzzel.stdin.1" || fail "image row not rewritten: $(<"$T/fuzzel.stdin.1")"
grep -q 'meta http-equiv' "$T/fuzzel.stdin.1" && fail "html twin row not hidden"
called '^fuzzel .*--with-nth=2 .*--cache=/dev/null'

# 3. multi-line entry and shell metacharacters come back verbatim (nothing is evaluated).
reset_calls; fuzzel_script 0 '^4'
trun "$S"
[[ "$(<"$T/clipboard")" == $'first line of three\nsecond\n\nfourth after a blank' ]] || fail "multi-line entry mangled"
reset_calls; fuzzel_script 0 '^3'
trun "$S"
[[ "$(<"$T/clipboard")" == '$HOME `id` $(id) \n %s' ]] || fail "metacharacters mangled: $(<"$T/clipboard")"

# 4. image row: copied with its MIME type.
reset_calls; fuzzel_script 0 '^6'
trun "$S"
called '^wl-copy --type image/png$'
[[ "$(<"$T/clipboard")" == PNGDATA ]] || fail "image bytes not copied"

# 5. Shift+Delete (exit 10): that entry is deleted, the menu reopens without it; Escape ends.
reset_calls; fuzzel_script 10 '^4'
trun "$S"
assert_rc 0
called '^deleted 4$'
assert_eq "fuzzel opened" "$(n_calls '^fuzzel')" 2
grep -q '^4' "$T/fuzzel.stdin.2" && fail "deleted row still listed"
[[ ! -e "$T/clipboard" ]] || fail "delete must not copy"

# 6. Ctrl+Shift+Delete (exit 11): asks; No keeps everything, Yes wipes history and clipboard.
seed; reset_calls; fuzzel_script 11 '^7' 0 '^No$'
trun "$S"
[[ -s "$T/db" ]] || fail "history wiped although the answer was No"
reset_calls; fuzzel_script 11 '^7' 0 '^Yes$'
trun "$S"
[[ ! -s "$T/db" ]] || fail "history not wiped"
called '^wl-copy --clear$'
called '^notify-send .*Cleared$'
seed; reset_calls; fuzzel_script 11 '^7'          # Escape at the question
trun "$S"
[[ -s "$T/db" ]] || fail "history wiped although the question was cancelled"

# 7. Escape, and typed text that is not a row: nothing happens.
reset_calls; fuzzel_script
trun "$S"
assert_rc 0
not_called '^wl-copy'; not_called '^notify-send'
reset_calls; fuzzel_script 0 '=some typed text'
trun "$S"
assert_rc 0
not_called '^wl-copy'; not_called '^cliphist (decode|delete|wipe)'

# 8. cliphist not installed: a clear notification.
reset_calls; unstub cliphist
trun "$S"
assert_rc 1
called '^notify-send -a clipboard -u critical Clipboard history Missing dependency: cliphist is not installed$'
