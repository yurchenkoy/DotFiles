# fz-pass against a stub of the Proton Pass CLI (tests/tools/stubs/pass-cli, fake data).
# Covers every action, awkward titles, the unusable-session states, and secret hygiene:
# a secret may reach the clipboard stub's stdin or the typing stub's stdin, nothing else.
source "$TESTS/lib-tools.zsh"
tools_case
S="$REPO/scripts/fz-pass"
stub_fuzzel; stub_clipboard; stub_wtype
ln -s "$TESTS/tools/stubs/pass-cli" "$BIN/pass-cli"
PW='FAKE-pw-GitHub æøå "quoted" $x'

# secret_nowhere: no fake secret in any stub's argv (that covers notifications, the
# menu's command line and pass-cli's), in the menu's input, in the script's own output
# or anywhere else in the sandbox. `grep -r` does not follow the symlink to the stub.
secret_nowhere() {
  local hits
  hits="$(grep -rlE 'FAKE-pw|123456' "$T" 2>/dev/null | grep -vxE "$T/(clipboard|typed)" || true)"
  [[ -z "$hits" ]] || fail "a secret was written outside the clipboard/typing stubs: $hits"
}

# 1. Return opens the second menu; Return there copies the password, flagged sensitive,
# and nothing else sees it.
fuzzel_script 0 '^GitHub' 0 '^Copy password$'
trun "$S"
assert_rc 0
assert_eq "clipboard" "$(<"$T/clipboard")" "$PW"
[[ "$(tail -c1 "$T/clipboard" | od -An -c | tr -d ' ')" != '\n' ]] || fail "trailing newline copied"
called '^wl-copy --sensitive$'
called '^notify-send -a fz-pass -t 4000 -- Copied password GitHub \(Personal\) · clears in 45s$'
not_called 'show-secrets'
secret_nowhere
# The menu rows: title, vault, ids; tabs/newlines in titles flattened, empty title filled,
# quotes, unicode and shell metacharacters untouched; sorted by title.
rows="$(<"$T/fuzzel.stdin.1")"
assert_eq "row count" "$(print -r -- "$rows" | wc -l)" 6
for want in $'Bank with tab\tPersonal\tshareA==\titemA2==' $'(untitled)\tPersonal\tshareA==\titemA3==' \
            $'email-only login\tWork\tshareB==\titemB1==' $'Wi-Fi "home" it\'s — café ✓ 日本\tWork\tshareB==\titemB2==' \
            $'two lines $(id) `id`\tWork\tshareB==\titemB3=='; do
  print -r -- "$rows" | grep -qxF -- "$want" || fail "menu row missing: $want"
done
called '^fuzzel --dmenu --only-match --namespace=fuzzel-pass --cache=/dev/null '
called 'override=key-bindings.custom-1=Mod4\+1 --override=key-bindings.custom-2=Mod4\+2'
assert_eq "second menu" "$(<"$T/fuzzel.stdin.2")" $'Copy password\nCopy username\nCopy 2FA code\nType password'
called '^fuzzel --dmenu --index --only-match --namespace=fuzzel-pass .*--prompt=GitHub  $'
called '^pass-cli item list --share-id shareA== --filter-type login --filter-state active --output json$'

# 2. auto-clear: the copied secret is gone once the timer fires (sleep is capped in tests)...
wait_for 3 test ! -s "$T/clipboard" || fail "clipboard was not cleared"
called '^wl-copy --clear$'
# ...but a newer clipboard entry is left alone.
reset_calls; fuzzel_script 11 '^GitHub'
trun "$S"
print -rn -- "copied later by the user" > "$T/clipboard"
"$REAL_SLEEP" 1
assert_eq "newer clipboard entry" "$(<"$T/clipboard")" "copied later by the user"
not_called '^wl-copy --clear$'
rm -f "$T/clipboard"; secret_nowhere

# 3. Cmd+1 (custom-1): username, a plain copy without the timer; falls back to the email field.
reset_calls; fuzzel_script 10 '^GitHub'
trun "$S"
assert_eq "clipboard" "$(<"$T/clipboard")" "octo-stub"
called '^wl-copy $'
called '^notify-send .* Copied username GitHub \(Personal\)$'
reset_calls; fuzzel_script 10 '^email-only'
trun "$S"
assert_eq "clipboard" "$(<"$T/clipboard")" "only-email@example.test"

