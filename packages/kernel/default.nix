{
  fetchFromGitHub,
  fetchFromGitLab,
  gzip,
  lib,
  linuxKernel,
  buildPackages,
  stdenv,
  ...
}:
let
  kernelSrc = fetchFromGitHub {
    owner = "milos-mainline";
    repo = "linux";
    rev = "v7.1.2-milos";
    hash = "sha256-AJwEmRcRjxn6r+xDMBTzptjTwZ/+q/JiX3D7gg2x3nM=";
  };

  pmaportsSrc = fetchFromGitLab {
    domain = "gitlab.postmarketos.org";
    owner = "postmarketOS";
    repo = "pmaports";
    rev = "936675272d5e1444eb88af2e59038c7d5e6d9761";
    hash = "sha256-jG5qZQ3cS3xhMjMPoh7KdzwLVckljTbIxD96Fk+uNTw=";
  };

  # Base postmarketOS milos config + NixOS, mobile-nixos Stage-1 (NBD + Dynamic Partitions)
  # and complete Fairphone 6 peripheral enablement (CAMSS, IMX896, OV13B10, Iris VPU,
  # WCD9378 SoundWire, AW88261, S3NRN4V NFC, VL53L3 ToF, QCOMTEE, VoLTE XFRM).
  configfile = buildPackages.runCommand "fp6-milos-kernel-config" {} ''
    grep -vE '^(# )?CONFIG_(BLK_DEV_NBD|MD|BLK_DEV_DM|DM_CRYPT|RD_GZIP|RD_XZ|RD_ZSTD|EXT4_FS|USB_CONFIGFS|USB_ETH|USB_G_SERIAL|U_SERIAL_CONSOLE|DMIID|ANDROID_BINDERFS|XFRM_USER|INET_ESP|INET6_ESP|NFC|RESET_GPIO|PSTORE|VL53L0X_I2C)(=| is not set)' \
      "${pmaportsSrc}/device/testing/linux-postmarketos-qcom-milos/config-postmarketos-qcom-milos.aarch64" > config

    cat >> config <<'EOF'
# NixOS & Mobile NixOS Stage-1 (RAM+USB NBD & Slot B super/system_b dm-linear)
CONFIG_DMIID=y
CONFIG_ANDROID_BINDERFS=y
CONFIG_EXT4_FS=y
CONFIG_BLK_DEV_NBD=y
CONFIG_MD=y
CONFIG_BLK_DEV_DM=y
CONFIG_DM_CRYPT=y
CONFIG_RD_GZIP=y
CONFIG_RD_XZ=y
CONFIG_RD_ZSTD=y

# USB Composite Gadget (RNDIS / NCM / ECM / ACM / FunctionFS for Stage-1 & Stage-2)
CONFIG_U_SERIAL_CONSOLE=y
CONFIG_USB_G_SERIAL=m
CONFIG_USB_ETH=m
CONFIG_USB_ETH_RNDIS=y
CONFIG_USB_CONFIGFS=y
CONFIG_USB_CONFIGFS_ACM=y
CONFIG_USB_CONFIGFS_NCM=y
CONFIG_USB_CONFIGFS_ECM=y
CONFIG_USB_CONFIGFS_RNDIS=y
CONFIG_USB_CONFIGFS_MASS_STORAGE=y
CONFIG_USB_CONFIGFS_F_FS=y

# Netfilter & IPsec XFRM (VoLTE imsd SIP/ESP security associations)
CONFIG_NETFILTER_XT_MATCH_PKTTYPE=m
CONFIG_NETFILTER_XT_MATCH_LIMIT=m
CONFIG_NETFILTER_XT_MATCH_RECENT=m
CONFIG_NETFILTER_XT_MATCH_STATE=m
CONFIG_NETFILTER_XT_TARGET_LOG=m
CONFIG_XFRM_USER=y
CONFIG_INET_ESP=y
CONFIG_INET6_ESP=y

