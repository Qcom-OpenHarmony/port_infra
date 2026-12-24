#!/usr/bin/env bash
# Package OnePlus Pad 3 Pro (SM8850 / OPD2513) flashable images for OpenHarmony 7.0:
#   - boot.img      (ANDROID! v4: OHOS-patched Linux 6.12 Image + OHOS cmdline)
#   - init_boot.img (ANDROID! v4: OHOS ramdisk.img with super_lp_init)
#   - super.img     (Android LP v10.2 sparse image for 16626221056-byte physical super)
#
# Injects runtime-only blobs (Mesa Turnip Adreno 840 Vulkan ICD, stock vendor firmware,
# and mountpoint directories) into a staging copy of vendor.img so OHOS out/ and Git
# repos remain 100% clean.
set -euo pipefail

OHOS_ROOT="${OHOS_ROOT:-/home/ohctf/qcom_oplus_oh7}"
PORT_WORK="${PORT_WORK:-/home/ohctf/port_work}"
OHOS_IMG_DIR="${OHOS_ROOT}/out/pad3pro/packages/phone/images"
KERNEL_IMG="${KERNEL_IMG:-${PORT_WORK}/out_kernel_exact_5fd39602326e_scx/arch/arm64/boot/Image}"
if [ ! -f "$KERNEL_IMG" ]; then
    KERNEL_IMG="${PORT_WORK}/out_kernel_sm8850/arch/arm64/boot/Image"
fi
TURNIP_SO="${TURNIP_SO:-${PORT_WORK}/out_turnip_ohos/lib64/libvulkan_freedreno.so}"
if [ ! -f "$TURNIP_SO" ]; then
    TURNIP_SO="${PORT_WORK}/out_turnip_ohos/libvulkan_freedreno.so"
fi
MESA_ZINK_DIR="${OHOS_ROOT}/out/pad3pro/thirdparty/mesa3d/lib"
LLVM_STRIP="${OHOS_ROOT}/prebuilts/clang/ohos/linux-x86_64/llvm/bin/llvm-strip"
VENDOR_FW_DIR="${PORT_WORK}/firmware_oneplus_pad3pro/vendor_firmware"
VENDOR_DLKM_IMG="${PORT_WORK}/blobs/vendor_dlkm_a.img"
HEXAGONRPCD_BIN="${PORT_WORK}/blobs/hexagonrpcd"
WLAN_MAC_BIN="${PORT_WORK}/blobs/wlan_mac.bin"
KERNEL_OUT_DIR="$(dirname "$(dirname "$(dirname "$(dirname "$KERNEL_IMG")")")")"
RFKILL_KO="${KERNEL_OUT_DIR}/net/rfkill/rfkill.ko"
LIBARC4_KO="${KERNEL_OUT_DIR}/lib/crypto/libarc4.ko"
OHOS_VENDOR_OUT="${OHOS_ROOT}/out/pad3pro/packages/phone/vendor"
MKBOOTIMG="${PORT_WORK}/kernel_src_sm8850/kernel_platform/tools/mkbootimg/mkbootimg.py"
MKSUPER="${PORT_WORK}/port_infra/scripts/mksuper.py"
OUT_DIR="${PORT_WORK}/out_pad3pro_flash"

# Exact physical size of /dev/block/by-name/super (/dev/block/sda14) on OnePlus Pad 3 Pro
SUPER_DEVICE_SIZE=16626221056

mkdir -p "$OUT_DIR"

echo "=== [1/5] Verifying input artifacts ==="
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

echo "=== [2/5] Preparing staged vendor.img (Turnip Adreno 840 ICD + vendor firmware + mountpoints) ==="
VENDOR_STAGED="${OUT_DIR}/vendor_staged.img"
# Convert if sparse, otherwise copy raw ext4
if file "${OHOS_IMG_DIR}/vendor.img" | grep -qi "Android sparse"; then
    simg2img "${OHOS_IMG_DIR}/vendor.img" "$VENDOR_STAGED"
else
    cp -f "${OHOS_IMG_DIR}/vendor.img" "$VENDOR_STAGED"
fi

# Expand staged vendor.img by +160 MiB for Turnip (~10 MiB) + stock vendor firmware (~48 MiB) + headroom
CUR_BYTES=$(stat -c%s "$VENDOR_STAGED")
NEW_BYTES=$(( ((CUR_BYTES + 160 * 1024 * 1024 + 4095) / 4096) * 4096 ))
truncate -s "$NEW_BYTES" "$VENDOR_STAGED"
e2fsck -fy "$VENDOR_STAGED" >/dev/null 2>&1 || true
resize2fs "$VENDOR_STAGED" >/dev/null

