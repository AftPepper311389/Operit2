# Building Android Runtime

The Android APK bundles an AArch64 CLI userspace and the PRoot/loader binaries built from source.
The guest runs on the Android host kernel; the APK does not boot an independent kernel.

## Inputs

- BusyBox 1.38.0
- Termux PRoot v5.1.107.78
- talloc 2.4.3
- Bash 5.2.37
- Android NDK r29-beta4
- Arch Linux ARM generic AArch64 rootfs (`ArchLinuxARM-aarch64-latest.tar.gz`), verified with the official detached signature
- Arch Linux ARM Node.js 24 LTS (`nodejs-lts-krypton`), npm, Corepack, and pnpm 12.23.0

The Operit PRoot changes are stored in:

```text
tools/runtime/android/patches/termux-proot-operit-android.patch
```

The editable Operit PRoot source tree is:

```text
tools/runtime/android/sources/termux-proot-operit
```

`build_android_tools_wsl.sh` applies the tracked patch with Git to a fresh copy of upstream PRoot.
Normal builds leave the editable tree and patch untouched. Rebuild PRoot after pulling changes to the patch.

## Exact Source Pins

`fetch_sources.ps1` is the source of truth for fixed native source archive URLs and SHA-256 checksums.
The Arch Linux ARM rootfs intentionally tracks the latest signed generic AArch64 release.
The builder pins the Arch Linux ARM signing-key fingerprint:

```text
68B3537F39A313B3E574D06777193F152BDBE6A6
```

The builder verifies the detached signature before extraction, initializes the Arch Linux ARM pacman keyring,
and installs `nodejs-lts-krypton`, `npm`, `corepack`, and `uv` from the Arch Linux ARM repositories.
It then activates pnpm 12.23.0 and verifies that the guest Node major is 24.

The Arch Linux ARM rootfs is a CLI userspace. Any kernel files present in its upstream rootfs are inert
inside PRoot; the running kernel remains the Android host kernel.

| Component | Version | Upstream source | Fetch definition |
| --- | --- | --- | --- |
| BusyBox | 1.38.0 | `https://busybox.net/downloads/busybox-1.38.0.tar.bz2` | `fetch_sources.ps1` |
| Termux PRoot | v5.1.107.78 | `https://github.com/termux/proot` tag `v5.1.107.78` | `fetch_sources.ps1` |
| talloc | 2.4.3 | `https://www.samba.org/ftp/talloc/talloc-2.4.3.tar.gz` | `fetch_sources.ps1` |
| Bash | 5.2.37 | `https://ftp.gnu.org/gnu/bash/bash-5.2.37.tar.gz` | `fetch_sources.ps1` |
| Android NDK | r29-beta4 | `https://dl.google.com/android/repository/android-ndk-r29-beta4-linux.zip` | `fetch_ndk_wsl.sh` |
| Arch Linux ARM rootfs | latest generic AArch64 | `https://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz` | `build_arch_rootfs_wsl.sh` |

## One-Shot Build

The rootfs builder runs on AArch64 Linux or x86_64 Linux with `qemu-user-static` and `binfmt_misc` enabled.
It also requires `bsdtar`, `gpg`, `curl`, `tar`, `gzip`, and root privileges for temporary `/dev`, `/proc`,
and `/sys` bind mounts while pacman provisions the AArch64 rootfs.

On Fedora WSL, install the host tools first:

```bash
sudo dnf install -y qemu-user-static binfmt-support libarchive gnupg2 curl tar gzip
```

Then run the native and rootfs builders from Windows PowerShell:

```powershell
.\tools\runtime\android\fetch_sources.ps1
wsl -d FedoraLinux-43 -- bash -lc 'cd /mnt/d/Code/prog/assistance2 && ./tools/runtime/android/fetch_ndk_wsl.sh'
wsl -d FedoraLinux-43 -- bash -lc 'cd /mnt/d/Code/prog/assistance2 && ANDROID_NDK_HOME="$HOME/.cache/operit-android-runtime/android-ndk-r29-beta4" ./tools/runtime/android/build_android_tools_wsl.sh'
wsl -d FedoraLinux-43 -- bash -lc 'cd /mnt/d/Code/prog/assistance2 && sudo ./tools/runtime/android/build_arch_rootfs_wsl.sh'
```

GitHub Actions provisions the equivalent host tools on `ubuntu-24.04`, builds the native Android runtime,
builds the signed-source Arch Linux ARM rootfs, and passes both artifacts to the Windows Flutter APK job.

## PRoot-Only Build

Run this to rebuild the JNI executables from the tracked patch:

```powershell
wsl -d FedoraLinux-43 -- bash -lc 'cd /mnt/d/Code/prog/assistance2 && ANDROID_NDK_HOME="$HOME/.cache/operit-android-runtime/android-ndk-r29-beta4" OPERIT_ANDROID_RUNTIME_COMPONENTS="proot" ./tools/runtime/android/build_android_tools_wsl.sh'
```

For local PRoot development, the sync-only command creates a missing editable tree from the patch.
When the tree exists, this command overwrites the tracked patch with local edits. Check the tree is current first.

```powershell
wsl -d FedoraLinux-43 -- bash -lc 'cd /mnt/d/Code/prog/assistance2 && ANDROID_NDK_HOME="$HOME/.cache/operit-android-runtime/android-ndk-r29-beta4" OPERIT_ANDROID_RUNTIME_COMPONENTS="proot" OPERIT_ANDROID_RUNTIME_SYNC_ONLY=1 ./tools/runtime/android/build_android_tools_wsl.sh'
```

Limit ABI output during local testing:

```powershell
wsl -d FedoraLinux-43 -- bash -lc 'cd /mnt/d/Code/prog/assistance2 && ANDROID_NDK_HOME="$HOME/.cache/operit-android-runtime/android-ndk-r29-beta4" OPERIT_ANDROID_RUNTIME_ABIS="arm64-v8a" OPERIT_ANDROID_RUNTIME_COMPONENTS="proot" ./tools/runtime/android/build_android_tools_wsl.sh'
```

## Output Paths

Intermediate native files stay inside the build host cache.

Android app artifacts are generated at:

```text
apps/flutter/app/android/app/src/main/jniLibs/arm64-v8a/libbash.so
apps/flutter/app/android/app/src/main/jniLibs/arm64-v8a/liboperit_busybox.so
apps/flutter/app/android/app/src/main/jniLibs/arm64-v8a/liboperit_flutter_bridge.so
apps/flutter/app/android/app/src/main/jniLibs/arm64-v8a/liboperit_loader.so
apps/flutter/app/android/app/src/main/jniLibs/arm64-v8a/liboperit_proot.so
apps/flutter/app/android/app/src/main/assets/android-runtime/arm64-v8a/rootfs.tar.gz.bin
apps/flutter/app/android/app/src/main/assets/android-runtime/arm64-v8a/rootfs.tar.gz.bin.sha256
```

These generated files are ignored by git and are uploaded between GitHub Actions jobs as a short-lived artifact.

## Patch Maintenance

Edit PRoot under:

```text
tools/runtime/android/sources/termux-proot-operit
```

Then run the sync-only command, review the following diff, and run the PRoot build:

```text
tools/runtime/android/patches/termux-proot-operit-android.patch
```

To verify the patch manually:

```bash
patch -d proot-5.1.107.78 -p1 --batch < tools/runtime/android/patches/termux-proot-operit-android.patch
```
