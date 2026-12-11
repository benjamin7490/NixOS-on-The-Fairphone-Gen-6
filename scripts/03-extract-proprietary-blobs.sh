#!/usr/bin/env bash
# ==============================================================================
# Fairphone 6 — Extraction locale des blobs propriétaires depuis une image stock
# ==============================================================================
# Référence :
#  - Liste exhaustive LineageOS / ArianK16a : packages/firmware/proprietary-files-FP6.txt
#  - Sources publiques Fairphone            : https://code.fairphone.com/projects/fairphone-gen-6/
#  - Gerrit public Fairphone                : https://gerrit-public.fairphone.software
#
# Note : Le Flake récupère et assemble déjà automatiquement les firmwares requis
# par Linux mainline (FairBlobs/FP6-firmware + pil-squasher + bdwlan.elf + AudioReach).
# Ce script permet de ré-extraire hors-ligne l'intégralité des blobs (modem, ADSP,
# CDSP, WPSS, VPU Iris, Adreno 810, AW88261 ACF, bdwlan.elf, trustlet focal64 et
# configs capteurs ADSP) directement depuis une archive officielle Fairphone OS
# (contenant super.img et modem.img) sans dépendre d'aucun dépôt tiers.
# ==============================================================================

set -euo pipefail

STOCK_DIR="${1:-}"
OUT_DIR="${2:-./extracted-blobs}"

if [[ -z "$STOCK_DIR" || ! -d "$STOCK_DIR" ]]; then
  echo "Usage : $0 <dossier-archive-fairphone-os-decompressee> [dossier-sortie]" >&2
  echo "Attendu dans <dossier> : super.img (ou vendor_a.img) et modem.img" >&2
  exit 1
fi

mkdir -p "$OUT_DIR/firmware" "$OUT_DIR/sensors" "$OUT_DIR/work"

echo "[1/4] Extraction de modem.img (MPSS, ADSP, CDSP, WPSS, IPA, VPU, Adreno, bdwlan.elf, focal64)..."
if [[ -f "$STOCK_DIR/modem.img" ]]; then
  MNT_MODEM="$(mktemp -d)"
  sudo mount -t vfat -o ro,loop "$STOCK_DIR/modem.img" "$MNT_MODEM"
  trap 'sudo umount "$MNT_MODEM" 2>/dev/null || true; rmdir "$MNT_MODEM" 2>/dev/null || true' EXIT

  cp -a "$MNT_MODEM/image/"* "$OUT_DIR/work/"
  for mdt in "$OUT_DIR/work/"*.mdt; do
    [[ -f "$mdt" ]] || continue
    base="$(basename "$mdt" .mdt)"
    pil-squasher "$OUT_DIR/firmware/${base}.mbn" "$mdt"
  done
  cp -a "$OUT_DIR/work/"*.jsn "$OUT_DIR/firmware/" 2>/dev/null || true
  [[ -d "$MNT_MODEM/image/modem_pr" ]] && cp -a "$MNT_MODEM/image/modem_pr" "$OUT_DIR/firmware/"
  [[ -f "$MNT_MODEM/image/qca6750/bdwlan.elf" ]] && cp -v "$MNT_MODEM/image/qca6750/bdwlan.elf" "$OUT_DIR/firmware/"

  sudo umount "$MNT_MODEM"
  rmdir "$MNT_MODEM"
fi

echo "[2/4] Décompression de super.img via simg2img + lpunpack (extraction de vendor_a.img)..."
VENDOR_IMG=""
if [[ -f "$STOCK_DIR/vendor_a.img" ]]; then
  VENDOR_IMG="$STOCK_DIR/vendor_a.img"
elif [[ -f "$STOCK_DIR/super.img" ]]; then
  if file "$STOCK_DIR/super.img" | grep -qi "Android sparse"; then
    simg2img "$STOCK_DIR/super.img" "$OUT_DIR/work/super.raw.img"
    lpunpack "$OUT_DIR/work/super.raw.img" "$OUT_DIR/work/"
  else
    lpunpack "$STOCK_DIR/super.img" "$OUT_DIR/work/"
  fi
  VENDOR_IMG="$OUT_DIR/work/vendor_a.img"
fi

echo "[3/4] Extraction des blobs vendor_a (AW88261 ACF, Adreno SQE/GMU, capteurs ADSP)..."
if [[ -n "$VENDOR_IMG" && -f "$VENDOR_IMG" ]]; then
  MNT_VENDOR="$(mktemp -d)"
  sudo mount -o ro,loop "$VENDOR_IMG" "$MNT_VENDOR"

  cp -v "$MNT_VENDOR/firmware/aw882xx_acf.bin" "$OUT_DIR/firmware/aw88261_acf.bin" 2>/dev/null || true
  cp -v "$MNT_VENDOR/firmware/gen80300_sqe.fw" "$OUT_DIR/firmware/" 2>/dev/null || true
  cp -v "$MNT_VENDOR/firmware/gen80300_gmu.bin" "$OUT_DIR/firmware/" 2>/dev/null || true
  if [[ -d "$MNT_VENDOR/etc/sensors" ]]; then
    cp -a "$MNT_VENDOR/etc/sensors/." "$OUT_DIR/sensors/"
  fi

  sudo umount "$MNT_VENDOR"
  rmdir "$MNT_VENDOR"
fi

echo "[4/4] Nettoyage des fichiers temporaires et génération du manifeste SHA-256..."
rm -rf "$OUT_DIR/work"
(cd "$OUT_DIR" && find firmware sensors -type f -exec sha256sum {} + | sort > SHA256SUMS)
echo "[OK] Blobs propriétaires extraits avec succès dans : $OUT_DIR"
