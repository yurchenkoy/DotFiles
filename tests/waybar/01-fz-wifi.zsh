# fz-wifi: the Wi-Fi menu. Awkward SSIDs, the password prompt, cancelling, failures.
source "$TESTS/lib-waybar.zsh"
wb_case
FZ="$REPO/scripts/fz-wifi"

# The list exactly as `nmcli -t -e yes` prints it: ":" and "\" inside a value are
# backslash-escaped. Two access points share "Home Net"; one network is hidden; two
# SSIDs try to run a command through bash arithmetic; one carries markup.
wifi=(
  '*:60:WPA2:AA\:BB\:CC\:DD\:EE\:01:Home Net'
  ' :85:WPA2:AA\:BB\:CC\:DD\:EE\:02:Home Net'
  ' :80:WPA2 WPA3:AA\:BB\:CC\:DD\:EE\:03:Café\: 5G \\ fast'
  ' :40::AA\:BB\:CC\:DD\:EE\:04:  open with spaces  '
  ' :30:WPA2 802.1X:AA\:BB\:CC\:DD\:EE\:05:eduroam'
  ' :20:WPA2:AA\:BB\:CC\:DD\:EE\:06:'
  ' :55:WPA3:AA\:BB\:CC\:DD\:EE\:07:🍕 pizza'
  ' :10:--:AA\:BB\:CC\:DD\:EE\:08:x]$(touch PWNED)'
  ' :12:WPA2:AA\:BB\:CC\:DD\:EE\:09:a[$(touch PWNED)]'
  ' :45:WPA2:AA\:BB\:CC\:DD\:EE\:0A:<b>&amp'
)
print -rl -- $wifi > "$ST/nm-wifi-list"
print -r -- keep-1 > "$ST/nm-profiles"          # a profile that exists before any attempt
CAFE='Café: 5G \ fast'; OPEN='  open with spaces  '
no_pwned() { local -a hit=("$C"/**/PWNED*(DN)); (( ! ${#hit} )) || fail "an SSID was executed: $hit" }

# Networks come first and the actions last, so that Enter on the preselected first row
# can never switch the radio off.
# ── the list, and cancelling ──────────────────────────────────────────────────────
replies CANCEL
wb_run "$FZ"; assert_rc 0 "Esc"
# Row = in-use mark, signal strength (4 steps), lock, two spaces, SSID. Nerd Font glyphs.
ON=$'\uf00c' LOCK=$'\uf023' S4=$'\U000f0928' S3=$'\U000f0925' S2=$'\U000f0922' S1=$'\U000f091f'
expected=(
  "$ON $S4 $LOCK  Home Net"
  "  $S4 $LOCK  $CAFE"
  "  $S2    $OPEN"
  "  $S2 $LOCK  eduroam"
  "  $S3 $LOCK  🍕 pizza"
  "  $S1    "'x]$(touch PWNED)'
  "  $S1 $LOCK  "'a[$(touch PWNED)]'
  "  $S2 $LOCK  <b>&amp"
  'Disconnect from Home Net'
  'Rescan'
  'Turn Wi-Fi off'
)
assert_same "menu rows" "$(print -rl -- $expected)" "$(rows)"
assert_no_mutation; no_pwned
log_has '[device] [wifi] [list] [--rescan] [no]'
log_has 'fuzzel [--dmenu] [--index] [--keyboard-focus=on-demand] [--cache=/dev/null] [--anchor=top-right]'
log_lacks notify-send

for junk in "no such row" 11 99 -1 "3; touch PWNED"; do      # typed text, an index out of range
  wb_reset; replies "$junk"
  wb_run "$FZ"; assert_rc 0 "reply '$junk'"; assert_no_mutation
done
no_pwned

wb_reset; replies 0                                # the network already in use: nothing to do
wb_run "$FZ"; assert_rc 0; assert_no_mutation

# ── joining ───────────────────────────────────────────────────────────────────────
wb_reset; replies 2; print -r -- "$OPEN" > "$ST/nm-connectable"     # open (or saved) network
wb_run "$FZ"; assert_rc 0 "open network"
log_has "nmcli [-w] [20] [device] [wifi] [connect] [$OPEN]"
assert_eq "fuzzel calls" "$(log_count 'fuzzel [')" 1                 # no password prompt
log_has "[Connected to $OPEN]"
assert_file "$ST/nm-profiles" keep-1

PW='hunter2 & "quoted" pw'                         # secured network, right password
wb_reset; replies 1 "$PW"; print -r -- "$PW" > "$ST/nm-password"
wb_run "$FZ"; assert_rc 0 "secured network"
log_has "fuzzel [--dmenu] [--prompt-only=Password for $CAFE: ] [--password] [--cache=/dev/null]"
[[ "$(grep -F -- '--password' "$LOG")" != *on-demand* ]] || fail "the password prompt must keep exclusive focus"
log_has "nmcli [-w] [30] [device] [wifi] [connect] [$CAFE] [password] [$PW]"
log_has "[Connected to $CAFE]"
assert_file "$ST/nm-profiles" keep-1              # the half-made profile of attempt 1 is gone
# The password is in exactly one place: the argv of that one nmcli call. Not in a
# notification, not in fuzzel's arguments, not in any file the script could write.
assert_eq "stub calls carrying the password" "$(log_count hunter2)" 1
leaks="$(grep -rl hunter2 "$H" "$C/run" "$C/elsewhere" "$C/out.txt" 2>/dev/null || true)"
[[ -z "$leaks" ]] || fail "password written to: $leaks"

wb_reset; replies 1 "wrong one"                    # wrong password
wb_run "$FZ"; assert_rc 1 "wrong password"
log_has '[critical]'; log_has 'wrong password?'
assert_file "$ST/nm-profiles" keep-1              # not remembered, and keep-1 not touched
assert_eq "calls carrying the wrong password" "$(log_count 'wrong one')" 1

wb_reset; replies 1 CANCEL                         # Esc at the password prompt
wb_run "$FZ"; assert_rc 0 "password prompt cancelled"
assert_eq "connect attempts" "$(log_count '[wifi] [connect]')" 1
log_lacks '[password]'; log_has '[Cancelled]'
assert_file "$ST/nm-profiles" keep-1

wb_reset; replies 3                                # enterprise: handed to the editor, no prompt
wb_run "$FZ"; assert_rc 0 "802.1X"
log_has 'nm-connection-editor'; log_has 'enterprise (802.1X)'
assert_eq "fuzzel calls" "$(log_count 'fuzzel [')" 1
assert_file "$ST/nm-profiles" keep-1

wb_reset; replies 4                                # a failure that is not about secrets
wb_run NM_ERROR="No network with SSID '🍕 pizza' found." "$FZ"; assert_rc 1 "generic failure"
log_has "Could not connect to 🍕 pizza: No network with SSID"
assert_eq "fuzzel calls" "$(log_count 'fuzzel [')" 1
assert_file "$ST/nm-profiles" keep-1

# ── hostile names ─────────────────────────────────────────────────────────────────
print -rl -- 'x]$(touch PWNED)' 'a[$(touch PWNED)]' '<b>&amp' > "$ST/nm-connectable"
wb_reset; replies 5
wb_run "$FZ"; assert_rc 0; log_has '[connect] [x]$(touch PWNED)]'
wb_reset; replies 6
wb_run "$FZ"; assert_rc 0; log_has '[connect] [a[$(touch PWNED)]]'
no_pwned
wb_reset; replies 7                                # markup is escaped for mako, not for nmcli
wb_run "$FZ"; assert_rc 0
log_has '[connect] [<b>&amp]'; log_has '[Connected to &lt;b&gt;&amp;amp]'

# ── the action rows ───────────────────────────────────────────────────────────────
wb_reset; replies 9 CANCEL                         # Rescan: scans, then shows the menu again
wb_run "$FZ"; assert_rc 0 "rescan"
log_has '[list] [--rescan] [yes]'; assert_eq "fuzzel calls" "$(log_count 'fuzzel [')" 2
assert_same "rows after the rescan" "$(rows 1)" "$(rows 2)"

wb_reset; replies 8
wb_run "$FZ"; assert_rc 0 "disconnect"; log_has 'nmcli [device] [disconnect] [wlan0]'

wb_reset; replies 10
wb_run "$FZ"; assert_rc 0 "radio off"; log_has 'nmcli [radio] [wifi] [off]'
assert_file "$ST/nm-radio" disabled

wb_reset; replies 0 CANCEL                         # radio is off now: one row, turning it on
wb_run "$FZ"; assert_rc 0 "radio on"
assert_same "rows with the radio off" "Turn Wi-Fi on" "$(rows 1)"
log_has 'nmcli [radio] [wifi] [on]'; log_has '[list] [--rescan] [yes]'
assert_same "rows once it is back on" "$(print -rl -- $expected)" "$(rows 2)"

# ── nothing to show, nothing to talk to ───────────────────────────────────────────
wb_reset; replies CANCEL; : > "$ST/nm-wifi-list"   # no networks in range
wb_run "$FZ"; assert_rc 0
assert_same "rows without networks" $'Rescan\nTurn Wi-Fi off' "$(rows)"
print -rl -- $wifi > "$ST/nm-wifi-list"

wb_reset; print -r -- $'lo:loopback\neth0:ethernet' > "$ST/nm-devices"
wb_run "$FZ"; assert_rc 1 "no Wi-Fi device"
log_has '[critical]'; log_has '[No Wi-Fi device found]'; log_lacks 'fuzzel ['
print -r -- 'wlan0:wifi' > "$ST/nm-devices"

wb_reset
wb_run NM_DOWN=1 "$FZ"; assert_rc 1 "NetworkManager down"
log_has '[NetworkManager is not answering]'; log_lacks 'fuzzel ['

# Notifications are a courtesy: a failing or missing notify-send must not stop a join.
wb_reset; replies 2; print -r -- "$OPEN" > "$ST/nm-connectable"
wb_run NOTIFY_RC=1 "$FZ"; assert_rc 0 "notify-send failing"; log_has "[connect] [$OPEN]"
wb_reset; replies 2; rm "$BIN/notify-send"
wb_run "$FZ"; assert_rc 0 "notify-send missing"; log_has "[connect] [$OPEN]"

wb_reset; rm "$BIN/fuzzel"
wb_run "$FZ"; assert_rc 1 "fuzzel missing"; assert_no_mutation
