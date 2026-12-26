# install/disk.sh, second part: disks whose contents are not clear, the disk Ubuntu's
# installer would really take, and the one function that writes.
source "$TESTS/lib-install.zsh"
new_install_case
as_library arch.sh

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

# ── contents that lsblk does not name ──
arch_machine; set_blk nvme0n1p2 FSTYPE ""; erased nvme0n1; assert_out_has "nvme0n1p2 is empty, or holds something that is not recognised"
arch_machine; set_blk nvme0n1p2 FSTYPE ""; print -r -- $'zfs_member\next4' > "$STUB_STATE/sig/nvme0n1p2"; refused nvme0n1 "nvme0n1p2 holds more than one thing or something unclear (zfs_member ext4)"
arch_machine; blk sdd "" disk 1000000000000; print -r -- $'gpt\nPMBR' > "$STUB_STATE/sig/sdd"; erased sdd; assert_out_has "sdd is empty, or holds"
arch_machine; blk sdd "" disk 1000000000000; print -r -- linux_raid_member > "$STUB_STATE/sig/sdd"; refused sdd "sdd holds more than one thing or something unclear"
arch_machine; set_blk nvme0n1p1 FSTYPE ""; set_blk nvme0n1p1 PARTTYPE e3c9e316-0b5c-4db8-817d-f92df00215ae; erased nvme0n1; assert_out_lacks "nvme0n1p1 is empty"
for t in "e75caf8f-f680-4cee-afa3-b001e56efc2d Windows Storage Spaces" "5808c8aa-7e8f-42e0-85d2-e1e90434cfb3 a Windows dynamic disk" "af9b60a0-1431-4f62-bc68-3311714a69ad a Windows dynamic disk" \
         "0x42 a Windows dynamic disk" "53746f72-6167-11aa-aa11-00306543ecac Apple Core Storage" "a19d880f-05fc-4d3b-a006-743f0f84911e a RAID array" "0xfd a RAID array" \
         "52414944-0000-11aa-aa11-00306543ecac a RAID array" "e6d6d379-f507-44c2-a23c-238f2a3df928 an LVM group" "6a898cc3-1dd2-11b2-99a6-080020736631 a ZFS pool"; do
  arch_machine; set_blk nvme0n1p2 FSTYPE ""; set_blk nvme0n1p2 PARTTYPE ${t%% *}; refused nvme0n1 "nvme0n1p2 is marked as part of ${t#* }"
done
arch_machine; set_blk nvme0n1p2 FSTYPE ntfs; set_blk nvme0n1p2 PARTTYPE 0x42; refused nvme0n1 "a Windows dynamic disk"     # the first part of a spanned volume
arch_machine; set_blk nvme0n1p2 FSTYPE ntfs; print -rl -- 0x7 0x42 > "$STUB_STATE/table"; refused nvme0n1 "nvme0n1 is marked as part of a Windows dynamic disk"
arch_machine; print -rl -- 0x7 0x83 > "$STUB_STATE/table"; erased nvme0n1
arch_machine; set_blk nvme0n1p2 PARTTYPE 0xfd; erased nvme0n1          # only the label of the partition is old
arch_machine; set_blk nvme0n1p2 FSTYPE apfs; erased nvme0n1; assert_out_has "Fusion Drive"

# ── two disks nobody can tell apart ──
arch_machine; blk sdd "" disk 4000000000000 TRAN=usb "MODEL=USB3.0 Bridge" port=pci-0000:00:14.0-usb-0:2:1.0; blk sde "" disk 4000000000000 TRAN=usb "MODEL=USB3.0 Bridge" port=pci-0000:00:14.0-usb-0:3:1.0 FSTYPE=ext4 'LABEL=\xd0\xa4\xd0\xbe\xd1\x82\xd0\xbe\x1b[2J'
install_run arch.sh -- us
assert_out_has "looks exactly like sde"; assert_out_has "looks exactly like sdd"; assert_out_has "plugged in at pci-0000:00:14.0-usb-0:3:1.0"
assert_out_has 'the whole disk is ext4 "Фото[2J"'
(( $(print -r -- "$OUT" | grep -c "looks exactly like") == 2 )) || fail "a disk with a serial of its own was called a twin"

# ── Ubuntu: the disk its installer would really take ──
urefused() { local name="$1" why; shift; ubuntu_answers "$name" "ERASE $name"; install_run ubuntu.sh -- "${reply[@]}"
  assert_rc 1 "$name must be refused"; [[ ! -e "$ROOT_DIR/autoinstall.yaml" && ! -e "$ROOT_DIR/run/dotfiles/go" ]] || fail "the installer was let go"
  for why; do assert_reason "$name" "$why"; done }
