{
  lib,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "fp6-audio";
  version = "2026-12-04";

  src = ./.;

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    install -Dm644 fp6-tplg.bin \
      "$out/lib/firmware/qcom/milos/MILOS-Fairphone-Gen6-tplg.bin"
    install -Dm644 aw88261_acf.bin \
      "$out/lib/firmware/qcom/milos/fairphone/fp6/aw88261_acf.bin"

    mkdir -p "$out/share/alsa"
    cp -r ucm2 "$out/share/alsa/ucm2"
    find "$out/share/alsa/ucm2" -type f -exec chmod 0644 {} +

    runHook postInstall
  '';

  meta = {
    description = "Fairphone 6 AudioReach topology, AW88261 Smart-PA profile and ALSA UCM2 configs";
    license = with lib.licenses; [ bsd3 unfree ];
    platforms = lib.platforms.linux;
  };
}
