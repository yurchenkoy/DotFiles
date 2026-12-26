#!/usr/bin/env bash
# install/arch.sh — Arch Linux on one empty disk, from the live system of the Arch ISO.
#
# Asks for everything first, then for the name of the disk once more, and only then
# writes: GPT, 1 GiB EFI partition at /boot, the rest ext4, systemd-boot, no encryption,
# no swap, 64-bit UEFI only. Root is locked and the user is in wheel. The new system gets
# NetworkManager and /usr/local/bin/bootstrap.sh, which does the rest after the reboot.
#
# Usage: install/arch.sh [--dry-run]
#   --dry-run   works on any Linux: asks the same questions, prints every command, and
#               writes nothing
set -uo pipefail

HERE="$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 1
. "$HERE/disk.sh" || exit 1

MNT="$SYS/mnt"
BOOTSTRAP="$HERE/../bootstrap.sh"
MOUNTED=0; ERASING=0

# The stick carries the UUID that the boot menu hands to the kernel. Looking for that
# works after a copy to memory too, when nothing of the stick is mounted any more.
live_medium() {
  local word words=() uuid="" row under source found=0
  read -r -a words < "$SYS/proc/cmdline" || [ "${#words[@]}" -gt 0 ] || return 1
  for word in "${words[@]}"; do case "$word" in archisosearchuuid=*) uuid="${word#*=}" ;; esac; done
  [ -n "$uuid" ] || return 1
  for row in "${ALL[@]}"; do
    field "$row" UUID; [ "$FIELD" = "$uuid" ] || continue
    field "$row" KNAME
    under="$(disks_under "/dev/$FIELD")" || return 1
    MEDIUM="$MEDIUM$under"; found=1
  done
  [ "$found" = 1 ] || return 1
  source="$(findmnt -n -o SOURCE --mountpoint "$SYS/run/archiso/bootmnt" 2>/dev/null </dev/null)" || source=""
  if [ -n "$source" ]; then
    under="$(disks_under "${source%%\[*}")" || return 1
    MEDIUM="$MEDIUM$under"
  fi
}

# pacstrap -K leaves the agent that made the new system's package keys running, and that
# keeps /mnt busy.
unmount_target() {
  if [ "$DRY_RUN" = 1 ]; then run umount -R "$MNT"; return 0; fi
  [ ! -d "$MNT/etc/pacman.d/gnupg" ] || gpgconf --homedir "$MNT/etc/pacman.d/gnupg" --kill gpg-agent </dev/null
  umount -R "$MNT" </dev/null
}

# Leaves the disk unmounted however the script ends, so that it can be run again: a disk
# with something mounted is refused.
on_exit() {
  local status=$?
  trap - EXIT
  if [ "$MOUNTED" = 1 ]; then
    unmount_target || warn "$MNT is still mounted. Before the next try: umount -R /mnt"
  fi
  if [ "$status" != 0 ] && [ "$ERASING" = 1 ]; then
    say "  $DISK was already being changed and holds no working system now. Fix the cause above and run this again."
  fi
  exit "$status"
}

put() {             # put FILE TEXT
  if [ "$DRY_RUN" = 1 ]; then would "write $1:"; printf '%s\n' "$2" | sed 's/^/          /'; return 0; fi
  printf '%s\n' "$2" > "$1" || die "could not write $1"
}

