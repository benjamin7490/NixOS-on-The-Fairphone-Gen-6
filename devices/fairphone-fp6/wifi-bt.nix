{ config, lib, pkgs, ... }:
let
  isRamMode = config.fairphone-fp6.bootMode == "ram-nbd";
in
{
  # Ensure FP6-specific ath11k board-2.bin (variant=Fairphone_Gen_6) overrides generic linux-firmware
  hardware.firmware = [
    (lib.hiPrio pkgs.fp6-wifi-board)
  ];

  environment.systemPackages = [
    pkgs.bootmac
    pkgs.iw
    pkgs.ethtool
  ];

  # Deterministic MAC addresses derived from hardware serial for Wi-Fi (wlan0) and Bluetooth (hci0)
  systemd.services.bootmac-wifi = {
    description = "Configure deterministic Wi-Fi MAC address (wlan0)";
    after = [ "sys-subsystem-net-devices-wlan0.device" ];
    requires = [ "sys-subsystem-net-devices-wlan0.device" ];
    before = [ "network-pre.target" "NetworkManager.service" ];
    wantedBy = [ "network-pre.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      Environment = "WLAN_TIMEOUT=5";
      ExecStart = "${pkgs.bootmac}/bin/bootmac --wlan-if wlan0 --prefix 0200";
    };
  };

  systemd.services.bootmac-bluetooth = {
    description = "Configure deterministic Bluetooth MAC address (hci0)";
    after = [ "sys-subsystem-bluetooth-devices-hci0.device" ];
    requires = [ "sys-subsystem-bluetooth-devices-hci0.device" ];
    before = [ "bluetooth.service" ];
    wantedBy = [ "bluetooth.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      Environment = "BT_TIMEOUT=5";
      ExecStart = "${pkgs.bootmac}/bin/bootmac --bluetooth-if hci0 --prefix 0200";
    };
  };

  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };

  # ath11k WCN6755 latency & stability tuning (disable powersave & hardware TCP offload stalls)
  systemd.services.fp6-wifi-tuning = {
    description = "Fairphone 6 WCN6755 ath11k power-save & offload tuning";
    before = [ "NetworkManager.service" ];
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.iw pkgs.iproute2 pkgs.ethtool pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      iw reg set FR 2>/dev/null || true
      sleep 1
      ip link set wlan0 mtu 1400 2>/dev/null || true
      iw dev wlan0 set power_save off 2>/dev/null || true
      ethtool -K wlan0 tx off rx off gro off gso off tso off 2>/dev/null || true
    '';
  };

  # Self-heal watchdog for intermittent ath11k WCN6755 firmware stalls (never restarts NetworkManager)
  systemd.services.fp6-wifi-selfheal = {
    description = "Fairphone 6 Wi-Fi self-heal watchdog (bounces wlan0 on 4 gateway timeouts)";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.iproute2 pkgs.iputils pkgs.iw pkgs.gawk pkgs.coreutils ];
    serviceConfig = {
      Type = "simple";
      ExecStart = pkgs.writeShellScript "fp6-wifi-selfheal" ''
        fails=0
        while true; do
          gw=$(ip -4 route show default dev wlan0 2>/dev/null | awk '{print $3; exit}')
          if [ -z "$gw" ]; then
            fails=0
          elif ping -c1 -W3 -I wlan0 "$gw" >/dev/null 2>&1; then
            fails=0
          else
            fails=$((fails + 1))
            if [ "$fails" -ge 4 ]; then
              echo "wlan0 gateway unreachable x4 -> bouncing wlan0 interface"
              ip link set wlan0 down || true
              sleep 2
              ip link set wlan0 up || true
              sleep 6
              iw dev wlan0 set power_save off 2>/dev/null || true
              ip link set wlan0 mtu 1400 2>/dev/null || true
              fails=0
            fi
          fi
          sleep 15
        done
      '';
    };
  };

  # USB Composite Gadget (RNDIS Ethernet 172.16.42.1/24 + ACM Serial) for SSH & rescue
  # Note: In RAM+USB NBD mode, Stage-1 already configured the USB gadget and NBD rides over it,
  # so we must NEVER tear down or bounce usb0 in Stage-2!
  systemd.services.usb-gadget = lib.mkIf (!isRamMode) {
    description = "Fairphone 6 USB Composite Gadget (RNDIS 172.16.42.1 + ACM Serial)";
    after = [ "systemd-modules-load.service" ];
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.kmod pkgs.iproute2 pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      if [ -f /sys/kernel/config/usb_gadget/g1/UDC ] && [ -s /sys/kernel/config/usb_gadget/g1/UDC ]; then
        if ip link show usb0 >/dev/null 2>&1; then
          ip addr add 172.16.42.1/24 dev usb0 2>/dev/null || true
          ip link set usb0 up || true
        fi
        exit 0
      fi

      modprobe libcomposite 2>/dev/null || true
      UDC=$(ls /sys/class/udc/ 2>/dev/null | head -n1 || true)
      [ -z "$UDC" ] && exit 0

      mkdir -p /sys/kernel/config/usb_gadget/g1
      cd /sys/kernel/config/usb_gadget/g1
      echo 0x1d6b > idVendor
      echo 0x0104 > idProduct
      mkdir -p strings/0x409
      echo "Fairphone" > strings/0x409/manufacturer
      echo "NixOS-FP6" > strings/0x409/product
      sn=$(head -c 8 /etc/machine-id 2>/dev/null || echo "fp6nixos")
      echo "$sn" > strings/0x409/serialnumber
      mkdir -p configs/c.1/strings/0x409
      echo "Serial+RNDIS" > configs/c.1/strings/0x409/configuration
      echo 250 > configs/c.1/MaxPower

      mkdir -p functions/acm.usb0 functions/rndis.usb0
      ln -sf functions/acm.usb0 configs/c.1/ 2>/dev/null || true
      ln -sf functions/rndis.usb0 configs/c.1/ 2>/dev/null || true

      echo "$UDC" > UDC 2>/dev/null || true
      sleep 1
      if ip link show usb0 >/dev/null 2>&1; then
        ip addr add 172.16.42.1/24 dev usb0 2>/dev/null || true
        ip link set usb0 up || true
      fi
    '';
  };
}
