{ config, lib, pkgs, ... }:
let
  user = config.fairphone-fp6.primaryUser;

  # Wrap Plasma Discover to load only flatpak-backend and kns-backend (excluding fwupd-backend).
  # fwupd is disabled for anti-brick UFS protection (block-guard.nix) and in QEMU, so letting
  # Discover probe org.freedesktop.fwupd produces "Error: The name is not activatable".
  discoverNoFwupd = pkgs.runCommand "discover-no-fwupd" {} ''
    mkdir -p "$out/bin" "$out/share" "$out/lib"
    ln -s ${pkgs.kdePackages.discover}/share/* "$out/share/"
    for item in ${pkgs.kdePackages.discover}/lib/*; do
      name="$(basename "$item")"
      if [ "$name" != "qt-6" ]; then
        ln -s "$item" "$out/lib/$name"
      fi
    done
    if [ -d ${pkgs.kdePackages.discover}/lib/qt-6/plugins ]; then
      mkdir -p "$out/lib/qt-6/plugins"
      for pdir in ${pkgs.kdePackages.discover}/lib/qt-6/plugins/*; do
        pname="$(basename "$pdir")"
        mkdir -p "$out/lib/qt-6/plugins/$pname"
        for p in "$pdir"/*; do
          base="$(basename "$p")"
          case "$base" in
            *fwupd*|*Fwupd*) ;;
            *) ln -s "$p" "$out/lib/qt-6/plugins/$pname/$base" ;;
          esac
        done
      done
    fi
    if [ -d ${pkgs.kdePackages.discover}/libexec ]; then
      ln -s ${pkgs.kdePackages.discover}/libexec "$out/libexec"
    fi
    for b in ${pkgs.kdePackages.discover}/bin/*; do
      bname="$(basename "$b")"
      if [ "$bname" = "plasma-discover" ]; then
        printf '#!%s\nexec %s/bin/plasma-discover --backends flatpak-backend,kns-backend "$@"\n' \
          "${pkgs.runtimeShell}" "${pkgs.kdePackages.discover}" > "$out/bin/plasma-discover"
        chmod +x "$out/bin/plasma-discover"
      else
        ln -s "$b" "$out/bin/$bname"
      fi
    done
  '';

  # Qt VirtualKeyboard looks specifically for `fr_FR.{dic,aff}` (and `fr_CA.{dic,aff}`),
  # whereas nixpkgs' hunspellDicts.fr-any ships `fr-toutesvariantes.{dic,aff}`.
  hunspellDictFrAliases = pkgs.runCommand "hunspell-dict-fr-aliases" {} ''
    mkdir -p "$out/share/hunspell"
    for loc in fr_FR fr_CA fr_BE fr_CH; do
      ln -s ${pkgs.hunspellDicts.fr-any}/share/hunspell/fr-toutesvariantes.aff "$out/share/hunspell/$loc.aff"
      ln -s ${pkgs.hunspellDicts.fr-any}/share/hunspell/fr-toutesvariantes.dic "$out/share/hunspell/$loc.dic"
    done
  '';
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

  # Enable all UTF-8 locales so the user can pick French or any other language
  # during first boot and in Plasma Settings (Region & Language).
  i18n.supportedLocales = [ "all" ];

  # Plasma 6 + Plasma Mobile Wayland session
  services.desktopManager.plasma6 = {
    enable = true;
    enableQt5Integration = false;
  };
  environment.plasma6.excludePackages = [ pkgs.kdePackages.discover ];

  # Suppress fullscreen DrKonqi "Crash Handler" popups (e.g. upstream Plasma Mobile 6.7
  # QQuickWindow teardown when finishing the welcome wizard) while keeping systemd-coredump logs.
  systemd.services."drkonqi-coredump-processor@".enable = false;
  systemd.user.sockets."drkonqi-coredump-launcher".enable = false;
  systemd.user.services."drkonqi-coredump-pickup".enable = false;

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

  # On a brand-new home directory, hold back kded_plasma_mobile_start's built-in
  # English launch of plasma-mobile-initial-start so our touch-friendly Language &
  # Keyboard step runs first, then launches plasma-mobile-initial-start in the chosen language.
  systemd.services.fp6-prepare-firstboot = {
    description = "Prepare first-boot Language/Keyboard + Plasma Mobile setup wizard";
    wantedBy = [ "multi-user.target" ];
    before = [ "greetd.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "fp6-prepare-firstboot" ''
        set -eu
        cfg="/home/${user}/.config"
        mkdir -p "$cfg"
        if [ ! -e "$cfg/.fp6-firstboot-done" ] && [ ! -e "$cfg/plasmamobilerc" ]; then
          printf '[InitialStart]\nwizardRun=true\n' > "$cfg/plasmamobilerc"
          chown ${user}:users "$cfg/plasmamobilerc"
        fi
      '';
    };
  };

  # First-boot wizard: Language & Keyboard selector (Qt6 QML) -> plasma-mobile-initial-start
  systemd.user.services.fp6-firstboot-wizard =
    let
      localeQml = pkgs.writeText "fp6-firstboot-locale.qml" ''
        import QtQuick
        import QtQuick.Controls
        import QtQuick.Layouts
        import QtQuick.Window

        ApplicationWindow {
            id: win
            visible: true
            visibility: Window.Maximized
            title: "Configuration initiale / Initial Setup"
            color: "#1b1e20"

            property var languages: [
                { label: "Français (France)",     locale: "fr_FR.UTF-8", lang: "fr",    kbdIdx: 0 },
                { label: "Français (Canada)",     locale: "fr_CA.UTF-8", lang: "fr",    kbdIdx: 1 },
                { label: "Français (Belgique)",   locale: "fr_BE.UTF-8", lang: "fr",    kbdIdx: 2 },
                { label: "Français (Suisse)",     locale: "fr_CH.UTF-8", lang: "fr",    kbdIdx: 3 },
                { label: "English (US)",          locale: "en_US.UTF-8", lang: "en_US", kbdIdx: 4 },
                { label: "English (UK)",          locale: "en_GB.UTF-8", lang: "en_GB", kbdIdx: 5 },
                { label: "Deutsch",               locale: "de_DE.UTF-8", lang: "de",    kbdIdx: 6 },
                { label: "Español",               locale: "es_ES.UTF-8", lang: "es",    kbdIdx: 7 },
                { label: "Italiano",              locale: "it_IT.UTF-8", lang: "it",    kbdIdx: 8 },
                { label: "Nederlands",            locale: "nl_NL.UTF-8", lang: "nl",    kbdIdx: 9 },
                { label: "Português",             locale: "pt_PT.UTF-8", lang: "pt",    kbdIdx: 10 }
            ]

            property var keyboards: [
                { label: "Français (AZERTY)",           xkb: "fr", variant: "",   vkbd: "fr_FR" },
                { label: "Français Canada (QWERTY)",    xkb: "ca", variant: "",   vkbd: "fr_CA" },
                { label: "Belge (AZERTY)",              xkb: "be", variant: "",   vkbd: "fr_FR" },
                { label: "Suisse romand (QWERTZ)",      xkb: "ch", variant: "fr", vkbd: "fr_FR" },
                { label: "English US (QWERTY)",         xkb: "us", variant: "",   vkbd: "en_US" },
                { label: "English UK (QWERTY)",         xkb: "gb", variant: "",   vkbd: "en_GB" },
                { label: "Deutsch (QWERTZ)",            xkb: "de", variant: "",   vkbd: "de_DE" },
                { label: "Español (QWERTY)",            xkb: "es", variant: "",   vkbd: "es_ES" },
                { label: "Italiano (QWERTY)",           xkb: "it", variant: "",   vkbd: "it_IT" },
                { label: "Nederlands (QWERTY)",         xkb: "nl", variant: "",   vkbd: "nl_NL" },
                { label: "Português (QWERTY)",          xkb: "pt", variant: "",   vkbd: "pt_PT" }
            ]

            property int selectedLang: 0
            property int selectedKbd: 0

            ScrollView {
                anchors.fill: parent
                contentWidth: availableWidth

                ColumnLayout {
                    width: Math.min(parent.width - 48, 520)
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 20

                    Item { Layout.preferredHeight: 24 }

                    Label {
                        Layout.fillWidth: true
                        text: "Bienvenue / Welcome"
                        color: "#eff0f1"
                        font.pixelSize: 28
                        font.bold: true
                        horizontalAlignment: Text.AlignHCenter
                    }

                    Label {
                        Layout.fillWidth: true
                        text: "Choisissez votre langue et votre clavier avant de continuer.\nChoose your language and keyboard layout to continue."
                        color: "#bdc3c7"
                        font.pixelSize: 15
                        wrapMode: Text.Wrap
                        horizontalAlignment: Text.AlignHCenter
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        color: "#232629"
                        radius: 12
                        border.color: "#3daee9"
                        border.width: 1
                        implicitHeight: langCol.implicitHeight + 32

                        ColumnLayout {
                            id: langCol
                            anchors.fill: parent
                            anchors.margins: 16
                            spacing: 10

                            Label {
                                text: "Langue / Language"
                                color: "#eff0f1"
                                font.pixelSize: 16
                                font.bold: true
                            }

                            ComboBox {
                                id: langCombo
                                Layout.fillWidth: true
                                Layout.preferredHeight: 48
                                font.pixelSize: 16
                                model: win.languages.map(function(item) { return item.label; })
                                currentIndex: win.selectedLang
                                onActivated: function(idx) {
                                    win.selectedLang = idx;
                                    win.selectedKbd = win.languages[idx].kbdIdx;
                                    kbdCombo.currentIndex = win.selectedKbd;
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        color: "#232629"
                        radius: 12
                        border.color: "#3daee9"
                        border.width: 1
                        implicitHeight: kbdCol.implicitHeight + 32

                        ColumnLayout {
                            id: kbdCol
                            anchors.fill: parent
                            anchors.margins: 16
                            spacing: 10

                            Label {
                                text: "Clavier (physique & tactile) / Keyboard"
                                color: "#eff0f1"
                                font.pixelSize: 16
                                font.bold: true
                            }

                            ComboBox {
                                id: kbdCombo
                                Layout.fillWidth: true
                                Layout.preferredHeight: 48
                                font.pixelSize: 16
                                model: win.keyboards.map(function(item) { return item.label; })
                                currentIndex: win.selectedKbd
                                onActivated: function(idx) {
                                    win.selectedKbd = idx;
                                }
                            }
                        }
                    }

                    Button {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 54
                        text: "Continuer / Continue"
                        font.pixelSize: 17
                        font.bold: true
                        highlighted: true
                        onClicked: {
                            var l = win.languages[win.selectedLang];
                            var k = win.keyboards[win.selectedKbd];
                            console.error("FP6_SETUP=" + l.locale + "|" + l.lang + "|" + k.xkb + "|" + k.variant + "|" + k.vkbd);
                            Qt.quit();
                        }
                    }

                    Item { Layout.preferredHeight: 24 }
                }
            }
        }
      '';
    in
    {
      description = "Fairphone 6 first-boot Language, Keyboard & Plasma Mobile initial setup";
      after = [ "plasma-plasmashell.service" "plasma-kwin_wayland.service" ];
      wants = [ "plasma-plasmashell.service" ];
      wantedBy = [ "graphical-session.target" ];
      unitConfig.ConditionPathExists = "!/home/${user}/.config/.fp6-firstboot-done";
      path = [
        pkgs.coreutils
        pkgs.gnugrep
        pkgs.gnused
        pkgs.procps
        pkgs.systemd
        pkgs.dbus
        pkgs.kdePackages.kconfig
        pkgs.kdePackages.plasma-mobile
        pkgs.kdePackages.qtdeclarative
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = pkgs.writeShellScript "fp6-firstboot-wizard" ''
          set -eu
          cfg="$HOME/.config"
          mkdir -p "$cfg"

          # Wait briefly for Wayland & Plasma shell to be ready
          sleep 2

          # Step 1: Touch-friendly Language & Keyboard selection (pure Qt6 QML)
          # Unset JOURNAL_STREAM & force stderr logging so Qt6 does not divert
          # console.error() directly to the journald socket away from command substitution.
          out="$(
            unset JOURNAL_STREAM
            KDE_DEBUG=1 \
            QT_FORCE_STDERR_LOGGING=1 \
            QT_LOGGING_RULES="qml.debug=true;js.debug=true" \
            QT_QPA_PLATFORM=wayland \
            QT_QUICK_CONTROLS_STYLE=Fusion \
            QT_PLUGIN_PATH="${pkgs.kdePackages.qtbase}/lib/qt-6/plugins:${pkgs.kdePackages.qtwayland}/lib/qt-6/plugins" \
            QML_IMPORT_PATH="${pkgs.kdePackages.qtdeclarative}/lib/qt-6/qml" \
            ${pkgs.kdePackages.qtdeclarative}/bin/qml "${localeQml}" 2>&1 || true
          )"
          printf '[fp6-firstboot] qml output: %s\n' "$out" >&2

          sel="$(printf '%s\n' "$out" | sed -n 's/.*FP6_SETUP=//p' | tail -n 1 || true)"
          chosen_locale="en_US.UTF-8"
          chosen_lang="en_US"

          if [ -n "$sel" ]; then
            IFS='|' read -r chosen_locale chosen_lang xkb_layout xkb_variant vkbd_locale <<< "$sel"

            # Apply Plasma user locale
            printf '[Formats]\nLANG=%s\n\n[Translations]\nLANGUAGE=%s\n' \
              "$chosen_locale" "$chosen_lang" > "$cfg/plasma-localerc"

            # Apply system locale & XKB keymap via systemd-localed (allowed passwordlessly via polkit)
            localectl set-locale "LANG=$chosen_locale" 2>/dev/null || true
            if [ -n "$xkb_variant" ]; then
              localectl set-x11-keymap "$xkb_layout" pc105 "$xkb_variant" 2>/dev/null || true
            else
              localectl set-x11-keymap "$xkb_layout" pc105 2>/dev/null || true
            fi

            # Apply KWin 6 physical keyboard layout immediately.
            # KWin 6.7+ watches kxkbrc via KConfigWatcher (handleXkbConfigChanged),
            # so `--notify` is mandatory on kwriteconfig6 (the legacy /Layouts reloadConfig
            # signal is ignored by KWin 6.7). Write `LayoutList` last with `--notify` so
            # KWin sees Use=true + Model + VariantList already in place when it reconfigures.
            kwriteconfig6 --notify --file kxkbrc --group Layout --key Use --type bool true
            kwriteconfig6 --notify --file kxkbrc --group Layout --key Model pc105
            kwriteconfig6 --notify --file kxkbrc --group Layout --key ResetOldOptions --type bool true
            if [ -n "$xkb_variant" ]; then
              kwriteconfig6 --notify --file kxkbrc --group Layout --key VariantList "$xkb_variant"
            else
              kwriteconfig6 --notify --file kxkbrc --group Layout --key VariantList --delete 2>/dev/null || true
            fi
            kwriteconfig6 --notify --file kxkbrc --group Layout --key DisplayNames --delete 2>/dev/null || true
            kwriteconfig6 --notify --file kxkbrc --group Layout --key LayoutList "$xkb_layout"
            dbus-send --session --type=method_call --dest=org.kde.keyboard /Layouts org.kde.KeyboardLayouts.setLayout uint32:0 2>/dev/null || true

            # Apply Plasma Mobile virtual keyboard (plasma-keyboard) layout immediately:
            # set enabledLocales to the chosen layout only (with --notify for KConfigWatcher),
            # propagate LANG/LANGUAGE, and respawn plasma-keyboard so it adopts the new layout right away.
            systemctl --user set-environment "LANG=$chosen_locale" "LANGUAGE=$chosen_lang" 2>/dev/null || true
            dbus-update-activation-environment --systemd "LANG=$chosen_locale" "LANGUAGE=$chosen_lang" 2>/dev/null || true
            kwriteconfig6 --notify --file plasmakeyboardrc --group General --key enabledLocales "$vkbd_locale" 2>/dev/null || true
            kwriteconfig6 --notify --file kwinrc --group Wayland --key InputMethod /run/current-system/sw/share/applications/org.kde.plasma.keyboard.desktop 2>/dev/null || true
            pkill -f plasma-keyboard 2>/dev/null || true
          fi

          # Step 2: Launch Plasma Mobile's built-in initial-start wizard in the chosen language
          # KDE_DEBUG=1 suppresses DrKonqi's fullscreen Crash Handler on upstream Plasma Mobile 6.7
          # QQuickWindow teardown when the user clicks Finish.
          rm -f "$cfg/plasmamobilerc"
          KDE_DEBUG=1 LANG="$chosen_locale" LANGUAGE="$chosen_lang" LC_ALL="$chosen_locale" \
            ${pkgs.kdePackages.plasma-mobile}/bin/plasma-mobile-initial-start || true

          # Mark wizard completed so it does not repeat on subsequent boots
          if ! grep -q '^wizardRun=true' "$cfg/plasmamobilerc" 2>/dev/null; then
            printf '[InitialStart]\nwizardRun=true\n' > "$cfg/plasmamobilerc"
          fi
          touch "$cfg/.fp6-firstboot-done"

          # Reload plasmashell so the whole desktop immediately reflects the chosen language
          systemctl --user restart plasma-plasmashell.service 2>/dev/null || true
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
    discoverNoFwupd
    flatpak
    kdePackages.plasma-keyboard
    hunspell
    hunspellDicts.fr-any
    hunspellDictFrAliases
    hunspellDicts.en_US
    hunspellDicts.en_GB-ise
    hunspellDicts.de_DE
    hunspellDicts.es_ES
    hunspellDicts.it_IT
    kdePackages.qtdeclarative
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
