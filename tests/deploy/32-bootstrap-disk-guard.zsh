# install/disk.sh: no disk is touched whose name was not typed in full, and a disk that is
# in use or holds part of a RAID or LVM set is not to be had at all. More in 34.
source "$TESTS/lib-install.zsh"
new_install_case

# ── not Linux: refused before anything else, whatever the options ──
print Darwin > "$STUB_STATE/uname"
for s in arch.sh ubuntu.sh; do
  for o in "" --dry-run --help --nonsense; do
    install_run $s ${=o} -- us nvme0n1
    assert_rc 1 "$s $o on a Mac"; assert_out_has "never here"
    [[ "$(<"$LOG")" == "uname -s" ]] || fail "$s $o did more than ask for the system: $(<"$LOG")"
  done
done
# The variable that moves /proc and /run is refused for root. Nobody can be root here, so
# a copy is told that this user is.
arch_machine
mkdir -p "$C/asroot"; sed 's/"\$EUID" -eq 0/0 -eq 0/' "$R/install/disk.sh" > "$C/asroot/disk.sh"; cp "$R/install/arch.sh" "$C/asroot/"
cmp -s "$R/install/disk.sh" "$C/asroot/disk.sh" && fail "disk.sh no longer asks for EUID"
run INSTALL_TEST_ROOT="$ROOT_DIR" bash "$C/asroot/arch.sh" --dry-run
assert_rc 1 "INSTALL_TEST_ROOT as root"; assert_out_has "refused for root"

