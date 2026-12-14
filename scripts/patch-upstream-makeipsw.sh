#!/usr/bin/env bash

set -euo pipefail

SCRIPT_PATH="${1:-makeipsw.sh}"

python3 - "$SCRIPT_PATH" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()

replacements = {
    'sudo "$EXTRACT_TOOL" extract -i ../payloadv2/fixup.manifest || true # not fatal':
        'if [ -f ../payloadv2/fixup.manifest ]; then\nsudo "$EXTRACT_TOOL" extract -i ../payloadv2/fixup.manifest || true # optional payload\nfi',
    'sudo "$EXTRACT_TOOL" extract -i ../payloadv2/data_payload':
        'if [ -f ../payloadv2/data_payload ]; then\nsudo "$EXTRACT_TOOL" extract -i ../payloadv2/data_payload\nfi',
    'VOLUME_NAME=TV_RESTORE_OTA':
        '''VOLUME_NAME=TV_RESTORE_OTA

hdiutil_detach() {
    local target="$1"
    sync
    for attempt in 1 2 3 4 5 6; do
        if hdiutil detach "$target" -force; then
            return 0
        fi
        sudo diskutil unmount force "$target" >/dev/null 2>&1 || true
        sleep 10
    done
    echo "Unable to detach $target after 6 attempts" >&2
    return 16
}''',
    'hdiutil detach /Volumes/$VOLUME_NAME -force':
        'hdiutil_detach /Volumes/$VOLUME_NAME',
    'hdiutil detach "${restoreramdisk_mount_path}" -force':
        'hdiutil_detach "${restoreramdisk_mount_path}"',
}

for old, new in replacements.items():
    count = text.count(old)
    if count != 1:
        raise SystemExit(
            f'Patch target count mismatch in {path}: expected 1, found {count}: {old!r}'
        )
    text = text.replace(old, new)

path.write_text(text)
print(f'Patched {path}')
PY