ask_keymap() {      # sets KEYMAP
  while :; do
    ask "Console keyboard layout (us, uk, de-latin1, …)" us
    if [[ ! "$ANSWER" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then say "  That is not the name of a layout."; continue; fi
    KEYMAP="$ANSWER"
    if [ "$DRY_RUN" = 1 ]; then would "run: loadkeys $KEYMAP"; return; fi
    # At once: the password is typed below and must be the same keys at the first login.
    loadkeys "$KEYMAP" </dev/null && return
    say "  loadkeys does not know that layout. The list: localectl list-keymaps"
  done
}

ask_timezone() {    # sets TIMEZONE
  while :; do
    ask "Time zone (Region/City)" UTC
    if [[ "$ANSWER" =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]] && [ -f "$SYS/usr/share/zoneinfo/$ANSWER" ]; then
      TIMEZONE="$ANSWER"; return
    fi
    say "  Not in /usr/share/zoneinfo. The list: timedatectl list-timezones"
  done
}

check_system() {
  local size="" cpu=""
  step "this system"
  IN_LIVE=0; [ -d "$SYS/run/archiso" ] && IN_LIVE=1
  if [ "$DRY_RUN" = 0 ]; then
    [ "$IN_LIVE" = 1 ] || die "this is not the live system of the Arch ISO. Boot from the ISO first; --dry-run works anywhere."
    [ "$(id -u)" = 0 ] || die "needs root."
    need loadkeys pvs mdadm btrfs sgdisk partprobe mkfs.fat mkfs.ext4 mount umount pacman pacstrap gpgconf genfstab arch-chroot systemctl
  fi
  need lsblk udevadm findmnt wipefs partx readlink sed
  [ -f "$BOOTSTRAP" ] || die "bootstrap.sh is not beside install/, so the new system would lack it."
  [ -r "$SYS/sys/firmware/efi/fw_platform_size" ] && read -r size < "$SYS/sys/firmware/efi/fw_platform_size"
  if [ "$size" = 64 ]; then ok "64-bit UEFI"
  elif [ "$DRY_RUN" = 1 ]; then warn "not started in 64-bit UEFI mode: a real run would stop here"
  else die "not started in 64-bit UEFI mode, the only one this install knows. Switch off legacy boot (CSM) in the firmware."; fi

  [ -r "$SYS/proc/cpuinfo" ] && cpu="$(sed -n 's/^vendor_id[[:space:]]*: *//p' "$SYS/proc/cpuinfo" | sed -n 1p)"
  case "$cpu" in
    GenuineIntel) MICROCODE=intel-ucode ;;
    AuthenticAMD) MICROCODE=amd-ucode ;;
    *) MICROCODE=""; warn "processor '$cpu' is neither Intel nor AMD: no microcode package" ;;
  esac

  if [ "$DRY_RUN" = 0 ]; then
    findmnt -n --mountpoint "$MNT" >/dev/null 2>&1 </dev/null && die "something is mounted at /mnt. Unmount it first: umount -R /mnt"
    # The live system still sets up its package keys when the prompt appears.
    say "  waiting for the live system to finish starting (minutes at most; if it stays here, look with: systemctl list-jobs)"
    systemctl is-system-running --wait >/dev/null 2>&1 </dev/null
  fi
  # The network is tried now, because without it the disk would be erased for nothing.
  run pacman -Sy
}

