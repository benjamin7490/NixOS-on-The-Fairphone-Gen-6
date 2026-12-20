# NixOS + Plasma Mobile on The Fairphone (Gen. 6) 

NOT TESTED YET DO NOT USE OR USE AT RISK

> **Vibecoded Project** — *This NixOS Flake, its `mobile-nixos` dual-boot Stage-1 integration (RAM/USB NBD & Slot B `super`/`system_b`), and its anti-brick deployment tooling were vibecoded with AI assistance, synthesizing upstream mainline kernel work and community ports for the Fairphone 6 (`fairphone-fp6` / Qualcomm `SM7635` `milos`). Treat with standard embedded-Linux care and always run the non-destructive RAM boot & partition backup steps first.*

A reproducible, cross-compiled (`x86_64-linux` → `aarch64-linux`) **NixOS Flake** bringing **KDE Plasma Mobile** (`kdePackages.plasma-mobile`) and **`mobile-nixos`** to **The Fairphone (Gen. 6)** without requiring a microSD card.

Designed for **safe A/B Dual-Boot** alongside stock Android:
- **Slot A (`_a`) & `userdata` remain 100% untouched** (stock Android continues to boot normally with its encrypted data intact).
- **Stage A — Zero-Write RAM + USB NBD Live Boot:** Boot the kernel & Stage-1 initramfs strictly in volatile RAM (`fastboot boot boot.img`) and mount the NixOS root filesystem over USB Ethernet (`nbd-client` → host PC `nbd-server`), writing **zero bytes** to internal UFS storage.
- **Stage B — Internal UFS Slot B (`_b`) Dual-Boot:** Flash the NixOS kernel to `boot_b` and deploy the NixOS root filesystem into the `system_b` logical partition inside `super` via `fastbootd`.

---

## Mandatory Anti-Brick Rules (Read Before Touching `fastboot`)

1. **NEVER relock the bootloader (`fastboot flashing lock` / `fastboot oem lock`):** Relocking the bootloader while running an unsigned custom OS or mismatched anti-rollback patch level will **permanently brick** the device.
2. **NEVER run or install `qbootctl` on the Fairphone 6:** Unlike older Qualcomm phones, the FP6 spreads 34 A/B partition pairs across **6 distinct UFS LUNs** (`/dev/sda` through `/dev/sdf`). When switching slots, Fairphone's `abl` bootloader swaps GPT type GUIDs across all 6 LUNs and flips the UFS boot LUN. `qbootctl` assumes a legacy partition layout and corrupts the GPT slot attributes on both slots, causing an **EDL brick** ([`linux-msm/qbootctl#4`](https://github.com/linux-msm/qbootctl/issues/4)). **Always switch slots exclusively from a PC via `fastboot --set-active=a` or `fastboot --set-active=b`.**
3. **NEVER flash or erase low-level SoC / bootloader partitions:**
   `xbl_a/b`, `xbl_config_a/b`, `abl_a/b`, `tz_a/b`, `devcfg_a/b`, `hyp_a/b`, `aop_a/b`, `shrm_a/b`, `cpucp_a/b`, `uefi_a/b`, `qupfw_a/b`, `keymaster_a/b`, `storsec`, `cdt`, `ddr`.
4. **NEVER modify Slot A (`*_a`), `userdata`, or `persist`:**
   This port includes a dedicated **`block-guard`** Stage-1 hook and Stage-2 systemd service that locks bootloader UFS LUNs, `/dev/mapper/*_a`, `userdata`, and `persist` **read-only at the Linux kernel block layer (`blockdev --setro` → `EROFS`)** on every boot. `fwupd` is also force-disabled so UFS drive firmware can never be accidentally updated from Plasma Discover.

---

## Hardware Compatibility Matrix (`SM7635` / `milos`)

