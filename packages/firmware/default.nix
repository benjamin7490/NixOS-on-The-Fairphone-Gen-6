{
  fetchFromGitHub,
  findutils,
  lib,
  pil-squasher,
  stdenvNoCC,
}:
let
  # Commit adding the ADSP HexagonFS sensor tree (nura/pmaports MR 7405)
  hexagonfsSrc = fetchFromGitHub {
    owner = "FairBlobs";
    repo = "FP6-firmware";
    rev = "63962e04b68cdba034b778c97878b97d5e1d8498";
    hash = "sha256-lIj/VosIXrL6KFd1zwIFbpAEDru2vMAU6oOQMW2G6QQ=";
  };
in
stdenvNoCC.mkDerivation {
  pname = "firmware-fairphone-fp6";
  version = "2026-11-25";

  src = fetchFromGitHub {
    owner = "FairBlobs";
    repo = "FP6-firmware";
    rev = "cb1e77ced667a95ee637964124ff83bb0373838b";
    hash = "sha256-fs7OeGkxLDPcuR75NTw+r00XLP1NYqpP9/TFmP7U6jM=";
  };

  strictDeps = true;
  nativeBuildInputs = [ pil-squasher findutils ];

  buildPhase = ''
    runHook preBuild
    find . -name "*.mdt" -type f | while read -r mdtfile; do
      echo "Squashing PIL firmware: $mdtfile"
      pil-squasher "''${mdtfile%.mdt}.mbn" "$mdtfile"
    done
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    dst="$out/lib/firmware/qcom/milos/fairphone/fp6"
    mkdir -p "$dst" "$out/lib/firmware/qcom" "$out/lib/firmware/postmarketos" "$out/lib/firmware/qca"

    # Adreno 810 (gen80300) GPU shader + GMU + SQE microcode
    install -Dm644 gen80300_zap.mbn -t "$dst/"
    install -Dm644 gen80300_sqe.fw gen80300_gmu.bin -t "$out/lib/firmware/qcom/"
    ln -sf ../qcom/gen80300_sqe.fw "$out/lib/firmware/postmarketos/gen80300_sqe.fw"
    ln -sf ../qcom/gen80300_gmu.bin "$out/lib/firmware/postmarketos/gen80300_gmu.bin"

    # ADSP + PMIC-GLINK Battery Manager
    install -Dm644 -t "$dst/" adsp*.mbn adsp*.jsn battmgr.jsn

    # CDSP
    install -Dm644 -t "$dst/" cdsp*.mbn cdsp*.jsn

    # IPA (Modem IP Accelerator)
    install -Dm644 ipa_fws.mbn -t "$dst/"

    # MPSS 4G/5G Modem + carrier profiles
    install -Dm644 -t "$dst/" modem*.mbn modem*.jsn
    cp -r modem_pr "$dst/"
    find "$dst/modem_pr" -type f -exec chmod 0644 {} \;

    # Iris / Venus VPU 2.0 video hardware codec
    install -Dm644 vpu20_2v.mbn "$dst/venus.mbn"
    ln -s venus.mbn "$dst/vpu20_2v.mbn"

    # WPSS (WCN6755 Wi-Fi 6E DSP)
    install -Dm644 wpss.mbn -t "$dst/"

    # Bluetooth 5.4 (WCN6755 / QCA)
    install -Dm644 -t "$out/lib/firmware/qca/" msbtfw12.mbn msnv12.bin

    # HexagonFS base tree for ADSP SensorPD (hexagonrpcd / libssc)
    dsth="$out/share/qcom/milos/Fairphone/fp6"
    mkdir -p "$dsth"
    cp -r ${hexagonfsSrc}/hexagonfs/. "$dsth"
    find "$dsth" -type f -exec chmod 0644 {} \;

    runHook postInstall
  '';

  meta = {
    description = "Proprietary Qualcomm SM7635 (milos) & peripheral firmware blobs for Fairphone 6";
    homepage = "https://github.com/FairBlobs/FP6-firmware";
    license = lib.licenses.unfree;
    platforms = lib.platforms.linux;
  };
}
