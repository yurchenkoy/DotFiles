# scripts/system-setup on a made-up Arch desktop: only what is missing is changed, greetd is
# never started, and what somebody chose (greeter, login manager, Nvidia driver) stays.
source "$TESTS/lib-bootstrap.zsh"
CONF_DEFAULT=$'[terminal]\n# a comment of the package\nvt = 1\n\n[default_session]\ncommand = "agreety --cmd /bin/sh"\nuser = "greeter"'

# desktop: Arch after setup.sh: the packages are there, the system part is untouched.
# The real system-setup and package list run; the stand-in repo is not needed.
desktop() {
  new_machine arch
  mv "$SHELF/zsh" "$BIN/zsh"
  quiet_stub tuigreet <<< "exit 64"; quiet_stub start-hyprland <<< "exit 64"
  mkdir -p "$FAKE"/etc/{greetd,modules-load.d,udev/rules.d,systemd/system} "$FAKE/dev/input" "$FAKE/sys/bus/pci/devices"
  print -r -- "$CONF_DEFAULT" > "$FAKE/etc/greetd/config.toml"
  mkdir -p "$FAKE/dev/input/by-path"; KBD="$FAKE/dev/input/by-path/platform-i8042-event-kbd"
  touch "$FAKE/dev/uinput" "$KBD"; chmod 000 "$FAKE/dev/uinput" "$KBD"
  pci 0000:00:1f.3 0x8086 0x040300        # a sound device
  print -r -- $'base\nlinux' > "$STUB_STATE/installed"
}
pci() { mkdir -p "$FAKE/sys/bus/pci/devices/$1"; print -r -- "$2" > "$FAKE/sys/bus/pci/devices/$1/vendor"; print -r -- "$3" > "$FAKE/sys/bus/pci/devices/$1/class"; }

desktop; pci 0000:01:00.0 0x10de 0x030000; pci 0000:01:00.1 0x10de 0x040300
CONF="$FAKE/etc/greetd/config.toml"

# ── dry run: every root command is shown, none runs ──
before="$(machine)"
system_setup --dry-run
assert_rc 0 "--dry-run"
assert_same "the machine after --dry-run" "$before" "$(machine)"
assert_not_called '^sudo'
for words in "sudo systemctl enable NetworkManager.service" "sudo systemctl enable bluetooth.service" "sudo systemctl enable greetd.service" \
  "sudo cp -p $CONF" "sudo install -m 644" "sudo gpasswd -a tester input" "sudo pacman -S --needed nvidia-open libva-nvidia-driver" 'KERNEL=="uinput"' "--cmd start-hyprland"; do
  assert_out_has "$words"
done
shown="$(print -r -- "$OUT" | grep -c 'would run: sudo')"

