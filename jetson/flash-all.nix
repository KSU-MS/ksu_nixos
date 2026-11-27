# Writes the root drive image (NVMe or eMMC) and the QSPI firmware over one USB cable.
{
  lib,
  # Board name, as in the script name: flash-<board>-nixos
  board,
  # Recovery-mode (APX) USB IDs of the module, vendor:product
  recoveryUsbIds,
  # The drive that gets overwritten, for the messages
  drive,
  writeShellApplication,
  coreutils,
  util-linux,
  flashScript,
  image,
}:
writeShellApplication {
  name = "flash-${board}-nixos";
  runtimeInputs = [
    coreutils
    util-linux
  ];
  text = ''
    if [ "''${1-}" != "--erase-drive" ]; then
      echo "This overwrites the Jetson's QSPI firmware and its whole ${drive}." >&2
      echo "Usage: sudo flash-${board}-nixos --erase-drive" >&2
      exit 1
    fi
    if [ "$(id -u)" -ne 0 ]; then
      echo "Run as root." >&2
      exit 1
    fi

    count=0
    for d in /sys/bus/usb/devices/*; do
      [ -e "$d/idVendor" ] || continue
      case "$(cat "$d/idVendor"):$(cat "$d/idProduct")" in
        ${lib.concatStringsSep "|" recoveryUsbIds}) count=$((count + 1)) ;;
      esac
    done
    if [ "$count" -ne 1 ]; then
      echo "Expected one ${board} in recovery mode (${lib.concatStringsSep " or " recoveryUsbIds}), found $count." >&2
      exit 1
    fi

    image=(${image}/*.raw)
    image_size=$(stat -L -c %s "''${image[0]}")

    # A disk is only accepted if both its SCSI vendor and its parent USB device
    # are the ones set up in jetson/flash-initrd.nix.
    find_disk() {
      local s p
      for s in /sys/block/sd*; do
        [ -e "$s/device/vendor" ] || continue
        [ "$(tr -d ' ' < "$s/device/vendor")" = NIXOSFLS ] || continue
        p=$(readlink -f "$s/device")
        while [ "$p" != / ] && [ ! -e "$p/idVendor" ]; do p=$(dirname "$p"); done
        [ -e "$p/idVendor" ] || continue
        [ "$(cat "$p/idVendor"):$(cat "$p/idProduct")" = 1d6b:0104 ] || continue
        [ "$(cat "$s/size")" -gt 0 ] || continue
        echo "/dev/''${s##*/}"
        return 0
      done
      return 1
    }

    write_disk() {
      local disk
      for _ in $(seq 360); do
        disk=$(find_disk) && break
        sleep 1
      done
      [ -n "''${disk-}" ] || { echo "The ${drive} did not appear over USB." >&2; return 1; }
      # udev ignores a locked disk, which keeps automounters off it. Undo any
      # mount of the old partitions that was already under way.
      exec 9<"$disk" || return 1
      flock -w 60 9 || return 1
      sleep 5
      while read -r dev _; do
        case "$dev" in
          "$disk"*) umount "$dev" || return 1 ;;
        esac
      done < /proc/mounts
      if [ "$(blockdev --getsize64 "$disk")" -lt "$image_size" ]; then
        echo "$disk is smaller than the image." >&2
        return 1
      fi
      echo "Writing $image_size bytes to $disk"
      wipefs -a "$disk" || return 1
      dd if="''${image[0]}" of="$disk" bs=4M conv=fsync status=progress || return 1
      eject -s "$disk" || return 1
      echo "${drive} written; programming QSPI."
    }
    (write_disk || { echo "${drive} write failed; QSPI has not been written." >&2; kill 0; }) &

    ${lib.getExe flashScript}
    wait
  '';
}
