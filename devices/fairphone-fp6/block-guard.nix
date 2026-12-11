{ config, lib, pkgs, ... }:
let
  isRamMode = config.fairphone-fp6.bootMode == "ram-nbd";

  blockGuard = pkgs.writeShellScriptBin "block-guard" ''
    set -euo pipefail
    PATH=${lib.makeBinPath [ pkgs.util-linux pkgs.coreutils pkgs.gnugrep pkgs.lvm2 ]}:$PATH

    mode="''${1:-status}"
    ram_mode="${if isRamMode then "1" else "0"}"

    ufs_disks() {
      for d in /sys/block/sd*; do
        [ -e "$d" ] || continue
        readlink -f "$d/device" | grep -q ufs && echo "/dev/''${d##*/}"
      done
    }

    lock_mapper_slot_a() {
      for m in /dev/mapper/*_a; do
        [ -b "$m" ] || continue
        blockdev "$1" "$m" || true
      done
    }

    set_disk() {
      disk="$1"
      flag="$2"

      if [ "$ram_mode" = "1" ]; then
        # In RAM + USB NBD mode, ZERO internal UFS writes are allowed anywhere.
        lsblk -rno NAME "$disk" | while read -r name; do
          [ -n "$name" ] || continue
          blockdev "$flag" "/dev/$name" 2>/dev/null || true
        done
        blockdev "$flag" "$disk" 2>/dev/null || true
        echo "block-guard (RAM-NBD): $disk + partitions $flag"
        return
      fi

      labels=$(lsblk -rno PARTLABEL "$disk" 2>/dev/null || true)
      if echo "$labels" | grep -qx 'modemst1\|fsg'; then
        echo "block-guard: keeping $disk rw (Qualcomm rmtfs modem NV LUN)"
      elif echo "$labels" | grep -qx 'super\|userdata'; then
        # Keep physical super underlying extents accessible for /dev/mapper/system_b,
        # keep misc rw for Android BCB reboot-bootloader, lock userdata/persist/*_a RO!
        lsblk -rno NAME,PARTLABEL "$disk" | while read -r name label; do
          [ -n "$label" ] || continue
          case "$label" in
            super|misc) continue ;;
            *) blockdev "$flag" "/dev/$name" 2>/dev/null || true ;;
          esac
        done
        lock_mapper_slot_a "$flag"
        echo "block-guard (SLOT-B): locked Android partitions & Slot A mappers ($flag) on $disk"
      else
        blockdev "$flag" "$disk" 2>/dev/null || true
        echo "block-guard (SLOT-B): whole bootloader/GPT LUN $disk -> $flag"
      fi
    }

    case "$mode" in
      on)
        for d in $(ufs_disks); do set_disk "$d" --setro; done
        ;;
      status)
        for d in $(ufs_disks); do
          echo "$d ro=$(blockdev --getro "$d")"
          lsblk -rno NAME,PARTLABEL "$d" | while read -r name label; do
            [ -n "$label" ] || continue
            echo "  /dev/$name ro=$(blockdev --getro "/dev/$name") $label"
          done
        done
        for m in /dev/mapper/*; do
          [ -b "$m" ] || continue
          echo "  $m ro=$(blockdev --getro "$m")"
        done
        ;;
      *)
        echo "Usage: block-guard on|status"
        echo "Refusing 'off' automatically: Slot A, userdata, and bootloader LUNs are permanently protected."
        exit 1
        ;;
    esac
  '';
in
{
  environment.systemPackages = [ blockGuard ];

  # Explicitly ban qbootctl and fwupd UFS flashing
  mobile.boot.boot-control.enable = lib.mkForce false;
  services.fwupd.enable = lib.mkForce false;

  systemd.services.block-guard = {
    description = "Fairphone 6 UFS Anti-Brick Kernel Read-Only Guard (protects Slot A, userdata, persist & GPTs)";
    wantedBy = [ "multi-user.target" ];
    after = [ "local-fs.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${blockGuard}/bin/block-guard on";
    };
  };
}
