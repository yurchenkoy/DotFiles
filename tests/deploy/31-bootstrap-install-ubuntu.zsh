# install/ubuntu.sh: the answers for the installer. The file names one disk by a serial
# that only this disk has, it is in place before the installer goes on, and the script
# itself writes to no disk.
source "$TESTS/lib-install.zsh"
new_install_case
as_library ubuntu.sh
file() { print -r -- "$ROOT_DIR/autoinstall.yaml" }
flag() { print -r -- "$ROOT_DIR/run/dotfiles/go" }
nothing_handed_over() { assert_absent "$(file)"; assert_absent "$(file).new"; assert_absent "$(flag)" }
# The same file through a full YAML parser, on machines that have one.
ruby_serial() {
  local ruby; ruby="$(whence -p ruby)" || return 0
  "$ruby" -ryaml -e 'y = YAML.load(File.read(ARGV[0])); m = y["storage"]["layout"]["match"]
    exit(m == {"serial" => ARGV[1]} && y.keys.sort == %w[identity late-commands ssh storage version] ? 0 : 1)' "$1" "$2"
}

# mv tells whether the flag was already there when the file moved into place.
mv "$BIN/mv" "$BIN/mv.real"
print -rl -- '#!/bin/sh' 'echo "mv $*" >> "$STUB_LOG"' '[ -e "$STUB_STATE/mv-fails" ] && exit 1' \
  '[ -e "$INSTALL_TEST_ROOT/run/dotfiles/go" ] && echo "FLAG BEFORE FILE" >> "$STUB_LOG"' 'exec mv.real "$@"' > "$BIN/mv"
chmod +x "$BIN/mv"

