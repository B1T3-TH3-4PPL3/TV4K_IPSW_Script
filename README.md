# TV4K_IPSW_Script — Linux Port (WIP)

Work-in-progress port of `verygenericname/TV4K_IPSW_Script` (`makeipsw.sh`) for **Ubuntu / Linux x86_64**, aimed at people working from Linux without a Mac of their own.

> **Status:** Experimental / partially unverified on Linux. Two steps (`AA_EXTRACT` and `ROOTFS_BUILDER`) are intentionally pluggable because Linux lacks a single drop-in equivalent for macOS's `aa` and `hdiutil` + `asr imagescan`.

## What This Port Covers vs. What Needs User/Mac Help

| Area | Status on Linux | Notes |
| :--- | :--- | :--- |
| `BuildManifest.plist` editing | Implemented | Uses Python `plistlib` instead of `plutil` / `PlistBuddy` |
| Ramdisk extraction, patching & trustcache | Draft / needs testing | Uses `img4`, `asr64_patcher`, `restored_external64_patcher`, `ldid`, `trustcache`, and Linux `hfsplus` mount |
| OTA payload extraction (`AA_EXTRACT`) | **Hook required** | You must provide a command/wrapper that extracts Apple Archive / `yaa` payloads preserving permissions/symlinks |
| Rootfs DMG creation (`ROOTFS_BUILDER`) | **Hook required** | Building a restore-ready APFS rootfs DMG natively on Linux is tricky; building the IPSW on macOS and flashing on Linux is a practical workaround |
| DFU / restore (`futurerestore`) | External step | Done separately on Linux in pwned DFU with a valid SHSH blob and matching SEP |

## Quick Environment Check

```bash
./makeipsw_linux.sh --check
