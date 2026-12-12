{
  description = "NixOS + Plasma Mobile port for the Fairphone 6 (SM7635 / milos) — Dual-Boot Slot B, RAM/USB NBD & QEMU ARM64 VM";

  inputs = {
    # Pinned NixOS unstable with Mesa 26.2.0 (Adreno 810 gen80300 Freedreno/Turnip) & Plasma Mobile 6.7+
    nixpkgs.url = "github:NixOS/nixpkgs/ec2d622de0773551768cf98f3fc50cbcc003b9c5";

    mobile-nixos = {
      url = "github:mobile-nixos/mobile-nixos/2c132754323fc1915e8d21dcfc0ef68ab084c6fb";
      flake = false;
    };
  };

  outputs = { self, nixpkgs, mobile-nixos }:
    let
      supportedBuildSystems = [ "x86_64-linux" "aarch64-linux" ];
      forAllBuildSystems = nixpkgs.lib.genAttrs supportedBuildSystems;

      # Apply zstd & FunctionFS module-name compatibility patches to mobile-nixos
      patchedMobileFor = buildSystem:
        let
          hostPkgs = import nixpkgs { system = buildSystem; };
        in
        hostPkgs.applyPatches {
          name = "mobile-nixos-fp6-patched";
          src = mobile-nixos;
          patches = [
            ./packages/mobile-nixos-patches/initrd-zstd.patch
            ./packages/mobile-nixos-patches/ffs-module.patch
          ];
        };

      mkFp6System = { buildSystem, bootMode, extraModules ? [] }:
        let
          mobileSrc = patchedMobileFor buildSystem;
        in
        nixpkgs.lib.nixosSystem {
          modules = [
            {
              nixpkgs.buildPlatform = buildSystem;
              nixpkgs.hostPlatform = "aarch64-linux";
              nixpkgs.config.allowUnfree = true;
            }
            (import "${mobileSrc}/lib/configuration.nix" { device = null; })
            ./devices/fairphone-fp6
            ./modules/plasma-mobile.nix
            ./modules/waydroid.nix
            {
              fairphone-fp6.bootMode = bootMode;
            }
          ] ++ extraModules;
        };

      # Hybrid package set for assembling an aarch64-linux QEMU NixOS system on x86_64-linux
      # WITHOUT requiring binfmt_misc on the host AND WITHOUT cross-compiling 670+ C++/QtWebEngine packages:
      # - All runtime target packages (Linux kernel, Mesa VirGL, Qt6, KDE Plasma Mobile, PipeWire, systemd)
      #   are fetched directly as native aarch64-linux binaries from cache.nixos.org.
      # - All local NixOS assembly derivations (/etc, units, udev rules, hwdb, security wrappers, initrd, ext4)
      #   execute natively on the x86_64-linux build host.
      mkQemuPkgs = buildSystem:
        let
          mkWithOverlays = extraOverlays:
            let
              armPkgs = import nixpkgs {
                system = "aarch64-linux";
                config.allowUnfree = true;
                overlays = extraOverlays;
              };
              crossPkgs = import nixpkgs {
                localSystem = buildSystem;
                crossSystem = "aarch64-linux";
                config.allowUnfree = true;
                overlays = extraOverlays;
              };
              writeTargetShellScript = name: text:
                crossPkgs.writeTextFile {
                  inherit name;
                  executable = true;
                  text = ''
                    #!${armPkgs.runtimeShell}
                    ${text}
                  '';
                  checkPhase = ''
                    ${crossPkgs.stdenv.shellDryRun} "$target"
                  '';
                };
              writeTargetShellScriptBin = name: text:
                crossPkgs.writeTextFile {
                  inherit name;
                  executable = true;
                  destination = "/bin/${name}";
                  text = ''
                    #!${armPkgs.runtimeShell}
                    ${text}
                  '';
                  checkPhase = ''
                    ${crossPkgs.stdenv.shellDryRun} "$target"
                  '';
                };
              hybrid =
                if buildSystem == "aarch64-linux" then
                  armPkgs
                else
                  armPkgs // {
                    appendOverlays = moreOverlays:
                      if moreOverlays == [] then hybrid else mkWithOverlays (extraOverlays ++ moreOverlays);

                    inherit (crossPkgs)
                      buildPackages
                      pkgsBuildHost
                      pkgsBuildBuild
                      pkgsBuildTarget
                      pkgsStatic
                      stdenvNoCC
                      runCommand
                      runCommandLocal
                      runCommandCC
                      runCommandWith
                      replaceVars
                      replaceVarsWith
                      substitute
                      substituteAll
                      substituteAllFiles
                      linkFarm
                      linkFarmFromDrvs
                      emptyDirectory
                      writeTextFile
                      writeText
                      writeTextDir
                      writeScript
                      writeScriptBin
                      concatTextFile
                      concatText
                      concatScript
                      formats
                      makeDBusConf
                      symlinkJoin
                      buildEnv
                      closureInfo
                      srcOnly
                      aggregateModules
                      compressFirmwareXz
                      compressFirmwareZstd
                      makeInitrd
                      makeModulesClosure
                      libcap-text-verifier
                      installShellFiles
                      ;

                    stdenv = crossPkgs.stdenv // {
                      hostPlatform = crossPkgs.stdenv.hostPlatform // {
                        emulatorAvailable = _: false;
                      };
                      cc = crossPkgs.stdenv.cc // {
                        libc = armPkgs.glibc;
                      };
                    };

                    # Build target-arch perl environments (used by setup-etc.pl & update-users-groups.pl
                    # shebangs) on the x86_64 host while linking cached aarch64 perl & perl modules.
                    perl = armPkgs.perl // {
                      withPackages = f:
                        crossPkgs.callPackage "${nixpkgs}/pkgs/development/interpreters/perl/wrapper.nix" {
                          perl = armPkgs.perl;
                          requiredPerlModules = armPkgs.perlPackages.requiredPerlModules;
                          extraLibs = f armPkgs.perlPackages;
                        };
                    };

                    # Ensure spliced nativeBuildInputs (e.g. stub-ld.nix's unixtools.xxd) resolve to x86_64 host tools
                    unixtools = armPkgs.unixtools // {
                      inherit (crossPkgs.unixtools) xxd;
                    };

                    writeShellScript = writeTargetShellScript;
                    writeShellScriptBin = writeTargetShellScriptBin;
                    writeShellApplication =
                      { name
                      , text
                      , runtimeInputs ? []
                      , runtimeEnv ? null
                      , meta ? {}
                      , passthru ? {}
                      , checkPhase ? null
                      , excludeShellChecks ? []
                      , extraShellCheckFlags ? []
                      , bashOptions ? [ "errexit" "nounset" "pipefail" ]
                      , derivationArgs ? {}
                      }:
                      crossPkgs.writeTextFile {
                        inherit name meta passthru derivationArgs;
                        executable = true;
                        destination = "/bin/${name}";
                        allowSubstitutes = true;
                        preferLocalBuild = false;
                        text = ''
                          #!${armPkgs.runtimeShell}
                          ${nixpkgs.lib.concatMapStringsSep "\n" (opt: "set -o ${opt}") bashOptions}
                          ${nixpkgs.lib.optionalString (runtimeEnv != null) (
                            nixpkgs.lib.concatStringsSep "\n" (
                              nixpkgs.lib.mapAttrsToList (k: v: "export ${k}=${nixpkgs.lib.escapeShellArg (toString v)}") runtimeEnv
                            )
                          )}
                          ${nixpkgs.lib.optionalString (runtimeInputs != []) ''
                            export PATH="${nixpkgs.lib.makeBinPath runtimeInputs}:$PATH"
                          ''}
                          ${text}
                        '';
                        checkPhase =
                          if checkPhase == null then ''
                            runHook preCheck
                            ${crossPkgs.stdenv.shellDryRun} "$target"
                            runHook postCheck
                          ''
                          else checkPhase;
                      };
                  };
            in
            hybrid;
        in
        mkWithOverlays [];

      mkFp6QemuSystem = { buildSystem, extraModules ? [] }:
        nixpkgs.lib.nixosSystem {
          pkgs = mkQemuPkgs buildSystem;
          modules = [
            ./devices/qemu-aarch64
            ./modules/plasma-mobile.nix
            ./modules/waydroid.nix
          ] ++ extraModules;
        };

      mkFp6QemuArtifacts = buildSystem:
        let
          hostPkgs = import nixpkgs {
            system = buildSystem;
            config.allowUnfree = true;
          };
          qemuSys = mkFp6QemuSystem { inherit buildSystem; };
          toplevel = qemuSys.config.system.build.toplevel;
          kernelImg = "${qemuSys.config.boot.kernelPackages.kernel}/Image";
          initrdImg = "${qemuSys.config.system.build.initialRamdisk}/${qemuSys.config.system.boot.loader.initrdFile}";
          kernelCmdline = "${nixpkgs.lib.concatStringsSep " " qemuSys.config.boot.kernelParams} init=${toplevel}/init console=ttyAMA0,115200";

          rootfsRaw = hostPkgs.callPackage "${nixpkgs}/nixos/lib/make-ext4-fs.nix" {
            storePaths = [ toplevel ];
            compressImage = false;
            volumeLabel = "NIXOS_ROOT";
            populateImageCommands = ''
              mkdir -p ./files/nix/var/nix/profiles
              ln -s ${toplevel} ./files/nix/var/nix/profiles/system-1-link
              ln -s system-1-link ./files/nix/var/nix/profiles/system
              ln -s /nix/var/nix/profiles/system/init ./files/init
            '';
          };

          vmLauncher = hostPkgs.writeShellApplication {
            name = "run-fp6-qemu";
            runtimeInputs = [
              hostPkgs.qemu
              hostPkgs.coreutils
              hostPkgs.gnugrep
              hostPkgs.procps
            ];
            text = ''
              STATE_DIR="''${FP6_QEMU_STATE_DIR:-/tmp/fp6-nixos-qemu}"
              WIDTH="''${FP6_QEMU_WIDTH:-1080}"
              HEIGHT="''${FP6_QEMU_HEIGHT:-2400}"
              MEM="''${FP6_QEMU_MEM:-4096}"
              SSH_PORT="''${FP6_QEMU_SSH_PORT:-2222}"
              DISK_SIZE="''${FP6_QEMU_DISK_SIZE:-24G}"
              DISPLAY_BACKEND="''${FP6_QEMU_DISPLAY:-gtk}"
              ENABLE_GL="''${FP6_QEMU_GL:-1}"
              RESET_DISK=0
              HEADLESS=0
              EXTRA_QEMU_ARGS=()

              if [ -n "''${FP6_QEMU_SMP:-}" ]; then
                SMP="''${FP6_QEMU_SMP}"
              else
                HOST_CORES="$(nproc 2>/dev/null || echo 4)"
                SMP=$(( HOST_CORES / 2 ))
                [ "$SMP" -lt 4 ] && SMP=4
                [ "$SMP" -gt 8 ] && SMP=8
              fi

              usage() {
                cat <<EOF
              Usage: run-fp6-qemu [OPTIONS] [-- EXTRA_QEMU_ARGS...]

              Launch the Fairphone 6 NixOS + KDE Plasma Mobile ARM64 (aarch64) QEMU virtual machine.

              Options:
                --resolution WxH   Virtual smartphone screen size (default: ''${WIDTH}x''${HEIGHT}, e.g. 540x1200 or 1080x2400)
                --mem MB           Guest RAM in MiB (default: ''${MEM})
                --smp N            Virtual CPU cores (default: ''${SMP})
                --ssh-port PORT    Host TCP port forwarded to guest SSH :22 (default: ''${SSH_PORT})
                --sdl              Use SDL window backend instead of GTK
                --no-gl            Disable VirGL 3D acceleration (fallback to software rendering)
                --headless         Run without a GUI window (serial console on stdio)
                --reset            Wipe and recreate the temporary persistent disk in ''${STATE_DIR}
                -h, --help         Show this help message
              EOF
              }

              while [ $# -gt 0 ]; do
                case "$1" in
                  --resolution)
                    WIDTH="''${2%x*}"
                    HEIGHT="''${2#*x}"
                    shift 2
                    ;;
                  --mem)
                    MEM="$2"
                    shift 2
                    ;;
                  --smp)
                    SMP="$2"
                    shift 2
                    ;;
                  --ssh-port)
                    SSH_PORT="$2"
                    shift 2
                    ;;
                  --sdl)
                    DISPLAY_BACKEND="sdl"
                    shift
                    ;;
                  --no-gl)
                    ENABLE_GL="0"
                    shift
                    ;;
                  --headless)
                    HEADLESS=1
                    shift
                    ;;
                  --reset)
                    RESET_DISK=1
                    shift
                    ;;
                  -h|--help)
                    usage
                    exit 0
                    ;;
                  --)
                    shift
                    EXTRA_QEMU_ARGS+=("$@")
                    break
                    ;;
                  *)
                    EXTRA_QEMU_ARGS+=("$1")
                    shift
                    ;;
                esac
              done

              mkdir -p "$STATE_DIR"
              QCOW2_DISK="$STATE_DIR/rootfs.qcow2"
              STAMP_FILE="$STATE_DIR/backing-rootfs.stamp"
              BACKING_IMG="${rootfsRaw}"

              if [ "$RESET_DISK" -eq 1 ] || [ ! -f "$QCOW2_DISK" ] || [ "$(cat "$STAMP_FILE" 2>/dev/null || true)" != "$BACKING_IMG" ]; then
                echo "[fp6-qemu] Creating persistent Copy-on-Write disk in $QCOW2_DISK ($DISK_SIZE)..."
                rm -f "$QCOW2_DISK"
                qemu-img create -f qcow2 -F raw -b "$BACKING_IMG" "$QCOW2_DISK" "$DISK_SIZE" >/dev/null
                printf '%s\n' "$BACKING_IMG" > "$STAMP_FILE"
              else
                echo "[fp6-qemu] Reusing persistent disk $QCOW2_DISK (pass --reset to wipe)."
              fi

              ACCEL_ARGS=(-accel "tcg,thread=multi,tb-size=1024" -cpu "max,pauth=off")
              if [ "$(uname -m)" = "aarch64" ] && [ -w /dev/kvm ]; then
                ACCEL_ARGS=(-accel kvm -cpu host)
              fi

              # Bundle the Flake's ABI-matched host Mesa (same glibc as hostPkgs.qemu) first so VirGL +
              # Wayland/X11 EGL + DMABUF always load cleanly even when the host OS /run/opengl-driver uses
              # a newer glibc, while keeping /run/opengl-driver as fallback for proprietary NVIDIA drivers.
              HOST_MESA="${hostPkgs.mesa}"
              EGL_DIRS="$HOST_MESA/share/glvnd/egl_vendor.d"
              if [ -d /run/opengl-driver/share/glvnd/egl_vendor.d ]; then
                EGL_DIRS="$EGL_DIRS:/run/opengl-driver/share/glvnd/egl_vendor.d"
              fi
              export __EGL_VENDOR_LIBRARY_DIRS="''${__EGL_VENDOR_LIBRARY_DIRS:-$EGL_DIRS}"
              export LIBGL_DRIVERS_PATH="''${LIBGL_DRIVERS_PATH:-$HOST_MESA/lib/dri}"
              export GBM_BACKENDS_PATH="''${GBM_BACKENDS_PATH:-$HOST_MESA/lib/gbm}"
              export LD_LIBRARY_PATH="$HOST_MESA/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

              DISPLAY_ARGS=()
              if [ "$HEADLESS" -eq 1 ]; then
                DISPLAY_ARGS=(
                  -device "virtio-gpu-pci,xres=$WIDTH,yres=$HEIGHT"
                  -display none
                  -serial mon:stdio
                )
              elif [ "$ENABLE_GL" = "1" ]; then
                if [ "$DISPLAY_BACKEND" = "sdl" ]; then
                  DISPLAY_ARGS=(
                    -device "virtio-gpu-gl-pci,xres=$WIDTH,yres=$HEIGHT"
                    -display "sdl,gl=on"
                    -serial stdio
                  )
                else
                  DISPLAY_ARGS=(
                    -device "virtio-gpu-gl-pci,xres=$WIDTH,yres=$HEIGHT"
                    -display "gtk,gl=on,zoom-to-fit=on"
                    -serial stdio
                  )
                fi
              else
                if [ "$DISPLAY_BACKEND" = "sdl" ]; then
                  DISPLAY_ARGS=(
                    -device "virtio-gpu-pci,xres=$WIDTH,yres=$HEIGHT"
                    -display "sdl,gl=off"
                    -serial stdio
                  )
                else
                  DISPLAY_ARGS=(
                    -device "virtio-gpu-pci,xres=$WIDTH,yres=$HEIGHT"
                    -display "gtk,gl=off,zoom-to-fit=on"
                    -serial stdio
                  )
                fi
              fi

              AUDIO_ARGS=(-audiodev "none,id=snd0")
              if [ "$HEADLESS" -eq 0 ] && [ -n "''${XDG_RUNTIME_DIR:-}" ]; then
                if [ -S "''${XDG_RUNTIME_DIR}/pipewire-0" ]; then
                  AUDIO_ARGS=(-audiodev "pipewire,id=snd0")
                elif [ -S "''${XDG_RUNTIME_DIR}/pulse/native" ]; then
                  AUDIO_ARGS=(-audiodev "pa,id=snd0")
                fi
              fi

              echo "[fp6-qemu] Launching NixOS + Plasma Mobile (aarch64)..."
              echo "  Display : ''${WIDTH}x''${HEIGHT} (backend=$DISPLAY_BACKEND, virgl=$ENABLE_GL)"
              echo "  Login   : user 'nixos' / PIN '123456' (autologin enabled)"
              echo "  SSH     : ssh -p $SSH_PORT nixos@127.0.0.1 (password: 123456)"
              echo "  Disk    : $QCOW2_DISK"

              exec qemu-system-aarch64 \
                -name "Fairphone 6 — NixOS Plasma Mobile (aarch64)" \
                -M virt \
                "''${ACCEL_ARGS[@]}" \
                -smp "$SMP" \
                -m "$MEM" \
                -kernel "${kernelImg}" \
                -initrd "${initrdImg}" \
                -append "${kernelCmdline}" \
                -drive "file=$QCOW2_DISK,if=none,format=qcow2,id=hd0,cache=writeback" \
                -device "virtio-blk-pci,drive=hd0" \
                -netdev "user,id=net0,hostfwd=tcp:127.0.0.1:''${SSH_PORT}-:22" \
                -device "virtio-net-pci,netdev=net0" \
                -device virtio-tablet-pci \
                -device virtio-keyboard-pci \
                "''${AUDIO_ARGS[@]}" \
                -device ich9-intel-hda \
                -device "hda-duplex,audiodev=snd0" \
                -device virtio-rng-pci \
                "''${DISPLAY_ARGS[@]}" \
                "''${EXTRA_QEMU_ARGS[@]}"
            '';
          };

          vmBundle = hostPkgs.runCommand "fp6-nixos-plasma-mobile-qemu-vm" {} ''
            mkdir -p "$out/bin"
            ln -s "${vmLauncher}/bin/run-fp6-qemu" "$out/bin/run-fp6-qemu"
            ln -s "${kernelImg}" "$out/Image"
            ln -s "${initrdImg}" "$out/initrd"
            ln -s "${rootfsRaw}" "$out/rootfs.raw.img"
            ln -s "${toplevel}" "$out/toplevel"
            printf '%s\n' "${kernelCmdline}" > "$out/cmdline"
          '';
        in
        {
          inherit qemuSys rootfsRaw vmBundle;
        };
    in
    {
      overlays = {
        fairphone-fp6 = import ./overlays/fairphone-fp6.nix;
        default = self.overlays.fairphone-fp6;
      };

      nixosModules = {
        fairphone-fp6 = import ./devices/fairphone-fp6;
        qemu-aarch64 = import ./devices/qemu-aarch64;
        plasma-mobile = import ./modules/plasma-mobile.nix;
        waydroid = import ./modules/waydroid.nix;
        default = {
          imports = [
            self.nixosModules.fairphone-fp6
            self.nixosModules.plasma-mobile
            self.nixosModules.waydroid
          ];
        };
      };

      # NixOS system configurations (cross-compiled / cross-assembled by default from x86_64-linux -> aarch64-linux)
      nixosConfigurations = {
        # Étape A : Test volatil en RAM + montage racine via USB NBD (zéro écriture UFS)
        fairphone-fp6-ram-nbd = mkFp6System {
          buildSystem = "x86_64-linux";
          bootMode = "ram-nbd";
        };

        # Étape B : Installation Dual-Boot permanente sur Slot B (boot_b + super/system_b)
        fairphone-fp6-slot-b = mkFp6System {
          buildSystem = "x86_64-linux";
          bootMode = "slot-b";
        };

        # Configuration native aarch64-linux (pour nixos-rebuild directement sur le téléphone)
        fairphone-fp6-on-device = mkFp6System {
          buildSystem = "aarch64-linux";
          bootMode = "slot-b";
        };

        # Machine virtuelle QEMU ARM64 (aarch64-linux) partageant exactement le même espace utilisateur Plasma Mobile
        fp6-qemu = mkFp6QemuSystem {
          buildSystem = "x86_64-linux";
        };
      };

      packages = forAllBuildSystems (buildSystem:
        let
          sysRamNbd = mkFp6System {
            inherit buildSystem;
            bootMode = "ram-nbd";
          };
          sysSlotB = mkFp6System {
            inherit buildSystem;
            bootMode = "slot-b";
          };
          crossPkgs = sysSlotB.pkgs;
          qemuArtifacts = mkFp6QemuArtifacts buildSystem;
        in
        {
          # Artefacts complets Étape A (boot.img RAM + rootfs-ram-nbd.img + SHA256SUMS)
          ram-nbd-images = sysRamNbd.config.mobile.outputs.android.android-fastboot-images;
          boot-img-ram-nbd = sysRamNbd.config.mobile.outputs.android.android-bootimg;

          # Artefacts complets Étape B (boot.img + vbmeta_b-disabled.img + system_b.{raw,sparse}.img + SHA256SUMS)
          slot-b-images = sysSlotB.config.mobile.outputs.android.android-fastboot-images;
          boot-img-slot-b = sysSlotB.config.mobile.outputs.android.android-bootimg;

          # Machine virtuelle QEMU ARM64 (NixOS + Plasma Mobile, VirGL 3D, disque CoW dans /tmp)
          vm = qemuArtifacts.vmBundle;
          vm-rootfs = qemuArtifacts.rootfsRaw;

          # Paquets individuels exposés pour inspection et tests rapides de compilation
          kernel = crossPkgs.kernel-fairphone-fp6;
          firmware = crossPkgs.firmware-fairphone-fp6;
          wifi-board = crossPkgs.fp6-wifi-board;
          audio = crossPkgs.fp6-audio;
          libcamera = crossPkgs.libcamera-fp6;
          fingerprintd = crossPkgs.fingerprintd;
          make-dynpart-mappings = crossPkgs.make-dynpart-mappings;

          default = sysSlotB.config.mobile.outputs.android.android-fastboot-images;
        }
      );

      apps = forAllBuildSystems (buildSystem: {
        vm = {
          type = "app";
          program = "${self.packages.${buildSystem}.vm}/bin/run-fp6-qemu";
        };
      });
    };
}
