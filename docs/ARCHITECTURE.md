# Architecture Decision Record (ADR) — OnePlus Pad 3 Pro (SM8850) OHOS 7.0 Port

## 1. Confirmed Hardware Profile (from Live Tablet)
- **Device**: OnePlus Pad 3 Pro (`OPD2513` / `OP6547L1`)
- **SoC**: Qualcomm `SM8850P` (Platform: `canoe` / upstream codename: `kaanapali`), aarch64, **4K page size**
- **GPU**: Qualcomm Adreno 840 (Adreno Gen 8)
- **Storage / Dynamic Partitions**:
  - `ro.boot.dynamic_partitions = true`
  - Active slot: `_a` (Virtual A/B capable)
  - Physical `super` block device: `/dev/block/by-name/super -> /dev/block/sda14`
- **Stock Kernel**: Linux `6.12.69-android16-6-...-4k` (GKI 6.12)

## 2. Kernel Baseline Selection (ADR-001)
**Decision**: Use **OnePlusOSS `oneplus/sm8850_b_16.0_pad_3_pro`** (Linux 6.12 GKI + Qualcomm/Oplus SM8850 board DTS, DRM/KMS 144Hz display, touch, USB DWC3, camera, KGSL) as the primary bring-up kernel baseline, augmented with OpenHarmony 7.0 kernel patches (HDF, AccessTokenID, HiLog/HiEvent, HMDFS, Binder config).

### Rationale
1. **144Hz 3392×2400 Display + DSC + Touch + PMIC + USB**: Already validated on this exact board (`OPD2513`) via Qualcomm `msm_drm` (`/dev/dri/card0`), avoiding months of reverse-engineering panel DCS/DSC init sequences and board PMIC wiring on mainline `kaanapali`.
2. **Open-Source GPU (Mesa Turnip + Zink)**:
   - Upstream Mesa (26.x / main) supports **Adreno 840 (`a840` / Gen 8)** in **Turnip** (open-source Vulkan 1.4 driver) with native **KGSL backend (`-Dfreedreno-kmds=kgsl`)** talking directly to `/dev/kgsl-3d0`.
   - OpenHarmony 7.0 `third_party/mesa3d/ohos/build_ohos64.py` already supports `-Dplatforms=ohos -Degl-native-platform=ohos -Dgallium-drivers=zink` (OpenGL ES 3.2 over Vulkan), enabling a **100% open-source user-space GPU stack (Mesa Turnip + Zink)** without waiting for mainline `drm/msm` Adreno 840 + OnePlus Pad 3 Pro panel bring-up.
3. **Super Partition**: Kernel already supports `dm-linear`, `dm-verity`, `ext4`, `erofs`, `f2fs`.

## 3. Super Partition Integration in OH7 (ADR-002)
- OH7 `base/startup/init` already provides `libfs_dm/fs_dm_linear.c` (`FsDmCreateMultiTargetLinearDevice`).
- Missing piece: Android LP (`liblp`) metadata parser in `init_firststage.c` to read `/dev/block/by-name/super`, honor `androidboot.slot_suffix`, and instantiate `/dev/block/mapper/{system,vendor,sys_prod,chip_prod}` via `dm-linear` before `MountRequriedPartitions()`.
- Implementation: A minimal, self-contained C patch under `port_infra/patches/base/startup/init/` (reversible via `revert_overlay.sh`).
- Packaging: Generate `super.img` with `lpmake` matching the exact physical size of `/dev/block/sda14` (from `lpdump`).

## 4. Independent Git Sub-Repositories Layout
All repositories live under `/home/vink/device_qcom_ohos_oneplus/` (workspace root is NOT a Git repo):
- `port_infra/` — Sync/overlay/clean scripts, upstream OHOS patches (`patches/`), docs
- `device_soc_qualcomm/` — Maps to `device/soc/qualcomm` (`sm8850` SoC glue, display/gralloc/gpu integration)
- `device_board_oneplus/` — Maps to `device/board/oneplus` (`pad3pro` board cfg, fstab, usb `hdc`, init, kernel glue)
- `vendor_oneplus/` — Maps to `vendor/oneplus` (`pad3pro` product `config.json`, subsystem/feature defs)
- `kernel_qcom_sm8850/` — Standalone kernel workspace synced from `OnePlusOSS/kernel_manifest` (`oneplus_pad_3_pro.xml`)
- `mesa3d_turnip_ohos/` — Standalone upstream Mesa (Adreno 840 Turnip+KGSL + Zink + OHOS winsys) if OH7's Mesa 25.0.1 lacks `a840`
