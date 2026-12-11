{
  lib,
  stdenvNoCC,
  fetchFromGitLab,
  bluez,
  coreutils,
  gnugrep,
  gnused,
  gawk,
  iproute2,
  util-linux,
  makeWrapper,
}:
let
  version = "0.7.0";
  runtimePath = lib.makeBinPath [
    bluez
    coreutils
    gnugrep
    gnused
    gawk
    iproute2
    util-linux
  ];
in
stdenvNoCC.mkDerivation {
  pname = "bootmac";
  inherit version;

  src = fetchFromGitLab {
    domain = "gitlab.postmarketos.org";
    owner = "postmarketOS";
    repo = "bootmac";
    rev = "v${version}";
    hash = "sha256-HMXre5oyVhit+nFJlqTiZtZi+GWjn5++2Js/JjqJWus=";
  };

  strictDeps = true;
  nativeBuildInputs = [ makeWrapper ];
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 bootmac "$out/bin/bootmac"
    wrapProgram "$out/bin/bootmac" --prefix PATH : "${runtimePath}"
    runHook postInstall
  '';

  meta = {
    description = "Deterministic WLAN & Bluetooth MAC address generator from device serial";
    homepage = "https://gitlab.postmarketos.org/postmarketOS/bootmac";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
    mainProgram = "bootmac";
  };
}
