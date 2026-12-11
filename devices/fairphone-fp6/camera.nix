{ pkgs, ... }:
let
  libcamera = pkgs.libcamera-fp6;
in
{
  # Wire PipeWire's SPA libcamera plugin against libcamera 0.8.0-fp6 (with 0.8 compatibility patches)
  services.pipewire.package = (pkgs.pipewire.override { inherit libcamera; }).overrideAttrs (old: {
    patches = (old.patches or []) ++ pkgs.lib.filesystem.listFilesRecursive ../../packages/libcamera-fp6/pipewire;
  });

  # Set default focus (~arm's length, 300/1023) on the OV13B10 DW9714 VCM upon subdev discovery
  services.udev.extraRules = ''
    SUBSYSTEM=="video4linux", KERNEL=="v4l-subdev*", ATTR{name}=="dw9714*", ACTION=="add", RUN+="${pkgs.v4l-utils}/bin/v4l2-ctl -d /dev/%k --set-ctrl focus_absolute=300"
  '';

  environment.systemPackages = [
    libcamera
    pkgs.v4l-utils
    pkgs.gst_all_1.gstreamer
    pkgs.gst_all_1.gst-plugins-base
    pkgs.gst_all_1.gst-plugins-good
    pkgs.gst_all_1.gst-plugins-bad
  ];
}