# 4. Cmd+2 (custom-2): the password, sensitive, without the second menu.
reset_calls; fuzzel_script 11 '^GitHub'
trun "$S"
assert_eq "clipboard" "$(<"$T/clipboard")" "$PW"
called '^wl-copy --sensitive$'
assert_eq "fuzzel calls" "$(<"$T/fuzzel.n")" 1
"$REAL_SLEEP" 0.6; rm -f "$T/clipboard"; secret_nowhere

# 4b. Return, then the 2FA row: the TOTP code, sensitive.
reset_calls; fuzzel_script 0 '^GitHub' 0 '^Copy 2FA'
trun "$S"
assert_eq "clipboard" "$(<"$T/clipboard")" "123456"
called '^wl-copy --sensitive$'
"$REAL_SLEEP" 0.6; rm -f "$T/clipboard"; secret_nowhere

# 5. Return, then "Type password": typed through wtype's stdin, not argv; the clipboard
# is not involved.
reset_calls; fuzzel_script 0 '^GitHub' 0 '^Type password$'
trun "$S"
assert_rc 0
assert_eq "typed" "$(<"$T/typed")" "$PW"
called '^wtype -$'
not_called '^wl-copy'
called '^notify-send .* Typed password GitHub \(Personal\)$'
secret_nowhere

# 6. an item picked by an awkward title resolves to the right ids.
reset_calls; fuzzel_script 11 '^Wi-Fi'
trun "$S"
assert_eq "clipboard" "$(<"$T/clipboard")" "FAKE-pw-B2"
called '^pass-cli item view --share-id shareB== --item-id itemB2== --field password$'
"$REAL_SLEEP" 0.6

# 7. a field the item does not have: says which, copies nothing.
reset_calls; fuzzel_script 0 '^Bank' 0 '^Copy 2FA'
trun "$S"
assert_rc 1
called '^notify-send -a fz-pass -u critical -- Proton Pass No totp stored for Bank with tab\.$'
[[ ! -e "$T/clipboard" ]] || fail "something was copied"

# 8. Escape: no field is fetched, nothing copied, no notification.
reset_calls; fuzzel_script
trun "$S"
assert_rc 0
not_called '^pass-cli item view'; not_called '^wl-copy'; not_called '^wtype'; not_called '^notify-send'
# ...and Escape in the second menu, and a key fuzzel was not told about (Alt+3, custom-3).
for script in "0 ^GitHub" "12 ^GitHub"; do
  reset_calls; fuzzel_script ${=script}
  trun "$S"
  assert_rc 0
  not_called '^pass-cli item view'; not_called '^wl-copy'; not_called '^wtype'; not_called '^notify-send'
done

# 9. empty vaults.
reset_calls
trun FAKE_PASS_STATE=empty "$S"
assert_rc 1
called '^notify-send -a fz-pass -u critical -- Proton Pass No login items found\.$'
not_called '^fuzzel'

# 10. not logged in / key lost after a reboot / locked: the terminal command to run, no menu.
for st in loggedout rebooted; do
  reset_calls
  trun FAKE_PASS_STATE=$st "$S"
  assert_rc 1
  called "^notify-send -a fz-pass -u critical -- Proton Pass: not logged in Run 'pass-cli login' in a terminal\.$"
  not_called '^fuzzel'
done
reset_calls
trun FAKE_PASS_STATE=locked "$S"
assert_rc 1
called "Proton Pass: session locked Run 'pass-cli session unlock' in a terminal\.$"

# 11. the CLI is not installed.
reset_calls; unstub pass-cli
trun "$S"
assert_rc 1
called '^notify-send -a fz-pass -u critical -- Missing dependency pass-cli is not installed$'
not_called '^fuzzel'

# The script must not be able to leak through tracing or a cache.
grep -nE 'set -[a-z]*x|show-secrets|mktemp|<<<' "$S" | grep -v '^[0-9]*:[[:space:]]*#' && fail "fz-pass uses a forbidden construct"
[[ -z "$(ls -A "$H")" ]] || fail "fz-pass wrote into \$HOME: $(ls -A "$H")"
