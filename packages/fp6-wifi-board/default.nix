{
  lib,
  stdenvNoCC,
  linux-firmware,
  python3,
}:
stdenvNoCC.mkDerivation {
  pname = "fp6-wifi-board";
  version = "2026-11-30";

  src = ./.;

  strictDeps = true;
  __structuredAttrs = true;
  nativeBuildInputs = [ python3 ];

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    python3 mkbdf.py add \
      ${linux-firmware}/lib/firmware/ath11k/WCN6750/hw1.0/board-2.bin \
      bdwlan.elf \
      "bus=ahb,qmi-chip-id=1,qmi-board-id=255,variant=Fairphone_Gen_6" \
      board-2.bin
    python3 mkbdf.py list board-2.bin | tail -1
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 board-2.bin -t "$out/lib/firmware/ath11k/WCN6750/hw1.0"
    runHook postInstall
  '';

  meta = {
    description = "Fairphone 6 WCN6755/WCN6750 ath11k calibration board-2.bin (variant=Fairphone_Gen_6)";
    license = lib.licenses.unfree;
    platforms = lib.platforms.linux;
  };
}
