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
            git -C "$target_repo" am --3way "$p"
        done
    done < <(find "$PATCH_ROOT" -mindepth 1 -type d -print0)
fi
echo "=== [3/3] Generating product-scoped compile_standard_whitelist.json in out/products_ext ==="
python3 - "$OHOS_ROOT" << "PY"
import json, os, sys
ohos_root = sys.argv[1]
src = os.path.join(ohos_root, "build/compile_standard_whitelist.json")
dst = os.path.join(ohos_root, "out/products_ext/pad3pro/compile_standard_whitelist.json")
if os.path.isfile(src):
    with open(src) as f:
        data = json.load(f)
    lst = data.setdefault("deps_added_external_part_module", [])
    for entry in (
        "//base/startup/init/services/init/standard:init",
        "//base/startup/init/services/init/standard:init_early",
    ):
        if entry not in lst:
            lst.append(entry)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    with open(dst, "w") as f:
        json.dump(data, f, indent=2)
    print("[OK]   out/products_ext/pad3pro/compile_standard_whitelist.json ready")
PY
echo "=== Overlay applied cleanly ==="