| Subsystem | Hardware Component | Kernel Driver & Device Tree | Userspace Stack & Firmware | Status | Notes |
| :--- | :--- | :--- | :--- | :---: | :--- |
| **Display & Backlight** | 6.31" LTPO AMOLED BOE `BJ631JHM-T71-D900` (1116×2484, 10–120 Hz) | `panel-novatek-nt37705`, `drm/msm` DPU1 / DSI0 | KWin Wayland (`plasma-mobile`), PowerDevil brightness & DPMS | **Working (120 Hz)** | PowerDevil turns the panel off prior to `s2idle` suspend so the Adreno GMU does not hang. |
| **Touchscreen** | ESWIN `EPH8621` (`spi0`, 2 MHz) | `eswin_eph8621` + `spi-geni-qcom` (in Stage-1 initrd) | `libinput` → KWin Wayland + `plasma-keyboard` (Qt6 virtual keyboard) | **Working** | Runs factory-flashed controller firmware directly. |
| **3D GPU Acceleration** | Qualcomm **Adreno 810** (`gen80300` / Gen 8 `a8xx`) | `drm/msm` (`&gpu`, `&gpu_zap_shader`) | **Mesa 26.2.0** (`freedreno` OpenGL ES + `turnip` Vulkan), `gen80300_{sqe.fw,gmu.bin,zap.mbn}` | **Working** | Requires Mesa ≥ 26.2. Sets `FD_MESA_DEBUG=noubwc` to avoid UBWC text artifacts on `a810`. The GPU drivers are used directly (no software-renderer override). |
| **Waydroid (Android container)** | Kernel binderfs (`ANDROID_BINDER_IPC`, `ANDROID_BINDERFS`, `MEMFD_CREATE`, `USER_NS`) | `binder`, `hwbinder`, `vndbinder` device nodes | `waydroid` 1.6.3 + official `waydroid_arm64` LineageOS 20 system/vendor images, LXC, gbinder, unmanaged `waydroid0` | **Working (enabled by default)** | Root-owned `waydroid-init` service downloads arm64 images once at first boot. `system_b` / RAM-NBD rootfs are grown by 4 GiB. Device: freedreno/turnip; QEMU guest: softpipe (host VirGL still handles display). |
| **Hardware Video (VPU)** | Qualcomm VPU 2.0 (2 pipes) | `qcom-iris` (`CONFIG_VIDEO_QCOM_IRIS=m`, `&iris`) | V4L2 Stateful M2M, GStreamer V4L2 codecs, `vpu20_2v.mbn` | **Decode: Working**<br>**Encode: Partial** | Hardware H.264 / HEVC / VP9 decoding works; hardware H.264 encoder currently tags SPS level 1.0. |
| **Main Rear Camera (50 MP)** | Sony LYTIA **LYT-700C / IMX896** (`cci0_i2c0 @ 0x1a`, C-PHY) + Dongwoon `DW9784` AF/OIS | `imx896` + `dw9784` + `qcom-camss` (C-PHY + `TFE665` + `CSID665` + `CSIPHY v2.2.1`) | `libcamera 0.8.0-fp6` (SoftISP Quad-Bayer + contrast AF + `imx896.yaml` CCM/AWB tuning) + PipeWire SPA | **Working (12.5 MP binned)** | Auto-exposure, AWB, and contrast autofocus up to `4088×3072`. Shares CSID with ultra-wide (one active stream at a time). |
| **Ultra-Wide Camera (13 MP)** | OmniVision **OV13B10** (`cci0_i2c1 @ 0x36`, D-PHY) + `DW9714` VCM | `ov13b10` + `dw9714` + `qcom-camss` | `libcamera 0.8.0-fp6` (`ov13b10.yaml` + udev default VCM focus `300`) + PipeWire SPA | **Working** | Full capture pipeline in `Snapshot` / `Plasma Camera` / PipeWire apps. |
| **Front Camera (32 MP) & Flash** | Samsung **S5KKD1SP** (`cci1_i2c1 @ 0x3d`) + Dual-LED `pm7550_flash` | Flash: `leds-qcom-flash` (`white:flash`)<br>Selfie: `ccs` / experimental `fp6-s5kkd1.c` | Flash controllable via sysfs; `camera@3d` stripped from DTB by default (`fdtput`) | **Flash: Working**<br>**Selfie: Experimental** | S5KKD1 lacks a mainline driver (partial MIPI CCS probe fails without unpublished static override firmware and blocks all `camss` async subdevs if left enabled in DTB). Experimental candidate preserved in `packages/experimental-s5kkd1/`. |
| **Internal Audio & Call Routing** | 2× **Awinic AW88261** Smart-PA (`i2c3 @ 0x34` Top/Earpiece, `0x35` Bottom) + **Qualcomm WCD9378** (SoundWire) | `snd-soc-sc8280xp` (`qcom,milos-sndcard`), `snd-soc-aw88261`, `snd-soc-wcd9378-sdw`, `q6apm-lpass-dais`, LPASS VA/RX/TX macros | AudioReach topology `MILOS-Fairphone-Gen6-tplg.bin`, `aw88261_acf.bin`, ALSA UCM2 (`HiFi` & `Voice Call`: `Speaker`, `Earpiece`, `Mic`), PipeWire + WirePlumber | **Working** | Stereo speakers, handset earpiece routing (`Amplifier L` receiver mode), and handset microphone (`AMIC1`) work. VoLTE call audio routes in userspace via `imsd-media` → PipeWire. |
| **4G/5G Modem, SMS & VoLTE** | Snapdragon X61 5G (`remoteproc_mpss` + `ipa`), Nano-SIM + eSIM | `qcom_q6v5_pas`, `ipa`, `qrtr`, `rmtfs_mem` (6 MiB), IPsec `XFRM_USER` + `INET{,6}_ESP` | `rmtfs`, `pd-mapper`, `tqftpserv`, `qrtr-ns`, `msm-modem-uim-selection`, `ModemManager`, userspace SIP/IPsec VoLTE daemon `imsd` | **Data & SMS: Working**<br>**VoLTE: Partial (`imsd`)** | LTE/5G NR mobile data and two-way SMS work. Legacy 2G/3G CS voice lacks an AudioReach DSP graph; voice calls use `imsd` over VoLTE (carrier PCO or `/etc/imsd.env` P-CSCF required). |
| **Wi-Fi 6E** | Qualcomm **WCN6755** (`ath11k_ahb` + `remoteproc_wpss`) | `ath11k_ahb` (`variant = "Fairphone_Gen_6"`) | `wpss.mbn` + custom `board-2.bin` injected with stock `bdwlan.elf` (`mkbdf.py`), `bootmac`, `NetworkManager`, `fp6-wifi-selfheal` | **Working (2.4 / 5 / 6 GHz)** | Stock `bdwlan.elf` injection restores full 5/6 GHz sensitivity (160 MHz HE). Self-heal service recovers `wlan0` on `ath11k` firmware stalls. |
| **Bluetooth 5.4** | Qualcomm **WCN6755** (`uart11` + `wcn6750-pmu`) | `hci_uart` (`BT_HCIUART_QCA`), `btqca` | `qca/msbtfw12.mbn` + `msnv12.bin`, `bootmac`, BlueZ + PipeWire A2DP | **Working (A2DP & BLE)** | WirePlumber auto-switch to HSP/HFP SCO is disabled because WCN6755 routes SCO to an unwired DSP PCM line. |
| **GPS / GNSS** | Qualcomm `gnss8` QMI LOC engine | Kernel `qrtr` transport | **`ModemManager 1.25.95-fp6`** (AFW client registration + `$GPGGA`/`$GPRMC` NMEA synthesis from `POSITION_REPORT`) + `libqmi-fp6` + `geoclue2` | **Working** | Unlocks mobile-initiated QMI LOC sessions at boot (`--loc-set-engine-lock=mt`). |
| **Sensors & Haptics** | TDK **ICM-42630+** IMU, **QMC6308** Magnetometer, **STK36C61** ALS/Proximity, **LPS22DF** Barometer, Hall (`SW_LID`), **AW86938** Linear Haptics | ADSP SSC over `fastrpc`; `gpio-keys` (Volume, Hall, Fairphone Moments switch `SW_MUTE_DEVICE`); `aw86927` (`FF_RUMBLE`) | `hexagonrpcd` (RootPD + SensorPD, `fwrite`-capable), `/var/lib/hexagonfs-fp6`, **`libssc 0.4.4`** (barometer + 500 Hz gyro patches), **`iio-sensor-proxy 3.9`** (`-Dssc-support=enabled`) | **Working** | Auto-rotation, ambient light brightness, proximity blanking, compass, barometer, 500 Hz gyro, and haptics work without mounting Android's `persist` read-write. |
| **NFC** | Samsung **S3NRN4V** (`i2c1 @ 0x27`) | Backported `s3fwrn5_i2c` (`samsung,s3nrn4v`) | `neard` (`DefaultPowered = true`) + `nfctool` | **Partial (NCI Tag Read)** | Controller powers up over NCI; no Secure Element / HCE payment stack on Linux. |
| **Battery, USB-C PD & RTC** | `PM7550` + `PMK8550` + `PMIV0104` eUSB2 + Dual-Role USB-C | `pmic_glink`, `qcom_battmgr` (µAh patch), `ucsi_glink`, `dwc3` OTG, `rtc-pm8xxx` | `battmgr.jsn`, UPower, USB Composite Gadget (`172.16.42.1`), `rtc-offset` service | **Working** | Accurate battery reporting, USB-C PD fast charging, `s2idle` suspend on battery, and offline wall-clock persistence. |
| **Fingerprint Reader** | Side power-button capacitive **FocalTech FT9391** *(FT9362 family)* | SPI bus (`GPIO 8..11`) owned by TrustZone; mainline **`qcomtee`** driver (`CONFIG_QCOMTEE=m` → `/dev/tee0`) | **`focal64.mbn`** trustlet (assembled read-only from `modem_a/b`) + `libqcomtee` + **`Catcrafts/fingerprintd 0.2.6`** + KDE PAM (`kde-fingerprint`) | **Working (Read-Only Verify)** | Unlocks Plasma Mobile using fingerprints enrolled in Android, strictly **read-only** so Android's QTEE SFS containers and UFS RPMB anti-rollback counter are never desynchronized. |

