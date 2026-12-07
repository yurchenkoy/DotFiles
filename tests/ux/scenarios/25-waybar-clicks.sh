# shellcheck shell=bash
#: Kind: asserts. Waybar's click targets, with the real waybar, mako and fuzzel running inside
#: the nest and every backend faked (nmcli, bluetoothctl, wpctl, pw-dump, checkupdates, paru,
#: curl: the fakes of tests/lib-waybar.zsh). Nothing here can change the machine's network,
#: Bluetooth or audio state.
#: Right click (tier 1): popup-toggle.sh + the bar-popup window rules, with foot stand-ins that
#: carry the real apps' class and title. Left click (tier 2): the fz-wifi / fz-bluetooth /
#: fz-audio menus: where they appear, that typing reaches them at once, that Esc and losing
#: focus close them without doing anything, and that the Wi-Fi password prompt stays put.
#: Also: the layer namespaces the blur rules in layers.lua match.
#: The rig has no pointer buttons, so each click is made by running the module's own
#: on-click command, read from the config.

for dep in zsh waybar mako fuzzel notify-send makoctl; do
	command -v "$dep" >/dev/null || { note "skipped" "$dep is not installed"; return 0; }
done

# ── scene: a private bin dir in front of the rig's PATH, a deployed copy in the sandbox HOME ──
WB=$RIG_OUT/waybar
mkdir -p "$WB/bin" "$WB/st"
: >"$WB/calls.log"
zsh -c 'fail() { print -u2 -- "$*"; exit 1 }; source "$1/tests/lib-waybar.zsh"; BIN=$2; wb_stubs' _ "$UX_REPO" "$WB/bin" ||
	{ bad "could not build the backend fakes"; return 0; }
rm -f "$WB/bin"/{hyprctl,fuzzel,notify-send,sleep} # the real ones are safe inside the nest
for real in fuzzel waybar mako notify-send makoctl; do ln -sf "$(command -v "$real")" "$WB/bin/$real"; done
standin() { # NAME CLASS TITLE: a foot that looks like the GTK app to the window rules
	# shellcheck disable=SC2016
	printf '#!/bin/sh\necho "%s [standin]" >> "$STUB_LOG"\nexec foot -a "%s" -T "%s" sleep 3600\n' "$1" "$2" "$3" >"$WB/bin/$1"
	chmod +x "$WB/bin/$1"
}
standin pavucontrol org.pulseaudio.pavucontrol "Volume Control"
standin blueman-manager blueman-manager "Bluetooth Devices"
standin nm-connection-editor nm-connection-editor "Network Connections"

ST=$WB/st
printf 'wlan0:wifi\nlo:loopback\n' >"$ST/nm-devices"
echo enabled >"$ST/nm-radio"
cat >"$ST/nm-wifi-list" <<'EOF'
*:82:WPA2:AA\:BB\:CC\:DD\:EE\:01:Home Net
 :64:WPA2 WPA3:AA\:BB\:CC\:DD\:EE\:03:Café\: 5G \\ fast
 :47::AA\:BB\:CC\:DD\:EE\:04:Airport Free WiFi
 :33:WPA2 802.1X:AA\:BB\:CC\:DD\:EE\:05:eduroam
EOF
echo keep-1 >"$ST/nm-profiles"
echo "Airport Free WiFi" >"$ST/nm-connectable"
echo secret >"$ST/nm-password"
printf 'Controller 00:11:22:33:44:55 (public)\n\tPowered: yes\n' >"$ST/bt-show"
printf 'Device AA:AA:AA:AA:AA:01 MX Master 3S\nDevice AA:AA:AA:AA:AA:02 WH-1000XM5\n' >"$ST/bt-paired"
echo AA:AA:AA:AA:AA:01 >"$ST/bt-connected"
echo AA:AA:AA:AA:AA:02 >"$ST/bt-connectable"
cat >"$ST/pw-dump.json" <<'EOF'
[{"id":43,"type":"PipeWire:Interface:Node","info":{"props":{"media.class":"Audio/Sink","node.name":"hdmi","node.description":"HDMI Stereo"}}},
 {"id":51,"type":"PipeWire:Interface:Node","info":{"props":{"media.class":"Audio/Sink","node.name":"bt","node.description":"WH-1000XM5"}}},
 {"id":30,"type":"PipeWire:Interface:Metadata","props":{"metadata.name":"default"},"metadata":[{"key":"default.audio.sink","value":{"name":"hdmi"}}]}]
