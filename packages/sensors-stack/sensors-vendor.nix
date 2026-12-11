{
  lib,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "fp6-vendor-sensors";
  version = "16.115";

  src = ./vendor-files;
  dontUnpack = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/share/fp6-vendor-sensors"
    cp -r "$src/." "$out/share/fp6-vendor-sensors/"
    runHook postInstall
  '';

  meta = {
    description = "Fairphone 6 vendor sensor configuration JSONs and sns_reg_config for ADSP HexagonFS";
    platforms = lib.platforms.linux;
  };
}
