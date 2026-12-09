# fz-audio: default output / input picker over pw-dump + wpctl.
source "$TESTS/lib-waybar.zsh"
wb_case
FZ="$REPO/scripts/fz-audio"

# A cut-down pw-dump: two sinks, two sources, a stream (not a device), a node without a
# description, and the metadata object that names the defaults.
node() { # id media.class node.name description
  jq -cn --argjson id $1 --arg c "$2" --arg n "$3" --arg d "$4" \
    '{id: $id, type: "PipeWire:Interface:Node", info: {props: ({"media.class": $c, "node.name": $n}
       + (if $d == "" then {} else {"node.description": $d} end))}}'
}
{ node 43 Audio/Sink hdmi 'HDMI / DisplayPort <Dell & Co>'
  node 51 Audio/Sink bt "WH-1000XM5"$'\t'"tabbed \\ name 🎧"
  node 60 Audio/Source mic 'Webcam Microphone'
  node 61 Audio/Source nameless.source ''
  node 70 Stream/Output/Audio brave 'Brave'
  print -r -- '{"id":30,"type":"PipeWire:Interface:Metadata","props":{"metadata.name":"default"},"metadata":[
    {"key":"default.audio.sink","value":{"name":"hdmi"}},{"key":"default.audio.source","value":{"name":"mic"}},
    {"key":"default.configured.audio.sink","value":{"name":"bt"}}]}'
  print -r -- '{"id":31,"type":"PipeWire:Interface:Metadata","props":{"metadata.name":"settings"},"metadata":[{"key":"x","value":"hdmi"}]}'
} | jq -s . > "$ST/pw-dump.json"

replies CANCEL
wb_run "$FZ"; assert_rc 0 "Esc"
assert_same "menu rows" "$(print -rl -- $'\uf00c Output  HDMI / DisplayPort <Dell & Co>' \
  '  Output  WH-1000XM5 tabbed \ name 🎧' '  Input   nameless.source' $'\uf00c Input   Webcam Microphone')" "$(rows)"
assert_no_mutation
log_has 'fuzzel [--dmenu] [--index] [--keyboard-focus=on-demand] [--cache=/dev/null] [--anchor=top-right]'

for junk in "no such device" 4 99; do
  wb_reset; replies "$junk"
  wb_run "$FZ"; assert_rc 0 "reply '$junk'"; assert_no_mutation
done

wb_reset; replies 1
wb_run "$FZ"; assert_rc 0 "switch output"
log_has 'wpctl [set-default] [51]'; log_has '[Now using WH-1000XM5 tabbed \ name 🎧]'
wb_reset; replies 2
wb_run "$FZ"; assert_rc 0 "switch input"; log_has 'wpctl [set-default] [61]'
wb_reset; replies 0
wb_run "$FZ"; assert_rc 0; log_has '[Now using HDMI / DisplayPort &lt;Dell &amp; Co&gt;]'

wb_reset; replies 1
wb_run WPCTL_RC=1 "$FZ"; assert_rc 1 "wpctl failing"
log_has '[critical]'; log_has 'Could not switch to WH-1000XM5'

wb_reset; print '[]' > "$ST/pw-dump.json"
wb_run "$FZ"; assert_rc 1 "no devices"; log_has '[No audio devices found]'; log_lacks 'fuzzel ['

wb_reset; print 'not json' > "$ST/pw-dump.json"
wb_run "$FZ"; assert_rc 1 "garbage from pw-dump"; log_has '[critical]'; log_lacks 'fuzzel ['

wb_reset; rm "$ST/pw-dump.json"                    # pw-dump exits 1: PipeWire not running
wb_run "$FZ"; assert_rc 1 "pw-dump failing"; log_has 'is PipeWire running?'; log_lacks 'fuzzel ['

wb_reset; rm "$BIN/wpctl"
wb_run "$FZ"; assert_rc 1 "wpctl missing"; log_has 'missing dependency: wpctl'