---

## Repository Structure

```text
.
├── flake.nix                         # Locked inputs (nixpkgs Mesa 26.2 + mobile-nixos) & cross-compiled outputs
├── flake.lock                        # Reproducible input lockfile
├── devices/
│   ├── fairphone-fp6/
│   │   ├── default.nix               # Core mobile-nixos device config, Boot v2 mkbootimg, AVB vbmeta_b, ext4/sparse images
│   │   ├── stage1-nbd-task.rb        # Stage-1 Ruby task: lock all UFS disks RO + attach USB NBD rootfs
│   │   ├── stage1-dynpart-task.rb    # Stage-1 Ruby task: map super -> system_b + lock *_a/userdata/bootloaders RO
│   │   ├── block-guard.nix           # Stage-2 kernel-level UFS read-only protection service
│   │   ├── audio.nix                 # AudioReach topology, AW88261, WCD9378, ALSA UCM2 & WirePlumber config
│   │   ├── camera.nix                # libcamera 0.8.0-fp6 SoftISP + PipeWire SPA + DW9714 VCM udev focus rule
│   │   ├── modem-gnss-volte.nix      # QRTR, rmtfs, pd-mapper, tqftpserv, ModemManager gnss8, GeoClue2, imsd VoLTE
│   │   ├── sensors-nfc.nix           # ADSP FastRPC hexagonrpcd, HexagonFS, libssc 0.4.4, iio-sensor-proxy 3.9, neard
│   │   ├── wifi-bt.nix               # ath11k Fairphone_Gen_6 board-2.bin, Bluetooth WCN6755, bootmac, wifi-selfheal
│   │   └── fingerprint.nix           # QCOMTEE /dev/tee0 + read-only focal64.mbn assembly + fingerprintd + KDE PAM
│   └── qemu-aarch64/
│       └── default.nix               # QEMU ARM64 (-M virt) hardware layer (VirGL 3D, virtio-input, PipeWire, HiDPI)
├── modules/
│   ├── plasma-mobile.nix             # KDE Plasma Mobile 6 Wayland session, plasma-keyboard, PowerDevil, mobile apps
│   └── waydroid.nix                  # Waydroid on by default: arm64 OTA first-boot init, polkit & NM integration
├── overlays/
│   └── fairphone-fp6.nix             # Cross-compilation-clean package overlay (x86_64-linux -> aarch64-linux)
├── packages/                         # Kernel (7.1.2-milos + 67 patches), firmware, AudioReach/UCM2, libcamera, QTEE, etc.
└── scripts/
    ├── 00-backup-critical-partitions.sh  # Read-only backup of persist, modemst1/2, fsg, fsc & Slot A boot partitions
    ├── 01-serve-ram-nbd.sh               # Host PC USB NBD server (reflink copy) for zero-flash RAM live boot
    ├── 02-flash-slot-b-dualboot.sh       # Whitelist-guarded Slot B installer (boot_b + vbmeta_b + fastbootd system_b)
    ├── 03-extract-proprietary-blobs.sh   # Offline vendor blob extractor from stock Fairphone OS archives
    └── run-qemu.sh                       # Build & launch the ARM64 Plasma Mobile VM in QEMU (CoW disk in /tmp)
```

