#!/usr/bin/env bash
# ==============================================================================
# Fairphone 6 — ÉTAPE A : Serveur Hôte USB NBD (Test 100% RAM sans flash UFS)
# ==============================================================================
# Ce script s'exécute sur le PC hôte Linux :
# 1. Crée une copie/couche Copy-on-Write (-c) de rootfs-ram-nbd.img pour que le
#    Nix Store reste immuable tout en permettant à Plasma Mobile d'écrire en RAM/disque PC.
# 2. Surveille l'apparition de l'interface réseau USB Gadget du Fairphone 6
#    (172.16.42.1 côté téléphone -> assigne 172.16.42.2/24 côté PC).
# 3. Démarre `nbd-server` sur 172.16.42.2:10809 (export 'nixos').
#
# Le téléphone démarre ensuite via :
#    fastboot boot ./result-ram-nbd/boot.img
# ZÉRO octet n'est écrit sur le stockage interne UFS du téléphone.
# ==============================================================================

set -euo pipefail

ARTIFACTS_DIR="${1:-./result-ram-nbd}"
ROOTFS_SRC="${ARTIFACTS_DIR}/rootfs-ram-nbd.img"
BOOT_IMG="${ARTIFACTS_DIR}/boot.img"
HOST_IP="172.16.42.2"
PHONE_IP="172.16.42.1"
NBD_PORT="10809"

if [[ ! -f "$ROOTFS_SRC" || ! -f "$BOOT_IMG" ]]; then
  echo "[-] Artefacts introuvables dans $ARTIFACTS_DIR." >&2
  echo "    Compilez d'abord avec : nix build .#ram-nbd-images -o result-ram-nbd" >&2
  exit 1
fi

if ! command -v nbd-server >/dev/null 2>&1; then
  echo "[-] 'nbd-server' absent du PATH. Lancez via : nix shell nixpkgs#nbd -c $0 $*" >&2
  exit 1
fi

WORK_DIR="$(mktemp -d /tmp/fp6-nbd-session.XXXXXX)"
NBD_CONF="${WORK_DIR}/nbd-server.conf"
WORK_IMG="${WORK_DIR}/rootfs-writable.img"

cleanup() {
  echo ""
  echo "[+] Arrêt du serveur NBD et nettoyage de ${WORK_DIR}..."
  pkill -f "nbd-server -C ${NBD_CONF}" 2>/dev/null || true
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT INT TERM

echo "[+] Création d'une image de travail (reflink/sparse) depuis ${ROOTFS_SRC}..."
cp --reflink=auto --sparse=always "$ROOTFS_SRC" "$WORK_IMG"
chmod u+w "$WORK_IMG"

cat > "$NBD_CONF" <<EOF
[generic]
  listenaddr = ${HOST_IP}
  port = ${NBD_PORT}
  allowlist = true

[nixos]
  exportname = ${WORK_IMG}
  copyonwrite = false
  flush = true
EOF

cat <<EOF
================================================================================
 ÉTAPE A — PRÊT POUR LE DÉMARRAGE VOLATIL EN RAM + USB NBD
================================================================================
1. Dans un autre terminal, démarrez le téléphone en mode Fastboot puis exécutez :
     fastboot boot ${BOOT_IMG}

2. Dès que le noyau Linux démarre en RAM sur le Fairphone 6, ce script détecte
   automatiquement l'interface USB Ethernet, configure ${HOST_IP}/24 et sert
   le système NixOS + Plasma Mobile via NBD sur ${HOST_IP}:${NBD_PORT}.
================================================================================
EOF

echo "[+] En attente de l'interface réseau USB Gadget du Fairphone 6..."
USB_IF=""
while [[ -z "$USB_IF" ]]; do
  for netpath in /sys/class/net/*; do
    ifname="$(basename "$netpath")"
    [[ "$ifname" == "lo" ]] && continue
    if readlink -f "$netpath/device" 2>/dev/null | grep -q "/usb"; then
      # Vérifie qu'il ne s'agit pas d'une clé Wi-Fi USB
      if [[ ! -d "$netpath/wireless" ]]; then
        USB_IF="$ifname"
        break
      fi
    fi
  done
  [[ -z "$USB_IF" ]] && sleep 1
done

echo "[+] Interface USB détectée : ${USB_IF} -> configuration IP ${HOST_IP}/24 (sudo requis)"
sudo ip link set "$USB_IF" up
sudo ip addr replace "${HOST_IP}/24" dev "$USB_IF"

echo "[+] Démarrage de nbd-server sur ${HOST_IP}:${NBD_PORT} (export: nixos)..."
nbd-server -d -C "$NBD_CONF" &
NBD_PID=$!

echo "[OK] Serveur NBD actif (PID ${NBD_PID}). Accès SSH une fois démarré : ssh nixos@${PHONE_IP} (mot de passe : 123456)"
echo "     Appuyez sur Ctrl+C uniquement APRÈS avoir éteint proprement le téléphone."
wait "$NBD_PID"