# ── the real run ──
: > "$LOG"
system_setup
assert_rc 0 "first run"
[[ "$(grep -c '^sudo' "$LOG")" == "$shown" ]] || fail "--dry-run showed $shown root commands, the run made $(grep -c '^sudo' "$LOG")"
assert_same "enabled units" $'NetworkManager.service\nbluetooth.service\ngreetd.service' "$(cat "$STUB_STATE/enabled")"
assert_not_called 'systemctl .*(start|restart|--now)'
grep -q '^command = "tuigreet .*--cmd start-hyprland"$' "$CONF" || fail "greetd does not show tuigreet"
assert_same "the rest of greetd's config" "$(print -r -- "$CONF_DEFAULT" | grep -v '^command')" "$(grep -v '^command' "$CONF")"
kept=("$CONF".before-dotfiles-*(N)); (( ${#kept} == 1 )) || fail "the old greetd config was not kept"
assert_file "$kept[1]" "$CONF_DEFAULT"
assert_file "$FAKE/etc/modules-load.d/dotfiles-uinput.conf" uinput
grep -q 'KERNEL=="uinput", GROUP="input"' "$FAKE/etc/udev/rules.d/99-dotfiles-uinput.rules" || fail "no udev rule"
assert_out_has "read all keystrokes"
assert_called '^gpasswd -a tester input$'
assert_called '^sudo pacman -S --needed nvidia-open libva-nvidia-driver$'
left=("$C"/tmp/*(DN)); (( ! ${#left} )) || fail "temporary files left behind"

# ── again, before the reboot: the devices still refuse, but nothing is missing ──
before="$(machine)"; : > "$LOG"
system_setup
assert_rc 0 "second run"
assert_same "the machine after a second run" "$before" "$(machine)"
assert_not_called '^sudo'
assert_out_has "works after the next reboot"

# ── access that works, however it was arranged, needs none of our files ──
desktop; chmod 600 "$FAKE/dev/uinput" "$KBD"
system_setup
assert_rc 0
assert_out_has "your user can use the keyboard devices"
assert_absent "$FAKE/etc/udev/rules.d/99-dotfiles-uinput.rules"
assert_absent "$FAKE/etc/modules-load.d/dotfiles-uinput.conf"
assert_not_called 'gpasswd'
# Somebody's own rule is there and only the group is missing: no second rule.
desktop; print -r -- 'KERNEL=="uinput", GROUP="input", TAG+="uaccess"' > "$FAKE/etc/udev/rules.d/99-input.rules"
print -r -- uinput > "$FAKE/etc/modules-load.d/uinput.conf"
system_setup
assert_rc 0
assert_absent "$FAKE/etc/udev/rules.d/99-dotfiles-uinput.rules"
assert_absent "$FAKE/etc/modules-load.d/dotfiles-uinput.conf"
assert_called '^gpasswd -a tester input$'
# No Nvidia card here: no driver, and a word about env.lua.
assert_not_called 'pacman -S'
assert_out_has "env.lua"

# ── greetd: a command that is not the default, and another login manager ──
desktop; own="${CONF_DEFAULT/agreety --cmd \/bin\/sh/tuigreet --cmd sway}"; print -r -- "$own" > "$CONF"
system_setup
assert_rc 0
assert_file "$CONF" "$own"
kept=("$CONF".before-dotfiles-*(N)); (( ! ${#kept} )) || fail "a config that was not changed was copied"
assert_called '^systemctl enable greetd.service$'
desktop; ln -s /usr/lib/systemd/system/sddm.service "$FAKE/etc/systemd/system/display-manager.service"
system_setup
assert_rc 0
assert_out_has "sddm.service"
assert_file "$CONF" "$CONF_DEFAULT"
assert_not_called 'enable greetd'
# tuigreet is not installed: a greeter that cannot start would lock the owner out.
desktop; mv "$BIN/tuigreet" "$C/unused/"
system_setup
assert_rc 1 "without tuigreet"
assert_file "$CONF" "$CONF_DEFAULT"
assert_not_called 'enable greetd'
assert_called '^systemctl enable bluetooth.service$'       # the other items still ran

# ── an Nvidia driver that is there stays ──
for driver in nvidia-open-dkms nvidia-580xx-dkms nvidia-lts; do
  desktop; pci 0000:01:00.0 0x10de 0x030200; print -r -- "$driver" >> "$STUB_STATE/installed"
  system_setup
  assert_rc 0
  assert_out_has "$driver; left as it is"
  assert_not_called 'pacman -S'
done
# nvidia-utils alone is no driver. A card without any driver in /sys/class/drm is found.
desktop; pci 0000:01:00.0 0x10de 0x030000; print -r -- nvidia-utils >> "$STUB_STATE/installed"
system_setup
assert_rc 0; assert_called '^sudo pacman -S --needed nvidia-open'
# Our own driver, one package missing: only that one.
desktop; pci 0000:01:00.0 0x10de 0x030000; print -r -- nvidia-open >> "$STUB_STATE/installed"
system_setup
assert_rc 0; assert_called '^sudo pacman -S --needed libva-nvidia-driver$'
# pacman cannot answer: unknown is not "no driver".
desktop; pci 0000:01:00.0 0x10de 0x030000; touch "$STUB_STATE/pacman-fails"
system_setup
assert_rc 1 "pacman -Qq fails"
assert_not_called '^sudo pacman'

# ── a failure is counted and the rest goes on ──
desktop; touch "$STUB_STATE/enable-fails"
system_setup
assert_rc 1 "systemctl enable fails"
assert_called '^gpasswd'

# ── refusals ──
desktop; print 0 > "$STUB_STATE/uid"; before="$(machine)"; : > "$LOG"
system_setup
assert_rc 2 "as root, with the redirect"; assert_out_has "refused for root"
run "$R/scripts/system-setup"
assert_rc 2 "as root"; assert_out_has "not as root"
mv "$STUB_STATE/uid" "$C/unused/"; mv "$BIN/pacman" "$C/unused/pacman-stub"
system_setup
assert_rc 2 "not Arch"
system_setup --nonsense
assert_rc 2 "unknown flag"
assert_not_called '^sudo'
