{
  description = "NixOS + Plasma Mobile port for the Fairphone 6 (SM7635 / milos) — Dual-Boot Slot B & RAM/USB NBD";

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
            {
              fairphone-fp6.bootMode = bootMode;
            }
          ] ++ extraModules;
        };
    in
    {
      overlays = {
        fairphone-fp6 = import ./overlays/fairphone-fp6.nix;
        default = self.overlays.fairphone-fp6;
      };

      nixosModules = {
        fairphone-fp6 = import ./devices/fairphone-fp6;
        plasma-mobile = import ./modules/plasma-mobile.nix;
        default = {
          imports = [
            self.nixosModules.fairphone-fp6
            self.nixosModules.plasma-mobile
          ];
        };
      };

      # NixOS system configurations (cross-compiled by default from x86_64-linux -> aarch64-linux)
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
        in
        {
          # Artefacts complets Étape A (boot.img RAM + rootfs-ram-nbd.img + SHA256SUMS)
          ram-nbd-images = sysRamNbd.config.mobile.outputs.android.android-fastboot-images;
          boot-img-ram-nbd = sysRamNbd.config.mobile.outputs.android.android-bootimg;

          # Artefacts complets Étape B (boot.img + vbmeta_b-disabled.img + system_b.{raw,sparse}.img + SHA256SUMS)
          slot-b-images = sysSlotB.config.mobile.outputs.android.android-fastboot-images;
          boot-img-slot-b = sysSlotB.config.mobile.outputs.android.android-bootimg;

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
    };
}
