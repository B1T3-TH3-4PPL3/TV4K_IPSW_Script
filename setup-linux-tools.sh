#!/usr/bin/env bash
# Builds the two external tools makeipsw_linux.sh relies on, and drops them
# into ./Linux/ next to this repo's other bundled binaries:
#
#   Linux/ota     - rec0de/apple-ota, patched for OTA_PREFIX + raw-chunk buffer growth
#   Linux/hfstar  - 0x09/hfsfuse's hfstar, built with libarchive for HFS+ decompression
#
# Run this once from the repo root: tools/setup-linux-tools.sh
#
# Why these aren't committed as prebuilt binaries: their upstream licenses
# haven't been checked against this repo's BSD-3-Clause, so we build them
# from source on each machine instead of redistributing compiled copies.

set -euo pipefail

ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
WORK="${SETUP_WORK_DIR:-$(mktemp -d)}"
mkdir -p "$ROOT/Linux"

echo "=== Installing build dependencies (apt) ==="
sudo apt update -y
sudo apt install -y git build-essential libarchive-dev zlib1g-dev libfuse3-dev \
    libutf8proc-dev pkg-config hfsprogs

echo "=== Building ota (rec0de/apple-ota) ==="
cd "$WORK"
if [ ! -d apple-ota ]; then
    git clone https://github.com/rec0de/apple-ota
fi
cd apple-ota

# Patch 1: let the extraction prefix be overridden instead of the hard-coded
# /tmp/fs/, so AA_EXTRACT can unpack straight into the target rootfs dir.
if ! grep -q OTA_PREFIX ota.c; then
    sed -i 's|char \* prefix = "/tmp/fs/";|char * prefix = getenv("OTA_PREFIX") ? getenv("OTA_PREFIX") : "/tmp/fs/";|' ota.c
fi

# Patch 2: upstream bug — the output buffer is only grown in the XZ-decompress
# branch. OTAs with raw (uncompressed) pbzx chunks larger than the initial
# buffer overflow it and crash. Grow the buffer in the raw-copy branch too.
if ! grep -q 'raw chunks can be many MB each' ota.c; then
    python3 - <<'PYPATCH'
path = "ota.c"
src = open(path).read()

old = '''        if (memcmp(buf, "\\xfd""7zXZ", 6)) {
            warn++;
            fprintf(stderr, "Warning: Can't find XZ header at offset 0x%x. Instead have 0x%x(?).. This is likely not XZ data.\\n",
                (buf - pbzxData),
                ( * (uint32_t * ) buf));

            // Treat as uncompressed
            // UNCOMMENT THIS to handle uncomp XZ too..
            memcpy(returned + (returnedSize - available), buf, length);

            totalSize += length;
            available -= length;
        }'''

new = '''        if (memcmp(buf, "\\xfd""7zXZ", 6)) {
            warn++;
            fprintf(stderr, "Warning: Can't find XZ header at offset 0x%x. Instead have 0x%x(?).. This is likely not XZ data.\\n",
                (buf - pbzxData),
                ( * (uint32_t * ) buf));

            // Treat as uncompressed. Grow the output buffer first: unlike the
            // XZ-decompress branch below, raw chunks can be many MB each, and
            // without this check 'available' goes negative and memcpy writes
            // past the end of 'returned' (heap corruption / SIGSEGV).
            while ((long)length > available) {
                size_t used = returnedSize - available;
                returnedSize += 10 * OUT_BUFSIZE;
                available += 10 * OUT_BUFSIZE;
                char * new_buf = malloc(returnedSize);
                if (!new_buf) { fprintf(stderr, "ERROR!\\n"); exit(1); }
                memcpy(new_buf, returned, used);
                free(returned);
                returned = new_buf;
            }

            memcpy(returned + (returnedSize - available), buf, length);

            totalSize += length;
            available -= length;
        }'''

if old not in src:
    raise SystemExit("ota.c upstream text has changed; patch markers not found. Apply the fix manually (see README/tools/setup-linux-tools.sh).")
open(path, "w").write(src.replace(old, new))
print("ota.c patched")
PYPATCH
fi

make
cp ota "$ROOT/Linux/ota"
echo "-> $ROOT/Linux/ota"

echo "=== Building hfstar (0x09/hfsfuse) ==="
cd "$WORK"
if [ ! -d hfsfuse ]; then
    git clone --recursive https://github.com/0x09/hfsfuse
fi
cd hfsfuse
make clean >/dev/null 2>&1 || true
make config
make
cp hfstar "$ROOT/Linux/hfstar"
echo "-> $ROOT/Linux/hfstar"

chmod +x "$ROOT/Linux/ota" "$ROOT/Linux/hfstar"
echo
echo "Done. Run ./makeipsw_linux.sh --check to verify."
