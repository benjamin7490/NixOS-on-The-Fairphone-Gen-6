{ config, lib, pkgs, ... }:
let
  cfg = config.fairphone-fp6;
  isRamMode = cfg.bootMode == "ram-nbd";
  kernelPkg = pkgs.kernel-fairphone-fp6;

  # Uncompressed Adreno 810 (gen80300) GPU microcode cpio prepended to Stage-1 initrd
  # so drm/msm loads SQE, GMU, and ZAP shader at ~t=1s for the Stage-1 boot splash.
  gpuFwInitrd = pkgs.buildPackages.runCommand "fp6-gpu-fw-initrd.cpio" {
    nativeBuildInputs = [ pkgs.buildPackages.cpio ];
  } ''
    mkdir -p root/lib/firmware/qcom/milos/fairphone/fp6 root/lib/firmware/postmarketos
    cp ${pkgs.firmware-fairphone-fp6}/lib/firmware/qcom/gen80300_sqe.fw root/lib/firmware/qcom/
    cp ${pkgs.firmware-fairphone-fp6}/lib/firmware/qcom/gen80300_gmu.bin root/lib/firmware/qcom/
    cp ${pkgs.firmware-fairphone-fp6}/lib/firmware/qcom/gen80300_sqe.fw root/lib/firmware/postmarketos/
    cp ${pkgs.firmware-fairphone-fp6}/lib/firmware/qcom/gen80300_gmu.bin root/lib/firmware/postmarketos/
    cp ${pkgs.firmware-fairphone-fp6}/lib/firmware/qcom/milos/fairphone/fp6/gen80300_zap.mbn \
      root/lib/firmware/qcom/milos/fairphone/fp6/
    (cd root && find . -print | cpio -o -H newc --quiet) | gzip -9n > "$out"
  '';

  combinedInitrd = pkgs.buildPackages.runCommand "fp6-combined-initrd-${cfg.bootMode}.gz" {} ''
    cat "${gpuFwInitrd}" "${config.mobile.outputs.initrd}" > "$out"
  '';

  # Patch DTB at boot-image assembly time: unless enableExperimentalFrontCamera is explicitly
  # turned on, remove S5KKD1 (port@3 / camera@3d) because missing CCS static override firmware
  # causes async subdev bind failure and prevents qcom-camss from registering IMX896 & OV13B10.
  patchedDtb = pkgs.buildPackages.runCommand "milos-fairphone-fp6.dtb" {
    nativeBuildInputs = [ pkgs.buildPackages.dtc ];
  } ''
    cp "${kernelPkg}/dtbs/qcom/milos-fairphone-fp6.dtb" "$out"
    chmod u+w "$out"
    ${lib.optionalString (!cfg.enableExperimentalFrontCamera) ''
      fdtput -r "$out" \
        /soc@0/camss@ac13000/ports/port@3 \
        /soc@0/cci@ac16000/i2c-bus@1/camera@3d || true
      fdtput -d "$out" /__symbols__ csiphy3_ep s5kkd1sp_ep || true
    ''}
  '';

  # Android Boot Image Header v2 accepted natively by Fairphone 6 Qualcomm ABL
  # Includes anti-rollback OS version/patch level headers (16.115.0 / 2026-10).
  fp6BootImg = pkgs.buildPackages.runCommand "fp6-boot-${cfg.bootMode}.img" {
    nativeBuildInputs = [ pkgs.buildPackages.android-tools ];
  } ''
    cmdline="${lib.concatStringsSep " " config.boot.kernelParams} init=${builtins.unsafeDiscardStringContext config.system.build.toplevel}/init"
    cat "${kernelPkg}/Image.gz" "${patchedDtb}" > Image-with-dtb.gz

    mkbootimg \
      --header_version 2 \
      --kernel Image-with-dtb.gz \
      --ramdisk "${combinedInitrd}" \
      --dtb "${patchedDtb}" \
      --cmdline "$cmdline" \
      --base 0x00000000 \
      --kernel_offset 0x00008000 \
      --ramdisk_offset 0x01000000 \
      --dtb_offset 0x01f00000 \
      --second_offset 0x00000000 \
      --tags_offset 0x00000100 \
      --pagesize 4096 \
      --os_version 16.115.0 \
      --os_patch_level 2026-10 \
      -o "$out"
  '';

  # Spec-compliant 4096-byte AVB 2.0 vbmeta image with flags=3
  # (HASHTREE_DISABLED | VERIFICATION_DISABLED) exclusively for vbmeta_b on Slot B.
  vbmetaDisabledImg = pkgs.buildPackages.runCommand "fp6-vbmeta-b-disabled.img" {
    nativeBuildInputs = [ pkgs.buildPackages.python3 ];
  } ''
    python3 - "$out" <<'PY'
