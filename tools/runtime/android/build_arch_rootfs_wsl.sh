#!/usr/bin/env bash
set -euo pipefail

# Build a CLI-only Arch Linux ARM AArch64 userspace for the Android PRoot guest.
# The guest shares the Android host kernel; no guest kernel is started here.

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_dir="$(cd "$script_dir/../../.." && pwd)"
asset_dir="$repo_dir/apps/flutter/app/android/app/src/main/assets/android-runtime/arm64-v8a"
cache_dir="$HOME/.cache/operit-android-runtime/archlinuxarm"
downloads_dir="$cache_dir/downloads"
work_dir="$cache_dir/work"
root_dir="$work_dir/rootfs"
archive_name="ArchLinuxARM-aarch64-latest.tar.gz"
# Arch Linux ARM's official generic AArch64 install page currently publishes
# this endpoint as HTTP. The downloaded archive is authenticated below using
# the pinned upstream OpenPGP signing-key fingerprint.
base_url="http://os.archlinuxarm.org/os"
signing_key="68B3537F39A313B3E574D06777193F152BDBE6A6"

require_command() {
    command -v "$1" >/dev/null 2>&1 || {
        echo "Required command is missing: $1" >&2
        exit 1
    }
}

for command in curl gpg bsdtar tar sha256sum chroot mount umount update-binfmts; do
    require_command "$command"
done

if [[ "$(id -u)" -ne 0 ]]; then
    echo "Run this builder as root (the CI runner uses sudo)." >&2
    exit 1
fi

mkdir -p "$downloads_dir" "$work_dir" "$asset_dir"
archive="$downloads_dir/$archive_name"
signature="$downloads_dir/$archive_name.sig"

curl -fL --retry 3 -o "$archive" "$base_url/$archive_name"
curl -fL --retry 3 -o "$signature" "$base_url/$archive_name.sig"

# Pin the official Arch Linux ARM signing-key fingerprint, not just its short key ID.
export GNUPGHOME="$cache_dir/gnupg"
mkdir -p "$GNUPGHOME"
chmod 700 "$GNUPGHOME"
gpg --batch --keyserver hkps://keyserver.ubuntu.com --recv-keys "$signing_key"
actual_fingerprint="$(gpg --batch --with-colons --fingerprint "$signing_key" | awk -F: '$1 == "fpr" {print $10; exit}')"
if [[ "$actual_fingerprint" != "$signing_key" ]]; then
    echo "Unexpected Arch Linux ARM signing-key fingerprint: $actual_fingerprint" >&2
    exit 1
fi
gpg --batch --verify "$signature" "$archive"

rm -rf "$root_dir"
mkdir -p "$root_dir"
bsdtar -xpf "$archive" -C "$root_dir"

# Pacman 7's download filesystem sandbox requires Landlock, which is not
# available in every Android/CI host kernel used by this PRoot/chroot workflow.
# Disable only the Landlock filesystem restriction; keep syscall sandboxing on.
if ! grep -q '^\[options\]
# The generic image may ship a systemd-resolved stub symlink; no resolver daemon
# runs inside this offline rootfs provisioning chroot.
rm -f "$root_dir/etc/resolv.conf"
cat > "$root_dir/etc/resolv.conf" <<'EOF'
nameserver 1.1.1.1
nameserver 8.8.8.8
EOF

# Register AArch64 user-mode emulation for pacman and package install scripts.
if [[ ! -x /usr/bin/qemu-aarch64-static ]]; then
    echo "qemu-aarch64-static is required to provision the AArch64 rootfs on x86_64 CI." >&2
    exit 1
fi
binfmt_mounted=0
if [[ ! -e /proc/sys/fs/binfmt_misc/status ]]; then
    mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc
    binfmt_mounted=1
fi
update-binfmts --enable qemu-aarch64
if [[ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]]; then
    echo "AArch64 binfmt registration is not active." >&2
    exit 1
fi
install -m 0755 /usr/bin/qemu-aarch64-static "$root_dir/usr/bin/qemu-aarch64-static"

