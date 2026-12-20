{ config, lib, pkgs, ... }:
let
  cfg = config.fairphone-fp6;
  # The VM shares the userspace but must not burn CPU/network downloading
  # ~2 GiB of Android images during first boot (white screen / wizard crash).
  isVm = config.services.qemuGuest.enable;
in
{
  options.fairphone-fp6.enableWaydroid = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = ''
      Enable the Waydroid Android container, enabled by default on both the
      Fairphone 6 and the QEMU VM. The official arm64 (MAINLINE / VANILLA)
      images are downloaded from the Waydroid OTA channel and initialized
      once at first boot. Rendering uses freedreno/turnip on the device and
      softpipe inside the QEMU guest.
    '';
  };

  config = lib.mkIf cfg.enableWaydroid {
    # NixOS module: LXC, gbinder, waydroid-container.service, psi=1,
    # trusted waydroid0 firewall interface and the waydroid CLI.
    virtualisation.waydroid.enable = true;

    environment.systemPackages = with pkgs; [ waydroid waydroid-helper ];

    # The Plasma Settings "Initialize Waydroid" action goes through a KAuth
    # helper spawned by dbus-broker as a transient systemd unit
    # (`dbus-:1.3-org.kde.plasma.mobileshell.waydroidhelper@*.service`).
    # Transient units inherit systemd's DefaultEnvironment (`systemd.globalEnvironment`),
    # NOT `systemd.managerEnvironment` or `dbus-broker.service`'s Environment=, so
    # without globalEnvironment.PATH and /usr/bin/waydroid, QProcess::start("waydroid")
    # fails immediately with `Failed to initialize Waydroid: ""`.
    systemd.globalEnvironment.PATH = "/run/current-system/sw/bin:/run/current-system/sw/sbin:/usr/bin:/bin";
    systemd.tmpfiles.rules = [
      "L+ /usr/bin/waydroid - - - - ${pkgs.waydroid}/bin/waydroid"
    ];

    # Let Waydroid manage its own bridge instead of NetworkManager.
    networking.networkmanager.unmanaged = [ "waydroid0" ];

    # waydroid-helper / Plasma Mobile KAuth GUI initialization is allowed for the active session user.
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if ((action.id == "id.waydro.Initializer.Init" ||
             action.id.indexOf("org.kde.plasma.mobileshell.waydroidhelper.") == 0) &&
            subject.active && subject.local &&
            subject.isInGroup("wheel")) {
          return polkit.Result.YES;
        }
      });
    '';

    # One-shot, root-owned first-boot initialization. Waydroid mounts binderfs
    # and creates /dev/{binder,hwbinder,vndbinder} itself (binder is built into
    # both the FP6 and the QEMU kernels).
    systemd.services.waydroid-init = {
      description = "Initialize the Waydroid Android container (arm64 OTA images)";
      after = [ "network-online.target" "waydroid-container.service" ];
      wants = [ "network-online.target" "waydroid-container.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = pkgs.writeShellScript "fp6-waydroid-init" ''
          set -eu
          cfg=/var/lib/waydroid/waydroid.cfg
          if [ -f "$cfg" ]; then
            exit 0
          fi
          for _ in 1 2 3 4 5 6 7 8 9 10; do
            if ${pkgs.curl}/bin/curl -fsS --max-time 10 \
              https://ota.waydro.id/system/lineage/waydroid_arm64/VANILLA.json > /dev/null; then
              break
            fi
            sleep 10
          done
          exec ${pkgs.waydroid}/bin/waydroid init -f -s VANILLA
        '';
      };
    };

    # In the QEMU VM Waydroid is initialized on demand from Plasma Mobile, but
    # the container D-Bus service must be up so the GUI's "Initialize Waydroid"
    # action can reach id.waydro.Container /Initializer. It does not start
    # Android or download anything by itself.
    systemd.services.waydroid-init.wantedBy = lib.mkIf (!isVm) [ "multi-user.target" ];
  };
}
