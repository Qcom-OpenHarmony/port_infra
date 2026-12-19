#!/usr/bin/env bash
# Check whether /home/ohctf/qcom_oplus_oh7 has any dirty upstream repositories.
set -euo pipefail

REMOTE_HOST="${REMOTE_HOST:-ohctf@100.63.0.183}"
OHOS_ROOT="${OHOS_ROOT:-/home/ohctf/qcom_oplus_oh7}"

run_check() {
    cd "$OHOS_ROOT"
    if [ ! -d .repo ]; then
        echo "[WARN] $OHOS_ROOT is not initialized with repo yet."
        exit 0
    fi
    dirty_out=$(repo status -j8 2>/dev/null | grep -v '^nothing to commit' | sed '/^$/d' || true)
    if [ -z "$dirty_out" ]; then
        echo "[CLEAN] $OHOS_ROOT has zero dirty upstream repositories."
    else
        echo "[STATUS] Non-clean repos in $OHOS_ROOT:"
        echo "$dirty_out"
        exit 2
    fi
}

if [ "${1:-}" = "--local" ]; then
    run_check
else
    ssh "$REMOTE_HOST" "OHOS_ROOT='$OHOS_ROOT' bash -s" <<'EOF'
set -euo pipefail
cd "$OHOS_ROOT"
if [ ! -d .repo ]; then
    echo "[WARN] $OHOS_ROOT is not initialized with repo yet."
    exit 0
fi
dirty_out=$(repo status -j8 2>&1 || true)
if [ -z "$dirty_out" ]; then
    echo "[CLEAN] $OHOS_ROOT has zero dirty upstream repositories."
else
    echo "[STATUS] Non-clean repos in $OHOS_ROOT:"
    echo "$dirty_out"
    exit 2
fi
EOF
fi