import struct, sys
# AOSP external/avb/libavb/avb_vbmeta_image.h AvbVBMetaImageHeader (256 bytes, big-endian)
hdr = bytearray(4096)
hdr[0:4] = b"AVB0"
struct.pack_into(">II", hdr, 4, 1, 0)       # required_libavb_version_major=1, minor=0
struct.pack_into(">II", hdr, 120, 3, 0)     # flags = 3 (disable-verity | disable-verification)
rel = b"avbtool 1.2.0\x00"
hdr[128:128+len(rel)] = rel
with open(sys.argv[1], "wb") as f:
    f.write(hdr)
PY
  '';

  # Ext4 root filesystem image built natively on x86_64 host via make-ext4-fs.nix (no root/QEMU required)
  baseExt4RootfsImg = pkgs.callPackage "${pkgs.path}/nixos/lib/make-ext4-fs.nix" {
    storePaths = [ config.system.build.toplevel ];
    compressImage = false;
    volumeLabel = "NIXOS_ROOT";
    populateImageCommands = ''
      mkdir -p ./files/nix/var/nix/profiles
      ln -s ${config.system.build.toplevel} ./files/nix/var/nix/profiles/system-1-link
      ln -s system-1-link ./files/nix/var/nix/profiles/system
      ln -s /nix/var/nix/profiles/system/init ./files/init
    '';
  };

  # Waydroid needs room for the arm64 system/vendor images and Android userdata.
  # Grow the ext4 image by 4 GiB when Waydroid is enabled (host-side resize,
  # no root or QEMU required). The label NIXOS_ROOT is preserved.
  waydroidExtraBytes = 4 * 1024 * 1024 * 1024;
  waydroidRootfsImg = pkgs.buildPackages.runCommand "fp6-rootfs-waydroid.img" {
    nativeBuildInputs = [ pkgs.buildPackages.e2fsprogs ];
  } ''
    cp ${baseExt4RootfsImg} "$out"
    chmod u+w "$out"
    truncate -s +${toString waydroidExtraBytes} "$out"
    e2fsck -f -y "$out" > /dev/null
    resize2fs "$out" > /dev/null
  '';

  ext4RootfsImg = if cfg.enableWaydroid or false then waydroidRootfsImg else baseExt4RootfsImg;

  # Bundle build artifacts per boot mode (NO auto-flashing or --slot=all scripts!)
  fp6Bundle = pkgs.buildPackages.runCommand "nixos-fairphone-fp6-${cfg.bootMode}-artifacts" {
    nativeBuildInputs = [
      pkgs.buildPackages.android-tools
      pkgs.buildPackages.coreutils
    ];
  } ''
    mkdir -p "$out"
    cp -v "${fp6BootImg}" "$out/boot.img"
    cp -v "${patchedDtb}" "$out/milos-fairphone-fp6.dtb"

    ${if isRamMode then ''
      cp -v "${ext4RootfsImg}" "$out/rootfs-ram-nbd.img"
    '' else ''
      cp -v "${vbmetaDisabledImg}" "$out/vbmeta_b-disabled.img"
      cp -v "${ext4RootfsImg}" "$out/system_b.raw.img"
      img2simg "$out/system_b.raw.img" "$out/system_b.sparse.img"
    ''}

    (cd "$out" && sha256sum *.img *.dtb > SHA256SUMS)
  '';