utaken() { ubuntu_answers "$1" "ERASE $1"; install_run ubuntu.sh -- "${reply[@]}"; assert_rc 0 "$2"; [[ -e "$ROOT_DIR/run/dotfiles/go" ]] || fail "$2: the installer still waits" }
BYID() { print -r -- "$ROOT_DIR/dev/disk/by-id/$1" }
WWN=0x502b2a201d1c1b1a
ubuntu_machine; utaken nvme0n1 "no WWN, found by its serial"
ubuntu_machine; blk sdd "" disk 1000 SERIAL=A TRAN=sata udev=M2_A wwn=$WWN; blk sde "" disk 1000 SERIAL=B TRAN=sata udev=M2_B wwn=$WWN
urefused sdd "sde reports the same WWN" "find sde instead"; urefused sde "sdd reports the same WWN"
ubuntu_machine; blk sdd "" disk 1000 SERIAL=A TRAN=sata udev=M2_A wwn=$WWN; blk sde "" disk 1000 SERIAL=B TRAN=sata udev=M2_B wwn=0x502b2a201d1c1b1b; utaken sdd "a WWN of its own"
ubuntu_machine; blk sdd "" disk 1000 SERIAL=A TRAN=sata udev=M2_A wwn=$WWN; ln -sfn ../../sda "$(BYID wwn-$WWN)"; urefused sdd "and find sda instead"
ubuntu_machine; for d in d:A e:B; do blk sd${d%:*} "" disk 1000 SERIAL=${d#*:} TRAN=sata udev=M2_${d#*:}; print 0x0000000000000000 > "$STUB_STATE/wwn/sd${d%:*}"; done; utaken sdd "WWNs of only zeros"
# Without a WWN the serial is looked for as part of a name, and a shorter name wins.
ubuntu_machine; blk vda "" disk 1000 udev=X_1; mv "$(BYID scsi-X_1)" "$(BYID scsi-0QEMU_X_1)"; ln -s ../../sda "$(BYID ata-X_1)"; urefused vda "look it up as ata-X_1 and find sda instead"
ubuntu_machine; blk vda "" disk 1000 udev=X_1; ln -s ../../sda "$(BYID nvme-X_1)"; ln -s ../../sda "$(BYID ieee-X_1)"; urefused vda "and find sda instead"
ubuntu_machine; blk vda "" disk 1000 udev=X_1; mv "$(BYID scsi-X_1)" "$ROOT_DIR/gone"; urefused vda "could not find it again"
ubuntu_machine; blk vda "" disk 1000 udev=0000; urefused vda "only zeros"
# Its last look is as good as the first: a WWN that turns up in between stops it.
ubuntu_machine; mkdir "$STUB_STATE/udev.next"; print other > "$STUB_STATE/udev.next/nvme0n1"; ubuntu_answers nvme0n1 "ERASE nvme0n1"; install_run ubuntu.sh -- "${reply[@]}"
assert_rc 1 "another serial at the second look"; [[ ! -e "$ROOT_DIR/run/dotfiles/go" ]] || fail "the installer was let go"
# Two default Ubuntus: the installer tells their groups apart by name only.
ubuntu_machine; set_blk nvme0n1p2 FSTYPE LVM2_member; set_blk sda1 FSTYPE LVM2_member
pv "/dev/nvme0n1p2|uuid-1|ubuntu-vg|0|used"; pv "/dev/sda1|uuid-2|ubuntu-vg|0|used"
urefused nvme0n1 "has the same name ('ubuntu-vg') as the one on sda1"

# A copy of the disk beside it: pvs names only one of the two.
ubuntu_machine; for d in nvme0n1p2 sda1; do set_blk $d FSTYPE LVM2_member; set_blk $d UUID pv-uuid; done; pv "/dev/nvme0n1p2|uuid-1|data|0|used"
urefused nvme0n1 "its LVM volume has a copy on sda1" "leave it out until the new system has started"

# ── the one function that writes, called directly ──
arch_machine
guard() {       # guard WANTED-STATUS WHAT CODE
  : > "$LOG"; in_library arch.sh "$3"
  [[ "$RC" == "$1" ]] || fail "$2: exit $RC, wanted $1"
  (( $1 == 0 )) || { assert_out_has "refused"; assert_no_calls "$NOTHING" "$2" }
}
chosen='disk_scan; DISK=nvme0n1; DISK_HEAD="${HEADS[0]}"; DISK_SEQ="$(disk_seq nvme0n1)"; DISK_ARMED=1;'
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
guard 1 "an equal disk has taken the name"  "$chosen echo 999 > \"\$SYS/sys/block/nvme0n1/diskseq\"; disk_write wipefs --all /dev/nvme0n1"
new_seq nvme0n1
guard 1 "no number was remembered"         "$chosen DISK_SEQ=; disk_write wipefs --all /dev/nvme0n1"
guard 1 "the kernel gives no numbers"      "$chosen DISK_SEQ=; mv \"\$SYS/sys/block/nvme0n1/diskseq\" \"\$SYS/gone\"; disk_write wipefs --all /dev/nvme0n1"
new_seq nvme0n1
blk md5 nvme0n1p1,sda1 raid1 1000; blk md5p1 md5 part 1000
guard 1 "an array that is also elsewhere"  "$chosen disk_write mdadm --stop /dev/md5"
guard 1 "a partition inside that array"    "$chosen disk_write wipefs --all /dev/md5p1"

# ── no command that writes to a device stands outside disk_write ──
# unguarded FILE...: the lines where one does. Comments are dropped; so is what only
# reads, and the list of programs to look for. What is left must follow disk_write.
unguarded() {
  local tools='wipefs|sgdisk|sfdisk|gdisk|fdisk|parted|partprobe|partx|dd|blkdiscard|mkfs[.a-z0-9]*|mke2fs|mkswap|swapon|cryptsetup|(vg|lv|pv)(change|create|remove|reduce|extend|resize)|mdadm|dmsetup|zpool|bcachefs|blockdev|nvme (format|sanitize|write)|hdparm|sg_[a-z]+|shred|tune2fs|resize2fs|e2label|fatlabel|mount|losetup|badblocks'
  grep -nH '' "$@" | sed -E -e '/^[^:]*:[0-9]+:[[:space:]]*#/d' -e 's/[[:space:]]#.*$//' -e '/^[^:]*:[0-9]+:  +need /d' \
    -e 's/mdadm --examine//g' -e 's/wipefs --no-act//g' -e 's/partx --show//g' -e "s/disk_write ($tools)//g" -e 's/crypto_LUKS[^)]*\)//' |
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
