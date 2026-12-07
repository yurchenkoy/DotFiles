# popup-toggle.sh: the right-click helper. Launch if closed, close if open.
source "$TESTS/lib-waybar.zsh"
wb_case
PT="$REPO/configs/waybar/scripts/popup-toggle.sh"

wb_run "$PT" org.pulseaudio.pavucontrol '' pavucontrol --tab 3        # nothing open: launch
assert_rc 0; log_has 'pavucontrol [--tab] [3]'; log_lacks '[dispatch]'

cat > "$ST/hypr-clients.json" <<'JSON'
[ {"address":"0x55d0aa01","class":"brave-browser","title":"Volume Control - Brave"},
  {"address":"0x55d0aa02","class":"nm-connection-editor","title":"Editing Home Net"},
  {"address":"0x55d0aa03","class":"org.pulseaudio.pavucontrol","title":"Volume Control"},
  {"address":"0x55d0aa04","class":"org.pulseaudio.pavucontrol","title":"Volume Control"} ]
JSON
wb_reset
wb_run "$PT" org.pulseaudio.pavucontrol '' pavucontrol                # open: close the first one
assert_rc 0
log_has 'hyprctl [dispatch] [hl.dsp.window.close({ window = "address:0x55d0aa03" })]'
log_lacks 'pavucontrol ['; assert_eq "dispatch calls" "$(log_count '[dispatch]')" 1

# The title filter: an edit dialog shares the class but is not the main window, so the
# click opens the main window instead of closing the dialog.
wb_reset
wb_run "$PT" nm-connection-editor '^Network Connections$' nm-connection-editor
assert_rc 0; log_has 'nm-connection-editor'; log_lacks '[dispatch]'

wb_reset                                                             # class is an exact match
wb_run "$PT" pavucontrol '' pavucontrol
assert_rc 0; log_lacks '[dispatch]'

wb_reset                                                             # Hyprland not answering: still launch
wb_run HYPRCTL_DOWN=1 "$PT" blueman-manager '' blueman-manager
assert_rc 0; log_has 'blueman-manager'; log_lacks '[dispatch]'

wb_reset; print 'garbage' > "$ST/hypr-clients.json"
wb_run "$PT" blueman-manager '' blueman-manager
assert_rc 0; log_has 'blueman-manager'

wb_reset
wb_run "$PT" only-a-class; assert_rc 64 "usage error"; assert_out_has usage