DBG_CMDS="${OUT_DIR}/vendor_debugfs.cmd"
# Prepare stripped Mesa Zink GLESv1/GLESv2 shims if built by OH7 third_party/mesa3d
ZINK_GLES1_TMP=""
ZINK_GLES2_TMP=""
if [ -f "${MESA_ZINK_DIR}/libGLESv1_CM.so.1.1.0" ] && [ -f "${MESA_ZINK_DIR}/libGLESv2.so.2.0.0" ]; then
    ZINK_GLES1_TMP="${OUT_DIR}/libGLESv1_impl.so"
    ZINK_GLES2_TMP="${OUT_DIR}/libGLESv2_impl.so"
    cp -f "${MESA_ZINK_DIR}/libGLESv1_CM.so.1.1.0" "$ZINK_GLES1_TMP"
    cp -f "${MESA_ZINK_DIR}/libGLESv2.so.2.0.0" "$ZINK_GLES2_TMP"
    if [ -x "$LLVM_STRIP" ]; then
        "$LLVM_STRIP" --strip-unneeded "$ZINK_GLES1_TMP" "$ZINK_GLES2_TMP" || true
    fi
fi

{
    echo "mkdir firmware_mnt"
    echo "mkdir dsp"
    echo "mkdir bt_firmware"
    echo "mkdir soccp_firmware"
    echo "mkdir firmware"
    echo "mkdir dlkm"
    echo "mkdir bin"
    echo "mkdir lib"
    echo "mkdir lib/modules"
    echo "mkdir lib64"
    echo "mkdir lib64/chipsetsdk"
    echo "mkdir etc/param"
    PRODUCT_PARA="${PORT_WORK}/vendor_oneplus/pad3pro/etc/param/product_pad3pro.para"
    if [ -f "$PRODUCT_PARA" ]; then
        echo "rm etc/param/product_pad3pro.para"
        echo "write ${PRODUCT_PARA} etc/param/product_pad3pro.para"
        echo "set_inode_field etc/param/product_pad3pro.para mode 0100644"
        echo "set_inode_field etc/param/product_pad3pro.para uid 0"
        echo "set_inode_field etc/param/product_pad3pro.para gid 0"
    fi
    THERMAL_XML="${PORT_WORK}/vendor_oneplus/pad3pro/etc/thermal_config/thermal_hdi_config.xml"
    if [ -f "$THERMAL_XML" ]; then
        echo "mkdir etc/thermal_config"
        echo "rm etc/thermal_config/thermal_hdi_config.xml"
        echo "write ${THERMAL_XML} etc/thermal_config/thermal_hdi_config.xml"
        echo "set_inode_field etc/thermal_config/thermal_hdi_config.xml mode 0100644"
        echo "set_inode_field etc/thermal_config/thermal_hdi_config.xml uid 0"
        echo "set_inode_field etc/thermal_config/thermal_hdi_config.xml gid 0"
    fi
    BOOTANIM_CFG="${PORT_WORK}/vendor_oneplus/pad3pro/etc/bootanimation/bootanimation_custom_config.json"
    if [ -f "$BOOTANIM_CFG" ]; then
        echo "mkdir etc/bootanimation"
        echo "rm etc/bootanimation/bootanimation_custom_config.json"
        echo "write ${BOOTANIM_CFG} etc/bootanimation/bootanimation_custom_config.json"
        echo "set_inode_field etc/bootanimation/bootanimation_custom_config.json mode 0100644"
        echo "set_inode_field etc/bootanimation/bootanimation_custom_config.json uid 0"
        echo "set_inode_field etc/bootanimation/bootanimation_custom_config.json gid 0"
    fi
    # Note: build_selinux=true now generates real vendor/etc/selinux/targeted/contexts/file_contexts
    SENSORS_CFG_DIR="${PORT_WORK}/vendor_oneplus/pad3pro/etc/sensors"
    if [ -d "$SENSORS_CFG_DIR" ]; then
        echo "mkdir etc/sensors"
        echo "set_inode_field etc/sensors mode 040755"
        echo "mkdir etc/sensors/config"
        echo "set_inode_field etc/sensors/config mode 040755"
        for sf in sns_reg_config config/json.lst config/json_list config/dummy.json; do
            if [ -f "${SENSORS_CFG_DIR}/${sf}" ]; then
                echo "rm etc/sensors/${sf}"
                echo "write ${SENSORS_CFG_DIR}/${sf} etc/sensors/${sf}"
                echo "set_inode_field etc/sensors/${sf} mode 0100644"
                echo "set_inode_field etc/sensors/${sf} uid 0"
                echo "set_inode_field etc/sensors/${sf} gid 0"
            fi
        done
    fi
    if [ -f "$TURNIP_SO" ]; then
        echo "rm lib64/libvulkan_freedreno.so"
        echo "write ${TURNIP_SO} lib64/libvulkan_freedreno.so"
        echo "set_inode_field lib64/libvulkan_freedreno.so mode 0100644"
        echo "set_inode_field lib64/libvulkan_freedreno.so uid 0"
        echo "set_inode_field lib64/libvulkan_freedreno.so gid 0"
    fi
    if [ -n "$ZINK_GLES1_TMP" ] && [ -n "$ZINK_GLES2_TMP" ]; then
        echo "rm lib64/libEGL_impl.so"
        echo "symlink lib64/libEGL_impl.so /system/lib64/libEGL_mesa.so"
        echo "rm lib64/libGLESv1_impl.so"
        echo "write ${ZINK_GLES1_TMP} lib64/libGLESv1_impl.so"
        echo "set_inode_field lib64/libGLESv1_impl.so mode 0100644"
        echo "set_inode_field lib64/libGLESv1_impl.so uid 0"
        echo "set_inode_field lib64/libGLESv1_impl.so gid 0"
        echo "rm lib64/libGLESv2_impl.so"
        echo "write ${ZINK_GLES2_TMP} lib64/libGLESv2_impl.so"
        echo "set_inode_field lib64/libGLESv2_impl.so mode 0100644"
        echo "set_inode_field lib64/libGLESv2_impl.so uid 0"
        echo "set_inode_field lib64/libGLESv2_impl.so gid 0"
        echo "rm lib64/libGLESv3_impl.so"
        echo "symlink lib64/libGLESv3_impl.so libGLESv2_impl.so"
        echo "rm lib64/chipsetsdk/libEGL_impl.so"
        echo "symlink lib64/chipsetsdk/libEGL_impl.so /system/lib64/libEGL_mesa.so"
        echo "rm lib64/chipsetsdk/libGLESv1_impl.so"
        echo "symlink lib64/chipsetsdk/libGLESv1_impl.so ../libGLESv1_impl.so"
        echo "rm lib64/chipsetsdk/libGLESv2_impl.so"
        echo "symlink lib64/chipsetsdk/libGLESv2_impl.so ../libGLESv2_impl.so"
        echo "rm lib64/chipsetsdk/libGLESv3_impl.so"
        echo "symlink lib64/chipsetsdk/libGLESv3_impl.so ../libGLESv2_impl.so"
    fi
    if [ -d "$VENDOR_FW_DIR" ]; then
        # Recreate any subdirectories and write all firmware files
        while IFS= read -r d; do
            rel="${d#${VENDOR_FW_DIR}/}"
            echo "mkdir firmware/${rel}"
        done < <(find "$VENDOR_FW_DIR" -mindepth 1 -type d | sort)
        while IFS= read -r f; do
            rel="${f#${VENDOR_FW_DIR}/}"
            echo "rm firmware/${rel}"
            echo "write ${f} firmware/${rel}"
            echo "set_inode_field firmware/${rel} mode 0100644"
            echo "set_inode_field firmware/${rel} uid 0"
            echo "set_inode_field firmware/${rel} gid 0"
        done < <(find "$VENDOR_FW_DIR" -mindepth 1 -type f | sort)
    fi
    # Phase 2B/2C: SM8850 AudioReach SPF audio adapters + Sensor VDI + BT vendor symlink
    if [ -f "${OHOS_VENDOR_OUT}/lib64/libsm8850_audio_render_adapter.z.so" ]; then
        echo "rm lib64/libaudio_render_adapter.z.so"
        echo "write ${OHOS_VENDOR_OUT}/lib64/libsm8850_audio_render_adapter.z.so lib64/libaudio_render_adapter.z.so"
        echo "set_inode_field lib64/libaudio_render_adapter.z.so mode 0100644"
        echo "set_inode_field lib64/libaudio_render_adapter.z.so uid 0"
        echo "set_inode_field lib64/libaudio_render_adapter.z.so gid 0"
    fi
    if [ -f "${OHOS_VENDOR_OUT}/lib64/libsm8850_audio_capture_adapter.z.so" ]; then
        echo "rm lib64/libaudio_capture_adapter.z.so"
        echo "write ${OHOS_VENDOR_OUT}/lib64/libsm8850_audio_capture_adapter.z.so lib64/libaudio_capture_adapter.z.so"
        echo "set_inode_field lib64/libaudio_capture_adapter.z.so mode 0100644"
        echo "set_inode_field lib64/libaudio_capture_adapter.z.so uid 0"
        echo "set_inode_field lib64/libaudio_capture_adapter.z.so gid 0"
    fi
    if [ -f "${OHOS_VENDOR_OUT}/lib64/libsm8850_sensor_vdi_impl.z.so" ]; then
        echo "rm lib64/libhdi_sensor_impl.z.so"
        echo "write ${OHOS_VENDOR_OUT}/lib64/libsm8850_sensor_vdi_impl.z.so lib64/libhdi_sensor_impl.z.so"
        echo "set_inode_field lib64/libhdi_sensor_impl.z.so mode 0100644"
        echo "set_inode_field lib64/libhdi_sensor_impl.z.so uid 0"
        echo "set_inode_field lib64/libhdi_sensor_impl.z.so gid 0"
    fi
    if [ -f "${OHOS_VENDOR_OUT}/lib64/chipset-sdk/libbt_vendor.z.so" ]; then
        echo "rm lib64/libbt_vendor.z.so"
        echo "symlink lib64/libbt_vendor.z.so chipset-sdk/libbt_vendor.z.so"
        echo "rm lib64/chipsetsdk/libbt_vendor.z.so"
        echo "symlink lib64/chipsetsdk/libbt_vendor.z.so ../chipset-sdk/libbt_vendor.z.so"
    elif [ -f "${OHOS_VENDOR_OUT}/lib64/chipsetsdk/libbt_vendor.z.so" ]; then
        echo "rm lib64/libbt_vendor.z.so"
        echo "symlink lib64/libbt_vendor.z.so chipsetsdk/libbt_vendor.z.so"
    fi
    # Phase 2B: SM8850 dual-camera VDI (SC1320CS + SC820CS, IFE-LITE RDI0)
    CAM_VDI_SO="${OHOS_ROOT}/out/pad3pro/hdf/drivers_peripheral_camera/libcamera_host_vdi_impl_1.0.z.so"
    if [ -f "$CAM_VDI_SO" ]; then
        echo "rm lib64/libcamera_host_vdi_impl_1.0.z.so"
        echo "write ${CAM_VDI_SO} lib64/libcamera_host_vdi_impl_1.0.z.so"
        echo "set_inode_field lib64/libcamera_host_vdi_impl_1.0.z.so mode 0100644"
        echo "set_inode_field lib64/libcamera_host_vdi_impl_1.0.z.so uid 0"
        echo "set_inode_field lib64/libcamera_host_vdi_impl_1.0.z.so gid 0"
    fi
    # FastRPC ADSP daemon (hexagonrpcd)
    if [ -f "$HEXAGONRPCD_BIN" ]; then
        echo "rm bin/hexagonrpcd"
        echo "write ${HEXAGONRPCD_BIN} bin/hexagonrpcd"
        echo "set_inode_field bin/hexagonrpcd mode 0100755"
        echo "set_inode_field bin/hexagonrpcd uid 0"
        echo "set_inode_field bin/hexagonrpcd gid 0"
    fi
    # USB HDC UDC keepalive + WALT/KGSL interactive tuning script
    DIAG_SH="${PORT_WORK}/device_board_oneplus/pad3pro/cfg/pad3pro_diag.sh"
    if [ -f "$DIAG_SH" ]; then
        echo "rm bin/pad3pro_diag.sh"
        echo "write ${DIAG_SH} bin/pad3pro_diag.sh"
        echo "set_inode_field bin/pad3pro_diag.sh mode 0100755"
        echo "set_inode_field bin/pad3pro_diag.sh uid 0"
        echo "set_inode_field bin/pad3pro_diag.sh gid 0"
    fi
    INIT_CFG="${PORT_WORK}/device_board_oneplus/pad3pro/cfg/init.pad3pro.cfg"
    if [ -f "$INIT_CFG" ]; then
        echo "rm etc/init.pad3pro.cfg"
        echo "write ${INIT_CFG} etc/init.pad3pro.cfg"
        echo "set_inode_field etc/init.pad3pro.cfg mode 0100644"
        echo "set_inode_field etc/init.pad3pro.cfg uid 0"
        echo "set_inode_field etc/init.pad3pro.cfg gid 0"
    fi
    # Stage freshly built SM8850 display composer/buffer VDI libs (nonblock atomic commit + FB cache)
    if [ -f "${OHOS_VENDOR_OUT}/lib64/libdisplay_composer_vendor.z.so" ]; then
        echo "rm lib64/libdisplay_composer_vendor.z.so"
        echo "write ${OHOS_VENDOR_OUT}/lib64/libdisplay_composer_vendor.z.so lib64/libdisplay_composer_vendor.z.so"
        echo "set_inode_field lib64/libdisplay_composer_vendor.z.so mode 0100644"
        echo "set_inode_field lib64/libdisplay_composer_vendor.z.so uid 0"
        echo "set_inode_field lib64/libdisplay_composer_vendor.z.so gid 0"
    fi
    if [ -f "${OHOS_VENDOR_OUT}/lib64/passthrough/libdisplay_buffer_vdi_impl.z.so" ]; then
        echo "rm lib64/passthrough/libdisplay_buffer_vdi_impl.z.so"
        echo "write ${OHOS_VENDOR_OUT}/lib64/passthrough/libdisplay_buffer_vdi_impl.z.so lib64/passthrough/libdisplay_buffer_vdi_impl.z.so"
        echo "set_inode_field lib64/passthrough/libdisplay_buffer_vdi_impl.z.so mode 0100644"
        echo "set_inode_field lib64/passthrough/libdisplay_buffer_vdi_impl.z.so uid 0"
        echo "set_inode_field lib64/passthrough/libdisplay_buffer_vdi_impl.z.so gid 0"
    fi
    # Out-of-tree prerequisite kernel modules (rfkill + libarc4) for WCN786x Wi-Fi & BT
    if [ -f "$RFKILL_KO" ]; then
        echo "rm lib/modules/rfkill.ko"
        echo "write ${RFKILL_KO} lib/modules/rfkill.ko"
        echo "set_inode_field lib/modules/rfkill.ko mode 0100644"
        echo "set_inode_field lib/modules/rfkill.ko uid 0"
        echo "set_inode_field lib/modules/rfkill.ko gid 0"
    fi
    if [ -f "$LIBARC4_KO" ]; then
        echo "rm lib/modules/libarc4.ko"
        echo "write ${LIBARC4_KO} lib/modules/libarc4.ko"
        echo "set_inode_field lib/modules/libarc4.ko mode 0100644"
        echo "set_inode_field lib/modules/libarc4.ko uid 0"
        echo "set_inode_field lib/modules/libarc4.ko gid 0"
    fi
    # WCN786x Peach v2 Wi-Fi firmware symlinks & MAC config
    echo "rm firmware/peach"
    echo "symlink firmware/peach /vendor/firmware_mnt/image/peach"
    echo "mkdir firmware/wlan"
    echo "mkdir firmware/wlan/qca_cld"
    echo "mkdir firmware/wlan/qca_cld/peach_v2"
    echo "rm firmware/wlan/WCNSS_qcom_cfg.ini"
    echo "symlink firmware/wlan/WCNSS_qcom_cfg.ini /mnt/vendor/persist/wlan/WCNSS_qcom_cfg.ini"
    echo "rm firmware/wlan/qca_cld/peach_v2/WCNSS_qcom_cfg.ini"
    echo "symlink firmware/wlan/qca_cld/peach_v2/WCNSS_qcom_cfg.ini /mnt/vendor/persist/wlan/WCNSS_qcom_cfg.ini"
    if [ -f "$WLAN_MAC_BIN" ]; then
        echo "rm firmware/wlan/qca_cld/peach_v2/wlan_mac.bin"
        echo "write ${WLAN_MAC_BIN} firmware/wlan/qca_cld/peach_v2/wlan_mac.bin"
        echo "set_inode_field firmware/wlan/qca_cld/peach_v2/wlan_mac.bin mode 0100644"
        echo "set_inode_field firmware/wlan/qca_cld/peach_v2/wlan_mac.bin uid 0"
        echo "set_inode_field firmware/wlan/qca_cld/peach_v2/wlan_mac.bin gid 0"
    fi
} > "$DBG_CMDS"

