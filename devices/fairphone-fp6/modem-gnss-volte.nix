{ config, lib, pkgs, ... }:
let
  isRamMode = config.fairphone-fp6.bootMode == "ram-nbd";
  imsd = pkgs.imsd-fp6;
in
{
  environment.systemPackages = [
    pkgs.libqmi-fp6
    pkgs.pd-mapper
    pkgs.qrtr
    pkgs.rmtfs
    pkgs.tqftpserv-fp6
    imsd
  ];

  services.dbus.packages = [ imsd ];

  # Use the gnss8-patched ModemManager (AFW unlock + NMEA synthesis)
  networking.modemmanager = {
    enable = true;
    package = pkgs.modemmanager-fp6;
  };

  systemd.services.ModemManager = {
    wantedBy = [ "multi-user.target" ];
    serviceConfig.ExecStart = lib.mkForce [
      ""
      "${config.networking.modemmanager.package}/sbin/ModemManager --test-quick-suspend-resume"
    ];
  };

  systemd.services.qrtr-ns = {
    description = "Qualcomm QRTR Nameserver (QMI service discovery for Modem & ADSP SSC)";
    wantedBy = [ "multi-user.target" ];
    before = [
      "rmtfs.service"
      "pd-mapper.service"
      "tqftpserv.service"
      "hexagonrpcd-adsp-rootpd.service"
      "iio-sensor-proxy.service"
    ];
    serviceConfig = {
      Type = "simple";
      ExecStart = "${pkgs.qrtr}/bin/qrtr-ns -f";
      Restart = "always";
      RestartSec = "2s";
    };
  };

  systemd.services.tqftpserv = {
    description = "Qualcomm TFTP server over QRTR";
    wantedBy = [ "multi-user.target" ];
    after = [ "qrtr-ns.service" ];
    serviceConfig = {
      ExecStart = "${pkgs.tqftpserv-fp6}/bin/tqftpserv";
      Restart = "always";
      RestartSec = "1";
    };
  };

  systemd.services.pd-mapper = {
    description = "Qualcomm Protection Domain Mapper";
    wantedBy = [ "multi-user.target" ];
    after = [ "qrtr-ns.service" ];
    serviceConfig = {
      ExecStart = "${pkgs.pd-mapper}/bin/pd-mapper";
      Restart = "always";
      RestartSec = "1";
    };
  };

  # In RAM+USB NBD test mode, use volatile RAM storage (-o /run/rmtfs-ram) so ZERO bytes
  # are ever written to internal UFS partitions. In Slot B mode, serve raw EFS partitions (-P).
  systemd.services.rmtfs = {
    description = "Qualcomm Remote Filesystem Service";
    wantedBy = [ "multi-user.target" ];
    after = [ "qrtr-ns.service" ];
    preStart = lib.optionalString isRamMode ''
      mkdir -p /run/rmtfs-ram
      dd if=/dev/zero of=/run/rmtfs-ram/modem_fs1 bs=1M count=4 status=none || true
      dd if=/dev/zero of=/run/rmtfs-ram/modem_fs2 bs=1M count=4 status=none || true
      dd if=/dev/zero of=/run/rmtfs-ram/modem_fsg bs=1M count=4 status=none || true
      dd if=/dev/zero of=/run/rmtfs-ram/modem_fsc bs=1K count=64 status=none || true
    '';
    serviceConfig = {
      ExecStart =
        if isRamMode
        then "${pkgs.rmtfs}/bin/rmtfs -r -s -o /run/rmtfs-ram"
        else "${pkgs.rmtfs}/bin/rmtfs -r -P -s";
      Restart = "always";
      RestartSec = "1";
      TimeoutStopSec = "10";
    };
  };

  # Boot modem remoteproc only AFTER rmtfs/pd-mapper/tqftpserv are ready
  systemd.services.modem-rproc-start = {
    description = "Boot the Fairphone 6 Qualcomm MPSS 5G modem remoteproc";
    after = [ "rmtfs.service" "pd-mapper.service" "tqftpserv.service" ];
    requires = [ "rmtfs.service" "pd-mapper.service" "tqftpserv.service" ];
    wantedBy = [ "multi-user.target" ];
    script = ''
      for d in /sys/class/remoteproc/remoteproc*; do
        [ -e "$d/name" ] || continue
        if [ "$(cat "$d/name" 2>/dev/null)" = "modem" ]; then
          state=$(cat "$d/state" 2>/dev/null || true)
          [ "$state" = "running" ] && exit 0
          if [ "$state" = "offline" ]; then
            echo "Starting modem remoteproc at $d"
            sh -c "echo start > '$d/state'" &
            for _ in $(seq 1 25); do
              [ "$(cat "$d/state" 2>/dev/null)" = "running" ] && exit 0
              sleep 1
            done
            echo "Modem did not reach running in 25s (state: $(cat "$d/state" 2>/dev/null))"
            exit 1
          fi
        fi
      done
      echo "No modem remoteproc found"
      exit 0
    '';
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      TimeoutStartSec = "45s";
    };
  };

  # SIM card UIM slot provisioning (with SIM_WAIT_TIME=30 from postmarketOS device-fairphone-fp6)
  systemd.services.msm-modem-uim-selection = {
    description = "Fairphone 6 Qualcomm SIM card UIM slot selection";
    before = [ "ModemManager.service" ];
    after = [ "modem-rproc-start.service" "rmtfs.service" "pd-mapper.service" "tqftpserv.service" ];
    requires = [ "modem-rproc-start.service" "rmtfs.service" "pd-mapper.service" "tqftpserv.service" ];
    wantedBy = [ "ModemManager.service" ];
    environment.SIM_WAIT_TIME = "30";
    path = [ pkgs.libqmi-fp6 pkgs.gawk pkgs.gnugrep pkgs.coreutils ];
    script = ''
      attempt=1
      sleep_time=2
      while [ "$attempt" -le 20 ]; do
        if qmicli --silent -pd qrtr://0 --uim-get-card-status >/dev/null 2>&1; then
          break
        fi
        sleep "$sleep_time"
        attempt=$((attempt + 1))
      done

      QMICLI_MODEM="qmicli --silent -pd qrtr://0"
      QMI_CARDS=$($QMICLI_MODEM --uim-get-card-status || true)
      [ -z "$QMI_CARDS" ] && exit 0

      if ! printf "%s" "$QMI_CARDS" | grep -Fq "Primary GW:   session doesn't exist"; then
        $QMICLI_MODEM --uim-change-provisioning-session='activate=no,session-type=primary-gw-provisioning' >/dev/null 2>&1 || true
      fi
      FIRST_PRESENT_SLOT=$(printf "%s" "$QMI_CARDS" | grep "Card state: 'present'" -m1 -B1 | head -n1 | cut -c7-7 || true)
      FIRST_PRESENT_AID=$(printf "%s" "$QMI_CARDS" | grep "usim (2)" -m1 -A3 | tail -n1 | awk '{print $1}' || true)
      if [ -n "$FIRST_PRESENT_SLOT" ] && [ -n "$FIRST_PRESENT_AID" ]; then
        $QMICLI_MODEM --uim-change-provisioning-session="slot=$FIRST_PRESENT_SLOT,activate=yes,session-type=primary-gw-provisioning,aid=$FIRST_PRESENT_AID" >/dev/null 2>&1 || true
      fi
    '';
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      Restart = "on-failure";
      RestartSec = "5";
      TimeoutStartSec = "90s";
    };
  };

  # GNSS / GPS unlock for SM7635 gnss8 QMI LOC engine + GeoClue2 integration
  systemd.services.fp6-gnss-unlock = {
    description = "Fairphone 6 GNSS QMI LOC mobile-initiated session unlock";
    after = [ "ModemManager.service" "modem-rproc-start.service" ];
    wants = [ "ModemManager.service" ];
    wantedBy = [ "multi-user.target" ];
    startLimitIntervalSec = 900;
    startLimitBurst = 20;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.libqmi-fp6}/bin/qmicli -d qrtr://0 --loc-set-engine-lock=mt";
      Restart = "on-failure";
      RestartSec = 30;
    };
  };

  services.geoclue2 = {
    enable = true;
    enableModemGPS = true;
    enable3G = false;
    enableCDMA = false;
    enableWifi = false;
    enableNmea = false;
  };

  # Userspace IMS / VoLTE daemon (imsd)
  systemd.tmpfiles.rules = [
    "L+ /usr/libexec/imsd-media - - - - ${imsd}/libexec/imsd/imsd-media"
  ];

  systemd.services.imsd = {
    description = "Fairphone 6 Userspace IMS/VoLTE daemon (SIP + IPsec XFRM + PipeWire audio)";
    after = [ "ModemManager.service" "network.target" ];
    wants = [ "ModemManager.service" ];
    wantedBy = [ "multi-user.target" ];
    path = [
      pkgs.iproute2
      pkgs.gnused
      pkgs.gnugrep
      pkgs.gawk
      pkgs.coreutils
      pkgs.nftables
      pkgs.systemd
      pkgs.pipewire
      pkgs.libqmi-fp6
      config.networking.modemmanager.package
    ];
    serviceConfig = {
      Type = "simple";
      ExecStartPre = [
        "${imsd}/libexec/imsd/ims-pdn-up.sh"
        "-${imsd}/libexec/imsd/imsd-handover.sh"
      ];
      TimeoutStartSec = 900;
      EnvironmentFile = [ "-/run/imsd.env" "-/etc/imsd.env" ];
      StateDirectory = "imsd";
      StateDirectoryMode = "0700";
      ExecStart = "${imsd}/bin/imsd";
      Restart = "on-failure";
      RestartSec = 120;
      KillMode = "mixed";
      TimeoutStopSec = 10;
    };
  };
}
