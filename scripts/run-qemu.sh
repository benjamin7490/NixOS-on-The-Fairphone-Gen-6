#!/usr/bin/env bash
# ==============================================================================
# Fairphone 6 — Test Local QEMU ARM64 (NixOS + KDE Plasma Mobile)
# ==============================================================================
# Ce script compile (si nécessaire) la cible VM ARM64 (`nixosConfigurations.fp6-qemu`
# / `.#vm`) et lance `qemu-system-aarch64` sur votre PC (`x86_64-linux` ou `aarch64-linux`) :
#   - Accélération 3D Wayland VirGL (`-device virtio-gpu-gl-pci -display gtk,gl=on`)
#   - Résolution smartphone portrait par défaut (`1080x2400`, fenêtre redimensionnable)
#   - Écran tactile/pointeur (`virtio-tablet-pci`), clavier, réseau + SSH (`127.0.0.1:2222`) et audio PipeWire
#   - Disque virtuel persistant Copy-on-Write dans `/tmp/fp6-nixos-qemu/rootfs.qcow2`
#     (zéro fichier temporaire créé dans le dépôt Git)
#
# Exemples :
#   ./scripts/run-qemu.sh
#   ./scripts/run-qemu.sh --resolution 540x1200
#   ./scripts/run-qemu.sh --reset
#   ./scripts/run-qemu.sh --sdl
#   ./scripts/run-qemu.sh --no-gl
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

BUILD_ONLY=0
FORWARD_ARGS=()

for arg in "$@"; do
  if [[ "$arg" == "--build-only" ]]; then
    BUILD_ONLY=1
  else
    FORWARD_ARGS+=("$arg")
  fi
done

echo "[+] Assemblage de l'image VM NixOS + Plasma Mobile (aarch64-linux)..."
VM_OUT="$(nix build "${REPO_DIR}#vm" --no-link --print-out-paths)"
echo "[+] Image VM prête : ${VM_OUT}"

if [[ "$BUILD_ONLY" -eq 1 ]]; then
  exit 0
fi

exec "${VM_OUT}/bin/run-fp6-qemu" "${FORWARD_ARGS[@]}"
