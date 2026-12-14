# TV4K_IPSW_Script — Linux (x86_64) port

Linux port of [verygenericname/TV4K_IPSW_Script](https://github.com/verygenericname/TV4K_IPSW_Script), a tool that builds a custom tvOS restore IPSW for the **Apple TV 4K (AppleTV6,2)** by combining an OTA update with ramdisks from an **Apple TV HD (AppleTV5,3)** IPSW.

> **Status: alpha. Not tested on real hardware yet.**
> Everything up to "produce a custom IPSW file" works and has been run end-to-end. The IPSW has not yet been flashed to a device, and one build step (below) still requires a real Mac — or, more conveniently, a free macOS runner on GitHub Actions.

## How this project is built: Linux + one macOS step

Most of the pipeline now runs natively on Linux. One step — turning the extracted root filesystem into a signed-ready APFS disk image — depends on two macOS-only tools with no open-source equivalent:

- **`hdiutil resize`**, which grows/shrinks the actual APFS container using Apple's own on-disk algorithm. The open-source `apfsprogs` (`mkapfs`) can only create a fixed-size container from scratch, not replicate this.
- **`asr imagescan`**, which stamps the image with the chunk/checksum metadata that the ramdisk's `asr` reads during a streaming restore. This is an Apple binary; no open-source reimplementation is known to exist.

Because of this, `ROOTFS_BUILDER` genuinely cannot be done on Linux today — it isn't a matter of more patching. The practical answer is to run the **original, unmodified** `makeipsw.sh` for just this one step, on a real (or virtual) Mac. A ready-to-use GitHub Actions workflow for this is included (see below), so a physical Mac isn't required.

| Step | Runs on | Status |
|---|---|---|
| OTA payload extraction | Linux | Works |
| Ramdisk patch (`asr`, `restored_*`) + repack | Linux | Works |
| BuildManifest editing, IPSW zip assembly | Linux | Works |
| Rootfs → signed APFS image (`ROOTFS_BUILDER`) | **macOS only** | Use the included GitHub Actions workflow, or a real Mac |
| Restore to device (`futurerestore`) | Linux (untested) | Not yet attempted |

## What changed in this port vs. the original script

- **OTA payload extraction** uses [rec0de/apple-ota](https://github.com/rec0de/apple-ota) (a Linux-friendly fork of Jonathan Levin's OTA unpacker) instead of macOS's `aa`/`yaa`. Two bugs were found and patched while testing against a real tvOS 13.4.8 OTA — see `tools/setup-linux-tools.sh` for both patches:
  - the extraction prefix was hardcoded to `/tmp/fs/`; it's now overridable via `OTA_PREFIX` so it can unpack straight into the target rootfs directory;
  - a real crash: OTAs that contain large **uncompressed** (non-XZ) pbzx chunks overflowed the output buffer, because the buffer-growth logic only existed in the XZ-decompress code path. Fixed to grow the buffer in both paths.
- **Ramdisk patching** doesn't mount the HFS+ image with the Linux kernel driver and patch it in place, because Apple's ramdisks use HFS+ transparent compression (decmpfs) that the kernel driver can't decompress — files like `asr` and `restored_external` would appear as 0 bytes and silently fail to patch. Instead: [hfsfuse](https://github.com/0x09/hfsfuse)'s `hfstar` (built with libarchive) unpacks the image with full decompression, the binaries are patched and a trustcache is built from the real tree, then a fresh HFS+ image is created with `mkfs.hfsplus` and filled via `cp -a`.
- **A plug-in `AA_EXTRACT` wrapper** (`tools/aa_extract_apple_ota.sh`) ties the patched `ota` binary into the hook interface the original script's hook-based design expects.

## Requirements

- Ubuntu (or similar) on **x86_64**, with `sudo`
- System packages: `python3 unzip zip wget tar git build-essential libarchive-dev zlib1g-dev libfuse3-dev libutf8proc-dev pkg-config hfsprogs`

```bash
sudo apt install python3 unzip zip wget tar
```

- Linux builds of these tools in `./Linux/` (or point `BIN` elsewhere):
  `img4  pzb  ldid  trustcache  asr64_patcher  restored_external64_patcher`
  (these are bundled in this repo, same as upstream)
- `ota` and `hfstar`, built locally — **not bundled**, because their upstream licenses haven't been checked against this repo's BSD-3-Clause license. Build them once with:

  ```bash
  tools/setup-linux-tools.sh
  ```

  This clones [rec0de/apple-ota](https://github.com/rec0de/apple-ota) and [0x09/hfsfuse](https://github.com/0x09/hfsfuse), applies the two patches described above, builds, and copies `Linux/ota` and `Linux/hfstar` into place.
- `template.dmg` next to the script (included in this repo; override with `TEMPLATE`)
- `ROOTFS_BUILDER` — see "Building the rootfs image" below; there is no Linux implementation.

## Usage

Check that everything is in place:

```bash
./makeipsw_linux.sh --check
```

Build an IPSW (local files or URLs):

```bash
export ROOTFS_BUILDER=/path/to/your/rootfs-builder   # see below — macOS only for now

./makeipsw_linux.sh <ota.zip | url> <appletv_hd.ipsw | url>
```

`AA_EXTRACT` defaults automatically to `tools/aa_extract_apple_ota.sh` once `Linux/ota` exists, so you don't need to set it by hand.

The result is written to `ipsws/AppleTV6,2_<version>_<build>_Restore.ipsw`.

## Building the rootfs image (the one macOS-only step)

Since there's no Linux `ROOTFS_BUILDER`, use the **original unmodified** `verygenericname/TV4K_IPSW_Script` for just this part, on macOS. The easiest way to get a macOS machine for this, without owning one, is a free GitHub Actions macOS runner:

- `.github/workflows/build-ipsw.yml` in this repo runs the entire original `makeipsw.sh` (OTA URL + HD IPSW URL in, finished IPSW out) on a GitHub-hosted macOS runner. Standard runners are free and unrestricted on public repositories.
- Trigger it from the Actions tab (`workflow_dispatch`), passing direct download URLs for the OTA zip and the Apple TV HD IPSW.
- **Open question, not yet resolved:** the standard macOS runner has 14 GB of disk, and the original script's `hdiutil resize -size 15000m` plus the OTA download plus the final IPSW may not fit. The workflow includes a cheap `disk-canary` job that tests this before committing to a full run — check its output before relying on the full build.

If you have (or can borrow) a real Mac, running `verygenericname/TV4K_IPSW_Script`'s own `makeipsw.sh` there works the same way and sidesteps the disk-space question entirely.

### Example `--check` output when a hook is missing

```
=== Checking pluggable hooks & template ===
  [OK] AA_EXTRACT=.../tools/aa_extract_apple_ota.sh
  [MISSING] ROOTFS_BUILDER (set path/command to build APFS rootfs DMG)
  [OK] TEMPLATE=.../template.dmg
ERROR: Environment is incomplete. Run './makeipsw_linux.sh --check' to see all missing items.
```

## What the script does

1. Unzips the Apple TV 4K OTA and reads its `BuildManifest.plist`.
2. Extracts the rootfs payloads through `AA_EXTRACT`, then builds `converted.dmg` through `ROOTFS_BUILDER`.
3. Prepares a `BuildManifest.plist` with two identities: *Erase* and *Update*.
4. Takes the restore and update ramdisks from the Apple TV HD IPSW (local file, or fetched with `pzb` from a URL).
5. For each ramdisk: decrypts it with `img4`, unpacks it with `hfstar` (full HFS+ decompression), patches `asr` (and `restored_external` / `restored_update` on tvOS 15+), re-signs with `ldid`, builds the trustcache from the unpacked tree, rebuilds a fresh HFS+ image with `mkfs.hfsplus`, and re-encrypts with `img4`.
6. Zips everything into the final IPSW.

## Known limitations

- `ROOTFS_BUILDER` has no Linux implementation (see above) — this is the main open item.
- tvOS 15 and later use YAA-format OTA payloads; `AA_EXTRACT`/`ota` has only been tested against the older pbzx format (tvOS 13.4.8).
- The rebuilt ramdisk is larger than the original (HFS+ compression isn't reproduced), roughly 110 MB vs. ~73 MB for a tvOS 13.4.8 ramdisk. Whether this matters to iBoot hasn't been tested.
- The script uses `sudo` for mounting and for working directories, and deletes `./work` at the start and end of each run.

## Restoring the result

Putting the Apple TV into pwned DFU and flashing is outside this script, and hasn't been attempted yet with a Linux-built IPSW. In short, you need a Linux `futurerestore` build, a valid SHSH blob for the target version, and the SEP specified manually. Verify the SHSH and `BuildManifest.plist` before flashing.

## Credits and license

Based on [verygenericname/TV4K_IPSW_Script](https://github.com/verygenericname/TV4K_IPSW_Script). Released under the BSD-3-Clause license; see [LICENSE](LICENSE).

This project is provided as is, without warranty. You are responsible for what you flash to your own device.