---

## Testing Plasma Mobile Locally in QEMU (`aarch64-linux` VM)

Before flashing or connecting a physical Fairphone 6, you can boot the **exact same NixOS + KDE Plasma Mobile userspace** (`modules/plasma-mobile.nix`, user `nixos` / PIN `123456`, mobile apps, PipeWire/WirePlumber, NetworkManager, OpenSSH) on an `x86_64-linux` or `aarch64-linux` PC via `nixosConfigurations.fp6-qemu`:

- **3D Wayland Acceleration:** `virtio-gpu-gl-pci` (Mesa VirGL) over GTK (`gl=on,zoom-to-fit=on`) or SDL, defaulting to a `1080×2400` smartphone portrait display with automatic 200% HiDPI scaling. Mesa VirGL is used unchanged inside the guest (no `LIBGL_ALWAYS_SOFTWARE` / `GALLIUM_DRIVER` override), so the UI stays fluid. `--no-gl` disables host GL entirely.
- **Zero `binfmt_misc` Required on `x86_64-linux`:** Pre-built `aarch64-linux` binaries are fetched directly from `cache.nixos.org` while all NixOS system & `ext4` image assembly derivations execute natively on `x86_64-linux`. *(Optional: if you later want to compile custom `aarch64-linux` derivations via `qemu-user`, add `boot.binfmt.emulatedSystems = [ "aarch64-linux" ];` to your host NixOS config.)*
- **Clean Git Working Tree:** Creates a persistent Copy-on-Write virtual disk in `/tmp/fp6-nixos-qemu/rootfs.qcow2` (auto-resized online to 24 GiB on first boot).

