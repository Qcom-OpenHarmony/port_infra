#!/usr/bin/env bash
# Flash OpenHarmony 7.0 images (boot, init_boot, super) onto OnePlus Pad 3 Pro (SM8850)
# WARNING: Wipes Android userdata & replaces super partition with OHOS 7.0!
# Stock backups are preserved in /home/vink/pad3pro_stock_backup/images/.
set -euo pipefail

IMG_DIR="${1:-/home/vink/pad3pro_ohos_flash}"
STOCK_VBMETA="/home/vink/pad3pro_stock_backup/images/vbmeta_a.img"

for f in boot.img init_boot.img super.img; do
    if [ ! -f "${IMG_DIR}/${f}" ]; then
        echo "[ERROR] Missing ${IMG_DIR}/${f}" >&2
        exit 1
    fi
done

echo "=== Checking Fastboot device ==="
fastboot devices
fastboot getvar current-slot
fastboot getvar unlocked

echo "=== [1/5] Disabling AVB verity/verification on vbmeta partitions ==="
for vb in vbmeta_a vbmeta_system_a vbmeta_vendor_a; do
    vb_img="/home/vink/pad3pro_stock_backup/images/${vb}.img"
    if [ -f "$vb_img" ]; then
        fastboot --disable-verity --disable-verification flash "$vb" "$vb_img"
    fi
done

echo "=== [2/5] Flashing OHOS Linux 6.12 SM8850 kernel -> boot_a ==="
fastboot flash boot_a "${IMG_DIR}/boot.img"

echo "=== [3/5] Flashing OHOS ramdisk (with super_lp_init) -> init_boot_a ==="
fastboot flash init_boot_a "${IMG_DIR}/init_boot.img"

echo "=== [4/5] Flashing OHOS super.img (system/vendor/sys_prod/chip_prod/vendor_dlkm) -> super ==="
fastboot flash super "${IMG_DIR}/super.img"

echo "=== [5/5] Formatting userdata (f2fs) & rebooting into OpenHarmony 7.0 ==="
fastboot -w
fastboot set_active a
echo "=== Flash complete! Run 'fastboot reboot' to boot OpenHarmony 7.0 ==="
