# fz-bluetooth: paired devices, connect/disconnect, adapter power, pairing hand-off.
source "$TESTS/lib-waybar.zsh"
wb_case
FZ="$REPO/scripts/fz-bluetooth"

M1=AA:AA:AA:AA:AA:01; M2=AA:AA:AA:AA:AA:02; M3=AA:AA:AA:AA:AA:03
print -rl -- "Device $M1 MX Master 3S" "Device $M2 WH-1000XM5 (living room)" "Device $M3 <i>Tom & Jerry's</i> 🎧" > "$ST/bt-paired"
print -r -- $M1 > "$ST/bt-connected"
print -rl -- $M2 $M3 > "$ST/bt-connectable"

replies CANCEL
wb_run "$FZ"; assert_rc 0 "Esc"
# Devices first, actions last: Enter on the preselected row never powers the adapter off.
assert_same "menu rows" "$(print -rl -- $'\uf00c MX Master 3S' '  WH-1000XM5 (living room)' \
  "  <i>Tom & Jerry's</i> 🎧" 'Pair a new device…' 'Turn Bluetooth off')" "$(rows)"
assert_no_mutation
log_has 'fuzzel [--dmenu] [--index] [--keyboard-focus=on-demand] [--cache=/dev/null] [--anchor=top-right]'

for junk in "nothing like it" 5 99; do
  wb_reset; replies "$junk"
  wb_run "$FZ"; assert_rc 0 "reply '$junk'"; assert_no_mutation
done

wb_reset; replies 1                                # connect
wb_run "$FZ"; assert_rc 0 "connect"
log_has "bluetoothctl [--timeout] [12] [connect] [$M2]"
log_has '[Connected to WH-1000XM5 (living room)]'
log_has 'pkill [-RTMIN+11] [waybar]'               # the bar module refreshes at once
grep -Fxq $M2 "$ST/bt-connected" || fail "stub state: $M2 not connected"

wb_reset; replies 1                                # the same row again: disconnect
wb_run "$FZ"; assert_rc 0 "disconnect"
log_has "[disconnect] [$M2]"; log_has '[Disconnected WH-1000XM5 (living room)]'

wb_reset; replies 2                                # markup in a name is escaped for mako
wb_run "$FZ"; assert_rc 0
log_has "[Connected to &lt;i&gt;Tom &amp; Jerry's&lt;/i&gt; 🎧]"

# Out of range. bluetoothctl still exits 0 (it does, on some versions): the script asks
# bluez whether the device is connected instead of trusting the exit status.
wb_reset; replies 1; print -r -- $M3 > "$ST/bt-connectable"
wb_run "$FZ"; assert_rc 0 "connect that does not take"
log_has '[critical]'; log_has '[Could not connect to WH-1000XM5 (living room)]'

wb_reset; replies 3                                # pairing goes to blueman
wb_run "$FZ"; assert_rc 0 "pair"; log_has 'blueman-manager'; log_lacks '[power]'

wb_reset; replies 4                                # adapter off
wb_run "$FZ"; assert_rc 0 "power off"; log_has '[power] [off]'; log_has 'pkill [-RTMIN+11] [waybar]'

wb_reset; replies CANCEL                           # off: a single row
wb_run "$FZ"; assert_rc 0
assert_same "rows with the adapter off" "Turn Bluetooth on" "$(rows)"; assert_no_mutation

wb_reset; replies 0
wb_run BT_POWER_FAILS=1 "$FZ"; assert_rc 1 "power on failing"
log_has '[critical]'; log_has '[Could not turn Bluetooth on]'

wb_reset; replies 0
wb_run "$FZ"; assert_rc 0 "power on"; log_has 'rfkill [unblock] [bluetooth]'; log_has '[power] [on]'

wb_reset; replies CANCEL; : > "$ST/bt-paired"; : > "$ST/bt-connected"     # nothing paired
wb_run "$FZ"; assert_rc 0
assert_same "rows with nothing paired" $'Pair a new device…\nTurn Bluetooth off' "$(rows)"

wb_reset; : > "$ST/bt-show"                        # no adapter, or bluetoothd not running
wb_run "$FZ"; assert_rc 1 "no adapter"
log_has '[critical]'; log_has 'No Bluetooth adapter found'; log_lacks 'fuzzel ['

wb_reset; rm "$BIN/bluetoothctl"
wb_run "$FZ"; assert_rc 1 "bluetoothctl missing"; log_has 'missing dependency: bluetoothctl'
