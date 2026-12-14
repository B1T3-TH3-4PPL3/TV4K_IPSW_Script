#!/usr/bin/env bash
# Linux (Ubuntu x86_64) port of makeipsw.sh for Apple TV 4K (AppleTV6,2).
# STATUS: WORK IN PROGRESS / COMMUNITY DRAFT. Not tested on hardware.
#
# Usage:
#   ./makeipsw_linux.sh --check
#   ./makeipsw_linux.sh <ota.zip | url> <appletv_hd.ipsw | url>
#
# Required binaries in $BIN (default: ./Linux, x86_64):
#   img4 pzb ldid trustcache asr64_patcher restored_external64_patcher hfstar
#   (hfstar is built from https://github.com/0x09/hfsfuse with libarchive-dev;
#    it reads HFS+ images INCLUDING transparently compressed files)
#   ota  (optional, only for the default AA_EXTRACT; see tools/aa_extract_apple_ota.sh)
#
# Required system packages:
#   python3 unzip zip wget tar hfsprogs (mkfs.hfsplus), libarchive13t64 (runtime of hfstar)
#
# Pluggable hooks:
#   AA_EXTRACT      Command called as: $AA_EXTRACT <payload-file> (cwd = rootfs dir)
#                   Must unpack the OTA payload preserving permissions & symlinks.
#                   Default: tools/aa_extract_apple_ota.sh if $BIN/ota exists.
#   ROOTFS_BUILDER  Command called as: $ROOTFS_BUILDER <rootfs_dir> <template.dmg> <out.dmg> [volume_name]
#                   Must produce a restore-ready APFS rootfs DMG.
#                   (No reliable Linux implementation yet; may be run on a Mac.)
#
# Optional environment:
#   RD_EXTRA_MB     Headroom (MB) added on top of the extracted ramdisk size when
#                   creating the rebuilt HFS+ image (default 12)

set -euo pipefail

die()  { echo "ERROR: $*" >&2; exit 1; }
warn() { echo "WARNING: $*" >&2; }

# ------------------------------------------------------------------ cleanup
# One EXIT trap for everything: temp helper, download dir, and a still-mounted image.
PLH=""
DL_DIR=""
MNT=""

cleanup() {
    local rc=$?
    if [ -n "$MNT" ] && [ -d "$MNT" ]; then
        if mountpoint -q "$MNT" 2>/dev/null; then
            sudo umount "$MNT" 2>/dev/null || sudo umount -l "$MNT" 2>/dev/null || true
        fi
        rmdir "$MNT" 2>/dev/null || true
    fi
    [ -n "$PLH" ] && rm -f "$PLH"
    [ -n "$DL_DIR" ] && rm -rf "$DL_DIR"
    return "$rc"
}
trap cleanup EXIT

