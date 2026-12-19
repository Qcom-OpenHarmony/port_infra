#!/usr/bin/env bash
# Sync independent local Git sub-repositories to remote dev server /home/ohctf/port_work/
# Rule: NEVER sync directly into /home/ohctf/qcom_oplus_oh7!
set -euo pipefail

LOCAL_WS="/home/vink/device_qcom_ohos_oneplus"
REMOTE_HOST="${REMOTE_HOST:-ohctf@100.63.0.183}"
REMOTE_WORK="${REMOTE_WORK:-/home/ohctf/port_work}"

# Optional filter: pass repo names as args, or sync all detected git sub-repos
if [ "$#" -gt 0 ]; then
    REPOS=("$@")
else
    REPOS=()
    for d in "$LOCAL_WS"/*/; do
        [ -d "${d}.git" ] && REPOS+=("$(basename "$d")")
    done
fi

if [ "${#REPOS[@]}" -eq 0 ]; then
    echo "No independent Git sub-repositories found under $LOCAL_WS" >&2
    exit 1
fi

ssh "$REMOTE_HOST" "mkdir -p '$REMOTE_WORK'"

for repo in "${REPOS[@]}"; do
    src="$LOCAL_WS/$repo"
    if [ ! -d "$src/.git" ]; then
        echo "[ERROR] $src is NOT a Git repository! Refusing to sync." >&2
        exit 1
    fi
    if ! git -C "$src" rev-parse --verify HEAD >/dev/null 2>&1; then
        echo "[SKIP] $repo has no commits yet. Commit first before syncing."
        continue
    fi
    dirty=$(git -C "$src" status --porcelain)
    if [ -n "$dirty" ]; then
        echo "[WARN] $repo has uncommitted changes; only committed HEAD will be pushed via Git."
    fi

    branch=$(git -C "$src" rev-parse --abbrev-ref HEAD)
    head_sha=$(git -C "$src" rev-parse HEAD)
    remote_dir="$REMOTE_WORK/$repo"

    echo "==> Syncing $repo ($branch @ ${head_sha:0:12}) -> $REMOTE_HOST:$remote_dir"
    ssh "$REMOTE_HOST" "
        set -e
        if [ ! -d '$remote_dir/.git' ]; then
            mkdir -p '$remote_dir'
            git -C '$remote_dir' init -b '$branch'
            git -C '$remote_dir' config receive.denyCurrentBranch updateInstead
        else
            git -C '$remote_dir' config receive.denyCurrentBranch updateInstead
        fi
    "
    git -C "$src" push --force "ssh://${REMOTE_HOST}${remote_dir}" "HEAD:refs/heads/${branch}"
    remote_sha=$(ssh "$REMOTE_HOST" "git -C '$remote_dir' rev-parse HEAD")
    if [ "$head_sha" != "$remote_sha" ]; then
        echo "[ERROR] SHA mismatch for $repo: local=$head_sha remote=$remote_sha" >&2
        exit 1
    fi
    echo "    OK: remote HEAD verified ($remote_sha)"
done