debugfs -w -f "$DBG_CMDS" "$VENDOR_STAGED" >/dev/null 2>&1 || true
e2fsck -fy "$VENDOR_STAGED" >/dev/null 2>&1 || true
rm -f "$DBG_CMDS"
echo "Staged vendor.img verified:"
for vp in \
    lib64/libvulkan_freedreno.so \
    lib64/libaudio_render_adapter.z.so \
    lib64/libaudio_capture_adapter.z.so \
    lib64/libbt_vendor.z.so \
    lib64/chipset-sdk/libbt_vendor.z.so \
    lib64/libcamera_host_vdi_impl_1.0.z.so \
    lib64/libhdi_sensor_impl.z.so \
    lib64/libdisplay_composer_vendor.z.so \
    lib64/passthrough/libdisplay_buffer_vdi_impl.z.so \
    lib64/passthrough/libdisplay_buffer_vendor.z.so \
    lib/modules/rfkill.ko \
    lib/modules/libarc4.ko \
    bin/hexagonrpcd \
    bin/pad3pro_diag.sh \
    bin/pad3pro_modload \
    bin/pad3pro_pd_mapper \
    bin/pad3pro_bt_prewarm \
    bin/pad3pro_chg_type \
    bin/pad3pro_wowlan \
    etc/init.pad3pro.cfg \
    etc/audio/audio_policy_config.xml \
    etc/param/product_pad3pro.para \
    firmware/wlan/qca_cld/peach_v2/wlan_mac.bin; do
    if debugfs -R "stat ${vp}" "$VENDOR_STAGED" 2>&1 | grep -q "Inode:"; then
        sz=$(debugfs -R "stat ${vp}" "$VENDOR_STAGED" 2>/dev/null | awk '/Size:/{for(i=1;i<=NF;i++) if($i=="Size:") {print $(i+1); exit}}')
        echo "  [OK] vendor/${vp} (${sz} B)"
    else
        echo "  [MISSING!!] vendor/${vp}" >&2
        exit 1
    fi
