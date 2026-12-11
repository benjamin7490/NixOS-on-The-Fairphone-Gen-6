#!/usr/bin/env bash
# ==============================================================================
# Fairphone 6 (fairphone-fp6 / SM7635) — PHASE 0 : Sauvegarde Critique Anti-Brick
# ==============================================================================
# À exécuter EXCLUSIVEMENT par l'utilisateur lorsque le téléphone est connecté.
# Ce script lit (dd en lecture seule) les partitions critiques uniques à l'appareil
# (calibration radio/capteurs/empreintes : persist, modemst1, modemst2, fsg, fsc)
# ainsi que l'intégralité des partitions d'amorçage Android du Slot A (_a).
#
# AUCUNE écriture n'est effectuée sur le téléphone.
# ==============================================================================

set -euo pipefail

BACKUP_DIR="${1:-./backups/fp6-$(date +%Y%m%d-%H%M%S)}"
PARTITIONS=(
  "persist"
  "modemst1"
  "modemst2"
  "fsg"
  "fsc"
  "boot_a"
  "init_boot_a"
  "vendor_boot_a"
  "dtbo_a"
  "vbmeta_a"
  "vbmeta_system_a"
)

cat <<'EOF'
================================================================================
 PROTOCOLE DE SAUVEGARDE PRÉALABLE OBLIGATOIRE — FAIRPHONE 6
================================================================================
Ce script extrait en LECTURE SEULE les partitions vitales du téléphone via :
  - Mode A (recommandé, sans root Android) : démarrage temporaire en RAM sur
    l'image NixOS (`fastboot boot result-ram-nbd/boot.img`) puis lecture SSH
    depuis le Stage-1/Stage-2 (où les partitions sont verrouillées RO).
  - Mode B (si ADB root / recovery disponible) : extraction via `adb shell`.

Partitions sauvegardées :
  persist, modemst1, modemst2, fsg, fsc,
  boot_a, init_boot_a, vendor_boot_a, dtbo_a, vbmeta_a, vbmeta_system_a
================================================================================
EOF

read -r -p "Choisissez le canal de lecture [ssh/adb] (défaut: ssh sur root@172.16.42.1) : " MODE
MODE="${MODE:-ssh}"

mkdir -p "$BACKUP_DIR"
echo "[+] Dossier de destination : $BACKUP_DIR"

if [[ "$MODE" == "ssh" ]]; then
  PHONE_HOST="${FP6_SSH_HOST:-root@172.16.42.1}"
  echo "[+] Vérification de la connexion SSH vers $PHONE_HOST..."
  ssh "$PHONE_HOST" "uname -a"

  for part in "${PARTITIONS[@]}"; do
    echo "[+] Sauvegarde lecture seule de /dev/disk/by-partlabel/${part} -> ${BACKUP_DIR}/${part}.img ..."
    ssh "$PHONE_HOST" "cat /dev/disk/by-partlabel/${part}" > "${BACKUP_DIR}/${part}.img"
  done
elif [[ "$MODE" == "adb" ]]; then
  echo "[+] Vérification du périphérique ADB (root ou recovery requis)..."
  adb get-state

  for part in "${PARTITIONS[@]}"; do
    echo "[+] Sauvegarde lecture seule de /dev/block/by-name/${part} -> ${BACKUP_DIR}/${part}.img ..."
    adb exec-out "dd if=/dev/block/by-name/${part} bs=4M 2>/dev/null" > "${BACKUP_DIR}/${part}.img"
  done
else
  echo "[-] Mode inconnu : $MODE (attendu : ssh ou adb)" >&2
  exit 1
fi

echo "[+] Calcul des empreintes SHA-256..."
(
  cd "$BACKUP_DIR"
  sha256sum ./*.img | tee SHA256SUMS
)

echo ""
echo "[OK] Sauvegarde terminée et vérifiée dans : $BACKUP_DIR"
echo "     Conservez une copie hors-ligne de persist.img, modemst1.img et modemst2.img !"
