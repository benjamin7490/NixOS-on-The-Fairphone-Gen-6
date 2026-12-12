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

    # Let Waydroid manage its own bridge instead of NetworkManager.
    networking.networkmanager.unmanaged = [ "waydroid0" ];

    # waydroid-helper / GUI initialization is allowed for the active session user.
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (action.id == "id.waydro.Initializer.Init" &&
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

    # In the QEMU VM Waydroid stays installed but is initialized on demand
    # (`waydroid init`) instead of at boot; on the phone it is automatic.
    systemd.services.waydroid-init.wantedBy = lib.mkIf (!isVm) [ "multi-user.target" ];
    systemd.services.waydroid-container.wantedBy = lib.mkForce (if isVm then [ ] else [ "multi-user.target" ]);
  };
}
