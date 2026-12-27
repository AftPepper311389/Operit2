# GPT ARM64 No-Root Android Variant

This branch starts the GPT-branded, ARM64-only Android APK variant.

## Non-negotiable runtime contract

- Deliverable is an installable Android APK, ABI `arm64-v8a` only.
- The application runs as an ordinary Android application UID; no root grant is requested or assumed.
- The guest is an Arch Linux ARM userspace (AArch64), CLI only, stored persistently in app-private storage.
- The guest must not bind-mount Android system paths (`/system`, `/data`, `/vendor`, `/product`, etc.).
- `/sdcard` is absent from the guest namespace by default. Only an explicit distribution-settings opt-in may expose a user-selected Storage Access Framework tree. Do not use broad storage permissions as a substitute.
- Kernel information must come from the real Android host kernel (for example, `uname -r` from the host kernel interface). Never rewrite uname output or report a guest kernel as the running kernel.
- No RootFS reset on terminal exit, app backgrounding, or device reboot.
- Remove application self-update polling, automatic APK download, and automatic APK installation. This does not disable ordinary user-initiated Android package installation.

## Kernel limitation (方案 A)

A no-root APK cannot replace the Android boot kernel. The Arch guest shares the Android host kernel. If the device reports Linux 5.x, the app must report Linux 5.x. Installing a 7.x kernel package inside the guest only stores kernel files and does not make that kernel run.

## Current implementation status

- [x] Create isolated development branch `gpt-arm64-no-root`.
- [x] Change Android launcher label and Flutter runtime identity to GPT (debug label: GPT DEV).
- [x] Restrict Gradle's supported Android Rust/NDK target list to `arm64-v8a`.
- [x] Configure Release APKs to use the build machine's default Android debug certificate, with v1/v2/v3 signing enabled.
- [x] Add a signed-source Arch Linux ARM AArch64 rootfs builder and CI integration; awaiting a successful CI rootfs build/validation.
- [x] Remove default PRoot binds for `/sdcard`, `/storage`, and `/data/local/tmp`; map app runtime/workspace roots to `/run/gpt/runtime` and `/workspace`.
- [x] Expose only the unprivileged PRoot Linux terminal; reject Android shell, Termux, and chroot profiles.
- [ ] Add an explicit distribution-settings SAF toggle to mount a user-selected shared-storage tree at `/sdcard`.
- [ ] Verify RootFS persistence across app process death and device reboot.
- [x] Disable the app startup update check, background prefetch/download, and in-app installer actions.
- [x] Replace Android launcher and notification icons with a GPT monogram.
- [ ] Verify that existing app appearance controls (image/GIF/video backgrounds, opacity, blur, theme colors, rounded surfaces) also cover the terminal surface; add terminal-specific controls where missing.
- [ ] Add an explicit host-kernel information display and tests (`uname -r` remains the host kernel).
- [ ] Complete rootfs CI validation, build, install, and test the signed `arm64-v8a` test APK.

## Build target

Use Flutter's Android build with only `--target-platform android-arm64`. The release artifact must be an `.apk` and must contain only `lib/arm64-v8a` native libraries. Verify with Android build tools (`aapt dump badging`, `apkanalyzer`, and `unzip -l`) before publishing.

## Important implementation note

PRoot is a userspace compatibility mechanism for running a separate root filesystem without Android root privileges; it is not a replacement Linux kernel or a virtual machine. The host kernel remains authoritative. The project must not describe PRoot as booting an independent kernel.

## APK signing configuration

The Release build currently reuses Android Gradle Plugin's default machine-local debug signing identity, with APK Signature Scheme v1, v2, and v3 enabled. No keystore or passwords are stored in the repository. The Android build machine generates/maintains its own default debug keystore. This is suitable for private testing only: debug certificates are not suitable for Play Store publication, and APKs signed by different build machines' debug keys cannot update one another without uninstalling the existing app first.

## No-root isolation changes

The Android terminal profile list now exposes only the PRoot Linux terminal. Android shell, Termux, and chroot profiles are rejected by the GPT build. PRoot still receives the kernel pseudo-filesystems needed by ordinary Linux tools (`/proc`, `/dev`, `/sys`, and `/dev/pts`), but it no longer binds Android shared storage or `/data/local/tmp`. The app's dedicated runtime and workspace directories are mapped to guest paths `/run/gpt/runtime` and `/workspace`; the app-private parent directory is not mounted into the guest.

The application update controller is disabled in the GPT build and the startup update-check call is removed. The existing app appearance system already contains image/GIF selection, video background selection, background opacity and blur controls, theme colors, and rounded chat surfaces; terminal-surface coverage still requires a separate audit.
