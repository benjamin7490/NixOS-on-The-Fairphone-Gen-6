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

  # Flatpak + Flathub (installable from Plasma Discover or `flatpak install flathub <app>`)
  services.flatpak.enable = true;
  systemd.services.flatpak-add-flathub = {
    description = "Add the Flathub Flatpak remote (system-wide)";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    path = [ pkgs.flatpak ];
    startLimitIntervalSec = 0;
    script = ''
      flatpak remote-add --system --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    '';
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      Restart = "on-failure";
      RestartSec = 30;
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

  # Pre-seed Plasma's look-and-feel marker. Without it startplasma-wayland
  # calls KLookAndFeelManager::save() on first boot (expensive config rewrite
  # + KWin reload) and emits a Qt "device not open" warning, which shows up as
  # a white screen and can crash the first-start wizard.
  systemd.tmpfiles.rules = [
    "d /home/${user}/.config 0755 ${user} users -"
    "d /home/${user}/.config/kdedefaults 0755 ${user} users -"
    "f /home/${user}/.config/kdedefaults/package 0644 ${user} users - org.kde.breeze.mobile"
  ];

  # Mark the Plasma Mobile first-start wizard as already completed. Otherwise
  # it autostarts on every fresh user, hits QML errors and its "finished" step
  # restarts the session (apps close then reopen just after boot).
  systemd.services.fp6-seed-plasma-mobile = {
    description = "Mark the Plasma Mobile initial-start wizard as completed";
    wantedBy = [ "multi-user.target" ];
    before = [ "greetd.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "fp6-seed-plasma-mobile" ''
        set -eu
        mkdir -p /home/${user}/.config
        printf '[InitialStart]\nwizardRun=true\n' > /home/${user}/.config/plasmamobilerc
        chown ${user}:users /home/${user}/.config/plasmamobilerc
      '';
    };
  };

  # Smartphone-style polkit policy: the local, active session user (wheel) can change time zone,
  # locale, hostname, Wi-Fi/mobile data, power and session settings from Plasma Mobile
  # (incl. the first-boot wizard) without an admin password prompt.
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (!subject.local || !subject.active || !subject.isInGroup("wheel")) {
        return polkit.Result.NOT_HANDLED;
      }
      var prefixes = [
        "org.freedesktop.timedate1.",
        "org.freedesktop.locale1.",
        "org.freedesktop.hostname1.",
        "org.freedesktop.NetworkManager.",
        "org.freedesktop.ModemManager1.",
        "org.freedesktop.login1.",
        "org.freedesktop.UPower.",
        "org.kde.powerdevil.",
        "org.kde.kcontrol.kcmclock."
      ];
      for (var i = 0; i < prefixes.length; i++) {
        if (action.id.indexOf(prefixes[i]) == 0) {
          return polkit.Result.YES;
        }
      }
      return polkit.Result.NOT_HANDLED;
    });
  '';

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
    kdePackages.discover
    flatpak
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