mounted=()
cleanup() {
    for target in "${mounted[@]}"; do
        umount -R "$target" 2>/dev/null || true
    done
    if [[ "$binfmt_mounted" == "1" ]]; then
        umount /proc/sys/fs/binfmt_misc 2>/dev/null || true
    fi
}
trap cleanup EXIT
for name in dev proc sys; do
    mkdir -p "$root_dir/$name"
    mount --rbind "/$name" "$root_dir/$name"
    mount --make-rslave "$root_dir/$name"
    mounted+=("$root_dir/$name")
done

# Initialize the Arch Linux ARM keyring and install the Node 24 LTS toolchain.
chroot "$root_dir" /usr/bin/pacman-key --init
chroot "$root_dir" /usr/bin/pacman-key --populate archlinuxarm
chroot "$root_dir" /usr/bin/pacman -Syu --noconfirm --needed \
    nodejs-lts-krypton npm corepack uv ca-certificates

# The terminal is a PRoot userspace, not a bootable systemd image.
chroot "$root_dir" /usr/bin/corepack enable
chroot "$root_dir" /usr/bin/corepack prepare pnpm@12.23.0 --activate
chroot "$root_dir" /usr/bin/node --version | grep -Eq '^v24\.'
chroot "$root_dir" /usr/bin/pnpm --version | grep -Fx '12.23.0'

mkdir -p \
    "$root_dir/dev/pts" \
    "$root_dir/proc" \
    "$root_dir/sys" \
    "$root_dir/tmp" \
    "$root_dir/sdcard" \
    "$root_dir/storage" \
    "$root_dir/home/gpt" \
    "$root_dir/etc/profile.d" \
    "$root_dir/run/operit"
chmod 1777 "$root_dir/tmp"

# Do not retain host-boot assumptions or enable background services in the guest.
rm -f "$root_dir/etc/ssh/ssh_host_"* 2>/dev/null || true
rm -f "$root_dir/etc/machine-id"
: > "$root_dir/etc/machine-id"
cat > "$root_dir/etc/hostname" <<'EOF'
gpt-linux
EOF
cat > "$root_dir/etc/resolv.conf" <<'EOF'
nameserver 1.1.1.1
nameserver 8.8.8.8
EOF
cat > "$root_dir/etc/profile.d/gpt.sh" <<'EOF'
export HOME=/home/gpt
export LANG=C.UTF-8
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export EDITOR=vi
EOF
printf 'Arch Linux ARM AArch64 userspace\n' > "$root_dir/etc/gpt-linux-release"
date -u +%Y-%m-%dT%H:%M:%SZ > "$root_dir/etc/gpt-rootfs-build-date"

# No Android shared-storage or /data host paths are mounted by the Android PRoot launcher.
# /sdcard and /storage are empty guest-owned directories until a future explicit SAF grant.

cleanup
trap - EXIT
rm -f "$root_dir/usr/bin/qemu-aarch64-static"
rm -rf "$root_dir/var/cache/pacman/pkg/"* "$root_dir/root/.gnupg" "$root_dir/var/log/journal/"* 2>/dev/null || true

output="$asset_dir/rootfs.tar.gz.bin"
tmp_output="$output.partial"
tar --numeric-owner --sort=name --mtime='UTC 2026-01-01' --xattrs --acls -cf - -C "$root_dir" . | gzip -n > "$tmp_output"
mv "$tmp_output" "$output"
sha256sum "$output" > "$output.sha256"

echo "Built signed-source Arch Linux ARM AArch64 rootfs: $output"
 "$root_dir/etc/pacman.conf"; then
    echo "Arch rootfs pacman.conf is missing its [options] section." >&2
    exit 1
fi
sed -i '/^\[options\]$/a DisableSandboxFilesystem' "$root_dir/etc/pacman.conf"

# The generic image may ship a systemd-resolved stub symlink; no resolver daemon
# runs inside this offline rootfs provisioning chroot.
rm -f "$root_dir/etc/resolv.conf"
cat > "$root_dir/etc/resolv.conf" <<'EOF'
nameserver 1.1.1.1
nameserver 8.8.8.8
EOF

