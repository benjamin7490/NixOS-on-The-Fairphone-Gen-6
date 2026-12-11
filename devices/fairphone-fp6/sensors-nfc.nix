{ pkgs, ... }:
let
  rtc = "/sys/class/rtc/rtc0/since_epoch";
  rtcState = "/var/lib/rtc-offset/offset";
  ntpSynced = "/run/systemd/timesync/synchronized";

  rtcRestore = pkgs.writeShellScript "fp6-rtc-offset-restore" ''
    set -eu
    [ -r ${rtc} ] || exit 0
    [ -r ${rtcState} ] || exit 0
    read -r off saved < ${rtcState}
    now_rtc=$(cat ${rtc})
    [ "$now_rtc" -lt "$saved" ] && exit 0
    t=$((now_rtc + off))
    now=$(date +%s)
    [ "$t" -le "$now" ] && exit 0
    date -s "@$t" >/dev/null
  '';

  rtcSave = pkgs.writeShellScript "fp6-rtc-offset-save" ''
    set -eu
    [ -r ${rtc} ] || exit 0
    [ -e ${ntpSynced} ] || exit 0
    now_rtc=$(cat ${rtc})
    now=$(date +%s)
    mkdir -p "$(dirname ${rtcState})"
    echo "$((now - now_rtc)) $now_rtc" > ${rtcState}.tmp
    mv ${rtcState}.tmp ${rtcState}
  '';
in
{
  # Unprivileged user for Qualcomm ADSP FastRPC sensor daemons
  users.users.fastrpc = {
    isSystemUser = true;
    group = "fastrpc";
  };
  users.groups.fastrpc = {};

  services.udev.extraRules = ''
    SUBSYSTEM=="misc", KERNEL=="fastrpc-*", OWNER="fastrpc", GROUP="fastrpc", MODE="0600"
    SUBSYSTEM=="misc", KERNEL=="fastrpc-*", ENV{ACCEL_MOUNT_MATRIX}+="-1, 0, 0; 0, -1, 0; 0, 0, -1"
    SUBSYSTEM=="misc", KERNEL=="fastrpc-adsp*", ENV{IIO_SENSOR_PROXY_TYPE}+="ssc-accel ssc-proximity"
  '';

  # Assemble ADSP HexagonFS serving tree from FairBlobs + Android vendor sensor JSONs
  systemd.services.hexagonfs-tree = {
    description = "Assemble HexagonFS serving tree for Fairphone 6 ADSP Sensor Core";
    wantedBy = [ "multi-user.target" ];
    before = [ "hexagonrpcd-adsp-rootpd.service" "hexagonrpcd-adsp-sensorspd.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart =
        let
          firmware = "${pkgs.firmware-fairphone-fp6}/share/qcom/milos/Fairphone/fp6";
          vendorSensors = "${pkgs.sensors-vendor-fp6}/share/fp6-vendor-sensors";
        in
        pkgs.writeShellScript "fp6-hexagonfs-tree" ''
          set -euo pipefail
          T=/var/lib/hexagonfs-fp6
          stamp="${firmware} ${vendorSensors}"
          if [ "$(cat "$T/.stamp" 2>/dev/null || true)" = "$stamp" ]; then
            exit 0
          fi
          rm -f "$T/.stamp"
          mkdir -p "$T/vendor/etc/sensors" "$T/mnt/vendor/persist/sensors"
          cp -r "${firmware}/." "$T/"
          cp -r "${vendorSensors}/." "$T/vendor/etc/sensors/"
          sync
          echo "$stamp" > "$T/.stamp"
        '';
    };
  };

  # Isolated sensor registry & calibration store (/var/lib/fp6-persist), NEVER touching Android's persist partition
  systemd.tmpfiles.settings."10-fp6-persist" =
    let
      fastrpc = { user = "fastrpc"; group = "fastrpc"; };
    in
    {
      "/var/lib/fp6-persist".d = { mode = "0755"; user = "root"; group = "root"; };
      "/var/lib/fp6-persist/sensors" = {
        d = fastrpc // { mode = "0775"; };
        Z = fastrpc;
      };
      "/var/lib/fp6-persist/sensors/registry".d = fastrpc // { mode = "0775"; };
      "/var/lib/fp6-persist/data".d = { mode = "0700"; user = "root"; group = "root"; };
    };

  fileSystems."/var/lib/hexagonfs-fp6/mnt/vendor/persist/sensors" = {
    device = "/var/lib/fp6-persist/sensors";
    fsType = "none";
    options = [ "bind" ];
  };

  systemd.services.hexagonrpcd-adsp-rootpd = {
    description = "Hexagonrpcd ADSP RootPD (FastRPC bootstrap)";
    wantedBy = [ "multi-user.target" ];
    after = [ "hexagonfs-tree.service" "qrtr-ns.service" ];
    unitConfig.RequiresMountsFor = "/var/lib/hexagonfs-fp6";
    serviceConfig = {
      Type = "simple";
      User = "fastrpc";
      Group = "fastrpc";
      ExecStart = "${pkgs.hexagonrpcd}/bin/hexagonrpcd -f /dev/fastrpc-adsp -d adsp -R /var/lib/hexagonfs-fp6";
      Restart = "always";
      RestartSec = "5s";
    };
  };

  systemd.services.hexagonrpcd-adsp-sensorspd = {
    description = "Hexagonrpcd ADSP SensorPD (ICM-42630+, QMC6308, STK36C61, LPS22DF)";
    after = [ "hexagonrpcd-adsp-rootpd.service" "hexagonfs-tree.service" ];
    requires = [ "hexagonrpcd-adsp-rootpd.service" ];
    wantedBy = [ "multi-user.target" ];
    startLimitIntervalSec = 0;
    unitConfig.RequiresMountsFor = [
      "/var/lib/hexagonfs-fp6"
      "/var/lib/hexagonfs-fp6/mnt/vendor/persist/sensors"
    ];
    serviceConfig = {
      Type = "simple";
      User = "fastrpc";
      Group = "fastrpc";
      ExecStart = "${pkgs.hexagonrpcd}/bin/hexagonrpcd -f /dev/fastrpc-adsp -d adsp -s -R /var/lib/hexagonfs-fp6";
      Restart = "always";
      RestartSec = "5s";
    };
  };

  hardware.sensor.iio.enable = true;

  # Samsung S3NRN4V NFC controller (i2c1 @ 0x27, s3fwrn5_i2c driver) via neard
  services.neard = {
    enable = true;
    settings.General.DefaultPowered = true;
  };

  environment.systemPackages = [
    pkgs.libssc-fp6
    pkgs.iio-sensor-proxy
    pkgs.neard
  ];

  # Offline RTC wall-clock offset preservation (Qualcomm PMK8550 RTC is read-only in Linux)
  systemd.services.rtc-offset-restore = {
    description = "Restore wall clock from Qualcomm PMIC RTC + saved NTP offset";
    wantedBy = [ "sysinit.target" ];
    after = [ "local-fs.target" ];
    before = [ "sysinit.target" "time-set.target" "systemd-timesyncd.service" ];
    unitConfig.DefaultDependencies = false;
    path = [ pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = rtcRestore;
    };
  };

  systemd.services.rtc-offset-save = {
    description = "Save Qualcomm PMIC RTC NTP offset";
    path = [ pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = rtcSave;
    };
  };

  systemd.timers.rtc-offset-save = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "5min";
      OnUnitActiveSec = "30min";
    };
  };
}
