{
  fetchFromGitHub,
  glib,
  lib,
  libgudev,
  libqmi,
  meson,
  ninja,
  pkg-config,
  protobuf,
  protobufc,
  stdenv,
}:
stdenv.mkDerivation {
  pname = "libssc";
  version = "0.4.4-fp6";

  src = fetchFromGitHub {
    owner = "sophronesis";
    repo = "libssc";
    rev = "73405a9937983398df699d4407daf8c0a68eef56";
    hash = "sha256-NFF4qqkq1KhA5TGN8LjSmL1yhki2NBMTZTgA/pBvjSQ=";
  };

  patches = [
    ./libssc-patches/0001-sensor-keep-the-advertised-sample-rates-and-let-clie.patch
    ./libssc-patches/0002-cli-add-rate-list-the-gyroscope-report-it-in-rad-s.patch
  ];

  strictDeps = true;
  # Both protobuf (protoc) and protobufc (protoc-gen-c) must be in nativeBuildInputs for cross-compilation
  nativeBuildInputs = [ meson ninja pkg-config protobuf protobufc ];
  buildInputs = [ glib libgudev protobufc ];
  propagatedBuildInputs = [ libqmi ];

  meta = {
    description = "Qualcomm Sensor Core (SSC) client library with barometer & 500 Hz gyroscope support";
    homepage = "https://codeberg.org/DylanVanAssche/libssc";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
  };
}