EOF
printf 'linux 1-1 -> 1-2\nmesa 1-1 -> 1-2\n' >"$ST/checkupdates-out"
echo '{"current_condition":[{"FeelsLikeC":"6","humidity":"77","temp_C":"8","weatherCode":"119","weatherDesc":[{"value":"Cloudy"}],"windspeedKmph":"4"}],"nearest_area":[{"areaName":[{"value":"Testville"}]}],"weather":[{"maxtempC":"8","mintempC":"6"}]}' >"$ST/curl-body"

# Copies, not links, so the generated colour files stay out of the working tree.
mkdir -p "$UX_HOME/.config/fuzzel" "$UX_HOME/.config/mako" "$UX_HOME/.local/bin"
rm -rf "$UX_HOME/.config/waybar"
cp -R "$UX_REPO/configs/waybar" "$UX_HOME/.config/waybar"
cp "$UX_REPO/configs/fuzzel/fuzzel.ini" "$UX_HOME/.config/fuzzel/fuzzel.ini"
cp "$UX_REPO/configs/mako/config" "$UX_HOME/.config/mako/config"
for s in fz-wifi fz-bluetooth fz-audio; do ln -sf "$UX_REPO/scripts/$s" "$UX_HOME/.local/bin/$s"; done
env -i HOME="$UX_HOME" PATH=/usr/bin zsh "$UX_REPO/scripts/theme-apply" >/dev/null || bad "theme-apply into the sandbox HOME"

wb() { nrun env PATH="$WB/bin:$RIG_PATH" STUB_LOG="$WB/calls.log" STUB_STATE="$ST" "$@"; }
bg() {
	wb setsid "$@" >>"$RIG_OUT/clients.log" 2>&1 &
	disown
}
click() { bg sh -c "$1"; } # what Waybar does with an on-click string
cfg() { sed 's|^[[:space:]]*//.*$||' "$UX_REPO/configs/waybar/$1" | jq -r "$2"; }
LAYER='[.. | objects | select(has("namespace"))]' # every layer surface, flat
menu_open() { expect "$1" layers "$LAYER | any(.namespace == \"fuzzel\")"; }
menu_gone() { expect "$1" layers "$LAYER | all(.namespace != \"fuzzel\")"; }
calls() { grep -c -- "$1" "$WB/calls.log" || true; }
no_changes() { check "$1" 0 "$(grep -cE '\[(connect|disconnect|delete|power|set-default)\]|radio\] \[wifi\] \[o|^rfkill' "$WB/calls.log" || true)"; }

# ── the bar and the notification daemon: namespaces the layer rules match ─────────────────
step "waybar and mako inside the nest"
bg mako
bg waybar
expect "waybar's layer namespace is 'waybar', 30 px high, full width" layers \
	"$LAYER | any(.namespace == \"waybar\" and .h == 30 and .w == 1280)" "$LAYER | map(.namespace) | join(\",\")"
expect "the bar reserves 30 px at the top" monitors '.[0].reserved == [0, 30, 0, 0]'
wb notify-send -a audio -t 60000 "Layer check" "namespace of a mako surface"
expect "mako's layer namespace is 'notifications'" layers "$LAYER | any(.namespace == \"notifications\")" \
	"$LAYER | map(.namespace) | join(\",\")"
check "no config errors with the layer and window rules loaded" "" "$(nh configerrors | tr -d '[:space:]')"
win a
cursor 300 500
shot 01-bar
wb makoctl dismiss -a

# ── tier 1: right click ───────────────────────────────────────────────────────────────────
A=$(cfg config.jsonc '.wireplumber."on-click-right"')
B=$(cfg modules-custom.jsonc '."custom/bluetooth"."on-click-right"')
N=$(cfg config.jsonc '.network."on-click-right"')
popup() { # LABEL CLASS COMMAND
	step "right click on $1"
	note "command" "$3"
	click "$3"
	expect "$2 opens floating, pinned, 720x520, top-right, 8 px under the bar" clients \
		"any(.[]; .class == \"$2\" and .floating and .pinned and .size == [720, 520] and .at == [552, 38] and (.tags | any(startswith(\"bar-popup\"))))" \
		".[] | select(.class == \"$2\") | \"\(.at) \(.size) floating=\(.floating) pinned=\(.pinned) tags=\(.tags)\""
	[[ $1 == volume ]] && shot 02-popup-volume
	click "$3"
	expect "the same click closes it" clients "all(.[]; .class != \"$2\")"
}
popup volume org.pulseaudio.pavucontrol "$A"
popup bluetooth blueman-manager "$B"
popup network nm-connection-editor "$N"