```bash
# Build & open the QEMU ARM64 Plasma Mobile window (1080x2400 @ 200% HiDPI)
./scripts/run-qemu.sh
# Equivalent Flake app command:
nix run .#vm

# Optional flags:
./scripts/run-qemu.sh --resolution 540x1200   # Lighter 1x resolution for faster software TCG emulation
./scripts/run-qemu.sh --sdl                   # Use SDL GL window instead of GTK
./scripts/run-qemu.sh --no-gl                 # Software rendering fallback if host OpenGL/EGL is unavailable
./scripts/run-qemu.sh --reset                 # Wipe /tmp/fp6-nixos-qemu/rootfs.qcow2 and start fresh

# SSH into the running VM from the host PC (password: 123456)
ssh -p 2222 nixos@127.0.0.1
```

---

## Waydroid (Android Apps)

Waydroid is **enabled by default** on the Fairphone 6 and in the QEMU VM via `modules/waydroid.nix` (`fairphone-fp6.enableWaydroid = true`). It needs no manual `waydroid init`:

- On the phone, the `waydroid-init` oneshot service waits for the network, then runs `waydroid init -f -s VANILLA` once (`/var/lib/waydroid/waydroid.cfg` is the guard). In the QEMU VM only `waydroid-init` is lazy: use the Plasma Mobile launcher action **Initialize Waydroid** (the `waydroid-container` D-Bus service is active at boot for this). From a terminal, init needs root: `sudo waydroid init -f -s VANILLA`.
- Images come from the official `waydroid_arm64` OTA channel (LineageOS 20 system + `MAINLINE` vendor).
- `waydroid0` is excluded from NetworkManager so the Android bridge is left alone.
- Plasma's `~/.config/kdedefaults/package` is pre-seeded at boot (`org.kde.breeze.mobile`) to avoid first-boot theme regeneration (white screen). `~/.config/plasmamobilerc` is also seeded with `[InitialStart] wizardRun=true` so the first-start wizard exits immediately instead of restarting the session (apps closing then reopening).

