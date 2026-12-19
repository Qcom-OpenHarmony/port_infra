#!/usr/bin/env bash
# Package OnePlus Pad 3 Pro (SM8850 / OPD2513) flashable images for OpenHarmony 7.0:
#   - boot.img      (ANDROID! v4: OHOS-patched Linux 6.12 Image + OHOS cmdline)
#   - init_boot.img (ANDROID! v4: OHOS ramdisk.img with super_lp_init)
#   - super.img     (Android LP v10.2 sparse image for 16626221056-byte physical super)
#
# Run on remote dev server (/home/ohctf/port_work/port_infra/scripts/pack_pad3pro_images.sh).
set -euo pipefail

OHOS_ROOT="${OHOS_ROOT:-/home/ohctf/qcom_oplus_oh7}"
PORT_WORK="${PORT_WORK:-/home/ohctf/port_work}"
OHOS_IMG_DIR="${OHOS_ROOT}/out/pad3pro/packages/phone/images"
KERNEL_IMG="${PORT_WORK}/out_kernel_sm8850/arch/arm64/boot/Image"
MKBOOTIMG="${PORT_WORK}/kernel_src_sm8850/kernel_platform/tools/mkbootimg/mkbootimg.py"
MKSUPER="${PORT_WORK}/port_infra/scripts/mksuper.py"
OUT_DIR="${PORT_WORK}/out_pad3pro_flash"

# Exact physical size of /dev/block/by-name/super (/dev/block/sda14) on OnePlus Pad 3 Pro
SUPER_DEVICE_SIZE=16626221056

mkdir -p "$OUT_DIR"

echo "=== [1/4] Verifying input artifacts ==="
for f in "$KERNEL_IMG" "$MKBOOTIMG" "$MKSUPER" \
         "${OHOS_IMG_DIR}/ramdisk.img" \
         "${OHOS_IMG_DIR}/system.img" \
         "${OHOS_IMG_DIR}/vendor.img" \
         "${OHOS_IMG_DIR}/sys_prod.img" \
         "${OHOS_IMG_DIR}/chip_prod.img"; do
    if [ ! -f "$f" ]; then
        echo "[ERROR] Missing required artifact: $f" >&2
        exit 1
    fi
    ls -lh "$f"
done

echo "=== [2/4] Building boot.img (v4, OHOS 6.12 kernel + OHOS cmdline) ==="
python3 "$MKBOOTIMG" \
    --header_version 4 \
    --kernel "$KERNEL_IMG" \
    --cmdline "ohos.boot.hardware=pad3pro default_boot_device=soc/1d84000.ufshc hardware=pad3pro ohos.boot.sn=4C74D434" \
    --output "${OUT_DIR}/boot.img"

echo "=== [3/4] Building init_boot.img (v4, OHOS ramdisk) ==="
python3 "$MKBOOTIMG" \
    --header_version 4 \
    --ramdisk "${OHOS_IMG_DIR}/ramdisk.img" \
    --output "${OUT_DIR}/init_boot.img"

VENDOR_DLKM_IMG="${PORT_WORK}/blobs/vendor_dlkm_a.img"
EXTRA_PART_ARGS=()
if [ -f "$VENDOR_DLKM_IMG" ]; then
    echo "Including stock vendor_dlkm_a.img in super.img"
    EXTRA_PART_ARGS+=(--partition "vendor_dlkm=${VENDOR_DLKM_IMG}")
fi

echo "=== [4/4] Building super.img (Android LP v10.2, sparse for fastboot) ==="
python3 "$MKSUPER" \
    --device-size "$SUPER_DEVICE_SIZE" \
    --metadata-size 65536 \
    --metadata-slots 2 \
    --group ohos_dynamic_partitions \
    --slot-suffix _a \
    --partition "system=${OHOS_IMG_DIR}/system.img" \
    --partition "vendor=${OHOS_IMG_DIR}/vendor.img" \
    --partition "sys_prod=${OHOS_IMG_DIR}/sys_prod.img" \
    --partition "chip_prod=${OHOS_IMG_DIR}/chip_prod.img" \
    "${EXTRA_PART_ARGS[@]}" \
    --output "${OUT_DIR}/super.raw.img"

img2simg "${OUT_DIR}/super.raw.img" "${OUT_DIR}/super.img"
rm -f "${OUT_DIR}/super.raw.img"

echo "=== All flashable images ready in ${OUT_DIR} ==="
ls -lh "${OUT_DIR}/boot.img" "${OUT_DIR}/init_boot.img" "${OUT_DIR}/super.img"