done

echo "=== [3/5] Building boot.img (v4, OHOS 6.12 kernel + OHOS cmdline) ==="
python3 "$MKBOOTIMG" \
    --header_version 4 \
    --kernel "$KERNEL_IMG" \
    --cmdline "ohos.boot.hardware=pad3pro default_boot_device=soc/1d84000.ufshc hardware=pad3pro ohos.boot.sn=4C74D434 firmware_class.path=/vendor/firmware enforcing=0" \
    --output "${OUT_DIR}/boot.img"

echo "=== [4/5] Building init_boot.img (v4, LZ4-legacy OHOS ramdisk with mountpoints) ==="
LZ4_BIN="$(command -v lz4 || echo "${PORT_WORK}/kernel_src_sm8850/kernel_platform/prebuilts/kernel-build-tools/linux-x86/bin/lz4")"
RD_WORK="${OUT_DIR}/ramdisk_work"
rm -rf "$RD_WORK"
mkdir -p "$RD_WORK"
(
    cd "$RD_WORK"
    gzip -dc "${OHOS_IMG_DIR}/ramdisk.img" | cpio -id --quiet
    mkdir -p vendor sys_prod chip_prod vendor_dlkm config data misc
    find . | LC_ALL=C sort | cpio -o -H newc --quiet | "$LZ4_BIN" -l -12 -c > "${OUT_DIR}/ramdisk.lz4"
)
rm -rf "$RD_WORK"
python3 "$MKBOOTIMG" \
    --header_version 4 \
    --ramdisk "${OUT_DIR}/ramdisk.lz4" \
    --output "${OUT_DIR}/init_boot.img"