# ── the name, in full and nothing else ──
wrong=("" n nvme0n nvme0 nvme0n1p1 nvme0n1p2 /dev/nvme0n1 "nvme0n1 " " nvme0n1" NVME0N1 1 0 "*" "nvme0n?" "sda nvme0n1" sdb sdb1 zram0 loop0 sdx "ERASE nvme0n1" y yes)
arch_machine
install_run arch.sh -- us "${wrong[@]}"
assert_rc 1 "only wrong names"; assert_no_calls "$NOTHING" "no name was right"
(( $(print -r -- "$OUT" | grep -c "That is not one of the names above") == ${#wrong} )) || fail "not every wrong name was asked again"
install_run arch.sh -- us "${wrong[@]}" nvme0n1 newbox sam "$SECRET" "$SECRET" UTC "ERASE nvme0n1"
assert_rc 0 "the right name after wrong ones"; only_touches nvme0n1

# ── ERASE and the name, exactly ──
for last in "" erase ERASE yes nvme0n1 "erase nvme0n1" "ERASE sda" "ERASE nvme0n1 " " ERASE nvme0n1" "ERASE  nvme0n1" "ERASE nvme0n1p1" "ERASE /dev/nvme0n1"; do
  arch_answers nvme0n1 "$last"; install_run arch.sh -- "${reply[@]}"
  assert_rc 1 "last line <$last>"; assert_out_has "Nothing was changed"; assert_no_calls "$NOTHING" "the last line was <$last>"
done
# The input ends before the last question.
arch_answers nvme0n1 x; install_run arch.sh -- "${(@)reply[1,-2]}"
assert_rc 1 "no last line"; assert_no_calls "$NOTHING" "no last line was typed"

# ── another disk under the same name, or a new use, between choosing and erasing ──
changed() {
  arch_answers nvme0n1 "ERASE nvme0n1"; install_run arch.sh -- "${reply[@]}"
  assert_rc 1 "$1"; assert_out_has "no longer what it was"; assert_no_calls "$NOTHING" "$1"
}
arch_machine; change_after_choice nvme0n1 SERIAL OTHER;             changed "another serial"
arch_machine; change_after_choice nvme0n1 SIZE 500107862016;        changed "another size"
arch_machine; change_after_choice nvme0n1p2 MOUNTPOINTS /data;      changed "mounted meanwhile"
arch_machine; change_after_choice nvme0n1p2 FSTYPE LVM2_member;     changed "other contents"
arch_machine; change_after_choice nvme0n1 RO 1;                     changed "read-only meanwhile"
arch_machine; mkdir "$STUB_STATE/udev.next"; print other > "$STUB_STATE/udev.next/nvme0n1"; changed "another ID_SERIAL"
arch_machine; mv "$ROOT_DIR/sys/block/nvme0n1/diskseq" "$ROOT_DIR/gone"; refused nvme0n1 "a swapped disk would not be noticed"
arch_machine; cp "$STUB_STATE/blk" "$STUB_STATE/blk.next"; print "nvme0n1p3|nvme0n1|part|1000|0|||||||" >> "$STUB_STATE/blk.next"; changed "a new partition"
arch_machine; grep -v '^nvme0n1' "$STUB_STATE/blk" > "$STUB_STATE/blk.next"; changed "the disk is gone"
arch_machine; change_after_choice sda1 MOUNTPOINTS /data            # another disk may change
arch_answers nvme0n1 "ERASE nvme0n1"; install_run arch.sh -- "${reply[@]}"; assert_rc 0 "a change on another disk"

# ── the live medium ──
arch_machine                                    # copied to memory: nothing of it is mounted
blk sdc "" disk 31000000000 FSTYPE=iso9660 UUID=$ISO_UUID SERIAL=twin   # a second stick with the same ISO
install_run arch.sh -- us; assert_out_has "nvme0n1  2.0 TB"; assert_out_lacks sdb; assert_out_lacks sdc
arch_machine; set_blk sdb1 MOUNTPOINTS /run/archiso/bootmnt; print -r -- "$ROOT_DIR/run/archiso/bootmnt|/dev/sdb1" >> "$STUB_STATE/mounts"
install_run arch.sh -- us sdb; assert_out_has "not one of the names above"; assert_no_calls "$NOTHING" "the stick was typed"
arch_machine                                    # started through a mapping on the stick (Ventoy)
drop_blk 'sdb[12]?'
blk sdb "" disk 31000000000 TRAN=usb; blk sdb1 sdb part 30000000000 FSTYPE=exfat LABEL=Ventoy; blk dm-0 sdb1 dm 1200000000 FSTYPE=iso9660 UUID=$ISO_UUID
install_run arch.sh -- us; assert_out_has "nvme0n1  2.0 TB"; assert_out_lacks sdb
unknown_medium() {      # unknown_medium SCRIPT WHAT: stops before a single disk is shown
  install_run $1 -- us nvme0n1 newbox sam x x UTC "ERASE nvme0n1"
  assert_rc 1 "$2"; assert_out_has "cannot be identified"; assert_out_lacks nvme0n1; assert_no_calls "$NOTHING" "$2"
  install_run $1 --dry-run -- us nvme0n1; assert_rc 1 "$2, dry run"; assert_out_has "cannot be identified"
}
arch_machine; print "BOOT_IMAGE=/vmlinuz archisobasedir=arch" > "$ROOT_DIR/proc/cmdline"; unknown_medium arch.sh "no UUID on the kernel line"
arch_machine; print "archisosearchuuid=2020-01-01-00-00-00-00" > "$ROOT_DIR/proc/cmdline"; unknown_medium arch.sh "no device with that UUID"
arch_machine; print "archisosearchuuid=" > "$ROOT_DIR/proc/cmdline"; unknown_medium arch.sh "an empty UUID"
arch_machine; print "archisosearchuuid=loop-uuid" > "$ROOT_DIR/proc/cmdline"; blk loop1 "" loop 1000 UUID=loop-uuid; unknown_medium arch.sh "started from a file"
ubuntu_machine; install_run ubuntu.sh -- sdb sdc
assert_out_has "nvme0n1  2.0 TB"; assert_out_lacks "sdb  "; assert_out_lacks "sdc  "
(( $(print -r -- "$OUT" | grep -c "That is not one of the names above") == 2 )) || fail "a stick of the Ubuntu installer could be chosen"
ubuntu_machine; : > "$STUB_STATE/mounts"; unknown_medium ubuntu.sh "/cdrom is not mounted"
ubuntu_machine; print -r -- "$ROOT_DIR/cdrom|tmpfs" > "$STUB_STATE/mounts"; unknown_medium ubuntu.sh "the installer was copied to memory"
ubuntu_machine; set_blk sdc1 LABEL OTHER; unknown_medium ubuntu.sh "the CIDATA stick is gone"

# ── in use ──
arch_machine; set_blk nvme0n1p2 MOUNTPOINTS '/data\x0a/srv/data'; refused nvme0n1 "mounted (nvme0n1p2 at /data, /srv/data)"
arch_machine; set_blk nvme0n1 MOUNTPOINTS /data;        refused nvme0n1 "mounted (nvme0n1 at /data)"
arch_machine; set_blk nvme0n1p1 MOUNTPOINTS '[SWAP]';   refused nvme0n1 "swap"
arch_machine; print "/dev/nvme0n1p1 partition 1 0 -2" >> "$ROOT_DIR/proc/swaps"; refused nvme0n1 "swap"
arch_machine; set_blk nvme0n1 RO 1; install_run arch.sh -- us nvme0n1; assert_rc 1 "read-only"; assert_out_lacks "nvme0n1  "; assert_no_calls "$NOTHING" "a read-only disk"
arch_machine; set_blk nvme0n1p2 FSTYPE crypto_LUKS; blk dm-0 nvme0n1p2 crypt 1000 FSTYPE=ext4; refused nvme0n1 "in use by dm-0 (crypt)"
arch_machine; blk dm-0 nvme0n1,sda mpath 1000; refused nvme0n1 "in use by dm-0 (mpath)"
# Every disk is refused: nothing to choose, and no question.
arch_machine; set_blk nvme0n1p2 MOUNTPOINTS /a; set_blk sda1 MOUNTPOINTS /b
install_run arch.sh -- us nvme0n1; assert_rc 1 "all disks in use"; assert_out_has "none of these disks can be chosen"; assert_out_lacks "typed in full"

# ── RAID ──
raid() { set_blk $1 FSTYPE linux_raid_member; set_blk $1 UUID raid-uuid-${3:-1}; print $2 > "$STUB_STATE/md/$1" }
arch_machine; raid nvme0n1p2 2; raid sda1 2             # not assembled: no md device anywhere
refused nvme0n1 "part of a RAID array that is also on sda1"; refused sda "part of a RAID array that is also on nvme0n1p2"
arch_machine; raid nvme0n1p2 2;                         refused nvme0n1 "part of a RAID array with a member missing"
arch_machine; raid nvme0n1p2 1; mv "$STUB_STATE/md/nvme0n1p2" "$STUB_STATE/md/gone"; refused nvme0n1 "its other members cannot be determined"
arch_machine; raid nvme0n1p2 1; set_blk nvme0n1p2 UUID ""; refused nvme0n1 "its other members cannot be determined"
arch_machine; raid nvme0n1 2; raid sda 2;               refused nvme0n1 "also on sda"
arch_machine; blk md127 nvme0n1p2,sda1 raid1 1000;      refused nvme0n1 "md127 on it also lies on another disk"
arch_machine; set_blk nvme0n1p2 FSTYPE isw_raid_member; refused nvme0n1 "cannot be determined"
arch_machine; raid nvme0n1p1 2; raid nvme0n1p2 2; blk md127 nvme0n1p1,nvme0n1p2 raid1 1000 FSTYPE=ext4
erased nvme0n1 md127; assert_out_has "holds all of a RAID array"
before "mdadm --stop /dev/md127" "wipefs --all /dev/nvme0n1p1"

# ── LVM ──
arch_machine; set_blk nvme0n1p2 FSTYPE LVM2_member; set_blk sda1 FSTYPE LVM2_member     # not active
pv "/dev/nvme0n1p2|vg-uuid|data|0|used"; pv "/dev/sda1|vg-uuid|data|0|used"
refused nvme0n1 "part of the LVM group 'data' that is also on sda1"; refused sda "that is also on nvme0n1p2"
arch_machine; set_blk nvme0n1p2 FSTYPE LVM2_member; pv "/dev/nvme0n1p2|vg-uuid|data|1|used"; pv "[unknown]|vg-uuid|data|1|used"
refused nvme0n1 "with a member missing"
arch_machine; set_blk nvme0n1p2 FSTYPE LVM2_member; pv "/dev/nvme0n1p2|vg-uuid|data|1|used"    # only counted
refused nvme0n1 "with a member missing"
arch_machine; set_blk nvme0n1p2 FSTYPE LVM2_member;     refused nvme0n1 "its other members cannot be determined"
arch_machine; set_blk nvme0n1p2 FSTYPE LVM2_member; pv "/dev/nvme0n1p2||||used"; refused nvme0n1 "its other members cannot be determined"
lvm_on_one_disk() {
  arch_machine; set_blk nvme0n1p2 FSTYPE LVM2_member; pv "/dev/nvme0n1p2|vg-uuid|ubuntu-vg|0|used"; pv "/dev/sdz1|other|other|0|used"
  blk dm-0 nvme0n1p2 lvm 1000 FSTYPE=ext4 "$@"
}
lvm_on_one_disk; erased nvme0n1; assert_out_has "holds all of the LVM group 'ubuntu-vg'"
assert_called "vgchange -an --devices /dev/nvme0n1p2 ubuntu-vg"; before "vgchange -an" "wipefs --all /dev/nvme0n1p1"
# The other disk has a group and an array of its own: neither is touched.
lvm_on_one_disk; set_blk sda1 FSTYPE LVM2_member; pv "/dev/sda1|vg-two|photos|0|used"; blk dm-1 sda1 lvm 1000
blk sda2 sda part 1000; raid sda2 1; blk md126 sda2 raid1 1000
erased nvme0n1; (( $(stub_calls '^vgchange') == 1 && $(stub_calls '^mdadm --stop') == 0 )) || fail "stopped something on another disk: $(<"$LOG")"
lvm_on_one_disk MOUNTPOINTS=/old; refused nvme0n1 "mounted (dm-0 at /old)"
ubuntu_machine; set_blk nvme0n1p2 FSTYPE LVM2_member; pv "/dev/nvme0n1p2|vg-uuid|ubuntu-vg|0|used"; blk dm-0 nvme0n1p2 lvm 1000
ubuntu_answers nvme0n1 "ERASE nvme0n1"; install_run ubuntu.sh -- "${reply[@]}"
assert_rc 0 "an earlier Ubuntu on the disk"; assert_out_has "holds all of the LVM group 'ubuntu-vg'"; assert_no_calls "$NOTHING" "the installer does it"

