# install/disk.sh: no disk is touched whose name was not typed in full, and a disk that is
# in use, holds part of something bigger, or cannot be judged is not to be had at all.
source "$TESTS/lib-install.zsh"
new_install_case
as_library arch.sh

NOTHING="$DISK_WRITERS|umount|genfstab|arch-chroot"
# refused DISK REASON...: typed in full, and still not taken.
refused() {
  local name="$1" why; shift
  install_run arch.sh -- us "$name"
  assert_rc 1 "$name must be refused"; assert_no_calls "$NOTHING" "$name was refused"
  for why; do assert_reason "$name" "$why"; done
}
# erased DISK [ARRAY]: a full run on it, with nothing else touched.
erased() { arch_answers "$1" "ERASE $1"; install_run arch.sh -- "${reply[@]}"; assert_rc 0 "installing on $1"; only_touches "$@" }
# before FIRST SECOND: both were run, in this order.
before() {
  local a b; a="$(grep -nF -- "$1" "$LOG" | sed -n 1p)"; b="$(grep -nF -- "$2" "$LOG" | sed -n 1p)"
  [[ -n "$a" && -n "$b" ]] && (( ${a%%:*} < ${b%%:*} )) || fail "'$1' must run before '$2'"$'\n'"$(<"$LOG")"
}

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
pv() { print -r -- "$1" >> "$STUB_STATE/pvs" }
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

# ── btrfs, ZFS, bcache and what is not known ──
btrfs() { set_blk $1 FSTYPE btrfs; set_blk $1 UUID btrfs-uuid; print $2 > "$STUB_STATE/btrfs/$1" }
arch_machine; btrfs nvme0n1p2 2; btrfs sda1 2;          refused nvme0n1 "part of a btrfs filesystem that is also on sda1"
arch_machine; btrfs nvme0n1p2 2;                        refused nvme0n1 "part of a btrfs filesystem with a member missing"
arch_machine; btrfs nvme0n1p2 1; mv "$STUB_STATE/btrfs/nvme0n1p2" "$STUB_STATE/btrfs/gone"; refused nvme0n1 "its other members cannot be determined"
arch_machine; btrfs nvme0n1p2 1; erased nvme0n1; assert_out_lacks "holds all of a btrfs"
arch_machine; btrfs nvme0n1p1 2; btrfs nvme0n1p2 2; erased nvme0n1; assert_out_has "holds all of a btrfs filesystem"
for fs in zfs_member bcache bcachefs drbd LVM1_member jbd something_new; do
  arch_machine; set_blk nvme0n1p2 FSTYPE $fs; refused nvme0n1 "nvme0n1p2 holds $fs, and what else belongs to it cannot be determined"
done
arch_machine; set_blk nvme0n1p2 FSTYPE bcache; blk bcache0 nvme0n1p2 disk 1000 FSTYPE=ext4; refused nvme0n1 "in use by bcache0"; assert_out_lacks "  bcache0  2"
arch_machine; set_blk nvme0n1p2 FSTYPE crypto_LUKS; erased nvme0n1; assert_out_has "holds encrypted data (nvme0n1p2)"

