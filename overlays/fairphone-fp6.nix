# Fairphone 6 (SM7635 / milos) complete hardware & userspace overlay
# Designed for clean x86_64-linux -> aarch64-linux cross-compilation as well as native builds.
final: prev: {
  pil-squasher = final.callPackage ../packages/pil-squasher {};
  make-dynpart-mappings = final.callPackage ../packages/make-dynpart-mappings {};

  firmware-fairphone-fp6 = final.callPackage ../packages/firmware {
    # Always execute the build-host pil-squasher during cross-compilation
    pil-squasher = final.buildPackages.pil-squasher;
  };

  fp6-wifi-board = final.callPackage ../packages/fp6-wifi-board {};
  fp6-audio = final.callPackage ../packages/fp6-audio {};
  libcamera-fp6 = final.callPackage ../packages/libcamera-fp6 {};
  kernel-fairphone-fp6 = final.callPackage ../packages/kernel {};

  # Qualcomm QRTR / Modem / Firmware services (patched for /run/current-system/firmware/)
  pd-mapper = final.callPackage ../packages/qrtr-stack/pd-mapper.nix {};
  tqftpserv-fp6 = final.callPackage ../packages/qrtr-stack/tqftpserv.nix {};

  # Qualcomm ADSP Sensor Core (FastRPC + HexagonFS + libssc 0.4.4 + iio-sensor-proxy 3.9 SSC)
  hexagonrpcd = final.callPackage ../packages/sensors-stack/hexagonrpcd.nix {};
  libssc-fp6 = final.callPackage ../packages/sensors-stack/libssc.nix {};
  sensors-vendor-fp6 = final.callPackage ../packages/sensors-stack/sensors-vendor.nix {};

  iio-sensor-proxy = (prev.iio-sensor-proxy.override { libssc = final.libssc-fp6; }).overrideAttrs (old: rec {
    version = "3.9";
    src = final.fetchzip {
      url = "https://gitlab.freedesktop.org/hadess/iio-sensor-proxy/-/archive/${version}/iio-sensor-proxy-${version}.tar.gz";
      hash = "sha256-2N/4Fp6QtAhgEzX9cHEDJhFtRsyrtZ80I2jdHdeEmxA=";
    };
    patches = [];
    mesonFlags = (old.mesonFlags or []) ++ [ "-Dssc-support=enabled" ];
  });

  # ModemManager + libqmi with SM7635 gnss8 GPS/GNSS patches
  libqmi-fp6 = final.callPackage ../packages/modemmanager-fp6/libqmi.nix {};
  modemmanager-fp6 = final.callPackage ../packages/modemmanager-fp6 {};

  # TrustZone / QTEE FocalTech FT9391/FT9362 power-button fingerprint bridge (read-only)
  libqcomtee = final.callPackage ../packages/fingerprint-stack/libqcomtee.nix {};
  fingerprintd = final.callPackage ../packages/fingerprint-stack/fingerprintd.nix {};

  # Userspace IMS / VoLTE daemon + deterministic MAC generator
  imsd-fp6 = final.callPackage ../packages/imsd {};
  bootmac = final.callPackage ../packages/bootmac {};
}
