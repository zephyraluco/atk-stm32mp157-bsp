#!/usr/bin/env bash
source "$(dirname "$0")/layout.sh"
if (( EUID != 0 )); then
    exec sudo env BUILD_DIR="$work" UBUNTU_MIRROR="${UBUNTU_MIRROR:-}" bash "$repo/scripts/rootfs.sh"
fi
base=sources/ubuntu/ubuntu-base-24.04.5-base-armhf.tar.gz
mirror=${UBUNTU_MIRROR:-https://ports.ubuntu.com/ubuntu-ports}
stage=$(mktemp -d /var/tmp/atk-systemd.XXXXXXXX)
trap 'rm -rf -- "$stage"' EXIT
root=$stage/fs
mkdir "$root"
(cd "$repo" && grep -F "  $base" sources/SHA256SUMS | sha256sum -c -)
tar --numeric-owner -xzpf "$repo/$base" -C "$root"
# The mounts disappear when unshare exits, before cleanup or archiving.
unshare --mount --propagation private bash "$repo/scripts/provision.sh" "$root" "$mirror"
tar --numeric-owner -czf "$stage/systemd.tar.gz" -C "$root" .
install -m 0644 "$stage/systemd.tar.gz" "$work/ubuntu-systemd-armhf.tar.gz"
echo "Prepared Ubuntu systemd base at $work/ubuntu-systemd-armhf.tar.gz"