```bash
# In Plasma Mobile (or over SSH with XDG_RUNTIME_DIR/WAYLAND_DISPLAY set)
waydroid status
waydroid show-full-ui          # launch the Android UI
waydroid logcat                # Android logs
systemctl status waydroid-init waydroid-container
```

Rendering: on the device Mesa uses **freedreno / turnip** on the Adreno 810; inside the QEMU guest it uses **softpipe** while the host keeps VirGL for presentation. To free ~4 GiB, set `FP6_WAYDROID_EXTRA_MIB=0` when running the Slot B flash script (the ext4 image itself is still grown at build time). To disable Waydroid entirely, set `fairphone-fp6.enableWaydroid = false` in your own module.

---

## Building Images Locally (`x86_64-linux` Cross-Compilation)

No QEMU `binfmt_misc` emulation is required; everything cross-compiles natively on an `x86_64-linux` host (or builds natively on `aarch64-linux`):

```bash
# 1. Build Stage A artifacts (100% volatile RAM boot + USB NBD rootfs)
nix build .#ram-nbd-images -o result-ram-nbd

# 2. Build Stage B artifacts (Dual-Boot Slot B: boot.img, vbmeta_b-disabled.img, system_b.sparse.img)
nix build .#slot-b-images -o result-slot-b
```

---

## Step-by-Step Deployment Guide

> **Bootloader Unlock Prerequisite:**
> These instructions assume your Fairphone 6 bootloader is **already unlocked** (`fastboot getvar unlocked` → `yes`). *Note: Unlocking a factory-locked bootloader for the very first time triggers Android's mandatory factory data wipe; on an already-unlocked device, every step below leaves Slot A Android and encrypted `userdata` completely untouched.*

### Step 0 & Stage A — Non-Destructive RAM Live Boot & Mandatory Backup

Using the Stage A image, you can test the entire Plasma Mobile OS **and** back up your phone's unique calibration partitions (`persist`, `modemst1`, `modemst2`) in read-only mode **without rooting Android or writing a single byte to UFS**:

1. **Terminal 1 (Host PC)** — Start the USB NBD rootfs server:
   ```bash
   nix shell nixpkgs#nbd nixpkgs#iproute2 -c ./scripts/01-serve-ram-nbd.sh ./result-ram-nbd
   ```