erase_and_partition() {
  local group device row name parent parts=() args
  step "erasing $DISK"
  # Old groups and arrays, all of them on this disk alone (disk.sh refuses the others).
  # --devices keeps LVM from seeing any other disk while it does this.
  while read -r group device; do
    [ -n "$group" ] || continue
    args=()
    for name in $device; do args[${#args[@]}]=--devices; args[${#args[@]}]="$name"; done
    disk_write vgchange -an "${args[@]}" "$group"
  done <<< "$DISK_GROUPS"
  for name in $DISK_ARRAYS; do disk_write mdadm --stop "/dev/$name"; done

  # Partitions first: wiping the disk takes only its partition table, and an old file
  # system could show up again inside a new partition.
  rows_of "/dev/$DISK" || die "$DISK cannot be read any more."
  for row in "${ROWS[@]}"; do
    field "$row" PKNAME; parent="$FIELD"
    field "$row" TYPE
    if [ "$FIELD" = part ] && [ "$parent" = "$DISK" ]; then field "$row" KNAME; parts[${#parts[@]}]="$FIELD"
    elif [ "$FIELD" != disk ] && [ "$DRY_RUN" = 0 ]; then field "$row" KNAME; die "$FIELD on $DISK is still active."; fi
  done
  ERASING=$(( 1 - DRY_RUN ))
  if [ "${#parts[@]}" -gt 0 ]; then for name in "${parts[@]}"; do disk_write wipefs --all "/dev/$name"; done; fi
  disk_write wipefs --all "/dev/$DISK"
  disk_write sgdisk --zap-all "/dev/$DISK"
  # ef00 is the EFI partition, 8304 a root partition for x86-64.
  disk_write sgdisk -n1:0:+1G -t1:ef00 -c1:EFI -n2:0:0 -t2:8304 -c2:root "/dev/$DISK"
  disk_write partprobe "/dev/$DISK"
  run udevadm settle
  disk_write mkfs.fat -F 32 -n EFI "$ESP"
  disk_write mkfs.ext4 -F -L root "$ROOT"
  run udevadm settle
}

mount_target() {
  local row
  step "mounting it at /mnt"
  MOUNTED=$(( 1 - DRY_RUN ))
  disk_write mount "$ROOT" "$MNT"
  disk_write mount --mkdir -o fmask=0077,dmask=0077 "$ESP" "$MNT/boot"
  if [ "$DRY_RUN" = 1 ]; then ROOT_UUID="<UUID of $ROOT>"; return; fi
  # Otherwise the packages would land in the memory of the live system.
  [ "$(findmnt -n -o SOURCE --mountpoint "$MNT" </dev/null)" = "$ROOT" ] || die "/mnt is not $ROOT."
  [ "$(findmnt -n -o SOURCE --mountpoint "$MNT/boot" </dev/null)" = "$ESP" ] || die "/mnt/boot is not $ESP."
  ROOT_UUID=""
  rows_of "/dev/$DISK" || die "$DISK cannot be read any more."
  for row in "${ROWS[@]}"; do
    field "$row" KNAME; [ "/dev/$FIELD" = "$ROOT" ] && { field "$row" UUID; ROOT_UUID="$FIELD"; }
  done
  [[ "$ROOT_UUID" =~ ^[0-9a-fA-F-]{36}$ ]] || die "the UUID of $ROOT cannot be read."
}

install_system() {
  local table packages=(base linux linux-firmware networkmanager sudo)
  [ -n "$MICROCODE" ] && packages[${#packages[@]}]="$MICROCODE"
  step "installing Arch"
  run pacstrap -K "$MNT" "${packages[@]}"
  if [ "$DRY_RUN" = 1 ]; then would "run: genfstab -U $MNT >> $MNT/etc/fstab"
  else
    table="$(genfstab -U "$MNT" </dev/null)" || die "genfstab failed."
    case "$table" in *"UUID=$ROOT_UUID"*) ;; *) die "genfstab does not list $ROOT." ;; esac
    printf '%s\n' "$table" >> "$MNT/etc/fstab" || die "could not write /mnt/etc/fstab"
  fi

  step "settings"
  run ln -sfn "/usr/share/zoneinfo/$TIMEZONE" "$MNT/etc/localtime"
  run arch-chroot "$MNT" hwclock --systohc
  run sed -i 's/^#en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' "$MNT/etc/locale.gen"
  run arch-chroot "$MNT" locale-gen
  put "$MNT/etc/locale.conf" "LANG=en_US.UTF-8"
  put "$MNT/etc/vconsole.conf" "KEYMAP=$KEYMAP"
  put "$MNT/etc/hostname" "$HOST_NAME"
  run arch-chroot "$MNT" useradd -m -G wheel "$USER_NAME"
  if [ "$DRY_RUN" = 1 ]; then would "run: arch-chroot $MNT chpasswd   (name and password through a pipe)"
  else printf '%s:%s\n' "$USER_NAME" "$PASSWORD" | arch-chroot "$MNT" chpasswd || die "the password was not set."; fi
  PASSWORD=""
  run arch-chroot "$MNT" passwd -l root
  put "$MNT/etc/sudoers.d/10-wheel" "%wheel ALL=(ALL:ALL) ALL"
  run chmod 0440 "$MNT/etc/sudoers.d/10-wheel"

  step "boot loader"
  # Again, now that the keyboard layout for the early console is known.
  run arch-chroot "$MNT" mkinitcpio -P
  # -S: without it bootctl runs in a plain chroot and leaves out the firmware's boot entry.
  run arch-chroot -S "$MNT" bootctl install
  put "$MNT/boot/loader/loader.conf" "default arch.conf
timeout 4
editor no"
  put "$MNT/boot/loader/entries/arch.conf" "title Arch Linux
linux /vmlinuz-linux
initrd /initramfs-linux.img
options root=UUID=$ROOT_UUID rw"

  step "for the first start"
  run systemctl --root="$MNT" enable NetworkManager.service systemd-timesyncd.service
  run cp "$BOOTSTRAP" "$MNT/usr/local/bin/bootstrap.sh"
  run chmod 755 "$MNT/usr/local/bin/bootstrap.sh"
}

main() {
  local arg
  DRY_RUN=0
  for arg in "$@"; do
    case "$arg" in
      --dry-run) DRY_RUN=1 ;;
      -h|--help) sed -n '2,/^set -uo/{/^set -uo/d;s/^# \{0,1\}//;p;}' "$HERE/arch.sh"; exit 0 ;;
      *) say "  ✖  unknown option: $arg (try --help)" >&2; exit 2 ;;
    esac
  done
  trap on_exit EXIT
  trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM

  say "${CYAN}═══ Arch Linux on a new machine ═══${RESET}"
  [ "$DRY_RUN" = 1 ] && say "  ${YELLOW}DRY RUN${RESET} ${DIM}nothing will be changed${RESET}"
  check_system
  step "keyboard"
  ask_keymap
  step "which disk"
  disk_choose
  ESP="$(disk_part 1)"; ROOT="$(disk_part 2)"
  step "the new system"
  ask_host; ask_user; ask_password; ask_timezone
  say ""
  say "  $HOST_NAME: user $USER_NAME (administrator, root is locked), $TIMEZONE, keyboard $KEYMAP"
  say "  $DISK: $ESP 1 GiB EFI at /boot, $ROOT ext4 for the rest"
  disk_confirm

  erase_and_partition
  mount_target
  install_system
  # From here on the system is complete, whatever happens to the mount.
  ERASING=0; MOUNTED=0
  unmount_target ||
    warn "/mnt is still in use. The system is complete all the same; the reboot below unmounts it."

  step "what to do next"
  [ "$DRY_RUN" = 1 ] && say "  ${GREEN}Dry run finished.${RESET} Nothing was changed. After a real run:"
  say "  1. reboot, and take the stick out"
  say "  2. log in as $USER_NAME"
  say "  3. on Wi-Fi: nmtui, then \"Activate a connection\" (a cable needs nothing)"
  say "  4. bootstrap.sh"
}

main "$@"