# ── a full run without a key ──
ubuntu_machine
ubuntu_answers nvme0n1 "ERASE nvme0n1"; install_run ubuntu.sh -- "${reply[@]}"
assert_rc 0 "ubuntu.sh"
assert_no_calls "$DISK_WRITERS|umount" "ubuntu.sh leaves the disks to the installer"
hash='$6$saltsaltsaltsalt$'"${(l:86::x:):-}"
assert_same "the generated file" "version=1
identity.hostname=newbox
identity.username=sam
identity.password=$hash
ssh.install-server=true
ssh.allow-pw=true
storage.layout.name=direct
storage.layout.match.serial=Samsung_SSD_990_PRO_2TB_S7KHNJ0W100001_1
late-commands[]=install -D -m 755 /run/dotfiles/bootstrap.sh /target/usr/local/bin/bootstrap.sh" "$(yaml_paths "$(file)")"
(( ($(zstat +mode "$(file)") & 8#777) == 8#600 )) || fail "others can read the file with the password hash"
assert_real "$(flag)"
assert_called "mv -f $(file).new $(file)"; grep -q "FLAG BEFORE FILE" "$LOG" && fail "the flag was set before the file was in place"
[[ "$(<"$STUB_STATE/openssl.sum")" == "$(print -r -- "$SECRET" | cksum)" ]] || fail "openssl did not get the typed password"
no_secret
assert_out_has "(hidden)"; assert_out_lacks '$6$'
[[ "${OUT##*what to do next}" == *Ctrl-Alt-F1*bootstrap.sh* ]] || fail "the end does not say what to do next"
ruby_serial "$(file)" Samsung_SSD_990_PRO_2TB_S7KHNJ0W100001_1 || fail "a YAML parser reads the file differently"

# ── with a key: password login off; what is no key is asked for again ──
ssh-keygen -q -t ed25519 -N '' -C "sam's key: #1" -f "$C/typed/key" || fail "ssh-keygen"
key="$(<"$C/typed/key.pub")"
ubuntu_machine
install_run ubuntu.sh -- nvme0n1 newbox sam "$SECRET" "$SECRET" "github:sam" "ssh-ed25519 AAAAnokey sam" "command=\"x\" $key" "$key" "ERASE nvme0n1"
assert_rc 0 "ubuntu.sh with a key"
(( $(print -r -- "$OUT" | grep -c "That is not a public key") == 3 )) || fail "three wrong keys were not all refused"
paths="$(yaml_paths "$(file)")" || fail "the file cannot be read"
[[ "$paths" == *"ssh.install-server=true"$'\n'"ssh.allow-pw=false"$'\n'"ssh.authorized-keys[]=$key"$'\n'* ]] || fail "ssh section: $paths"

# ── serials: odd ones survive, those the installer would misread are refused ──
for serial in "it's: a #1 \\ \"x\" {y} - ]" "- match: {}" "  two  spaces " "'" "null" "match:"; do
  ubuntu_machine; print -r -- "$serial" > "$STUB_STATE/udev/nvme0n1"; ln -s ../../nvme0n1 "$ROOT_DIR/dev/disk/by-id/nvme-${serial// /_}"
  ubuntu_answers nvme0n1 "ERASE nvme0n1"; install_run ubuntu.sh -- "${reply[@]}"
  assert_rc 0 "serial <$serial>"
  match="$(yaml_paths "$(file)" | grep -F 'storage.layout.match')"
  [[ "$match" == "storage.layout.match.serial=$serial" ]] || fail "serial <$serial> became <$match>"
  ruby_serial "$(file)" "$serial" || fail "a YAML parser reads serial <$serial> differently"
done
serial_refused() {
  ubuntu_answers nvme0n1 "ERASE nvme0n1"; install_run ubuntu.sh -- "${reply[@]}"
  assert_rc 1 "$1"; assert_reason nvme0n1 "$2"; nothing_handed_over
}
ubuntu_machine; : > "$STUB_STATE/udev/nvme0n1"; serial_refused "an empty serial" "it reports no serial"
ubuntu_machine; mv "$STUB_STATE/udev/nvme0n1" "$STUB_STATE/udev/gone"; serial_refused "no serial" "it reports no serial"
for serial in 'S7*' 'S7?0' 'S7[0]'; do
  ubuntu_machine; print -r -- "$serial" > "$STUB_STATE/udev/nvme0n1"; serial_refused "serial $serial" "its serial holds a character"
done
# Shared with another disk: one in the list, one refused, and the stick nobody sees.
for twin in sda sdb; do
  ubuntu_machine; cp "$STUB_STATE/udev/nvme0n1" "$STUB_STATE/udev/$twin"; serial_refused "a twin of $twin" "$twin reports the same serial"
done
ubuntu_machine; set_blk sda1 MOUNTPOINTS /data; cp "$STUB_STATE/udev/nvme0n1" "$STUB_STATE/udev/sda"; serial_refused "a refused twin" "sda reports the same serial"

# ── the reader that checks the file before it is moved into place ──
ubuntu_machine
check() {       # check WANTED-STATUS WHAT, the file on stdin
  cat > "$C/typed/candidate.yaml"
  in_library ubuntu.sh "check_file '$C/typed/candidate.yaml' ABC"
  [[ "$RC" == "$1" ]] || fail "check_file: $2 gave $RC, wanted $1"
}
good=$'version: 1\nstorage:\n  layout:\n    name: direct\n    match:\n      serial: \'ABC\'\nlate-commands:\n  - x'
print -r -- "$good" | check 0 "a good file"
print -r -- "${good/serial/serail}" | check 1 "a misspelt key"
print -r -- "${good/ABC/ABD}" | check 1 "another serial"
print -r -- "${good/\'ABC\'/ABC}" | check 1 "a serial without quotes"
print -r -- "${good/$'\n'      serial: \'ABC\'/}" | check 1 "an empty match"
print -r -- "${good/    match:$'\n'      serial: \'ABC\'$'\n'/}" | check 1 "no match"
print -r -- "${good/      serial/      size: largest$'\n'      serial}" | check 1 "a second key in match"
print -r -- "${good/    name: direct/    match:$'\n'      serial: \'ABC\'}" | check 1 "two matches"
print -r -- "${good/match:/match: \{\}}" | check 1 "a match on one line"
print -r -- "${good/storage:/storaeg:}" | check 1 "no storage"

# And it is used: a template with a slip in it hands nothing over.
in_library ubuntu.sh 'HOST_NAME=h; USER_NAME=u; SSH_KEY=""; PASSWORD=x; SERIAL=ABC
  eval "$(declare -f autoinstall_text | sed s/serial:/serail:/)"; hand_over'
assert_rc 1 "a slip in the template"; assert_out_has "did not come out as intended"; nothing_handed_over

# ── the file cannot be moved into place: no flag, the installer keeps waiting ──
ubuntu_machine; touch "$STUB_STATE/mv-fails"
ubuntu_answers nvme0n1 "ERASE nvme0n1"; install_run ubuntu.sh -- "${reply[@]}"
assert_rc 1 "a failing mv"; assert_absent "$(file)"; assert_absent "$(flag)"; assert_out_has "still waits"

# ── names the installer would refuse after the disk is chosen, passwords that differ ──
ubuntu_machine
install_run ubuntu.sh -- nvme0n1 "" "-box" "Box" "a b" "x'y" newbox "" admin Sam "sam'" systemd-x 1sam ${(l:33::a:):-} sam \
  one two "" "" "$SECRET" "$SECRET" "" "ERASE nvme0n1"
assert_rc 0 "after wrong names"; assert_out_has "The system uses that name itself."; assert_out_has "The two were different."; assert_out_has "It cannot be empty."
[[ "$(yaml_paths "$(file)")" == *"hostname=newbox"$'\n'"identity.username=sam"$'\n'* ]] || fail "another name got through"

# ── stops before any question ──
stops_early() {
  ubuntu_answers nvme0n1 "ERASE nvme0n1"; install_run ubuntu.sh -- "${reply[@]}"
  assert_rc 1 "$1"; assert_out_has "$2"; assert_out_lacks "typed in full"; assert_absent "$(file)"
}
ubuntu_machine; print 1000 > "$STUB_STATE/uid"; stops_early "not root" "needs root"
ubuntu_machine; mv "$ROOT_DIR/cdrom/casper" "$ROOT_DIR/cdrom/other"; stops_early "not the live system" "not the live system"
ubuntu_machine; mv "$ROOT_DIR/run/dotfiles/bootstrap.sh" "$ROOT_DIR/run/dotfiles/other"; stops_early "without the seed" "CIDATA stick"
ubuntu_machine; touch "$(flag)"; stops_early "the installer has gone on" "not waiting any more"

# ── --dry-run ──
dry() {
  local before="$(snapshot "$ROOT_DIR")"
  ubuntu_answers "$1" "ERASE $1"; install_run ubuntu.sh --dry-run -- "${reply[@]}"
  assert_rc 0 "ubuntu.sh --dry-run ($2)"
  assert_no_calls "$WRITERS|mv" "a dry run"; nothing_handed_over; no_secret
  assert_same "the system in a dry run" "$before" "$(snapshot "$ROOT_DIR")"
  assert_out_has "serial: '$3'"; assert_out_has "would write the file"
}
ubuntu_machine; dry nvme0n1 "in the live system" Samsung_SSD_990_PRO_2TB_S7KHNJ0W100001_1
reset_machine; print 1000 > "$STUB_STATE/uid"
blk sda "" disk 500107862016 SERIAL=X1 udev=X_X1; blk sda1 sda part 500000000000 FSTYPE=ext4 UUID=u1 MOUNTPOINTS=/
dry sda "on a machine in use" X_X1; assert_out_has "a real run would stop here"
