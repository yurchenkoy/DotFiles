# install/arch.sh from the first question to the last line, with every disk a stub: what
# it runs, on which device, what the new system holds, and that a second try is possible.
source "$TESTS/lib-install.zsh"
new_install_case

# ── a full run ──
arch_machine
others_before="$(grep -vE '^nvme0n1' "$STUB_STATE/blk")"
arch_answers nvme0n1 "ERASE nvme0n1"; install_run arch.sh -- "${reply[@]}"
assert_rc 0 "arch.sh"
only_touches nvme0n1
no_secret
assert_same "the other disks" "$others_before" "$(grep -vE '^nvme0n1' "$STUB_STATE/blk")"
assert_same "the commands up to the file systems" \
'pacman -Sy
loadkeys de-latin1
wipefs --all /dev/nvme0n1p1
wipefs --all /dev/nvme0n1p2
wipefs --all /dev/nvme0n1
sgdisk --zap-all /dev/nvme0n1
sgdisk -n1:0:+1G -t1:ef00 -c1:EFI -n2:0:0 -t2:8304 -c2:root /dev/nvme0n1
partprobe /dev/nvme0n1
mkfs.fat -F 32 -n EFI /dev/nvme0n1p1
mkfs.ext4 -F -L root /dev/nvme0n1p2' "$(grep -E '^(loadkeys|pacman|wipefs|sgdisk|partprobe|mkfs)' "$LOG")"
assert_called "pacstrap -K $MNT base linux linux-firmware networkmanager sudo intel-ucode"
assert_called "arch-chroot $MNT useradd -m -G wheel sam"
assert_called "arch-chroot $MNT passwd -l root"
assert_called "arch-chroot -S $MNT bootctl install"
assert_called "systemctl --root=$MNT enable NetworkManager.service"
[[ "$(<"$STUB_STATE/chpasswd.sum")" == "$(print -r -- "sam:$SECRET" | cksum)" ]] || fail "chpasswd did not get the typed password"
assert_file "$MNT/etc/hostname" newbox
assert_file "$MNT/etc/vconsole.conf" KEYMAP=de-latin1
assert_file "$MNT/etc/locale.gen" "en_US.UTF-8 UTF-8"
assert_file "$MNT/etc/sudoers.d/10-wheel" "%wheel ALL=(ALL:ALL) ALL"
[[ "$(readlink "$MNT/etc/localtime")" == /usr/share/zoneinfo/Europe/Berlin ]] || fail "time zone link"
grep -q '^UUID=99999999.*/ ' "$MNT/etc/fstab" || fail "fstab lacks the root partition"
grep -q '^options root=UUID=99999999-8888-7777-6666-555555555555 rw$' "$MNT/boot/loader/entries/arch.conf" || fail "boot entry"
cmp -s "$R/bootstrap.sh" "$MNT/usr/local/bin/bootstrap.sh" || fail "bootstrap.sh is not on the new system"
(( ($(zstat +mode "$MNT/usr/local/bin/bootstrap.sh") & 8#777) == 8#755 )) || fail "bootstrap.sh is not mode 755"
[[ -z "$(tr -d '\n' < "$STUB_STATE/mounts")" ]] || fail "still mounted at the end: $(<"$STUB_STATE/mounts")"
# The keyboard is the first question, and the last lines say what to do next.
[[ "${OUT%%Name of the disk*}" == *"keyboard layout"* ]] || fail "the keyboard is not the first question"
[[ "${OUT##*what to do next}" == *nmtui*bootstrap.sh* ]] || fail "the end does not name nmtui and bootstrap.sh"

# ── the other partition names ──
for d in sda mmcblk0; do
  arch_machine; p=$d
  if [[ $d == mmcblk0 ]]; then
    p=mmcblk0p
    blk mmcblk0 "" disk 64000000000 SERIAL=0xe2 udev=0xe2; blk mmcblk0p1 mmcblk0 part 100000000 FSTYPE=vfat
    blk mmcblk0boot0 "" disk 4194304
  fi
  arch_answers $d "ERASE $d"; install_run arch.sh -- "${reply[@]}"
  assert_rc 0 "arch.sh on $d"; only_touches $d; assert_out_lacks mmcblk0boot0
  assert_called "mkfs.fat -F 32 -n EFI /dev/${p}1"; assert_called "mkfs.ext4 -F -L root /dev/${p}2"
done

# ── a failure in the middle leaves nothing mounted, and a second run works ──
arch_machine; touch "$STUB_STATE/pacstrap-fails"
arch_answers nvme0n1 "ERASE nvme0n1"; install_run arch.sh -- "${reply[@]}"
assert_rc 1 "a failing pacstrap"
assert_out_has "run this again"
assert_called "umount -R $MNT"
[[ -z "$(tr -d '\n' < "$STUB_STATE/mounts")" ]] || fail "still mounted after a failure"
no_secret
mv "$STUB_STATE/pacstrap-fails" "$STUB_STATE/pacstrap-works"
install_run arch.sh -- "${reply[@]}"; assert_rc 0 "the second run"

# Something still uses /mnt at the very end: the system is complete, and that is what it says.
arch_machine; touch "$STUB_STATE/mnt-busy"
install_run arch.sh -- "${reply[@]}"; assert_rc 0 "/mnt busy at the end"
assert_out_has "The system is complete"; assert_out_has "what to do next"; assert_out_lacks "holds no working system"

# Ctrl-C while the packages are installed.
arch_machine; touch "$STUB_STATE/ctrl-c"
install_run arch.sh -- "${reply[@]}"; assert_rc 130 "Ctrl-C"
[[ -z "$(tr -d '\n' < "$STUB_STATE/mounts")" ]] || fail "still mounted after Ctrl-C"

# ── a mount that did not happen: nothing may be installed into memory ──
for dir in mnt boot; do
  arch_machine; print $dir > "$STUB_STATE/mount-lies"
  install_run arch.sh -- "${reply[@]}"
  assert_rc 1 "a mount of $dir that did nothing"; assert_no_calls pacstrap "$dir is not on the new disk"
done

# ── something else at /mnt, no live system, no root, BIOS: stops before any question ──
stops_early() {
  arch_answers nvme0n1 "ERASE nvme0n1"; install_run arch.sh -- "${reply[@]}"
  assert_rc 1 "$1"; assert_out_has "$2"; assert_out_lacks "keyboard layout"; assert_no_calls "$DISK_WRITERS|umount|loadkeys" "$1"
}
arch_machine; print -r -- "$MNT|/dev/sda1" >> "$STUB_STATE/mounts"; stops_early "something is mounted at /mnt" "mounted at /mnt"
arch_machine; mv "$ROOT_DIR/run/archiso" "$ROOT_DIR/run/other";     stops_early "not the live system" "not the live system"
arch_machine; print 1000 > "$STUB_STATE/uid";                       stops_early "not root" "needs root"
arch_machine; print 32 > "$ROOT_DIR/sys/firmware/efi/fw_platform_size"; stops_early "not 64-bit UEFI" "UEFI"

# ── --dry-run: every command printed, none run ──
dry() {
  local sys_before="$(snapshot "$ROOT_DIR")" blk_before="$(<"$STUB_STATE/blk")" p=$1 w
  arch_answers "$1" "ERASE $1"; install_run arch.sh --dry-run -- "${reply[@]}"
  assert_rc 0 "arch.sh --dry-run ($2)"
  assert_no_calls "$WRITERS" "a dry run"
  assert_same "the system in a dry run" "$sys_before" "$(snapshot "$ROOT_DIR")"
  assert_same "the disks in a dry run" "$blk_before" "$(<"$STUB_STATE/blk")"
  [[ $1 == *[0-9] ]] && p=${1}p
  for w in "loadkeys de-latin1" "wipefs --all /dev/$1" "sgdisk --zap-all /dev/$1" "mkfs.ext4 -F -L root /dev/${p}2" \
           "mount /dev/${p}2 $MNT" "pacstrap -K $MNT base" "genfstab -U $MNT" "arch-chroot $MNT chpasswd" \
           "arch-chroot -S $MNT bootctl install" "umount -R $MNT"; do
    assert_out_has "would run: $w"
  done
  no_secret
}
arch_machine; dry nvme0n1 "in the live system"
# On a machine in use: no live medium, not root, and the only disk is mounted. The dry
# run says that a real run would stop, and still shows the commands.
reset_machine; print 1000 > "$STUB_STATE/uid"
blk sda "" disk 500107862016 SERIAL=X1 udev=X_X1; blk sda1 sda part 500000000000 FSTYPE=ext4 UUID=u1 MOUNTPOINTS=/
dry sda "on a machine in use"; assert_out_has "a real run would stop here"
