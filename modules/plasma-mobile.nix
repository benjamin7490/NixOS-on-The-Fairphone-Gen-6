{ config, lib, pkgs, ... }:
let
  user = config.fairphone-fp6.primaryUser;
in
{
  networking = {
    hostName = "fairphone-fp6";
    networkmanager = {
      enable = true;
      wifi.powersave = false;
      # Never let NetworkManager drop the USB debug/NBD interface or raw QMI rmnet bearers
      unmanaged = [ "usb0" "rndis0" "rmnet*" ];
    };
    dhcpcd.enable = false;
  };

  # Plasma 6 + Plasma Mobile Wayland session
  services.desktopManager.plasma6 = {
    enable = true;
    enableQt5Integration = false;
  };

  services.displayManager.sessionPackages = [
    pkgs.kdePackages.plasma-mobile
  ];

  # greetd resilient autologin into startplasmamobile
  services.greetd = {
    enable = true;
    settings.default_session = {
      command = "${pkgs.kdePackages.plasma-workspace}/libexec/plasma-dbus-run-session-if-needed ${pkgs.kdePackages.plasma-mobile}/bin/startplasmamobile";
      inherit user;
    };
  };

  systemd.services.greetd = {
    unitConfig.StartLimitIntervalSec = 0;
    serviceConfig = {
      Restart = lib.mkForce "always";
      RestartSec = 3;
    };
  };

  # Dismiss Plasma Mobile's repetitive initial-start wizard once session launches
  systemd.services.fp6-dismiss-initial-wizard = {
    description = "Dismiss repetitive Plasma Mobile initial-start wizard";
    after = [ "graphical.target" ];
    wantedBy = [ "graphical.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = pkgs.writeShellScript "dismiss-plasma-wizard" ''
        sleep 12
        ${pkgs.procps}/bin/pkill -f plasma-mobile-initial-start || true
      '';
    };
  };

  # Wayland native Qt6 Plasma Mobile virtual keyboard configuration
  environment.sessionVariables = {
    QT_QPA_PLATFORM = "wayland";
    QT_WAYLAND_DISABLE_WINDOWDECORATION = "1";
  };
  environment.pathsToLink = [ "/share/hunspell" ];

  # PowerDevil mobile profile: keep screen awake while plugged on USB/AC;
  # turn screen off before s2idle on battery (suspending with DSI panel active hangs Adreno GMU).
  environment.etc."xdg/powerdevilrc".text = ''
    [AC][Display]
    DimDisplay=false
    DisplayOffTimeoutSecs=0
    [AC][SuspendAndShutdown]
    AutoSuspendAction=0
    LockScreen=false
    [Battery][Display]
    DimDisplayIdleTimeoutSec=45
    TurnOffDisplayIdleTimeoutSec=60
    [Battery][SuspendAndShutdown]
    AutoSuspendAction=1
    AutoSuspendIdleTimeoutSec=300
  '';

  # ZRAM swap for smooth multitasking on 8 GB RAM
  zramSwap = {
    enable = true;
    memoryPercent = 50;
  };

  # SSH server enabled on USB (172.16.42.1) and Wi-Fi
  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "yes";
      PasswordAuthentication = true;
    };
  };

  services.journald.extraConfig = ''
    SystemMaxUse=250M
  '';

  # Primary mobile user (UID 1000, PIN/password "123456" changeable via passwd / Plasma Settings)
  users.mutableUsers = true;
  users.users.${user} = {
    isNormalUser = true;
    uid = 1000;
    description = "Fairphone 6 User";
    initialPassword = "123456";
    extraGroups = [
      "wheel"
      "networkmanager"
      "video"
      "render"
      "audio"
      "input"
      "dialout"
    ];
  };
  users.users.root.initialPassword = "123456";
  security.sudo.wheelNeedsPassword = false;

  # Plasma Mobile application suite & hardware verification utilities
  environment.systemPackages = with pkgs; [
    kdePackages.plasma-mobile
    kdePackages.plasma-nm
    kdePackages.plasma-pa
    kdePackages.plasma-dialer
    kdePackages.spacebar
    kdePackages.angelfish
    kdePackages.plasma-camera
    kdePackages.koko
    kdePackages.kalk
    kdePackages.kclock
    kdePackages.krecorder
    kdePackages.qmlkonsole
    kdePackages.dolphin
    kdePackages.plasma-keyboard
    hunspell
    hunspellDicts.fr-any
    hunspellDicts.en_US
    snapshot
    htop
    btop
    fastfetch
    tmux
    vim
    git
    curl
    usbutils
    mesa-demos
    kmscube
  ];

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  system.stateVersion = "25.11";
}
