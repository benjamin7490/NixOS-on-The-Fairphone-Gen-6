{
  lib,
  stdenv,
  fetchFromGitLab,
  pkg-config,
  lvm2,
  libmd,
  util-linux,
}:
stdenv.mkDerivation rec {
  pname = "make-dynpart-mappings";
  version = "10.2.4";

  src = fetchFromGitLab {
    domain = "gitlab.com";
    owner = "flamingradian";
    repo = "make-dynpart-mappings";
    rev = version;
    hash = "sha256-N2H8bsGi/3aiIB1nL7WkNqWF2/X5NS6+uaeUkDmaZAg=";
  };

  strictDeps = true;

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ lvm2 libmd util-linux ];

  makeFlags = [
    "CC=${stdenv.cc.targetPrefix}cc"
    "PKG_CONFIG=${stdenv.cc.targetPrefix}pkg-config"
  ];

  installPhase = ''
    runHook preInstall
    install -Dm755 make-dynpart-mappings "$out/bin/make-dynpart-mappings"
    runHook postInstall
  '';

  meta = {
    description = "Set up dm-linear block mappings from Android super dynamic partition metadata";
    homepage = "https://gitlab.com/flamingradian/make-dynpart-mappings";
    license = lib.licenses.gpl3Only;
    platforms = lib.platforms.linux;
    mainProgram = "make-dynpart-mappings";
  };
}