step "nm-connection-editor's edit dialog shares the class but is left alone"
click "$N"
expect "main window open" clients 'any(.[]; .title == "Network Connections")'
bg foot -a nm-connection-editor -T "Editing Home Net" sleep 3600
expect "the dialog is not tagged, pinned or moved by the popup rule" clients \
	'any(.[]; .title == "Editing Home Net" and (.pinned | not) and (.tags | length) == 0 and .size != [720, 520])'
dsp 'hl.dsp.focus({ workspace = "2" })'
expect_ws 2
expect "the pinned popup followed to workspace 2" clients 'any(.[]; .title == "Network Connections" and .workspace.id == 2)'
click "$N"
expect "right click on another workspace closes the main window, not the dialog" clients \
	'all(.[]; .title != "Network Connections") and any(.[]; .title == "Editing Home Net")'
dsp 'hl.dsp.focus({ workspace = "1" })'
for pid in $(jv clients '.[] | select(.class == "nm-connection-editor") | .pid'); do kill "$pid"; done
expect "dialog closed" clients 'all(.[]; .class != "nm-connection-editor")'

# ── tier 2: left click ────────────────────────────────────────────────────────────────────
step "left click on network: fz-wifi"
: >"$WB/calls.log"
click "$(cfg config.jsonc '.network."on-click"')"
expect "the menu is a fuzzel layer, 8 px under the bar and 8 px in from the right edge" layers \
	"$LAYER | any(.namespace == \"fuzzel\" and .y == 38 and .x + .w == 1272)" \
	"$LAYER | map(select(.namespace == \"fuzzel\"))[0] | \"\(.x),\(.y) \(.w)x\(.h)\""
shot 03-menu-wifi
key a i r p # typing must reach the menu without a click (on-demand focus)
shot 04-menu-wifi-typed
key esc
menu_gone "Esc closes it"
no_changes "Esc changed nothing"

click "$(cfg config.jsonc '.network."on-click"')"
menu_open "menu open again"
key a i r p enter
expect_file() { local i; for ((i = 0; i < UX_POLLS; i++)); do grep -qF -- "$2" "$WB/calls.log" && { ok "$1" "$2"; return; }; sleep 0.05; done; bad "$1" "not in the call log: $2"; }
expect_file "typing 'airp' + Enter joins the open network (2 actions after the click)" 'nmcli [-w] [20] [device] [wifi] [connect] [Airport Free WiFi]'
menu_gone "no password prompt for an open network"
wb makoctl dismiss -a

step "fz-wifi: a secured network asks for the password, and the prompt survives a focus change"
: >"$WB/calls.log"
click "$(cfg config.jsonc '.network."on-click"')"
menu_open "menu open"
key c a f enter
expect_file "first attempt without a password" '[connect] [Café: 5G \ fast]'
menu_open "password prompt shown"
shot 05-wifi-password-prompt
dsp 'hl.dsp.focus({ window = "class:ux.a" })'
sleep 0.3
menu_open "still there after focus was sent elsewhere (exclusive focus)"
key s e c r e t enter
expect_file "second attempt carries the typed password" '[connect] [Café: 5G \ fast] [password] [secret]'
check "the half-made profile of the first attempt was removed, the old one kept" keep-1 "$(cat "$ST/nm-profiles")"
check "the password went to exactly one call" 1 "$(calls secret)"
wb makoctl dismiss -a

step "left click on Bluetooth: fz-bluetooth, dismissed by focus moving to a window"
: >"$WB/calls.log"
click "$(cfg modules-custom.jsonc '."custom/bluetooth"."on-click"')"
menu_open "menu open"
shot 06-menu-bluetooth
dsp 'hl.dsp.focus({ window = "class:ux.a" })'
menu_gone "focusing a window closes the menu (what a click elsewhere does)"
no_changes "and nothing was changed"

click "$(cfg modules-custom.jsonc '."custom/bluetooth"."on-click"')"
menu_open "menu open again"
key down enter
expect_file "Down, Enter connects the second paired device" 'bluetoothctl [--timeout] [12] [connect] [AA:AA:AA:AA:AA:02]'
expect_file "the bar module is told to refresh" 'pkill [-RTMIN+11] [waybar]'
wb makoctl dismiss -a

step "left click on volume: fz-audio"
: >"$WB/calls.log"
click "$(cfg config.jsonc '.wireplumber."on-click"')"
menu_open "menu open"
shot 07-menu-audio
key down enter
expect_file "Down, Enter makes the second output the default" 'wpctl [set-default] [51]'
expect "a notification confirms it" layers "$LAYER | any(.namespace == \"notifications\")"
note "notification" "$(wb makoctl list -j | jq -r '.[0] | "\(.app_name): \(.summary) / \(.body)"' 2>/dev/null)"
shot 08-audio-notification
