#!/usr/bin/env bash
# Fast, resumable, multi-stream image puller from remote build server (ohctf@100.63.0.183).
# Strategy:
#   1. Remote 60-core multi-threaded xz (-T0 -3) compression (~3.5-4.5x size reduction on super.img).
#   2. Parallel multi-connection SSH chunked transfer (8 independent TCP flows, resumable per chunk).
#   3. Full SHA-256 verification + local multi-threaded xz decompression.
#   4. Optional --delta mode using rsync (-z --inplace --partial) when updating an existing local super.img.
set -euo pipefail

REMOTE="${REMOTE:-ohctf@100.63.0.183}"
REMOTE_DIR="${REMOTE_DIR:-/home/ohctf/port_work/out_pad3pro_flash}"
LOCAL_DIR="${1:-/home/vink/pad3pro_ohos_flash}"
STREAMS="${STREAMS:-8}"
MODE="${2:-full}" # full | delta

mkdir -p "$LOCAL_DIR"

if [ "$MODE" = "delta" ]; then
    echo "=== [DELTA MODE] rsync incremental compressed sync -> ${LOCAL_DIR} ==="
    rsync -avz --compress-level=6 --partial --inplace --progress \
        "${REMOTE}:${REMOTE_DIR}/boot.img" \
        "${REMOTE}:${REMOTE_DIR}/init_boot.img" \
        "${REMOTE}:${REMOTE_DIR}/super.img" \
        "${LOCAL_DIR}/"
    exit 0
fi

echo "=== [1/4] Compressing images on remote with multi-threaded xz (-T0 -3) ==="
ssh "$REMOTE" "set -e
cd '${REMOTE_DIR}'
for f in boot.img init_boot.img super.img; do
    if [ ! -f \"\$f\" ]; then
        echo \"[ERROR] Missing \${f} on remote\" >&2
        exit 1
    fi
    if [ ! -f \"\${f}.xz\" ] || [ \"\$f\" -nt \"\${f}.xz\" ]; then
        echo \"  Compressing \${f}...\"
        xz -T0 -3 -k -f \"\$f\"
    fi
done
sha256sum boot.img init_boot.img super.img boot.img.xz init_boot.img.xz super.img.xz > SHA256SUMS
ls -lh boot.img* init_boot.img* super.img*
"

echo "=== [2/4] Fetching SHA256SUMS and small boot/init_boot archives ==="
scp -q "${REMOTE}:${REMOTE_DIR}/SHA256SUMS" "${LOCAL_DIR}/SHA256SUMS"
rsync -a --partial --progress \
    "${REMOTE}:${REMOTE_DIR}/boot.img.xz" \
    "${REMOTE}:${REMOTE_DIR}/init_boot.img.xz" \
    "${LOCAL_DIR}/"

echo "=== [3/4] Downloading super.img.xz via ${STREAMS} parallel resumable SSH streams ==="
python3 - "$REMOTE" "${REMOTE_DIR}/super.img.xz" "${LOCAL_DIR}/super.img.xz" "$STREAMS" << "PY"
import os, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor

remote, rpath, lpath, streams = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
total = int(subprocess.check_output(["ssh", remote, f"stat -c%s '{rpath}'"], text=True).strip())
print(f"Remote super.img.xz size: {total / (1024*1024):.1f} MiB ({total} bytes)")

if os.path.exists(lpath) and os.path.getsize(lpath) == total:
    print("Local super.img.xz already matches exact remote size, skipping download.")
    sys.exit(0)

chunk_dir = lpath + ".parts"
os.makedirs(chunk_dir, exist_ok=True)
chunk_size = (total + streams - 1) // streams

def fetch_chunk(idx):
    start = idx * chunk_size
    end = min(total, start + chunk_size)
    if start >= end:
        return idx, 0
    want = end - start
    part_path = os.path.join(chunk_dir, f"part_{idx:02d}")
    for attempt in range(1, 6):
        have = os.path.getsize(part_path) if os.path.exists(part_path) else 0
        if have == want:
            return idx, want
        if have > want:
            os.remove(part_path)
            have = 0
        cur_start = start + have
        rem = want - have
        py_reader = (
            f"import sys; f=open({rpath!r},'rb'); f.seek({cur_start}); "
            f"rem={rem}\n"
            "while rem>0:\n"
            " d=f.read(min(1048576,rem))\n"
            " if not d: break\n"
            " sys.stdout.buffer.write(d); rem-=len(d)\n"
        )
        cmd = [
            "ssh", "-o", "ControlMaster=no", "-o", "Compression=no",
            "-o", "ServerAliveInterval=15", remote, "python3", "-c", py_reader
        ]
        p = subprocess.Popen(cmd, stdout=subprocess.PIPE)
        mode = "ab" if have > 0 else "wb"
        with open(part_path, mode) as out:
            while True:
                buf = p.stdout.read(1048576)
                if not buf:
                    break
                out.write(buf)
        rc = p.wait()
        if rc == 0 and os.path.getsize(part_path) == want:
            print(f"  [chunk {idx+1}/{streams}] done ({want/(1024*1024):.1f} MiB)", flush=True)
            return idx, want
        print(f"  [chunk {idx+1}/{streams}] retry {attempt}/5 (have={os.path.getsize(part_path)}/{want})", flush=True)
        time.sleep(2)
    raise RuntimeError(f"Chunk {idx} failed after 5 attempts")

t0 = time.time()
with ThreadPoolExecutor(max_workers=streams) as ex:
    results = list(ex.map(fetch_chunk, range(streams)))
dt = max(time.time() - t0, 0.1)
print(f"Downloaded {total/(1024*1024):.1f} MiB in {dt:.1f}s ({total/(1024*1024)/dt:.2f} MiB/s)")

with open(lpath + ".tmp", "wb") as out:
    for idx in range(streams):
        p = os.path.join(chunk_dir, f"part_{idx:02d}")
        if os.path.exists(p):
            with open(p, "rb") as src:
                while True:
                    b = src.read(4 * 1024 * 1024)
                    if not b:
                        break
                    out.write(b)
os.replace(lpath + ".tmp", lpath)
for idx in range(streams):
    p = os.path.join(chunk_dir, f"part_{idx:02d}")
    if os.path.exists(p):
        os.remove(p)
os.rmdir(chunk_dir)
PY

echo "=== [4/4] Verifying SHA-256 and decompressing locally ==="
cd "$LOCAL_DIR"
grep '\.xz$' SHA256SUMS | sha256sum -c -
for f in boot.img init_boot.img super.img; do
    echo "  Decompressing ${f}.xz..."
    xz -T0 -d -f -k "${f}.xz"
done
grep -v '\.xz$' SHA256SUMS | sha256sum -c -
ls -lh boot.img init_boot.img super.img
echo "=== All flash images verified and ready in ${LOCAL_DIR} ==="
