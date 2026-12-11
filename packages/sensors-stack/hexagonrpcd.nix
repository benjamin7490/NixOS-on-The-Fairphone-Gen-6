{
  fetchFromGitHub,
  glib,
  lib,
  meson,
  ninja,
  pkg-config,
  stdenv,
}:
stdenv.mkDerivation {
  pname = "hexagonrpcd";
  version = "0.4.0-z3ntu-fwrite";

  src = fetchFromGitHub {
    owner = "z3ntu";
    repo = "hexagonrpc";
    rev = "9f987970f9bc3e72081b7966a1f4e766ce6af6f7";
    hash = "sha256-7WJ1PdD/qVatXKwogro3ZoD4cJlwyL1HtJ6a62RuTBQ=";
  };

  strictDeps = true;
  nativeBuildInputs = [ meson ninja pkg-config ];
  buildInputs = [ glib ];

  meta = {
    description = "Qualcomm HexagonFS FastRPC daemon (with fwrite registry support for SM7635)";
    homepage = "https://github.com/linux-msm/hexagonrpc";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
    mainProgram = "hexagonrpcd";
  };
}
