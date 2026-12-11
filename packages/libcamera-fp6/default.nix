{
  lib,
  libcamera,
  fetchgit,
  libyuv,
}:
libcamera.overrideAttrs (old: {
  version = "0.8.0-fp6";

  src = fetchgit {
    url = "https://git.libcamera.org/libcamera/libcamera.git";
    rev = "v0.8.0";
    hash = "sha256-HPQZEzxH1QqmNpMVvKeYl2o7rxfNNP+npCyzYHYyFP8=";
  };

  patches = lib.filesystem.listFilesRecursive ./patches;

  buildInputs = (old.buildInputs or []) ++ [ libyuv ];

  mesonFlags =
    (old.mesonFlags or [])
    ++ [
      "-Dlibdw=disabled"
      "-Dapps-output-dng=disabled"
      "-Dsoftisp-gpu=disabled"
      "-Dcam-jpeg=disabled"
      "-Dcam-output-sdl2=disabled"
    ];

  postInstall =
    (old.postInstall or "")
    + ''
      install -Dm644 ${./imx896.yaml} "$out/share/libcamera/ipa/softisp/imx896.yaml"
      install -Dm644 ${./ov13b10.yaml} "$out/share/libcamera/ipa/softisp/ov13b10.yaml"
    '';
})