rm -f "${OUT_DIR}/ramdisk.lz4"

# Unsparse system/sys_prod/chip_prod if needed before packing into raw super
RAW_SYS="${OHOS_IMG_DIR}/system.img"
RAW_SP="${OHOS_IMG_DIR}/sys_prod.img"
RAW_CP="${OHOS_IMG_DIR}/chip_prod.img"
for pair in "system:${RAW_SYS}" "sys_prod:${RAW_SP}" "chip_prod:${RAW_CP}"; do
    name="${pair%%:*}"
    src="${pair#*:}"
    if file "$src" | grep -qi "Android sparse"; then
        simg2img "$src" "${OUT_DIR}/${name}_raw.img"
        case "$name" in
            system) RAW_SYS="${OUT_DIR}/system_raw.img" ;;
            sys_prod) RAW_SP="${OUT_DIR}/sys_prod_raw.img" ;;
            chip_prod) RAW_CP="${OUT_DIR}/chip_prod_raw.img" ;;
        esac
    fi
done

# Ensure sys_prod has the latest product_pad3pro.para (including persist.sys.graphic.GpuApitype=1)
if [ "$RAW_SP" = "${OHOS_IMG_DIR}/sys_prod.img" ]; then
    cp -f "$RAW_SP" "${OUT_DIR}/sys_prod_raw.img"
    RAW_SP="${OUT_DIR}/sys_prod_raw.img"
