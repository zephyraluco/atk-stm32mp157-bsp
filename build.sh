#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source scripts/layout.sh
target=${1:-full}
case "$target" in
    deps)
        sudo apt-get update
        exec sudo apt-get install -y build-essential gcc-arm-linux-gnueabihf bc bison flex \
            unzip zip patch libssl-dev libelf-dev libgnutls28-dev uuid-dev swig python3-dev \
            python3-setuptools python3-pyelftools python3-cryptography python3-pycryptodome \
            python3-yaml device-tree-compiler qemu-user-static binfmt-support e2fsprogs \
            fakeroot kmod ca-certificates util-linux openssl ;;
    verify-sources) exec sha256sum --strict -c sources/SHA256SUMS ;;
    verify|full|all|kernel|bootloader|firmware|emmc|package|rootfs|update) ;;
    *) echo "Usage: bash build.sh [full|deps|verify-sources|bootloader|kernel|rootfs|emmc|update|verify]" >&2; exit 2 ;;
esac
exec 9>"$work/build.lock"
flock -n 9 || { echo "Another BSP build is running" >&2; exit 1; }
if [[ $target != verify ]]; then
    sha256sum --strict --quiet -c sources/SHA256SUMS
fi
case "$target" in
    full|all)
        bash scripts/bootloader.sh
        bash scripts/kernel.sh
        bash scripts/package.sh
        bash scripts/cube-emmc.sh
        bash scripts/verify.sh ;;
    bootloader|firmware) bash scripts/bootloader.sh ;;
    emmc|package) bash scripts/cube-emmc.sh ;;
    update) bash scripts/kernel.sh && bash scripts/package.sh ;;
    *) bash "scripts/$target.sh" ;;
esac
