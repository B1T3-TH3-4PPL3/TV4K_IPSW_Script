# TV4K_IPSW_Script — Linux (x86_64) port
 
Work-in-progress Linux port of [verygenericname/TV4K_IPSW_Script](https://github.com/verygenericname/TV4K_IPSW_Script), a tool that builds a custom tvOS restore IPSW for the **Apple TV 4K (AppleTV6,2)** by combining an OTA update with ramdisks from an **Apple TV HD (AppleTV5,3)** IPSW.
 
> **Status: alpha / community draft. Not tested on real hardware yet.**
> The script passes `bash -n` and the `--check` environment test, but a full IPSW build and a device restore have not been verified. Expect rough edges and do not rely on it for anything important.
 
## What works and what doesn't
 
| Part | State |
|---|---|
| Environment check (`--check`) | Works |
| Ramdisk 0-byte binary check before patching | Works |
| Cleanup of mounts / temp files on any failure | Works |
| OTA payload extraction (`AA_EXTRACT`) | **You must provide it** |
| APFS rootfs DMG creation (`ROOTFS_BUILDER`) | **You must provide it** |
| Ramdisk patching via kernel `hfsplus` (rw mount) | Untested; may fail on journaled images |
| Full IPSW build | Untested |
| Restore on device | Untested |
 
## Requirements
 
- Ubuntu (or similar) on **x86_64**, with `sudo`
- System packages: `python3 unzip zip wget`
 
```bash
sudo apt install python3 unzip zip wget
```
 
- Linux builds of these tools in `./Linux/` (or point `BIN` elsewhere):
  `img4  pzb  ldid  trustcache  asr64_patcher  restored_external64_patcher`
- `template.dmg` next to the script (included in this repo; override with `TEMPLATE`)
- Two hooks that the script cannot supply on Linux, set as environment variables:
 
| Variable | Called as | Must do |
|---|---|---|
| `AA_EXTRACT` | `$AA_EXTRACT <payload-file>` (cwd = rootfs dir) | Unpack Apple Archive / yaa payloads, preserving permissions and symlinks |
| `ROOTFS_BUILDER` | `$ROOTFS_BUILDER <rootfs_dir> <template.dmg> <out.dmg> [volume_name]` | Produce a restore-ready APFS rootfs DMG |
 
## Usage
 
Check that everything is in place:
 
```bash
./makeipsw_linux.sh --check
```
 
Build an IPSW (local files or URLs):
 
```bash
export AA_EXTRACT=/path/to/your/aa-extract
export ROOTFS_BUILDER=/path/to/your/rootfs-builder
 
./makeipsw_linux.sh <ota.zip | url> <appletv_hd.ipsw | url>
```
 
Example:
 
```bash
./makeipsw_linux.sh ~/Downloads/tvos_ota.zip ~/Downloads/AppleTV5,3_13.4.8_17M61_Restore.ipsw
```
 
The result is written to `ipsws/AppleTV6,2_<version>_<build>_Restore.ipsw`.
 
### Example `--check` output when hooks are missing
 
```
=== Checking tools in ./Linux ===
  [OK] img4
  ...
=== Checking pluggable hooks & template ===
  [MISSING] AA_EXTRACT (set path/command to unpack Apple Archive / yaa payloads)
  [MISSING] ROOTFS_BUILDER (set path/command to build APFS rootfs DMG)
  [OK] TEMPLATE=./template.dmg
ERROR: Environment is incomplete. Run './makeipsw_linux.sh --check' to see all missing items.
```
 
The script refuses to run until every item is `[OK]`.
 
## What the script does
 
1. Unzips the Apple TV 4K OTA and reads its `BuildManifest.plist`.
2. Extracts the rootfs payloads through `AA_EXTRACT`, then builds `converted.dmg` through `ROOTFS_BUILDER`.
3. Prepares a `BuildManifest.plist` with two identities: *Erase* and *Update*.
4. Takes the restore and update ramdisks from the Apple TV HD IPSW (local file, or fetched with `pzb` from a URL).
5. For each ramdisk: decrypts it with `img4`, mounts it read-write, checks that the binaries to be patched are not 0-byte placeholders, patches `asr` (and `restored_external` / `restored_update` on tvOS 15+), re-signs with `ldid`, regenerates the trustcache, and repacks.
6. Zips everything into the final IPSW.
 
## Known limitations
 
- Linux kernel `hfsplus` often refuses read-write mounts of journaled or dirty images. If the mount step fails, the script stops with an error; the intended workaround is to switch that block to `libdmg-hfsplus` (not implemented yet).
- tvOS earlier than 14 uses an older payload layout; the script warns, and your `AA_EXTRACT` must handle it.
- The script uses `sudo` for mounting and for working directories, and deletes `./work` at the start and end of each run.
 
## Restoring the result
 
Putting the Apple TV into pwned DFU and flashing is outside this script. In short, you need a Linux `futurerestore` build, a valid SHSH blob for the target version, and the SEP specified manually. Verify the SHSH and `BuildManifest.plist` before flashing.
 
## Credits and license
 
Based on [verygenericname/TV4K_IPSW_Script](https://github.com/verygenericname/TV4K_IPSW_Script). Released under the BSD-3-Clause license; see [LICENSE](LICENSE).
 
This project is provided as is, without warranty. You are responsible for what you flash to your own device.
 
