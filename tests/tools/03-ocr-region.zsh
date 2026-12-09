# ocr-region: slurp → grim -s 2 → tesseract → clipboard. All four are stubs.
source "$TESTS/lib-tools.zsh"
tools_case
S="$REPO/scripts/ocr-region"
stub_clipboard
stub slurp 'echo "10,20 300x40"'
stub grim 'printf IMG'
# What tesseract really returns for monospace text: a blank line between lines, trailing
# spaces, a form feed at the end.
stub tesseract 'cat >/dev/null; printf "if a < b && c > d:  \n\n    return \"x\"\n\n\f"'

# 1. text is cleaned and copied; the notification escapes markup and counts the lines.
trun "$S"
assert_rc 0
called '^grim -s 2 -g 10,20 300x40 -$'
called '^tesseract stdin stdout -l eng --psm 6$'
[[ "$(<"$T/clipboard")" == $'if a < b && c > d:\n    return "x"' ]] || fail "clipboard: $(<"$T/clipboard")"
called '^notify-send -a ocr Text copied if a &lt; b &amp;&amp; c &gt; d: … \(\+1 more lines\)$'

# 2. Escape in slurp: nothing captured, nothing said.
reset_calls; stub slurp 'exit 1'
trun "$S"
assert_rc 0
not_called '^grim'; not_called '^wl-copy'; not_called '^notify-send'

# 3. a region without text.
reset_calls; stub slurp 'echo "0,0 5x5"'; stub tesseract 'cat >/dev/null; printf "\f"'
trun "$S"
assert_rc 0
called '^notify-send -a ocr -u low OCR No text found$'
not_called '^wl-copy'

# 4. tesseract fails / is not installed.
reset_calls; stub tesseract 'cat >/dev/null; exit 1'
trun "$S"
assert_rc 1
called '^notify-send -a ocr -u critical OCR Capture or recognition failed$'
not_called '^wl-copy'
reset_calls; unstub tesseract
trun "$S"
assert_rc 1
called 'Missing dependency: tesseract is not installed$'
not_called '^slurp'