# Register AArch64 user-mode emulation for pacman and package install scripts.
if [[ ! -x /usr/bin/qemu-aarch64-static ]]; then
    echo "qemu-aarch64-static is required to provision the AArch64 rootfs on x86_64 CI." >&2
    exit 1
fi
binfmt_mounted=0
if [[ ! -e /proc/sys/fs/binfmt_misc/status ]]; then
    mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc
    binfmt_mounted=1
fi
update-binfmts --enable qemu-aarch64
if [[ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]]; then
    echo "AArch64 binfmt registration is not active." >&2
    exit 1
fi
install -m 0755 /usr/bin/qemu-aarch64-static "$root_dir/usr/bin/qemu-aarch64-static"

mounted=()
cleanup() {
    for target in "${mounted[@]}"; do
        umount -R "$target" 2>/dev/null || true
    done
    if [[ "$binfmt_mounted" == "1" ]]; then
        umount /proc/sys/fs/binfmt_misc 2>/dev/null || true
    fi
}
trap cleanup EXIT
for name in dev proc sys; do
    mkdir -p "$root_dir/$name"
    mount --rbind "/$name" "$root_dir/$name"
    mount --make-rslave "$root_dir/$name"
    mounted+=("$root_dir/$name")
done

# Initialize the Arch Linux ARM keyring and install the Node 24 LTS toolchain.
chroot "$root_dir" /usr/bin/pacman-key --init
chroot "$root_dir" /usr/bin/pacman-key --populate archlinuxarm
chroot "$root_dir" /usr/bin/pacman -Syu --noconfirm --needed \
    nodejs-lts-krypton npm corepack uv ca-certificates

# The terminal is a PRoot userspace, not a bootable systemd image.
chroot "$root_dir" /usr/bin/corepack enable
chroot "$root_dir" /usr/bin/corepack prepare pnpm@12.23.0 --activate
chroot "$root_dir" /usr/bin/node --version | grep -Eq '^v24\.'
chroot "$root_dir" /usr/bin/pnpm --version | grep -Fx '12.23.0'

mkdir -p \
    "$root_dir/dev/pts" \
    "$root_dir/proc" \
    "$root_dir/sys" \
    "$root_dir/tmp" \
    "$root_dir/sdcard" \
    "$root_dir/storage" \
    "$root_dir/home/gpt" \
    "$root_dir/etc/profile.d" \
    "$root_dir/run/operit"
chmod 1777 "$root_dir/tmp"

# Do not retain host-boot assumptions or enable background services in the guest.
rm -f "$root_dir/etc/ssh/ssh_host_"* 2>/dev/null || true
rm -f "$root_dir/etc/machine-id"
: > "$root_dir/etc/machine-id"
cat > "$root_dir/etc/hostname" <<'EOF'
gpt-linux
EOF
cat > "$root_dir/etc/resolv.conf" <<'EOF'
nameserver 1.1.1.1
nameserver 8.8.8.8
EOF
cat > "$root_dir/etc/profile.d/gpt.sh" <<'EOF'
export HOME=/home/gpt
export LANG=C.UTF-8
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export EDITOR=vi
EOF
printf 'Arch Linux ARM AArch64 userspace\n' > "$root_dir/etc/gpt-linux-release"
date -u +%Y-%m-%dT%H:%M:%SZ > "$root_dir/etc/gpt-rootfs-build-date"

# No Android shared-storage or /data host paths are mounted by the Android PRoot launcher.
# /sdcard and /storage are empty guest-owned directories until a future explicit SAF grant.

cleanup
trap - EXIT
rm -f "$root_dir/usr/bin/qemu-aarch64-static"
rm -rf "$root_dir/var/cache/pacman/pkg/"* "$root_dir/root/.gnupg" "$root_dir/var/log/journal/"* 2>/dev/null || true

output="$asset_dir/rootfs.tar.gz.bin"
tmp_output="$output.partial"
tar --numeric-owner --sort=name --mtime='UTC 2026-01-01' --xattrs --acls -cf - -C "$root_dir" . | gzip -n > "$tmp_output"
mv "$tmp_output" "$output"
sha256sum "$output" > "$output.sha256"

echo "Built signed-source Arch Linux ARM AArch64 rootfs: $output"
