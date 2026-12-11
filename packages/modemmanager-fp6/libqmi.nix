{
  fetchFromGitLab,
  libqmi,
}:
libqmi.overrideAttrs (old: {
  version = "1.39.1-unstable-2026-11-14";
  src = fetchFromGitLab {
    domain = "gitlab.freedesktop.org";
    owner = "mobile-broadband";
    repo = "libqmi";
    rev = "1cad48593c8335b9b18992f97bf5320b110a112a";
    hash = "sha256-sa4+h6JrjLn4BsOaQ5FHeTAxx9eWjvdwPLx0Ly3o8fc=";
  };
  mesonFlags = map (f:
    if f == "-Dgtk_doc=true"
    then "-Dgtk_doc=false"
    else f
  ) (old.mesonFlags or []);
  outputs = builtins.filter (o: o != "devdoc") (old.outputs or [ "out" ]);
})