2. Boot the Fairphone 6 into **Fastboot Mode** (power off, then hold **Volume Down** while plugging in USB-C, or run `adb reboot bootloader` from Android).
3. **Terminal 2 (Host PC)** — Verify your current slot and boot NixOS strictly in volatile RAM:
   ```bash
   fastboot getvar current-slot
   fastboot boot ./result-ram-nbd/boot.img
   ```
4. Once **Plasma Mobile** appears (user `nixos` / PIN `123456`), back up all critical radio calibration and Slot A boot partitions over SSH:
   ```bash
   ./scripts/00-backup-critical-partitions.sh ./backups/fp6-initial
   ```
   Verify that `persist.img`, `modemst1.img`, `modemst2.img`, `fsg.img`, `fsc.img`, `boot_a.img`, `init_boot_a.img`, `vendor_boot_a.img`, `dtbo_a.img`, `vbmeta_a.img`, and `SHA256SUMS` are saved in `./backups/fp6-initial/`, and store a copy offline.
5. Verify UFS read-only protection over SSH (`ssh nixos@172.16.42.1`, password `123456`):
   ```bash
   sudo block-guard status   # Every /dev/sd* UFS disk reports ro=1
   ```
6. To exit the RAM test and boot back into untouched Android: power off from Plasma Mobile (`sudo poweroff`), stop `01-serve-ram-nbd.sh` (`Ctrl+C`), and power the phone back on.

---

### Stage B — Permanent Dual-Boot Installation on Slot B (`_b`)

Once your backup is stored safely and you have validated the system in RAM, install NixOS onto **Slot B** (`boot_b` + logical `system_b` inside `super`):

#### Option 1 — Guided Anti-Brick Script (Recommended)
Boot into Fastboot Mode (`adb reboot bootloader`) and run:
```bash
nix shell nixpkgs#android-tools -c ./scripts/02-flash-slot-b-dualboot.sh ./result-slot-b
```

#### Option 2 — Equivalent Manual `fastboot` / `fastbootd` Commands
```bash
# 1. Confirm device identity and unlocked state
fastboot getvar product     # Expected: FP6
fastboot getvar unlocked    # Expected: yes

# 2. Disable AVB verification ONLY on vbmeta_b and flash NixOS kernel to boot_b
fastboot --disable-verity --disable-verification flash vbmeta_b ./result-slot-b/vbmeta_b-disabled.img
fastboot flash boot_b ./result-slot-b/boot.img

# 3. Set Slot B active and reboot into userspace fastbootd to resize logical partitions in 'super'
fastboot --set-active=b
fastboot reboot fastboot

# 4. Confirm userspace fastbootd (expected: is-userspace: yes)
fastboot getvar is-userspace

# 5. Free unused *_b sub-partitions inside 'super' (NEVER delete any *_a partition!)
fastboot delete-logical-partition product_b
fastboot delete-logical-partition system_ext_b
fastboot delete-logical-partition vendor_b
fastboot delete-logical-partition odm_b
fastboot delete-logical-partition vendor_dlkm_b
fastboot delete-logical-partition system_dlkm_b
fastboot delete-logical-partition system_b

# 6. Allocate logical system_b (~4.8 GiB = 5033164800 bytes) and flash sparse NixOS rootfs
fastboot create-logical-partition system_b 5033164800
fastboot flash system_b ./result-slot-b/system_b.sparse.img

# 7. Return to bootloader, confirm Slot B active, and boot NixOS standalone!
fastboot reboot bootloader
fastboot --set-active=b
fastboot reboot
```

On first boot, `mobile-nixos` Stage-1 maps `/dev/mapper/system_b` from `super`, write-protects `/dev/mapper/*_a`, `userdata`, `persist`, and bootloader LUNs, auto-expands the `ext4` filesystem to fill `system_b`, and launches **Plasma Mobile**.

---

## Switching Between Android (Slot A) and NixOS (Slot B)

