# fz-vpn against a stub of the Proton VPN CLI (tests/tools/stubs/protonvpn). fz-vpn is
# shipped but not bound to a key; see docs/desktop-notes.md.
source "$TESTS/lib-tools.zsh"
tools_case
S="$REPO/scripts/fz-vpn"
stub_fuzzel
ln -s "$TESTS/tools/stubs/protonvpn" "$BIN/protonvpn"
vpn_state() { cat "$T/run/fake-vpn-state" 2>/dev/null || print disconnected }

# 1. disconnected: status above the prompt, two entries; "Fastest server" connects and the
#    "Connecting…" notification is replaced by the result.
fuzzel_script 0 '^Fastest'
trun "$S"
assert_rc 0
called '^fuzzel .*--mesg=Status: Disconnected '
assert_eq "entries" "$(<"$T/fuzzel.stdin.1")" $'Fastest server\nCountry…'
called '^protonvpn connect$'
assert_eq "state" "$(vpn_state)" connected
called '^notify-send -a fz-vpn -p -t 30000 -- Proton VPN Connecting to the fastest server…$'
called '^notify-send -a fz-vpn -r 42 -t 5000 -- Proton VPN connected Connected to NO#12 in Oslo, Norway\.'

# 2. connected: four status lines, Disconnect first, and it disconnects.
reset_calls; fuzzel_script 0 '^Disconnect'
trun "$S"
assert_rc 0
called 'Server: NO#12 in Oslo, Norway'
assert_eq "first entry" "$(head -n1 "$T/fuzzel.stdin.1")" Disconnect
assert_eq "state" "$(vpn_state)" disconnected
called '^notify-send -a fz-vpn -t 5000 -- Proton VPN Disconnected\.$'

# 3. country picker: rows come from the CLI's table (header and rule dropped), the code is used.
reset_calls; fuzzel_script 0 '^Country' 0 'Switzerland'
trun "$S"
assert_rc 0
assert_eq "country rows" "$(<"$T/fuzzel.stdin.2")" $'NO\tNorway\nUS\tUnited States\nCH\tSwitzerland\nGB\tUnited Kingdom'
called '^protonvpn connect --country CH$'
called 'Proton VPN connected Connected to CH#7'

# 4. Escape at either menu: nothing.
print disconnected > "$T/run/fake-vpn-state"
reset_calls; fuzzel_script
trun "$S"
assert_rc 0
not_called '^protonvpn (connect|disconnect)'; not_called '^notify-send'
reset_calls; fuzzel_script 0 '^Country'
trun "$S"
assert_rc 0
not_called '^protonvpn connect'

# 5. the GTK app is open (the CLI refuses, with exit 0): explained, no menu.
reset_calls
trun FAKE_VPN_MODE=gui "$S"
assert_rc 1
called '^notify-send -a fz-vpn -u critical -- Proton VPN app is open '
not_called '^fuzzel'

# 6. not signed in; free plan asked for a country; connection failure: the CLI's own words.
reset_calls; fuzzel_script 0 '^Fastest'
trun FAKE_VPN_MODE=signedout "$S"
assert_rc 1
called "Proton VPN: not signed in Run 'protonvpn signin <username>' in a terminal\.$"
reset_calls; fuzzel_script 0 '^Country' 0 'Norway'
trun FAKE_VPN_MODE=free "$S"
assert_rc 1
called 'Proton VPN: not connected Location selection is not available on the free plan'
reset_calls; fuzzel_script 0 '^Fastest'
trun FAKE_VPN_MODE=fail "$S"
assert_rc 1
called '^notify-send -a fz-vpn -r 42 -u critical -- Proton VPN: not connected Connection failed'
assert_eq "state" "$(vpn_state)" disconnected

# 7. the CLI is not installed.
reset_calls; unstub protonvpn
trun "$S"
assert_rc 1
called '^notify-send -a fz-vpn -u critical -- Missing dependency protonvpn is not installed$'
