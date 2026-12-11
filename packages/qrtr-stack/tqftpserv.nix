{
  tqftpserv,
}:
tqftpserv.overrideAttrs (old: {
  patches = (old.patches or []) ++ [
    ./tqftpserv-firmware-path.diff
  ];
})