# Display, Cameras (IMX896 + DW9784, OV13B10 + DW9714) & Qualcomm Iris VPU
CONFIG_DRM_PANEL_NOVATEK_NT37705=y
CONFIG_BACKLIGHT_CLASS_DEVICE=y
CONFIG_VIDEO_IMX896=m
CONFIG_VIDEO_DW9784=m
CONFIG_VIDEO_OV13B10=m
CONFIG_VIDEO_DW9714=m
CONFIG_VIDEO_CCS=m
CONFIG_VIDEO_QCOM_IRIS=m

# Audio (Qualcomm QDSP6 AudioReach, AW88261 Smart-PA, WCD9378 SoundWire & LPASS macros)
CONFIG_SOUNDWIRE_QCOM=m
CONFIG_SND_SOC_LPASS_VA_MACRO=m
CONFIG_SND_SOC_LPASS_RX_MACRO=m
CONFIG_SND_SOC_LPASS_TX_MACRO=m
CONFIG_SND_SOC_WCD9378_SDW=m
CONFIG_SND_SOC_SC8280XP=m
CONFIG_SND_SOC_QDSP6=m
CONFIG_SND_SOC_AW88261=m
CONFIG_PINCTRL_MILOS_LPASS_LPI=m

# Qualcomm TrustZone QTEE (/dev/tee0 for FocalTech fingerprintd), NFC (S3NRN4V) & ToF
CONFIG_QCOMTEE=m
CONFIG_NFC=m
CONFIG_NFC_NCI=m
CONFIG_NFC_S3FWRN5_I2C=m
CONFIG_RESET_GPIO=y
CONFIG_VL53L0X_I2C=m
CONFIG_VL53L1X_I2C=m

# Crash diagnostics (ramoops pstore)
CONFIG_PSTORE=y
CONFIG_PSTORE_RAM=y
CONFIG_PSTORE_CONSOLE=y
CONFIG_PSTORE_PMSG=y
EOF

    cp config "$out"
  '';

  kernelVersion = "7.1.2";
in
(linuxKernel.manualConfig {
  inherit lib;
  src = kernelSrc;
  version = kernelVersion;
  modDirVersion = kernelVersion;
  inherit configfile;
  allowImportFromDerivation = true;

  kernelPatches =
    map (p: { name = baseNameOf (toString p); patch = p; }) (
      [
        ./patches/c1-c2/0001-camss-milos-resources-compatibles.patch
        ./patches/c1-c2/0002-camss-tfe665-vfe.patch
        ./patches/c1-c2/0003-camss-csiphy-v2.2.1-milos-lane-config.patch
        ./patches/c1-c2/0006-arm64-dts-milos-camss-ultra-wide.patch
        ./patches/c1-c2/0007-media-ov13b10-of-match-fix.patch
      ]
      ++ lib.filesystem.listFilesRecursive ./patches/a1-speakers
      ++ lib.filesystem.listFilesRecursive ./patches/a2-mic
      ++ lib.filesystem.listFilesRecursive ./patches/c3-camera
      ++ lib.filesystem.listFilesRecursive ./patches/k1-volte-nfc-tof-pm
    );

  stdenv = stdenv.override {
    hostPlatform = stdenv.hostPlatform // {
      linux-kernel = stdenv.hostPlatform.linux-kernel // {
        target = "Image.gz";
        installTarget = "zinstall";
      };
    };
  };
}).overrideAttrs (old: {
  # Ensure Image.gz (not vmlinuz.efi when EFI_ZBOOT=y) and uncompressed Image are installed
  installFlags = (old.installFlags or []) ++ [
    "KBUILD_IMAGE=arch/arm64/boot/Image.gz"
  ];
  postInstall =
    (old.postInstall or "")
    + ''
      if [ ! -f "$out/Image.gz" ] && [ -f "arch/arm64/boot/Image.gz" ]; then
        cp arch/arm64/boot/Image.gz "$out/Image.gz"
      fi
      if [ -f "$out/Image.gz" ] && [ ! -f "$out/Image" ]; then
        ${lib.getExe' buildPackages.gzip "gunzip"} -c "$out/Image.gz" > "$out/Image"
      fi
    '';
  passthru = (old.passthru or {}) // {
    file = "Image.gz";
    isQcdt = false;
    isExynosDT = false;
  };
})
