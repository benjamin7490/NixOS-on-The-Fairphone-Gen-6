{ config, lib, pkgs, ... }:
let
  user = config.fairphone-fp6.primaryUser;
  uid = config.users.users.${user}.uid;
  state = "/var/lib/fingerprintd";
  persistCopy = "/var/lib/fp6-persist";
  persistRo = "${state}/persist";
  fw = "${state}/fw/focal64.mbn";

  # Strictly read-only arguments: NEVER pass --sfs-writable or --rpmb-write!
  daemonArgs = [
    "--ta=${fw}"
    "--config=${pkgs.fingerprintd}/share/fingerprintd/fingerprintd.json"
    "--sfs-root=${state}/sfs"
    "--state-dir=${state}"
    "--gid-for-uid=${toString uid}:0"
  ];

  # Read-only extraction of Fairphone's signed focal64 trustlet from modem_a/modem_b
  extractTrustlet = pkgs.writeShellApplication {
    name = "fp6-focal64-extract";
    runtimeInputs = [ pkgs.util-linux pkgs.coreutils pkgs.gnused pkgs.pil-squasher ];
    text = ''
      out="${state}/fw"
      mkdir -p "$out"
      slot=$(sed -n 's/.*androidboot\.slot_suffix=\(_[ab]\).*/\1/p' /proc/cmdline)
      dev="/dev/disk/by-partlabel/modem''${slot:-_a}"
      if [ ! -b "$dev" ]; then
        dev="/dev/disk/by-partlabel/modem_a"
      fi
      [ -b "$dev" ] || { echo "Modem partition not found; skipping focal64 extraction."; exit 0; }

      mnt=$(mktemp -d /run/fp6-focal64.XXXXXX)
      cleanup() { umount "$mnt" 2>/dev/null || true; rmdir "$mnt" 2>/dev/null || true; }
      trap cleanup EXIT

      mount -t vfat -o ro,nosuid,nodev,noexec "$dev" "$mnt"
      if [ -f "$mnt/image/focal64.mdt" ]; then
        pil-squasher "$out/focal64.mbn.new" "$mnt/image/focal64.mdt"
        mv -f "$out/focal64.mbn.new" "$out/focal64.mbn"
        echo "Assembled focal64.mbn read-only from $dev ($(stat -c %s "$out/focal64.mbn") bytes)"
      fi
    '';
  };

  # Helper command to one-time import Android's sensor calibration & enrolled fingerprint SFS templates
  # strictly READ-ONLY from /dev/disk/by-partlabel/persist into /var/lib/fp6-persist.
  importPersistRo = pkgs.writeShellApplication {
    name = "fp6-import-android-persist-ro";
    runtimeInputs = [ pkgs.util-linux pkgs.coreutils ];
    text = ''
      dev="/dev/disk/by-partlabel/persist"
      [ -b "$dev" ] || { echo "Error: $dev not found."; exit 1; }
      mnt=$(mktemp -d /run/fp6-persist-ro.XXXXXX)
      cleanup() { umount "$mnt" 2>/dev/null || true; rmdir "$mnt" 2>/dev/null || true; }
      trap cleanup EXIT

      mount -o ro,noload,nosuid,nodev,noexec "$dev" "$mnt"
      mkdir -p "${persistCopy}/sensors" "${persistCopy}/data"
      if [ -d "$mnt/sensors" ]; then
        cp -a "$mnt/sensors/." "${persistCopy}/sensors/"
        chown -R fastrpc:fastrpc "${persistCopy}/sensors"
        echo "Imported factory sensor calibration read-only into ${persistCopy}/sensors"
      fi
      if [ -d "$mnt/data" ]; then
        cp -a "$mnt/data/." "${persistCopy}/data/"
        chmod 0700 "${persistCopy}/data"
        echo "Imported Android enrolled fingerprint SFS templates read-only into ${persistCopy}/data"
      fi
      systemctl try-restart hexagonrpcd-adsp-sensorspd.service fingerprintd.service || true
    '';
  };

  # Only expose fprintd CLI tools (fprintd-list / fprintd-verify) without starting upstream fprintd daemon
  fprintdClients = pkgs.runCommand "fprintd-clients" {} ''
    mkdir -p "$out/bin"
    ln -s ${pkgs.fprintd}/bin/fprintd-* "$out/bin/"
  '';
in
{
  boot.kernelModules = [ "qcomtee" ];

  environment.systemPackages = [
    pkgs.fingerprintd
    fprintdClients
    importPersistRo
  ];

  services.dbus.packages = [ pkgs.fingerprintd ];

  services.udev.extraRules = ''
    SUBSYSTEM=="tee", KERNEL=="tee0", TAG+="systemd", ENV{SYSTEMD_WANTS}+="fingerprintd.service"
  '';

  fileSystems.${persistRo} = {
    device = persistCopy;
    fsType = "none";
    options = [ "bind" "ro" "nosuid" "nodev" "noexec" ];
  };

  systemd.tmpfiles.rules = [
    "d ${state} 0700 root root -"
    "d ${state}/fw 0700 root root -"
    "d ${state}/sfs 0700 root root -"
    "d ${state}/sfs/tzstorage 0700 root root -"
    "d ${state}/sfs/misc 0700 root root -"
    "L+ ${state}/sfs/persist-data - - - - ${persistRo}/data"
    "L+ ${state}/sfs/root3 - - - - ${persistRo}/data"
  ];

  systemd.services.fp6-focal64-extract = {
    description = "Assemble Fairphone 6 focal64 QTEE fingerprint trustlet read-only from modem partition";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = lib.getExe extractTrustlet;
    };
  };

  systemd.services.fingerprintd = {
    description = "Fairphone 6 FocalTech Fingerprint Daemon (QTEE bridge, read-only on Android templates)";
    documentation = [ "https://forgejo.catcrafts.net/Catcrafts/fingerprintd" ];
    bindsTo = [ "dev-tee0.device" ];
    requires = [ "dbus.service" "fp6-focal64-extract.service" ];
    after = [ "dev-tee0.device" "dbus.service" "fp6-focal64-extract.service" "systemd-tmpfiles-setup.service" ];
    unitConfig.RequiresMountsFor = [ persistRo ];
    serviceConfig = {
      Type = "simple";
      ExecStart = "${lib.getExe pkgs.fingerprintd} --daemon --edge-wake ${lib.escapeShellArgs daemonArgs}";
      ReadOnlyPaths = [ persistCopy ];
      Restart = "on-failure";
      RestartSec = 5;
      KillMode = "mixed";
      TimeoutStopSec = 15;
    };
  };

  # Enable fingerprint unlock on Plasma Mobile's lock screen via net.reactivated.Fprint
  security.pam.services.kde-fingerprint = {
    fprintAuth = true;
    p11Auth = false;
    rules.auth.fprintd.args = [ "timeout=60" ];
  };
}