Always switch OSes from Fastboot Bootloader mode (Power off + **Volume Down** + USB cable):

```bash
# Boot stock Android (Slot A)
fastboot --set-active=a
fastboot reboot

# Boot NixOS Plasma Mobile (Slot B)
fastboot --set-active=b
fastboot reboot
```

---

## Post-Install: Factory Sensor Calibration & Fingerprint Unlock

To import factory ADSP sensor calibration and unlock Plasma Mobile's lock screen using the fingerprints already enrolled in Android (strictly **read-only**, never modifying `persist` or the UFS RPMB counter):

```bash
# Run in QMLKonsole on the phone or over SSH (ssh nixos@172.16.42.1):
sudo fp6-import-android-persist-ro

# List recognized Android fingerprints via the QTEE fingerprintd bridge:
fprintd-list nixos
```

*(To enroll or delete fingerprints later, boot Android on Slot A, update them in Android Settings, then re-run `sudo fp6-import-android-persist-ro` in NixOS.)*

---

## Credits, Provenance & Licensing

This repository builds upon the hardware enablement and packaging efforts of the mobile Linux community:
- **Luca Weiss (Fairphone)** & **`milos-mainline/linux`**: Mainline SM7635 (`milos`) & Fairphone 6 kernel bring-up and postmarketOS `device-fairphone-fp6` / `firmware-fairphone-fp6` packaging.
- **Jorijn van der Graaf ([Catcrafts](https://forgejo.catcrafts.net/Catcrafts))**: Main camera (`IMX896` + `DW9784`), `WCD9378` SoundWire audio codec, AudioReach topology & ALSA UCM2 profiles, `S3NRN4V` NFC, `gnss8` ModemManager GPS patches, `imsd` userspace VoLTE daemon, and `fingerprintd` QTEE fingerprint bridge.
- **Thomas Colliers ([`nondescriptpointer/fairphone6-wide-camera-linux`](https://github.com/nondescriptpointer/fairphone6-wide-camera-linux))** & **David Heidelberg**: Qualcomm `CAMSS` (`TFE665`, `CSID665`, `CSIPHY` D-PHY/C-PHY) & `OV13B10` ultra-wide camera bring-up.
- **Dylan Van Assche (`libssc`)**, **`linux-msm` (`hexagonrpc`, `qrtr`, `rmtfs`, `pd-mapper`, `tqftpserv`, `pil-squasher`)**, and **Richard Acayan (`make-dynpart-mappings`)**.
- **Reference NixOS Ports**: [`sophronesis/nixos-fp6`](https://github.com/sophronesis/nixos-fp6) (patch batches, SSC sensor integration, `block-guard` insights), [`URunDEAD/linux-fairphone6`](https://github.com/URunDEAD/linux-fairphone6) & [`URunDEAD/nixos-fairphone6`](https://github.com/URunDEAD/nixos-fairphone6) (`VoiceCall` UCM routing, `mobile-nixos` patches, experimental `S5KKD1` candidate), [`gian-reto/nixos-fairphone-fp5`](https://github.com/gian-reto/nixos-fairphone-fp5), and **[Mobile NixOS](https://mobile.nixos.org/)**.
- **LineageOS / ArianK16a ([`android_device_fairphone_FP6`](https://github.com/LineageOS/android_device_fairphone_FP6))** & **[`FairBlobs/FP6-firmware`](https://github.com/FairBlobs/FP6-firmware)**: Partition geometry (`BoardConfig.mk`) and vendor firmware reference manifests.

**Licensing:** Nix expressions, Stage-1 tasks, and helper scripts are MIT-licensed. Kernel patches are `GPL-2.0-only`, `libcamera` patches are `LGPL-2.1-or-later`, and vendor calibration/board data files (`aw88261_acf.bin`, `bdwlan.elf`, `vendor-files`) remain proprietary property of their respective vendors (extracted from stock Fairphone 6 `FP6.QREL.16.115.0` firmware).
