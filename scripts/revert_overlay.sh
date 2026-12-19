#!/usr/bin/env bash
# Run ON REMOTE DEV SERVER: cleanly revert all overlay symlinks and patch branches
# so /home/ohctf/qcom_oplus_oh7 returns to 100% clean upstream state.
set -euo pipefail

OHOS_ROOT="${OHOS_ROOT:-/home/ohctf/qcom_oplus_oh7}"
PORT_WORK="${PORT_WORK:-/home/ohctf/port_work}"
OVERLAY_BRANCH="port/sm8850-overlay"

REPO_LINKS=(
    "device/soc/qualcomm"
    "device/board/oneplus"
    "vendor/oneplus"
)

echo "=== [1/2] Removing overlay symlinks ==="
for dst_rel in "${REPO_LINKS[@]}"; do
    dst_path="${OHOS_ROOT}/${dst_rel}"
    if [ -L "$dst_path" ]; then
        rm "$dst_path"
        echo "[UNLINK] $dst_rel"
    fi
done

echo "=== [2/2] Reverting patched upstream repos to recorded baseSha ==="
PATCH_ROOT="${PORT_WORK}/port_infra/patches"
if [ -d "$PATCH_ROOT" ]; then
    while IFS= read -r -d '' patch_dir; do
        rel_repo="${patch_dir#${PATCH_ROOT}/}"
        target_repo="${OHOS_ROOT}/${rel_repo}"
        [ ! -e "$target_repo/.git" ] && continue

        cur_branch=$(git -C "$target_repo" rev-parse --abbrev-ref HEAD)
        if [ "$cur_branch" = "$OVERLAY_BRANCH" ]; then
            base_sha=$(git -C "$target_repo" config --get ohosport.baseSha || true)
            if [ -z "$base_sha" ]; then
                echo "[ERROR] Missing ohosport.baseSha in $rel_repo" >&2
                exit 1
            fi
            git -C "$target_repo" am --abort 2>/dev/null || true
            git -C "$target_repo" checkout --detach "$base_sha"
            git -C "$target_repo" branch -D "$OVERLAY_BRANCH"
            git -C "$target_repo" config --unset ohosport.baseSha || true
            echo "[REVERT] $rel_repo -> $base_sha"
        fi
    done < <(find "$PATCH_ROOT" -mindepth 1 -type d -print0)
fi
echo "=== Revert complete ==="