fi
PRODUCT_PARA_SP="${PORT_WORK}/vendor_oneplus/pad3pro/etc/param/product_pad3pro.para"
if [ -f "$PRODUCT_PARA_SP" ]; then
    debugfs -w -R "mkdir etc/param" "$RAW_SP" >/dev/null 2>&1 || true
    debugfs -w -R "rm etc/param/product_pad3pro.para" "$RAW_SP" >/dev/null 2>&1 || true
    debugfs -w -R "write ${PRODUCT_PARA_SP} etc/param/product_pad3pro.para" "$RAW_SP" >/dev/null 2>&1
    debugfs -w -R "set_inode_field etc/param/product_pad3pro.para mode 0100644" "$RAW_SP" >/dev/null 2>&1
    debugfs -w -R "set_inode_field etc/param/product_pad3pro.para uid 0" "$RAW_SP" >/dev/null 2>&1
    debugfs -w -R "set_inode_field etc/param/product_pad3pro.para gid 0" "$RAW_SP" >/dev/null 2>&1
    e2fsck -fy "$RAW_SP" >/dev/null 2>&1 || true
fi
HGM_XML_SP="${PORT_WORK}/vendor_oneplus/pad3pro/etc/graphic/hgm_policy_config.xml"
if [ -f "$HGM_XML_SP" ]; then
    debugfs -w -R "mkdir etc/graphic" "$RAW_SP" >/dev/null 2>&1 || true
    debugfs -w -R "set_inode_field etc/graphic mode 040755" "$RAW_SP" >/dev/null 2>&1 || true
    debugfs -w -R "rm etc/graphic/hgm_policy_config.xml" "$RAW_SP" >/dev/null 2>&1 || true
    debugfs -w -R "write ${HGM_XML_SP} etc/graphic/hgm_policy_config.xml" "$RAW_SP" >/dev/null 2>&1
    debugfs -w -R "set_inode_field etc/graphic/hgm_policy_config.xml mode 0100644" "$RAW_SP" >/dev/null 2>&1
    debugfs -w -R "set_inode_field etc/graphic/hgm_policy_config.xml uid 0" "$RAW_SP" >/dev/null 2>&1
    debugfs -w -R "set_inode_field etc/graphic/hgm_policy_config.xml gid 0" "$RAW_SP" >/dev/null 2>&1
    e2fsck -fy "$RAW_SP" >/dev/null 2>&1 || true
    echo "  [OK] sys_prod/etc/graphic/hgm_policy_config.xml staged"
fi
if debugfs -R "cat etc/param/product_pad3pro.para" "$RAW_SP" 2>/dev/null | grep -q "persist.sys.graphic.GpuApitype=1"; then
    echo "  [OK] sys_prod/etc/param/product_pad3pro.para (GpuApitype=1 verified)"
else
    echo "  [MISSING!!] sys_prod/etc/param/product_pad3pro.para missing GpuApitype=1" >&2
    exit 1
fi

# Disable HMDFS in staged system_raw.img so GKI 6.12 uses standard LocalMount (user 100 Verified: true)
if [ "$RAW_SYS" = "${OHOS_IMG_DIR}/system.img" ]; then
    cp -f "$RAW_SYS" "${OUT_DIR}/system_raw.img"
    RAW_SYS="${OUT_DIR}/system_raw.img"
