#!/usr/bin/env bash
# Run ON REMOTE DEV SERVER (or via ssh): apply symlinks for owned repos + reversible patch queue.
# Guarantees /home/ohctf/qcom_oplus_oh7 can be cleanly reverted via revert_overlay.sh.
set -euo pipefail

OHOS_ROOT="${OHOS_ROOT:-/home/ohctf/qcom_oplus_oh7}"
PORT_WORK="${PORT_WORK:-/home/ohctf/port_work}"
OVERLAY_BRANCH="port/sm8850-overlay"

# Map: "<local_repo_name>:<ohos_relative_target_path>"
REPO_LINKS=(
    "device_soc_qualcomm:device/soc/qualcomm"
    "device_board_oneplus:device/board/oneplus"
    "vendor_oneplus:vendor/oneplus"
)

echo "=== [1/2] Linking owned repositories into $OHOS_ROOT ==="
for mapping in "${REPO_LINKS[@]}"; do
    src_name="${mapping%%:*}"
    dst_rel="${mapping##*:}"
    src_path="${PORT_WORK}/${src_name}"
    dst_path="${OHOS_ROOT}/${dst_rel}"

    if [ ! -d "$src_path/.git" ]; then
        echo "[SKIP] $src_path not present yet"
        continue
    fi

    mkdir -p "$(dirname "$dst_path")"
    if [ -L "$dst_path" ]; then
        cur_target=$(readlink -f "$dst_path")
        if [ "$cur_target" = "$(readlink -f "$src_path")" ]; then
            echo "[OK]   $dst_rel -> $src_path (already linked)"
            continue
        fi
        rm "$dst_path"
    elif [ -e "$dst_path" ]; then
        echo "[ERROR] $dst_path already exists and is not a symlink! Refusing to overwrite." >&2
        exit 1
    fi
    ln -s "$src_path" "$dst_path"
    echo "[LINK] $dst_rel -> $src_path"
done

echo "=== [2/2] Applying patch queue from ${PORT_WORK}/port_infra/patches ==="
PATCH_ROOT="${PORT_WORK}/port_infra/patches"
if [ -d "$PATCH_ROOT" ]; then
    while IFS= read -r -d '' patch_dir; do
        rel_repo="${patch_dir#${PATCH_ROOT}/}"
        if [ "$rel_repo" = "hexagonrpc" ]; then
            echo "[SKIP] External standalone repo patch: $rel_repo"
            continue
        fi
        target_repo="${OHOS_ROOT}/${rel_repo}"
        mapfile -t patches < <(find "$patch_dir" -maxdepth 1 -name '*.patch' | sort)
        [ "${#patches[@]}" -eq 0 ] && continue

        if [ ! -d "$target_repo/.git" ] && [ ! -f "$target_repo/.git" ]; then
            echo "[ERROR] Target OHOS repo not found: $target_repo" >&2
            exit 1
        fi

        echo "==> Patching $rel_repo (${#patches[@]} patches)"
        if [ -n "$(git -C "$target_repo" status --porcelain)" ]; then
            echo "[ERROR] Upstream repo $rel_repo is dirty! Aborting." >&2
            exit 1
        fi

        # Record original upstream HEAD if not already on overlay branch
        cur_branch=$(git -C "$target_repo" rev-parse --abbrev-ref HEAD)
        if [ "$cur_branch" = "$OVERLAY_BRANCH" ]; then
            echo "    Resetting existing $OVERLAY_BRANCH to upstream base before re-applying"
            base_ref=$(git -C "$target_repo" config --get ohosport.baseSha)
            git -C "$target_repo" reset --hard "$base_ref"
        else
            base_sha=$(git -C "$target_repo" rev-parse HEAD)
            git -C "$target_repo" checkout -B "$OVERLAY_BRANCH" "$base_sha"
            git -C "$target_repo" config ohosport.baseSha "$base_sha"
        fi

        for p in "${patches[@]}"; do
            echo "    Applying $(basename "$p")"
            git -C "$target_repo" am --3way --keep-cr "$p"
        done
    done < <(find "$PATCH_ROOT" -mindepth 1 -type d -print0)
fi
echo "=== [3/3] Generating product-scoped deps_guard & compile_standard_whitelist rules in out/products_ext ==="
python3 - "$OHOS_ROOT" "$PORT_WORK/port_infra/deps_guard/pad3pro_overrides.json" << "PY"
import json, os, shutil, sys

ohos_root, overrides_path = sys.argv[1], sys.argv[2]
ext_root = os.path.join(ohos_root, "out/products_ext/pad3pro")
os.makedirs(ext_root, exist_ok=True)

with open(overrides_path) as f:
    overrides = json.load(f)

# 1. compile_standard_whitelist.json
csw_src = os.path.join(ohos_root, "build/compile_standard_whitelist.json")
csw_dst = os.path.join(ext_root, "compile_standard_whitelist.json")
if os.path.isfile(csw_src):
    with open(csw_src) as f:
        data = json.load(f)
    for key, entries in overrides.get("compile_standard_whitelist", {}).items():
        lst = data.setdefault(key, [])
        for entry in entries:
            if entry not in lst:
                lst.append(entry)
    with open(csw_dst, "w") as f:
        json.dump(data, f, indent=2)
    print("[OK]   out/products_ext/pad3pro/compile_standard_whitelist.json ready")

# 2. deps_guard rules (copy upstream base + apply minimal pad3pro overrides)
rules_src = os.path.join(ohos_root, "developtools/integration_verification/tools/deps_guard/rules")
if os.path.isdir(rules_src):
    for sub in ("ChipsetSDK", "ChipsetsdkSP", "LLndk", "Passthrough"):
        src_sub = os.path.join(rules_src, sub)
        dst_sub = os.path.join(ext_root, sub)
        if not os.path.isdir(src_sub):
            continue
        os.makedirs(dst_sub, exist_ok=True)
        for fn in os.listdir(src_sub):
            if fn.endswith(".json"):
                shutil.copy2(os.path.join(src_sub, fn), os.path.join(dst_sub, fn))

    cs_path = os.path.join(ext_root, "ChipsetSDK/chipsetsdk_info.json")
    if os.path.isfile(cs_path):
        with open(cs_path) as f:
            cs_list = json.load(f)
        existing = {item.get("so_file_name") for item in cs_list}
        for item in overrides.get("chipsetsdk_info", []):
            if item.get("so_file_name") not in existing:
                cs_list.append(item)
        with open(cs_path, "w") as f:
            json.dump(cs_list, f, indent=4)

    wl_src = os.path.join(rules_src, "chipsetsdk_dep_whitelist.json")
    wl_dst = os.path.join(ext_root, "chipsetsdk_dep_whitelist.json")
    if os.path.isfile(wl_src):
        with open(wl_src) as f:
            wl = json.load(f)
        existing = {(x.get("so_file_name"), x.get("dep_file_name")) for x in wl}
        for item in overrides.get("chipsetsdk_dep_whitelist", []):
            key = (item.get("so_file_name"), item.get("dep_file_name"))
            if key not in existing:
                wl.append(item)
        with open(wl_dst, "w") as f:
            json.dump(wl, f, indent=4)
    print("[OK]   out/products_ext/pad3pro deps_guard rules ready")
PY
echo "=== Overlay applied cleanly ==="
