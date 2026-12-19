#!/usr/bin/env bash
# Read-only hardware & partition info dumper for OnePlus Pad 3 Pro (Android + KSU su)
# Saves text reports to a directory outside Git (default: /tmp/pad3pro_hw_dump)
set -euo pipefail

OUT_DIR="${1:-/tmp/pad3pro_hw_dump}"
mkdir -p "$OUT_DIR"

echo "=== Checking ADB device ==="
adb devices -l
adb get-state

echo "=== Dumping props, uname, cmdline, DT ==="
adb shell su -c '
echo "--- UNAME ---"; uname -a
echo "--- GETPROP ---"; getprop
' > "$OUT_DIR/props.txt"

adb shell su -c '
echo "--- DT MODEL ---"; tr "\0" "\n" < /proc/device-tree/model 2>/dev/null
echo "--- DT COMPAT ---"; tr "\0" "\n" < /proc/device-tree/compatible 2>/dev/null
echo "--- CMDLINE ---"; cat /proc/cmdline
' > "$OUT_DIR/dt_cmdline.txt"

echo "=== Dumping partition layout & lpdump ==="
adb shell su -c '
echo "--- BY-NAME ---"; ls -la /dev/block/by-name/
echo "--- SIZES ---"
for p in super boot_a boot_b init_boot_a vendor_boot_a dtbo_a vendor_kernel_boot_a vbmeta_a vbmeta_system_a userdata metadata misc; do
  dev=$(readlink -f /dev/block/by-name/$p 2>/dev/null || true)
  [ -b "$dev" ] && echo "$p ($dev): $(blockdev --getsize64 $dev) bytes"
done
echo "--- LPDUMP ---"
lpdump 2>&1 || true
' > "$OUT_DIR/partitions_lpdump.txt"

echo "=== Dumping display, touch, USB, GPU, camera, modules ==="
adb shell su -c '
echo "--- DRM ---"; ls -la /sys/class/drm /dev/dri 2>&1
for f in /sys/class/drm/*/modes; do echo "[$f]"; cat "$f" 2>/dev/null; done
echo "--- DUMPSYS DISPLAY ---"; dumpsys display 2>/dev/null | grep -E "DisplayModeRecord|mDisplayInfo|supportedModes|activeMode|mRefreshRate" | head -n 40
echo "--- INPUT ---"; cat /proc/bus/input/devices
echo "--- UDC ---"; ls -la /sys/class/udc
echo "--- USB GADGET ---"; ls -la /config/usb_gadget/g1 /config/usb_gadget/g1/functions 2>/dev/null || true
echo "--- KGSL ---"; ls -la /dev/kgsl* /sys/class/kgsl/kgsl-3d0/ 2>&1
for f in gpu_model gpu_id gpu_available_frequencies; do
  [ -r "/sys/class/kgsl/kgsl-3d0/$f" ] && echo "$f=$(cat /sys/class/kgsl/kgsl-3d0/$f)"
done
echo "--- FIRMWARE ---"
ls -la /vendor/firmware/ /vendor/firmware_mnt/image/ 2>/dev/null | grep -iE "a8|gen8|gmu|sqe|zap|gpu|ipa|adsp|cdsp|slpi|cam|touch|panel" || true
echo "--- VIDEO4LINUX ---"
for v in /sys/class/video4linux/video*/name; do echo "$v: $(cat $v 2>/dev/null)"; done
echo "--- LSMOD ---"; lsmod
' > "$OUT_DIR/peripherals.txt"

echo "=== Dumping /proc/config.gz ==="
adb shell su -c 'cat /proc/config.gz' > "$OUT_DIR/config.gz" && gunzip -f "$OUT_DIR/config.gz" || true

echo "=== Dumping fstab files ==="
adb shell su -c '
for f in /vendor/etc/fstab* /odm/etc/fstab* /system/etc/fstab*; do
  [ -f "$f" ] && echo "=== $f ===" && cat "$f"
done
' > "$OUT_DIR/fstabs.txt"

echo "=== Done! Files saved to $OUT_DIR ==="
ls -lh "$OUT_DIR"
