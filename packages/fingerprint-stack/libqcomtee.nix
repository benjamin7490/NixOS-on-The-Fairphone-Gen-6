{
  lib,
  stdenv,
  fetchFromGitHub,
}:
stdenv.mkDerivation {
  pname = "libqcomtee";
  version = "0-unstable-2026-07-25";

  src = fetchFromGitHub {
    owner = "quic";
    repo = "quic-teec";
    rev = "736419e25a2036aac3292a10a93e394a90750ca3";
    hash = "sha256-HVtw2RT3LxwcRifzX9XT7nNsWPCJesVbuAhjPSgscus=";
  };

  strictDeps = true;
  __structuredAttrs = true;
  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    for f in src/qcomtee_object.c src/objects/mem_obj.c; do
      $CC -O2 -Wall -fPIC -Ilibqcomtee/include -Ilibqcomtee/src \
        -c "libqcomtee/$f" -o "$(basename "$f" .c).o"
    done
    $AR rcs libqcomtee.a qcomtee_object.o mem_obj.o
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 libqcomtee.a -t "$out/lib"
    install -Dm644 libqcomtee/include/*.h -t "$out/include"
    runHook postInstall
  '';

  meta = {
    description = "Qualcomm QTEE userspace client library (/dev/tee0 object transport)";
    homepage = "https://github.com/quic/quic-teec";
    license = lib.licenses.bsd3;
    platforms = lib.platforms.linux;
  };
}