# ── the one function that writes, called directly ──
arch_machine
guard() {       # guard WANTED-STATUS WHAT CODE
  : > "$LOG"; in_library arch.sh "$3"
  [[ "$RC" == "$1" ]] || fail "$2: exit $RC, wanted $1"
  (( $1 == 0 )) || { assert_out_has "refused"; assert_no_calls "$NOTHING" "$2" }
}
chosen='disk_scan; DISK=nvme0n1; DISK_HEAD="${HEADS[0]}"; DISK_ARMED=1;'
guard 0 "a partition of the disk"          "$chosen disk_write wipefs --all /dev/nvme0n1p1"
guard 1 "before a disk was confirmed"      'disk_scan; DISK=nvme0n1; DISK_HEAD="${HEADS[0]}"; disk_write wipefs --all /dev/nvme0n1'
guard 1 "another disk"                     "$chosen disk_write wipefs --all /dev/sda"
guard 1 "a partition of another disk"      "$chosen disk_write wipefs --all /dev/sda1"
guard 1 "the disk and another"             "$chosen disk_write wipefs --all /dev/nvme0n1 /dev/sda"
guard 1 "a partition that is not there"    "$chosen disk_write mkfs.ext4 /dev/nvme0n1p9"
guard 1 "a device in another form"         "$chosen disk_write dd of=/dev/sda"
guard 1 "a list of devices"                "$chosen disk_write vgchange --devices /dev/nvme0n1p1,/dev/sda1 x"
guard 1 "a link to a device"               "$chosen disk_write wipefs --all /dev/disk/by-id/nvme-x"
guard 1 "no device at all"                 "$chosen disk_write vgchange -an data"
guard 1 "in a dry run too"                 "$chosen DRY_RUN=1; disk_write wipefs --all /dev/sda"
guard 1 "a device past the guard"          "$chosen run cp x /dev/nvme0n1"
guard 1 "the name now means another disk"  "$chosen DISK_HEAD=\"\${DISK_HEAD/S7KHNJ0W100001/OTHER}\"; disk_write wipefs --all /dev/nvme0n1"
blk md5 nvme0n1p1,sda1 raid1 1000; blk md5p1 md5 part 1000
guard 1 "an array that is also elsewhere"  "$chosen disk_write mdadm --stop /dev/md5"
guard 1 "a partition inside that array"    "$chosen disk_write wipefs --all /dev/md5p1"

# ── no command that writes to a device stands outside disk_write ──
# unguarded FILE...: the lines where one does. Comments are dropped; so is what only
# reads, and the list of programs to look for. What is left must follow disk_write.
unguarded() {
  local tools='wipefs|sgdisk|sfdisk|gdisk|fdisk|parted|partprobe|partx|dd|blkdiscard|mkfs[.a-z0-9]*|mke2fs|mkswap|swapon|cryptsetup|(vg|lv|pv)(change|create|remove|reduce|extend|resize)|mdadm|dmsetup|zpool|bcachefs|blockdev|nvme (format|sanitize|write)|hdparm|sg_[a-z]+|shred|tune2fs|resize2fs|e2label|fatlabel|mount|losetup|badblocks'
  grep -nH '' "$@" | sed -E -e '/^[^:]*:[0-9]+:[[:space:]]*#/d' -e 's/[[:space:]]#.*$//' -e '/^[^:]*:[0-9]+:    need /d' \
    -e 's/mdadm --examine//g' -e "s/disk_write ($tools)//g" -e 's/crypto_LUKS[^)]*\)//' |
    grep -E "(^|[^A-Za-z0-9_./\$-])($tools)([^A-Za-z0-9_-]|\$)|>[[:space:]]*\"?(/dev/[^n]|\\\$(DISK|ESP|ROOT)|/dev/\\\$)"
}
scripts=("$REPO"/install/*.sh)
(( ${#scripts} >= 4 )) || fail "install/ holds only ${#scripts} scripts"
left="$(unguarded "${scripts[@]}")"; [[ -z "$left" ]] || fail "a write outside disk_write: $left"
grep -q disk_write "$REPO/install/ubuntu.sh" && fail "ubuntu.sh is not meant to write to a disk"
# The check itself: it notices each of these when added.
for line in 'wipefs --all "/dev/$DISK"' '  run sgdisk --zap-all "$x"' 'x=1; mkfs.ext4 "$ROOT"' 'dd if=/dev/zero of="$x"' 'sudo mdadm --stop /dev/md0' \
            '  mount "$ROOT" /mnt' 'printf x > "/dev/$DISK"' 'cat x > /dev/sda' 'disk_write true; wipefs -a "$x"' 'vgchange -an data'; do
  { cat "$REPO/install/arch.sh"; print -r -- "$line"; } > "$C/added.sh"
  [[ -n "$(unguarded "$C/added.sh")" ]] || fail "the check does not notice: $line"
done
