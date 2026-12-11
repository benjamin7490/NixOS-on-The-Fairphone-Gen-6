{ pkgs, ... }:
let
  ucm2 = pkgs.symlinkJoin {
    name = "alsa-ucm2-fairphone-fp6";
    paths = [
      "${pkgs.alsa-ucm-conf}/share/alsa/ucm2"
      "${pkgs.fp6-audio}/share/alsa/ucm2"
    ];
  };
in
{
  hardware.firmware = [ pkgs.fp6-audio ];

  environment.variables.ALSA_CONFIG_UCM2 = "${ucm2}";
  systemd.user.services.pipewire.environment.ALSA_CONFIG_UCM2 = "${ucm2}";
  systemd.user.services.pipewire-pulse.environment.ALSA_CONFIG_UCM2 = "${ucm2}";
  systemd.user.services.wireplumber.environment.ALSA_CONFIG_UCM2 = "${ucm2}";

  services.pipewire = {
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
    wireplumber.extraConfig = {
      "51-fp6-alsa" = {
        "monitor.alsa.rules" = [
          {
            matches = [
              { "node.name" = "~alsa_input.platform-sound.*"; }
              { "node.name" = "~alsa_output.platform-sound.*"; }
            ];
            actions.update-props = {
              "audio.format" = "S16LE";
              "audio.rate" = 48000;
              "api.alsa.period-size" = 4096;
              "api.alsa.period-num" = 6;
              "api.alsa.headroom" = 512;
            };
          }
        ];
      };
      # Keep Bluetooth headsets in A2DP mode (WCN6755 routes SCO to an unwired DSP PCM line)
      "51-fp6-bluetooth" = {
        "wireplumber.settings" = {
          "bluetooth.autoswitch-to-headset-profile" = false;
        };
      };
    };
  };

  security.rtkit.enable = true;
  environment.systemPackages = [ pkgs.alsa-utils ];
}