# Usage: check_zero_byte_bins <extracted_ramdisk_dir> [binary_name ...]
# Fails if any regular file with one of the given names is empty (0 bytes).
# After hfstar extraction this should never trigger; if it does, the file is
# either genuinely empty in the source or uses an HFS+ compression type that
# hfstar could not decode.
check_zero_byte_bins() {
    local dir="$1"
    shift
    local targets=("$@")
    local empty_files=()
    local bin_name found_path

    if (( ${#targets[@]} == 0 )); then
        targets=("asr" "hdik" "nvram" "syslogd")
    fi

    if [[ -z "$dir" || ! -d "$dir" ]]; then
        echo "ERROR: Extracted ramdisk directory not found: '$dir'" >&2
        return 1
    fi

    for bin_name in "${targets[@]}"; do
        while IFS= read -r -d '' found_path; do
            if [[ ! -s "$found_path" ]]; then
                empty_files+=("$found_path")
            fi
        done < <(sudo find "$dir" -type f -name "$bin_name" -print0 2>/dev/null)
    done

    if (( ${#empty_files[@]} > 0 )); then
        echo "ERROR: 0-byte binary(ies) in extracted ramdisk, cannot patch:" >&2
        for f in "${empty_files[@]}"; do
            echo "  - $f (0 bytes)" >&2
        done
        echo "HINT: Stock Linux hfsplus shows HFS+-compressed files as empty; hfstar should have decompressed them." >&2
        echo "      Check that hfstar was built with zlib/lzvn/lzfse support, or that the HD IPSW is not corrupted ('unzip -t')." >&2
        return 1
    fi
}

ROOT="$(cd "$(dirname "$0")" && pwd)"
BIN="${BIN:-$ROOT/Linux}"
TEMPLATE="${TEMPLATE:-$ROOT/template.dmg}"
VOLUME_NAME="${VOLUME_NAME:-TV_RESTORE_OTA}"
RD_EXTRA_MB="${RD_EXTRA_MB:-12}"

# Default AA_EXTRACT: apple-ota wrapper, if its binary is present.
if [ -z "${AA_EXTRACT:-}" ] && [ -x "$ROOT/tools/aa_extract_apple_ota.sh" ] && [ -x "$BIN/ota" ]; then
    AA_EXTRACT="$ROOT/tools/aa_extract_apple_ota.sh"
fi

check_env() {
    local missing=0

    echo "=== Checking tools in $BIN ==="
    for t in img4 pzb ldid trustcache asr64_patcher restored_external64_patcher hfstar; do
        if [ -x "$BIN/$t" ]; then
            echo "  [OK] $BIN/$t"
        else
            echo "  [MISSING] $BIN/$t"
            missing=1
        fi
    done

    echo "=== Checking system utilities ==="
    for t in python3 unzip zip wget tar sudo mkfs.hfsplus mountpoint; do
        if command -v "$t" >/dev/null 2>&1; then
            echo "  [OK] $t"
        else
            echo "  [MISSING] $t (install via apt; mkfs.hfsplus is in 'hfsprogs')"
            missing=1
        fi
    done

    echo "=== Checking pluggable hooks & template ==="
    if [ -n "${AA_EXTRACT:-}" ]; then
        echo "  [OK] AA_EXTRACT=$AA_EXTRACT"
    else
        echo "  [MISSING] AA_EXTRACT (put a patched 'ota' in $BIN, or set a command that unpacks OTA payloads)"
        missing=1
    fi

    if [ -n "${ROOTFS_BUILDER:-}" ]; then
        echo "  [OK] ROOTFS_BUILDER=$ROOTFS_BUILDER"
    else
        echo "  [MISSING] ROOTFS_BUILDER (set path/command to build APFS rootfs DMG)"
        missing=1
    fi

    if [ -f "$TEMPLATE" ]; then
        echo "  [OK] TEMPLATE=$TEMPLATE"
    else
        echo "  [MISSING] TEMPLATE=$TEMPLATE"
        missing=1
    fi

    return "$missing"
}

if [ "${1:-}" = "--check" ]; then
    if check_env; then
        echo "Environment check passed."
        exit 0
    else
        echo "Environment check failed: fill missing items above before running." >&2
        exit 1
    fi
fi

[ $# -ge 2 ] || die "Usage: $0 [--check | <ota.zip|url> <appletv_hd.ipsw|url>]"

OTA="$1"
HD_IPSW="$2"

if ! check_env; then
    die "Environment is incomplete. Run '$0 --check' to see all missing items."
fi

# ---------------------------------------------------------------- plist helper
PLH="$(mktemp --suffix=.py)"
cat > "$PLH" <<'PY'
import copy
import plistlib
import sys

def load(p):
    with open(p, 'rb') as f:
        return plistlib.load(f)

def save(p, d):
    with open(p, 'wb') as f:
        plistlib.dump(d, f, fmt=plistlib.FMT_XML)

def walk(obj, parts):
    for k in parts:
        obj = obj[int(k)] if isinstance(obj, list) else obj[k]
    return obj

cmd, path = sys.argv[1], sys.argv[2]
d = load(path)
if cmd == 'get':
    print(walk(d, sys.argv[3].split('.')))
elif cmd == 'len':
    print(len(walk(d, sys.argv[3].split('.'))))
elif cmd == 'set':
    parts = sys.argv[3].split('.')
    walk(d, parts[:-1])[parts[-1]] = sys.argv[4]
    save(path, d)
elif cmd == 'dupidentity':
    d['BuildIdentities'].insert(1, copy.deepcopy(d['BuildIdentities'][0]))
    save(path, d)
PY

pget() { python3 "$PLH" get "$1" "$2"; }
plen() { python3 "$PLH" len "$1" "$2"; }
pset() { python3 "$PLH" set "$1" "$2" "$3"; }

# ------------------------------------------------------------------ prepare
cd "$ROOT"
mkdir -p ipsws
sudo rm -rf work

if [ -e "$OTA" ]; then
    OTA="$(realpath "$OTA")"
else
    OTA_URL="$OTA"
    DL_DIR="$(mktemp -d)"
    wget -P "$DL_DIR" "$OTA_URL"
    OTA="$(find "$DL_DIR" -maxdepth 1 -type f | head -n 1)"
    [ -n "$OTA" ] || die "Failed to download OTA from $OTA_URL"
fi

if [ -e "$HD_IPSW" ]; then
    HD_IPSW="$(realpath "$HD_IPSW")"
fi

mkdir -p work/ota work/ipsw

# ---------------------------------------------------------------- unzip OTA
cd "$ROOT/work/ota"
unzip -q "$OTA"

ipsw_buildnumber=$(pget AssetData/boot/BuildManifest.plist ProductBuildVersion)
ipsw_version=$(pget AssetData/boot/BuildManifest.plist ProductVersion)
major_version=$(echo "$ipsw_version" | grep -oE '^[0-9]+')
echo "OTA: tvOS $ipsw_version ($ipsw_buildnumber)"

if [ "${major_version:-0}" -ge 15 ]; then
    warn "tvOS $ipsw_version OTAs use YAA payloads; verify AA_EXTRACT supports them."
fi

mkdir -p AssetData/rootfs
cd "$ROOT/work/ota/AssetData/rootfs"

if [ -d ../payloadv2 ]; then
    while IFS= read -r -d '' p; do
        echo "Extracting $p"
        sudo "$AA_EXTRACT" "$p"
    done < <(find ../payloadv2 -name 'payload.[0-9][0-9][0-9]' -print0 | sort -z)

    if [ -f ../payloadv2/fixup.manifest ]; then
        sudo "$AA_EXTRACT" "$(realpath ../payloadv2/fixup.manifest)" || warn "fixup.manifest extraction returned non-zero"
    fi
    if [ -f ../payloadv2/data_payload ]; then
        sudo "$AA_EXTRACT" "$(realpath ../payloadv2/data_payload)"
    fi
fi

if [ -d ../payload/replace ] && [ -n "$(ls -A ../payload/replace 2>/dev/null)" ]; then
    sudo chown -R 0:0 ../payload/replace
    sudo cp -a ../payload/replace/. .
fi

# --------------------------------------------------------------- rootfs dmg
cd "$ROOT/work/ota/AssetData"
sudo "$ROOTFS_BUILDER" "$PWD/rootfs" "$TEMPLATE" "$PWD/converted.dmg" "$VOLUME_NAME"
[ -f converted.dmg ] || die "ROOTFS_BUILDER did not produce converted.dmg"

# ------------------------------------------------------- BuildManifest setup
cd "$ROOT/work/ipsw"
cp -r ../ota/AssetData/boot/Firmware .
cp ../ota/AssetData/boot/kernelcache.release.* .
cp ../ota/AssetData/boot/BuildManifest.plist .
chmod u+w BuildManifest.plist

BM=BuildManifest.plist
I0=BuildIdentities.0
I1=BuildIdentities.1

pset $BM $I0.Info.RestoreBehavior Erase
pset $BM $I0.Info.Variant "Customer Erase Install (IPSW)"
pset $BM $I0.Manifest.RestoreRamDisk.Info.Path arm64SURamDisk.dmg
old_tc0="$(pget $BM $I0.Manifest.RestoreTrustCache.Info.Path || true)"
[ -n "$old_tc0" ] && rm -f "$old_tc0"
pset $BM $I0.Manifest.RestoreTrustCache.Info.Path Firmware/arm64SURamDisk.dmg.trustcache

python3 "$PLH" dupidentity $BM

pset $BM $I1.Info.RestoreBehavior Update
pset $BM $I1.Info.Variant "Customer Upgrade Install (IPSW)"
old_tc1="$(pget $BM $I1.Manifest.RestoreTrustCache.Info.Path || true)"
[ -n "$old_tc1" ] && rm -f "$old_tc1"
pset $BM $I1.Manifest.RestoreRamDisk.Info.Path arm64SURamDisk2.dmg
pset $BM $I1.Manifest.RestoreTrustCache.Info.Path Firmware/arm64SURamDisk2.dmg.trustcache

ipsw_rootfs=$(pget $BM $I0.Manifest.OS.Info.Path)
mkdir -p "$(dirname "$ipsw_rootfs")"
mv ../ota/AssetData/converted.dmg "$ipsw_rootfs"

# ----------------------------------------- ramdisks from the Apple TV HD ipsw
cd "$ROOT/work"
get_hd_manifest_paths() {
    tv4_restoreramdisk=$(pget BuildManifest.plist $I0.Manifest.RestoreRamDisk.Info.Path)
    tv4_updateramdisk=$(pget BuildManifest.plist $I1.Manifest.RestoreRamDisk.Info.Path)
}

if [ ! -e "$HD_IPSW" ]; then
    "$BIN/pzb" -g BuildManifest.plist "$HD_IPSW"
    get_hd_manifest_paths
    rm -f BuildManifest.plist
    "$BIN/pzb" -g "$tv4_restoreramdisk" "$HD_IPSW"
    "$BIN/pzb" -g "$tv4_updateramdisk" "$HD_IPSW"
else
    unzip -o -q "$HD_IPSW" BuildManifest.plist
    get_hd_manifest_paths
    rm -f BuildManifest.plist
    unzip -o -q "$HD_IPSW" "$tv4_restoreramdisk" "$tv4_updateramdisk"
fi

mv "$tv4_restoreramdisk" ipsw/arm64SURamDisk.dmg
mv "$tv4_updateramdisk"  ipsw/arm64SURamDisk2.dmg

# ------------------------------------------------ patch restore/update ramdisk
# Apple ramdisks contain HFS+-compressed files (decmpfs). The Linux kernel
# hfsplus driver shows those as 0-byte files, so the image is NOT patched in
# place. Instead:
#   1. hfstar unpacks the image to a tar WITH decompression,
#   2. the tree is patched/signed and the trustcache is built from it,
#   3. a fresh HFS+ image (mkfs.hfsplus) is filled from the tree.
cd "$ROOT/work/ipsw"
n_ident=$(plen BuildManifest.plist BuildIdentities)
for identity in $(seq 0 $((n_ident - 1))); do
    ipsw_restoreramdisk=$(pget BuildManifest.plist BuildIdentities.$identity.Manifest.RestoreRamDisk.Info.Path)
    ipsw_restorebehavior=$(pget BuildManifest.plist BuildIdentities.$identity.Info.RestoreBehavior)
    ipsw_restoretrustcache=$(pget BuildManifest.plist BuildIdentities.$identity.Manifest.RestoreTrustCache.Info.Path)

    case $ipsw_restorebehavior in
        Erase)  restored_suffix="_external" ;;
        Update) restored_suffix="_update" ;;
        *) die "Unknown RestoreBehavior: ${ipsw_restorebehavior}" ;;
    esac

    [ -f "${ipsw_restoreramdisk}.rdsk-done" ] && continue

    sudo rm -rf rd_tree
    rm -f decrypted.dmg rd.tar rd_new.dmg "${ipsw_restoretrustcache}.dec"
    "$BIN/img4" -i "$ipsw_restoreramdisk" -o decrypted.dmg

    # 1. unpack with decompression
    mkdir rd_tree
    "$BIN/hfstar" decrypted.dmg rd.tar || die "hfstar failed to read the ramdisk image"
    sudo tar -xpf rd.tar --numeric-owner --warning=no-unknown-keyword -C rd_tree \
        || die "failed to extract ramdisk tar"
    rm -f rd.tar

    # 2. sanity check, patch, sign, trustcache
    zero_check_targets=(asr hdik nvram syslogd)
    if [ "${major_version:-0}" -ge 15 ]; then
        zero_check_targets+=("restored${restored_suffix}")
    fi
    check_zero_byte_bins rd_tree "${zero_check_targets[@]}" \
        || die "Aborting before asr64_patcher due to 0-byte ramdisk binary"

    sudo "$BIN/asr64_patcher" rd_tree/usr/sbin/asr rd_tree/usr/sbin/asr.patched
    sudo mv rd_tree/usr/sbin/asr.patched rd_tree/usr/sbin/asr

    if [ "${major_version:-0}" -ge 15 ]; then
        rb="rd_tree/usr/local/bin/restored${restored_suffix}"
        sudo "$BIN/restored_external64_patcher" "$rb" "$rb.patched"
        sudo mv "$rb.patched" "$rb"
        sudo "$BIN/ldid" -s "$rb" rd_tree/usr/sbin/asr
        sudo chmod 755 "$rb" rd_tree/usr/sbin/asr
    else
        sudo "$BIN/ldid" -s rd_tree/usr/sbin/asr
        sudo chmod 755 rd_tree/usr/sbin/asr
    fi

    sudo "$BIN/trustcache" create -v 1 "${ipsw_restoretrustcache}.dec" rd_tree

    # 3. rebuild a fresh HFS+ image from the (now uncompressed) tree
    # Size comes from the UNCOMPRESSED tree (the original image was smaller
    # because its files were HFS+-compressed), plus headroom for HFS+ metadata.
    tree_bytes=$(sudo du -s --block-size=1 rd_tree | cut -f1)
    rd_size=$(( tree_bytes + RD_EXTRA_MB * 1024 * 1024 ))
    rd_size=$(( (rd_size + 4095) / 4096 * 4096 ))
    truncate -s "$rd_size" rd_new.dmg
    mkfs.hfsplus -v ramdisk rd_new.dmg >/dev/null || die "mkfs.hfsplus failed"
    MNT="$(mktemp -d)"
    sudo mount -t hfsplus -o loop,rw rd_new.dmg "$MNT" || die "mount of the new ramdisk image failed"
    sudo cp -a rd_tree/. "$MNT"/ \
        || die "copy into new ramdisk failed (image too small? try RD_EXTRA_MB=32)"
    sync
    sudo umount "$MNT"
    rmdir "$MNT"
    MNT=""
    sudo rm -rf rd_tree
    mv rd_new.dmg decrypted.dmg

    "$BIN/img4" -i decrypted.dmg -o "$ipsw_restoreramdisk" -A -T rdsk
    "$BIN/img4" -i "${ipsw_restoretrustcache}.dec" -o "$ipsw_restoretrustcache" -A -T rtsc
    rm -f "${ipsw_restoretrustcache}.dec" decrypted.dmg
    touch "${ipsw_restoreramdisk}.rdsk-done"
done
rm -f ./*.rdsk-done

# ---------------------------------------------------------------- make ipsw
sudo rm -rf "$ROOT/work/ota"
OUT="$ROOT/ipsws/AppleTV6,2_${ipsw_version}_${ipsw_buildnumber}_Restore.ipsw"
rm -f "$OUT"
zip -r9 -q "$OUT" . -x "*.DS_Store"
cd "$ROOT"
sudo rm -rf work

echo "Done! Output IPSW: $OUT"
echo "Flash in pwned DFU using your Linux futurerestore build (specify SEP manually and verify SHSH/BuildManifest)."
