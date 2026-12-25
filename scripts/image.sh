#!/usr/bin/env bash
# Preserve numeric UID/GID when populating ext4 without mounting the image.
source "$(dirname "$0")/layout.sh"
base=$1
stage=$2
root="$stage/root"
mkdir "$root"
tar --numeric-owner --same-owner -xzpf "$base" -C "$root"
test -x "$root/usr/lib/systemd/systemd"
test -L "$root/usr/sbin/init"
# Ubuntu uses merged /usr. Extract lib/modules under /usr, avoiding the /lib symlink.
tar --no-same-owner -xzf "$out/modules.tar.gz" -C "$root/usr"
chown -R 0:0 "$root/usr/lib/modules"
bash "$repo/scripts/firmware.sh" "$root"
chown -R 0:0 "$root/usr/lib/firmware/rtl_bt" "$root/usr/lib/firmware/rtw88" "$root/usr/share/doc/atk-firmware"
# Static target files and their modes are shared with the image verifier.
while IFS=$'\t' read -r mode src dest; do
    [[ $mode =~ ^0[0-7]{3}$ && $src == @(configs|tools)/* && $dest == /* && $dest != *..* ]] || exit 1
    install -D -o 0 -g 0 -m "$mode" "$repo/$src" "$root$dest"
done < "$configs/install.tsv"
# systemd-growfs grows a mounted filesystem in place; it never edits the GPT.
units="$root/etc/systemd/system"
vendor="$root/usr/lib/systemd/system"
# Run before the vendor ssh.service checks its configuration with sshd -t.
test -x "$root/usr/sbin/sshd"
test -x "$root/usr/bin/ssh-keygen"
test -L "$units/multi-user.target.wants/ssh.service"
test ! -L "$units/sockets.target.wants/ssh.socket"
mkdir -p "$units/ssh.service.requires"
ln -s ../atk-ssh-hostkeys.service "$units/ssh.service.requires/atk-ssh-hostkeys.service"
test -x "$root/usr/lib/systemd/systemd-growfs"
test -f "$vendor/systemd-growfs-root.service"
mkdir -p "$units/local-fs.target.wants"
ln -s /usr/lib/systemd/system/systemd-growfs-root.service \
    "$units/local-fs.target.wants/systemd-growfs-root.service"

# Local accounts can log in while NetworkManager starts. Preserve the other
# Ubuntu ordering constraints, PAM and the normal nologin lifecycle.
sessions=systemd-user-sessions.service
grep -q '^After=.* network.target' "$vendor/$sessions"
sed '/^After=/s/ network\.target\b//' "$vendor/$sessions" > "$units/$sessions"
chmod 644 "$units/$sessions"
chown 0:0 "$units/$sessions"
test -x "$root/usr/sbin/modprobe" || test -L "$root/usr/sbin/modprobe"
release=$(cat "$out/kernel.release")
test -s "$root/usr/lib/modules/$release/modules.dep"
install -Dm644 "$out/kernel.release" "$root/etc/atk-release"
mknod -m 600 "$root/dev/console" c 5 1
mknod -m 666 "$root/dev/null" c 1 3
mkfs.ext4 -q -F -m 1 -L rootfs -O ^orphan_file,^metadata_csum_seed \
    -d "$root" "$stage/images/rootfs.ext4" 1536M
