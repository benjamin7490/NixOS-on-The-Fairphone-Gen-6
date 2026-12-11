{
  stdenv,
  lib,
  fetchFromGitHub,
  pkg-config,
  qrtr,
  xz,
}:
stdenv.mkDerivation {
  pname = "pd-mapper";
  version = "0-unstable-2024-06-01";

  src = fetchFromGitHub {
    owner = "linux-msm";
    repo = "pd-mapper";
    rev = "0a43c8be564feae0493b6e24b2e3e98459a4f9b6";
    hash = "sha256-XiEZS+hb44nD1o1Xvjnrq5ead7Nym/Yg7iCnr93qC+k=";
  };

  patches = [ ./pd-mapper-firmware-path.diff ];

  strictDeps = true;
  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ qrtr xz ];

  makeFlags = [
    "CC=${stdenv.cc.targetPrefix}cc"
    "PKG_CONFIG=${stdenv.cc.targetPrefix}pkg-config"
  ];
  installFlags = [ "prefix=$(out)" ];

  meta = {
    description = "Qualcomm Protection Domain mapper daemon (patched for NixOS firmware path)";
    homepage = "https://github.com/linux-msm/pd-mapper";
    license = lib.licenses.bsd3;
    platforms = lib.platforms.linux;
    mainProgram = "pd-mapper";
  };
}
