#!/usr/bin/env bash
# ==============================================================================
# Fairphone 6 — ÉTAPE B : Installation Dual-Boot Sécurisée sur le Slot B (_b)
# ==============================================================================
# RÈGLES ANTI-BRICK ABSOLUES IMPLÉMENTÉES DANS CE SCRIPT :
#  - INTERDICTION STRICTE de toucher aux bootloaders/SoC :
#      xbl, xbl_config, abl, tz, devcfg, hyp, aop, shrm, cpucp, uefi, keymaster
#  - INTERDICTION STRICTE de toucher à Android Slot A (*_a), userdata ou persist
#  - INTERDICTION ABSOLUE de reverrouiller le bootloader (`fastboot flashing lock`)
#  - INTERDICTION ABSOLUE d'utiliser `qbootctl`
#
# Partitions modifiées (EXCLUSIVEMENT sur le Slot B) :
#  1. boot_b              <- boot.img (Linux 7.1.2-milos + initrd Stage-1)
#  2. vbmeta_b            <- vbmeta_b-disabled.img (--flags 3, AVB désactivé sur Slot B uniquement)
#  3. super -> system_b   <- system_b.sparse.img (via fastbootd espace-utilisateur)
# ==============================================================================

set -euo pipefail

ARTIFACTS_DIR="${1:-./result-slot-b}"
BOOT_IMG="${ARTIFACTS_DIR}/boot.img"
VBMETA_B_IMG="${ARTIFACTS_DIR}/vbmeta_b-disabled.img"
SYSTEM_B_IMG="${ARTIFACTS_DIR}/system_b.sparse.img"

# Liste blanche stricte des seules cibles fastboot autorisées par ce script
ALLOWED_TARGETS_REGEX='^(boot_b|vbmeta_b|system_b|product_b|system_ext_b|vendor_b|odm_b|vendor_dlkm_b|system_dlkm_b)$'

safe_fastboot_partition_op() {
  local op="$1"
  local target="$2"
  shift 2

  if [[ ! "$target" =~ $ALLOWED_TARGETS_REGEX ]]; then
    echo "[FATAL ANTI-BRICK] Opération '$op' REFUSÉE sur la partition protégée : '$target' !" >&2
    exit 99
  fi

  echo "[FASTBOOT] fastboot $op $target $*"
  fastboot "$op" "$target" "$@"
}

if [[ ! -f "$BOOT_IMG" || ! -f "$VBMETA_B_IMG" || ! -f "$SYSTEM_B_IMG" ]]; then
  echo "[-] Artefacts Slot B incomplets dans $ARTIFACTS_DIR." >&2
  echo "    Compilez d'abord avec : nix build .#slot-b-images -o result-slot-b" >&2
  exit 1
fi

echo "[+] Vérification d'intégrité SHA-256 des images compilées..."
(cd "$ARTIFACTS_DIR" && sha256sum -c SHA256SUMS)

RAW_SIZE_BYTES="$(stat -Lc '%s' "${ARTIFACTS_DIR}/system_b.raw.img")"
# 512 Mio de marge + ~4 Gio pour les images Android de Waydroid et ses données
# (l'image ext4 fournie est déjà agrandie de 4 Gio à la compilation).
WAYDROID_EXTRA_MIB="${FP6_WAYDROID_EXTRA_MIB:-4096}"
TARGET_PART_BYTES=$(( RAW_SIZE_BYTES + 536870912 + WAYDROID_EXTRA_MIB * 1024 * 1024 ))

cat <<EOF
================================================================================
 INSTALLATION DUAL-BOOT NIXOS (PLASMA MOBILE) SUR FAIRPHONE 6 — SLOT B (_b)
================================================================================
 - Android Slot A (_a) : PRÉSERVÉ INTACT
 - Partition userdata  : PRÉSERVÉE INTACTE (non formatée, non montée)
 - Bootloaders SoC     : PRÉSERVÉS INTACTS
 - Bootloader          : RESTERA DÉVERROUILLÉ (NE JAMAIS exécuter flashing lock !)

Images prêtes à flasher :
 - boot_b    : ${BOOT_IMG}
 - vbmeta_b  : ${VBMETA_B_IMG}
 - system_b  : ${SYSTEM_B_IMG} (taille logique allouée : $(( TARGET_PART_BYTES / 1024 / 1024 )) Mio)
================================================================================
EOF

read -r -p "Confirmez-vous avoir effectué la sauvegarde (00-backup-critical-partitions.sh) ? [oui/NON] : " CONFIRM_BACKUP
if [[ "$CONFIRM_BACKUP" != "oui" ]]; then
  echo "[-] Annulé. Effectuez d'abord la sauvegarde des partitions critiques."
  exit 1
fi

echo "[1/5] Vérification du mode Fastboot Bootloader et du déverrouillage..."
PRODUCT="$(fastboot getvar product 2>&1 | awk '/product:/ {print $2; exit}')"
UNLOCKED="$(fastboot getvar unlocked 2>&1 | awk '/unlocked:/ {print $2; exit}')"

if [[ "$PRODUCT" != "FP6" && "$PRODUCT" != "fairphone-fp6" ]]; then
  echo "[-] Produit inattendu détecté par fastboot : '$PRODUCT' (attendu : FP6). Arrêt." >&2
  exit 1
fi
if [[ "$UNLOCKED" != "yes" ]]; then
  echo "[-] Bootloader verrouillé (unlocked=$UNLOCKED). Arrêt immédiat." >&2
  exit 1
fi

echo "[2/5] Flash de vbmeta_b (AVB désactivé sur Slot B uniquement) et boot_b..."
fastboot --disable-verity --disable-verification flash vbmeta_b "$VBMETA_B_IMG"
safe_fastboot_partition_op flash boot_b "$BOOT_IMG"

echo "[3/5] Bascule du slot actif vers B puis redémarrage dans fastbootd (espace-utilisateur)..."
fastboot --set-active=b
fastboot reboot fastboot

echo "[4/5] Réallocation des partitions logiques *_b inutilisées dans 'super' (Slot A *_a intact)..."
IS_USERSPACE="$(fastboot getvar is-userspace 2>&1 | awk '/is-userspace:/ {print $2; exit}')"
if [[ "$IS_USERSPACE" != "yes" ]]; then
  echo "[-] Le téléphone n'est pas en mode fastbootd (is-userspace=$IS_USERSPACE). Arrêt." >&2
  exit 1
fi

for unused_b in product_b system_ext_b vendor_b odm_b vendor_dlkm_b system_dlkm_b system_b; do
  fastboot delete-logical-partition "$unused_b" 2>/dev/null || true
done

echo "[+] Création de la partition logique system_b (${TARGET_PART_BYTES} octets) et flash sparse..."
fastboot create-logical-partition system_b "$TARGET_PART_BYTES"
safe_fastboot_partition_op flash system_b "$SYSTEM_B_IMG"

echo "[5/5] Retour au bootloader, confirmation du Slot B actif et démarrage de NixOS !"
fastboot reboot bootloader
fastboot --set-active=b

cat <<'EOF'
================================================================================
 [OK] INSTALLATION TERMINÉE SUR LE SLOT B !
================================================================================
 - Pour démarrer NixOS maintenant         : fastboot reboot
 - Pour repasser sous Android (Slot A)    : fastboot --set-active=a && fastboot reboot
 - Pour revenir sous NixOS (Slot B)       : fastboot --set-active=b && fastboot reboot

 RAPPEL VITAL : N'exécutez JAMAIS `fastboot flashing lock` ni `qbootctl` !
================================================================================
EOF