fi
DF_PARA_TMP="${OUT_DIR}/distributed_file.para"
if debugfs -R "dump system/etc/param/distributed_file.para ${DF_PARA_TMP}" "$RAW_SYS" >/dev/null 2>&1 && [ -f "$DF_PARA_TMP" ]; then
    sed -i 's/const.distributed_file_property.enabled=true/const.distributed_file_property.enabled=false/' "$DF_PARA_TMP"
    debugfs -w -R "rm system/etc/param/distributed_file.para" "$RAW_SYS" >/dev/null 2>&1 || true
    debugfs -w -R "write ${DF_PARA_TMP} system/etc/param/distributed_file.para" "$RAW_SYS" >/dev/null 2>&1 || true
    debugfs -w -R "set_inode_field system/etc/param/distributed_file.para mode 0100644" "$RAW_SYS" >/dev/null 2>&1 || true
    rm -f "$DF_PARA_TMP"
fi
# Ensure system/etc/param/ohos.para reports tablet deviceType/characteristics so SceneBoard uses tablet layout
# even if build.sh was invoked without --device-type tablet
OHOS_PARA_TMP="${OUT_DIR}/ohos.para"
if debugfs -R "dump system/etc/param/ohos.para ${OHOS_PARA_TMP}" "$RAW_SYS" >/dev/null 2>&1 && [ -f "$OHOS_PARA_TMP" ]; then
    sed -i 's/^const\.product\.devicetype=.*/const.product.devicetype=tablet/' "$OHOS_PARA_TMP"
    sed -i 's/^const\.build\.characteristics=.*/const.build.characteristics=tablet/' "$OHOS_PARA_TMP"
    debugfs -w -R "rm system/etc/param/ohos.para" "$RAW_SYS" >/dev/null 2>&1 || true
    debugfs -w -R "write ${OHOS_PARA_TMP} system/etc/param/ohos.para" "$RAW_SYS" >/dev/null 2>&1 || true
    debugfs -w -R "set_inode_field system/etc/param/ohos.para mode 0100644" "$RAW_SYS" >/dev/null 2>&1 || true
    debugfs -w -R "set_inode_field system/etc/param/ohos.para uid 0" "$RAW_SYS" >/dev/null 2>&1 || true
    debugfs -w -R "set_inode_field system/etc/param/ohos.para gid 0" "$RAW_SYS" >/dev/null 2>&1 || true
    rm -f "$OHOS_PARA_TMP"
    if debugfs -R "cat system/etc/param/ohos.para" "$RAW_SYS" 2>/dev/null | grep -q "^const.product.devicetype=tablet$"; then
        echo "  [OK] system/etc/param/ohos.para set to tablet (devicetype + characteristics)"
    else
        echo "  [MISSING!!] system/etc/param/ohos.para failed to set devicetype=tablet" >&2
        exit 1
    fi
fi
# Stage latest display_manager_config.xml into system.img
DISP_CFG="${PORT_WORK}/vendor_oneplus/pad3pro/window_config/display_manager_config.xml"
if [ -f "$DISP_CFG" ]; then
    debugfs -w -R "rm system/etc/window/resources/display_manager_config.xml" "$RAW_SYS" >/dev/null 2>&1 || true
    debugfs -w -R "write ${DISP_CFG} system/etc/window/resources/display_manager_config.xml" "$RAW_SYS" >/dev/null 2>&1
    debugfs -w -R "set_inode_field system/etc/window/resources/display_manager_config.xml mode 0100644" "$RAW_SYS" >/dev/null 2>&1
    debugfs -w -R "set_inode_field system/etc/window/resources/display_manager_config.xml uid 0" "$RAW_SYS" >/dev/null 2>&1
    debugfs -w -R "set_inode_field system/etc/window/resources/display_manager_config.xml gid 0" "$RAW_SYS" >/dev/null 2>&1
fi
# Replace unreachable default DNS (114.114.114.114 / 8.8.8.8) in system/etc/resolv.conf
# used by libcurl/c-ares (@ohos.net.http) with reachable AliDNS + DNSPod servers.
RESOLV_TMP="${OUT_DIR}/resolv.conf"
cat > "$RESOLV_TMP" <<'EOF'
nameserver 223.5.5.5
nameserver 223.6.6.6
nameserver 119.29.29.29
EOF
debugfs -w -R "rm system/etc/resolv.conf" "$RAW_SYS" >/dev/null 2>&1 || true
debugfs -w -R "write ${RESOLV_TMP} system/etc/resolv.conf" "$RAW_SYS" >/dev/null 2>&1
debugfs -w -R "set_inode_field system/etc/resolv.conf mode 0100644" "$RAW_SYS" >/dev/null 2>&1
debugfs -w -R "set_inode_field system/etc/resolv.conf uid 0" "$RAW_SYS" >/dev/null 2>&1
debugfs -w -R "set_inode_field system/etc/resolv.conf gid 0" "$RAW_SYS" >/dev/null 2>&1
rm -f "$RESOLV_TMP"
# Force SELINUX=permissive in system/etc/selinux/config for bring-up
SELINUX_CFG_TMP="${OUT_DIR}/selinux_config"
if debugfs -R "stat system/etc/selinux/config" "$RAW_SYS" 2>&1 | grep -q "Inode:"; then
    debugfs -R "dump system/etc/selinux/config ${SELINUX_CFG_TMP}" "$RAW_SYS" >/dev/null 2>&1 || true
    if [ -f "$SELINUX_CFG_TMP" ]; then
        sed -i 's/^SELINUX=.*/SELINUX=permissive/' "$SELINUX_CFG_TMP"
        debugfs -w -R "rm system/etc/selinux/config" "$RAW_SYS" >/dev/null 2>&1 || true
        debugfs -w -R "write ${SELINUX_CFG_TMP} system/etc/selinux/config" "$RAW_SYS" >/dev/null 2>&1 || true
        debugfs -w -R "set_inode_field system/etc/selinux/config mode 0100644" "$RAW_SYS" >/dev/null 2>&1 || true
        debugfs -w -R "set_inode_field system/etc/selinux/config uid 0" "$RAW_SYS" >/dev/null 2>&1 || true
        debugfs -w -R "set_inode_field system/etc/selinux/config gid 0" "$RAW_SYS" >/dev/null 2>&1 || true
        echo "  [OK] system/etc/selinux/config set to SELINUX=permissive"
        rm -f "$SELINUX_CFG_TMP"
    fi
