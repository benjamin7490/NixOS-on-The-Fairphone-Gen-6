{
  fetchFromGitLab,
  libqmi-fp6,
  modemmanager,
}:
(modemmanager.override { libqmi = libqmi-fp6; }).overrideAttrs (old: {
  version = "1.25.95-fp6-gnss8";
  src = fetchFromGitLab {
    domain = "gitlab.freedesktop.org";
    owner = "mobile-broadband";
    repo = "ModemManager";
    rev = "7f0bf17ab518cd78925cf7e53cc0d5c42f88b41a";
    hash = "sha256-HXi6Bn445ZuPj0Dlp9BO4LPXHRnSjML+d6v67HDOvF0=";
  };
  patches = (old.patches or []) ++ [
    ./0002-shared-qmi-unlock-AFW-gated-GNSS-engines.patch
    ./0003-shared-qmi-derive-location-from-position-reports.patch
  ];
  doCheck = false;
  doInstallCheck = false;
})
