{ config, lib, pkgs, ... }:
{
  options.fairphone-fp6.primaryUser = lib.mkOption {
    type = lib.types.str;
    default = "nixos";
    description = "Primary mobile user account shared with modules/plasma-mobile.nix (UID 1000, PIN 123456).";
  };

  config = {
    # Direct kernel/initrd boot on QEMU ARM64 (-M virt)
    boot.loader.grub.enable = false;
    boot.kernelPackages = pkgs.linuxPackages;
    boot.growPartition = false;

    boot.initrd = {
      systemd.enable = false;
      compressor = "gzip";
      availableKernelModules = [
        "virtio_pci"
        "virtio_mmio"
        "virtio_blk"
        "virtio_scsi"
        "virtio_net"
        "virtio_gpu"
        "virtio_input"
        "xhci_pci"
        "ehci_pci"
        "usbhid"
        "hid_generic"
        "evdev"
        "ext4"
      ];
    };

    boot.kernelModules = [
      "virtio_gpu"
      "virtio_input"
      "virtio_snd"
      "snd_hda_intel"
      "snd_hda_codec_generic"
    ];

    boot.kernelParams = [
      "console=ttyAMA0,115200"
      "console=tty1"
    ];

    # Root filesystem mounted from the persistent /tmp Copy-on-Write QCOW2 disk;
    # autoResize expands the ext4 filesystem online to fill the virtual disk on first boot.
    fileSystems."/" = {
      device = "/dev/disk/by-label/NIXOS_ROOT";
      fsType = "ext4";
      autoResize = true;
    };

    # 3D acceleration via virtio-gpu-gl-pci (Mesa VirGL under KWin Wayland, with software fallback)
    hardware.graphics.enable = true;

    # Mesa VirGL acceleration is unchanged from before Waydroid: no
    # LIBGL_ALWAYS_SOFTWARE and no GALLIUM_DRIVER override, so KWin and all
    # apps render through virtio-gpu-gl-pci on the host GPU.
    environment.variables = {
      KWIN_FORCE_SW_CURSOR = "1";
      # Avoid `atomic commit failed: Device or resource busy` stalls on QEMU virtio-gpu-gl-pci
      KWIN_DRM_NO_AMS = "1";
      WLR_NO_HARDWARE_CURSORS = "1";
    };
    environment.sessionVariables = {
      KWIN_FORCE_SW_CURSOR = "1";
      KWIN_DRM_NO_AMS = "1";
    };

    # Automatically apply 200% smartphone HiDPI scaling when running at Full HD+ portrait (e.g. 1080x2400)
    # on first boot so Plasma Mobile renders at true phone proportions (~540x1200 logical px).
    systemd.user.services.fp6-qemu-display-scale = {
      description = "Apply 200% smartphone HiDPI scaling on QEMU 1080x2400 virtual display";
      after = [ "plasma-kwin_wayland.service" ];
      wants = [ "plasma-kwin_wayland.service" ];
      wantedBy = [ "graphical-session.target" ];
      path = [
        pkgs.kdePackages.libkscreen
        pkgs.coreutils
        pkgs.gnugrep
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = pkgs.writeShellScript "fp6-qemu-display-scale" ''
          set -eu
          marker="$HOME/.config/.fp6-qemu-scaled"
          [ -e "$marker" ] && exit 0
          for _ in 1 2 3 4 5 6 7 8 9 10; do
            info="$(kscreen-doctor -o 2>/dev/null || true)"
            if printf '%s\n' "$info" | grep -q "Virtual-1"; then
              if printf '%s\n' "$info" | grep -Eq "1080x2400|1116x2484"; then
                kscreen-doctor output.Virtual-1.scale.2 || true
              fi
              mkdir -p "$HOME/.config"
              touch "$marker"
              exit 0
            fi
            sleep 1
          done
        '';
      };
    };

    # Virtual audio routed through PipeWire + WirePlumber (matching fairphone-fp6 userspace)
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      pulse.enable = true;
    };
    security.rtkit.enable = true;

    # Mobile userspace service parity with fairphone-fp6
    hardware.bluetooth = {
      enable = true;
      powerOnBoot = true;
    };
    hardware.sensor.iio.enable = true;
    services.geoclue2.enable = true;
    networking.modemmanager.enable = true;
    services.qemuGuest.enable = true;

    # Match fairphone-fp6 (block-guard.nix): disable fwupd so Discover does not stall ~14s starting fwupd
    services.fwupd.enable = lib.mkForce false;

    # Keep the QEMU test VM awake at all times
    systemd.targets.sleep.enable = false;
    systemd.targets.suspend.enable = false;
    systemd.targets.hibernate.enable = false;
    systemd.targets.hybrid-sleep.enable = false;

    # Skip host-side generation of uncached installer Perl wrappers & NixOS HTML manual
    # while keeping nixos-version and nixos-rebuild available inside the VM.
    system.disableInstallerTools = true;
    system.tools.nixos-version.enable = true;
    system.tools.nixos-rebuild.enable = true;
    documentation.nixos.enable = false;

    # Flatpak enables the legacy X11 font directory, which forces a from-source Xwayland rebuild
    # (custom default_font_path) and a target-arch mkfontdir run. Keep the cached Xwayland in the VM;
    # Flatpak apps still use the fonts shipped in their own runtimes.
    fonts.fontDir.enable = lib.mkForce false;

    environment.systemPackages = with pkgs; [
      alsa-utils
      iio-sensor-proxy
      kdePackages.libkscreen
      libcamera
      v4l-utils
      gst_all_1.gstreamer
      gst_all_1.gst-plugins-base
      gst_all_1.gst-plugins-good
      gst_all_1.gst-plugins-bad
    ];
  };
}