in
{
  imports = [
    ./block-guard.nix
    ./audio.nix
    ./camera.nix
    ./modem-gnss-volte.nix
    ./sensors-nfc.nix
    ./wifi-bt.nix
    ./fingerprint.nix
  ];

  options.fairphone-fp6 = {
    bootMode = lib.mkOption {
      type = lib.types.enum [ "slot-b" "ram-nbd" ];
      default = "slot-b";
      description = ''
        Target deployment mode:
        - "ram-nbd" (Étape A): Volatile RAM boot (`fastboot boot boot.img`) mounting `/` over USB NBD (`172.16.42.2:10809`), zero writes to UFS.
        - "slot-b"  (Étape B): Dual-Boot installation on `boot_b` and logical `system_b` inside `super`, leaving Slot A Android and `userdata` untouched.
      '';
    };

    nbdHostIp = lib.mkOption {
      type = lib.types.str;
      default = "172.16.42.2";
      description = "Host PC IP address on the USB Ethernet link serving the NBD rootfs in ram-nbd mode.";
    };

    nbdPort = lib.mkOption {
      type = lib.types.port;
      default = 10809;
      description = "TCP port of nbd-server on the host PC in ram-nbd mode.";
    };

    enableExperimentalFrontCamera = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Keep experimental S5KKD1 front camera node in DTB (off by default so IMX896 & OV13B10 bind reliably).";
    };

    primaryUser = lib.mkOption {
      type = lib.types.str;
      default = "nixos";
      description = "Primary mobile user account (UID 1000, mapped to Android GID 0 for read-only fingerprint unlock).";
    };
  };

  options.mobile.hardware.socs.qualcomm-sm7635.enable = lib.mkEnableOption "Qualcomm SM7635 (milos)";

  config = {
    nixpkgs.overlays = [ (import ../../overlays/fairphone-fp6.nix) ];

    mobile.device = {
      name = "fairphone-fp6";
      identity = {
        name = "Fairphone (Gen. 6)";
        manufacturer = "Fairphone";
      };
      supportLevel = "best-effort";
      firmware = pkgs.firmware-fairphone-fp6;
    };

    mobile.hardware = {
      soc = "qualcomm-sm7635";
      ram = 8192;
      screen = {
        width = 1116;
        height = 2484;
      };
    };

    mobile.system.system = "aarch64-linux";
    mobile.system.type = "android";
    mobile.quirks.supportsStage-0 = false;

    mobile.system.android = {
      ab_partitions = true;
      boot_as_recovery = true;
      has_recovery_partition = false;
      device_name = "FP6";
      bootimg.flash = {
        offset_base = "0x00000000";
        offset_kernel = "0x00008000";
        offset_ramdisk = "0x01000000";
        offset_second = "0x00000000";
        offset_tags = "0x00000100";
        pagesize = "4096";
      };
    };

    # Stage-1 USB Gadget networking (172.16.42.1 on phone, DHCP gives 172.16.42.2 to PC)
    mobile.usb = {
      mode = "gadgetfs";
      idVendor = "18D1";
      idProduct = "D001";
      gadgetfs.functions = {
        rndis = "rndis.usb0";
        acm = "acm.usb0";
      };
    };

    mobile.boot.stage-1 = {
      compression = "gzip";
      networking = {
        enable = true;
        IP = "172.16.42.1";
        hostIP = cfg.nbdHostIp;
      };
      ssh.enable = true;

      kernel = {
        package = kernelPkg;
        modular = true;
        # Display, touch, SPI, UFS, device-mapper, and USB modules available right in Stage-1
        modules = [
          "spi_geni_qcom"
          "panel_novatek_nt37705"
          "eswin_eph8621"
        ];
      };

      firmware = [ pkgs.firmware-fairphone-fp6 ];

      extraUtils =
        [
          pkgs.util-linux
          pkgs.e2fsprogs
          pkgs.lvm2
        ]
        ++ lib.optionals isRamMode [
          pkgs.nbd
          pkgs.iputils
        ]
        ++ lib.optionals (!isRamMode) [
          pkgs.make-dynpart-mappings
        ];

      tasks =
        lib.optionals isRamMode [ ./stage1-nbd-task.rb ]
        ++ lib.optionals (!isRamMode) [ ./stage1-dynpart-task.rb ];

      bootConfig = lib.mkIf isRamMode {
        boot.nbd = {
          hostIP = cfg.nbdHostIp;
          port = cfg.nbdPort;
          exportName = "nixos";
        };
      };
    };

    # Override Android image outputs with our Boot Header v2 + sparse/NBD artifact bundle
    mobile.outputs.android.android-bootimg = lib.mkForce fp6BootImg;
    mobile.outputs.android.android-fastboot-images = lib.mkForce fp6Bundle;

    # Stage-2 Kernel, Firmware & Root Filesystem
    boot.kernelPackages = pkgs.linuxPackagesFor kernelPkg;
    boot.kernelModules = [
      "ath11k_ahb"
      "qcom_q6v5_pas"
      "qcom_iris"
      "s3fwrn5_i2c"
    ];
    boot.loader.grub.enable = false;
    boot.growPartition = false;

    boot.kernelParams = [
      "console=tty0"
      "console=ttyMSM0,115200"
      "loglevel=4"
      "nosoftlockup"
      "systemd.watchdog-device=/dev/watchdog"
    ];

    hardware.enableAllFirmware = true;
    hardware.firmware = [ pkgs.firmware-fairphone-fp6 ];
    hardware.firmwareCompression = "none";

    fileSystems."/" =
      if isRamMode then {
        device = "/dev/disk/by-label/NIXOS_ROOT";
        fsType = "ext4";
      } else {
        device = "/dev/mapper/system_b";
        fsType = "ext4";
      };

    # Adreno 810 (gen80300) Freedreno + Turnip Vulkan via Mesa 26.2+
    # No GALLIUM_DRIVER override here: the device uses the GPU drivers directly.
    # (GALLIUM_DRIVER would only select a software renderer anyway.)
    hardware.graphics.enable = true;
    environment.variables = {
      # Disable UBWC on Adreno 810 under Mesa 26.2 to prevent text compression artifacts
      FD_MESA_DEBUG = "noubwc";
      WLR_NO_HARDWARE_CURSORS = "1";
    };

    # Safe s2idle suspend (only in Slot B mode; disabled in RAM-NBD mode so USB link never drops)
    systemd.sleep.settings.Sleep.MemorySleepMode = "s2idle";
    systemd.targets.hibernate.enable = false;
    systemd.targets.hybrid-sleep.enable = false;
    systemd.targets.sleep.enable = !isRamMode;
    systemd.targets.suspend.enable = !isRamMode;

    powerManagement.resumeCommands = lib.optionalString (!isRamMode) ''
      udc=/sys/kernel/config/usb_gadget/g1/UDC
      if [ ! -s "$udc" ]; then
        ${pkgs.systemd}/bin/systemctl restart usb-gadget.service || true
      elif ! ${pkgs.iproute2}/bin/ip -4 addr show usb0 2>/dev/null | ${pkgs.gnugrep}/bin/grep -q 172.16.42.1; then
        ${pkgs.iproute2}/bin/ip addr add 172.16.42.1/24 dev usb0 || true
        ${pkgs.iproute2}/bin/ip link set usb0 up || true
      fi
    '';

    # Bound shutdown hangs from IPA/modem remoteproc via SoC hardware watchdog
    systemd.settings.Manager = {
      DefaultTimeoutStopSec = "15s";
      RebootWatchdogSec = "2min";
    };
  };
}