fi
# Prevent teecd from crash-looping on SM8850 (no Huawei/TrustZone /dev/tc_ns_client)
debugfs -w -R "rm system/etc/init/teecd.cfg" "$RAW_SYS" >/dev/null 2>&1 || true
# Upstream base/startup/init/services/etc/BUILD.gn sets install_enable=false on passwd & group
# whenever init_extra_static_modules != "" (our super_lp_init). Always ensure both are present!
for ugf in passwd group; do
    src_ug="${OHOS_ROOT}/base/startup/init/services/etc/${ugf}"
    if [ -f "$src_ug" ]; then
        debugfs -w -R "rm system/etc/${ugf}" "$RAW_SYS" >/dev/null 2>&1 || true
        debugfs -w -R "write ${src_ug} system/etc/${ugf}" "$RAW_SYS" >/dev/null 2>&1
        debugfs -w -R "set_inode_field system/etc/${ugf} mode 0100644" "$RAW_SYS" >/dev/null 2>&1
        debugfs -w -R "set_inode_field system/etc/${ugf} uid 0" "$RAW_SYS" >/dev/null 2>&1
        debugfs -w -R "set_inode_field system/etc/${ugf} gid 0" "$RAW_SYS" >/dev/null 2>&1
    fi
done
e2fsck -fy "$RAW_SYS" >/dev/null 2>&1 || true
echo "Staged system.img SceneBoard check:"
for sp in \
    system/etc/passwd \
    system/etc/group \
    system/app/SceneBoard/SceneBoard.hap \
    system/app/com.ohos.filemanager/FileManager.hap \
    system/app/com.ohos.floatingnavigation/Floatingnavigation.hap \
    system/etc/systemui/poweroff_config.json \
    system/etc/scb_effect_config/gesture_navigation_setting.json \
    system/etc/window/resources/window_manager_config.xml; do
    if debugfs -R "stat ${sp}" "$RAW_SYS" 2>&1 | grep -q "Inode:"; then
        sz=$(debugfs -R "stat ${sp}" "$RAW_SYS" 2>/dev/null | awk '/Size:/{for(i=1;i<=NF;i++) if($i=="Size:") {print $(i+1); exit}}')
        echo "  [OK] ${sp} (${sz} B)"
    else
        echo "  [MISSING!!] ${sp}" >&2
        exit 1
    fi
done

EXTRA_PART_ARGS=()
if [ -f "$VENDOR_DLKM_IMG" ]; then
    echo "Including stock vendor_dlkm_a.img in super.img"
    EXTRA_PART_ARGS+=(--partition "vendor_dlkm=${VENDOR_DLKM_IMG}")
fi

echo "=== [5/5] Building super.img (Android LP v10.2, sparse for fastboot) ==="
python3 "$MKSUPER" \
    --device-size "$SUPER_DEVICE_SIZE" \
    --metadata-size 65536 \
    --metadata-slots 2 \
    --group ohos_dynamic_partitions \
    --slot-suffix _a \
    --partition "system=${RAW_SYS}" \
    --partition "vendor=${VENDOR_STAGED}" \
    --partition "sys_prod=${RAW_SP}" \
    --partition "chip_prod=${RAW_CP}" \
    "${EXTRA_PART_ARGS[@]}" \
    --output "${OUT_DIR}/super.raw.img"

img2simg "${OUT_DIR}/super.raw.img" "${OUT_DIR}/super.img"
rm -f "${OUT_DIR}/super.raw.img" "${OUT_DIR}/vendor_staged.img" \
      "${OUT_DIR}/system_raw.img" "${OUT_DIR}/sys_prod_raw.img" "${OUT_DIR}/chip_prod_raw.img" \
      "${OUT_DIR}/libGLESv1_impl.so" "${OUT_DIR}/libGLESv2_impl.so"

echo "=== All flashable images ready in ${OUT_DIR} ==="
ls -lh "${OUT_DIR}/boot.img" "${OUT_DIR}/init_boot.img" "${OUT_DIR}/super.img"
