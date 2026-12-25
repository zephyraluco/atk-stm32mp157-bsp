#!/usr/bin/env python3
"""Check the eMMC release without connecting to or writing to a device."""

import argparse
import csv
import hashlib
import re
import struct
import subprocess
import zipfile
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
OUTPUT = REPO / "output" / "artifacts" / (REPO / "VERSION").read_text().strip()
BOARD = "stm32mp157d-atk"
LAYOUT = "FlashLayout_emmc.tsv"
ROOT_UUID = "491f6117-415d-4f53-88c9-6e0de54deac6"
MIB = 1024 * 1024


def require(ok: bool, message: str) -> None:
    if not ok:
        raise ValueError(message)


def check_layout(folder: Path) -> set[str]:
    """Match the STM32MP15 USB phases, eMMC hardware areas and GPT."""
    with (folder / LAYOUT).open(encoding="ascii", newline="") as stream:
        rows = list(csv.reader(stream, delimiter="\t"))
    require(len(rows) == 8 and all(len(row) == 7 for row in rows), "TSV shape")
    require(rows[0][0] == "#Opt", "TSV header")
    expected = [
        ("-", 1, "fsbl-boot", "Binary", "none", "0x0", "tf-a-usb.stm32"),
        ("-", 3, "fip-boot", "FIP", "none", "0x0", "fip.bin"),
        ("P", 4, "fsbl1", "Binary", "mmc1", "boot1", "tf-a-emmc.stm32"),
        ("P", 5, "fsbl2", "Binary", "mmc1", "boot2", "tf-a-emmc.stm32"),
    ]
    for row, phase in zip(rows[1:5], expected, strict=True):
        require((row[0], int(row[1], 0), *row[2:]) == phase, f"Bad phase {row}")
    gpt = rows[5:]
    offsets = [int(row[5], 0) for row in gpt]
    require(offsets == [4 * MIB, 8 * MIB, 72 * MIB], "Unexpected GPT offsets")
    for row, start, end, name, kind, image in zip(
        gpt, offsets, offsets[1:] + [2044 * MIB],
        ["fip", "bootfs", "rootfs"],
        ["FIP", "System", "FileSystem"],
        ["fip.bin", "bootfs.ext4", "rootfs.ext4"], strict=True,
    ):
        require(row[2:5] == [name, kind, "mmc1"], f"Wrong GPT target {row}")
        require(row[0] == "P" and row[6] == image, f"Bad image mapping {name}")
        require(0 < start < end and start % (4 * MIB) == 0, f"Bad offset {name}")
        size = (folder / image).stat().st_size
        require(0 < size <= end - start, f"Size out of range for {name}")
    require([int(row[1], 0) for row in gpt] == [6, 0x21, 0x22], "GPT phase IDs")
    return {row[6] for row in rows[1:]}


def check_firmware(folder: Path) -> None:
    for mode, suffix in (("usb", "-usb"), ("emmc", "")):
        raw = (folder / f"tf-a-{mode}.stm32").read_bytes()
        require(raw[:4] == b"STM2" and len(raw) > 256, f"{mode} STM32 header")
        checksum, version, length = struct.unpack_from("<III", raw, 68)
        require(version == 0x10000 and length == len(raw) - 256, f"{mode} BL2 size")
        require(sum(raw[256:]) & 0xFFFFFFFF == checksum, f"{mode} BL2 checksum")
        src = OUTPUT / "firmware" / f"tf-a-{BOARD}{suffix}.stm32"
        require(raw == src.read_bytes(), f"Stale {mode} BL2")
    fip = (folder / "fip.bin").read_bytes()
    require(fip[:4] == struct.pack("<I", 0xAA640001), "FIP header")
    require(fip == (OUTPUT / "firmware/fip.bin").read_bytes(), "Stale FIP")


def debugfs(image: Path, command: str) -> bytes:
    result = subprocess.run(
        ["debugfs", "-R", command, str(image)], capture_output=True, check=True,
    )
    require(bool(result.stdout), f"{command} failed in {image.name}")
    return result.stdout


def check_menu(config: str) -> list[str]:
    labels = re.split(r"^LABEL ", config, flags=re.MULTILINE)[1:]
    names = [label.splitlines()[0] for label in labels]
    require(names and names[0] == "atk" and names[-1] == "debug" and
            len(names) == len(set(names)) and "auto" in names, "Boot menu labels")
    files = []
    for name, label in zip(names, labels):
        args = re.findall(r"^    APPEND (.+)$", label, re.MULTILINE)
        require(len(args) == 1, f"Missing boot arguments: {name}")
        tokens = args[0].split()
        require("console=ttySTM0,115200n8" in tokens and f"root=PARTUUID={ROOT_UUID}" in tokens,
                f"Wrong root or console: {name}")
        verbose = {"earlycon", "ignore_loglevel", "printk.time=1"}
        if name == "debug":
            require(verbose.issubset(tokens) and "loglevel=4" not in tokens, "Debug logging")
        else:
            require("loglevel=4" in tokens and verbose.isdisjoint(tokens), "Normal logging")
        if name == "auto":
            require("    FDTDIR /" in label, "Panel detection")
            continue
        dtbs = re.findall(r"^    FDT /([\w.-]+\.dtb)$", label, re.MULTILINE)
        require(len(dtbs) == 1 and dtbs[0].startswith(BOARD), f"Wrong FDT: {name}")
        if name == "debug":
            require(dtbs[0] == files[0], "Debug must use the selected board")
        else:
            files.append(dtbs[0])
    require(len(files) == len(set(files)), "Duplicate board")
    return files


def check_filesystems(folder: Path) -> None:
    boot, root = folder / "bootfs.ext4", folder / "rootfs.ext4"
    for fs in (boot, root):
        subprocess.run(["e2fsck", "-fn", str(fs)], check=True)
    config = debugfs(boot, "cat /extlinux/extlinux.conf").decode("ascii")
    require(config.startswith("DEFAULT atk\nPROMPT 0\nTIMEOUT 50\nLABEL atk\n"),
            "Expected direct boot with manual menu support")
    files = check_menu(config)
    for filename in ("zImage", *files):
        data = debugfs(boot, f"cat /{filename}")
        require(data == (OUTPUT / filename).read_bytes(), f"Stale {filename}")
    require(b"../lib/systemd/systemd" in debugfs(root, "stat /usr/sbin/init"), "PID 1")
    require(b"0755" in debugfs(root, "stat /usr/lib/systemd/systemd"), "systemd")
    units = "/etc/systemd/system"
    for link, target in (
        ("local-fs.target.wants/systemd-growfs-root.service", "systemd-growfs-root.service"),
        ("default.target", "multi-user.target"),
        ("getty.target.wants/serial-getty@ttySTM0.service", "serial-getty@.service"),
        ("multi-user.target.wants/ssh.service", "ssh.service"),
        ("ssh.service.requires/atk-ssh-hostkeys.service", "atk-ssh-hostkeys.service"),
        ("multi-user.target.wants/NetworkManager.service", "NetworkManager.service"),
        ("bluetooth.target.wants/bluetooth.service", "bluetooth.service"),
        ("sysinit.target.wants/systemd-resolved.service", "systemd-resolved.service"),
        ("sysinit.target.wants/systemd-timesyncd.service", "systemd-timesyncd.service"),
    ):
        require(target.encode() in debugfs(root, f"stat {units}/{link}"), link)
    debugfs(root, "stat /usr/lib/systemd/systemd-growfs")
    sessions = debugfs(root, f"cat {units}/systemd-user-sessions.service")
    require(b"network.target" not in sessions.split() and b"remote-fs.target" in sessions
            and b"nss-user-lookup.target" in sessions, "Local login ordering")
    require(b"Size: 0" in debugfs(root, "stat /etc/machine-id"), "Machine ID")
    require(b"04755" in debugfs(root, "stat /usr/bin/sudo"), "sudo mode")
    accounts = debugfs(root, "cat /etc/passwd").splitlines()
    require(any(row.startswith(b"jz:") and row.endswith(b":/home/jz:/bin/bash")
                for row in accounts), "jz login shell")
    groups = debugfs(root, "cat /etc/group").splitlines()
    require(any(row.startswith(b"sudo:") and b"jz" in row.split(b":")[-1].split(b",")
                for row in groups), "jz sudo membership")
    shadow = dict(line.split(b":", 2)[:2] for line in debugfs(root, "cat /etc/shadow").splitlines())
    require(bool(shadow.get(b"jz")) and not shadow[b"jz"].startswith((b"!", b"*")),
            "jz must have an unlocked password")
    require(shadow[b"root"].startswith((b"!", b"*")), "Root login must remain locked")
    for binary in ("/usr/sbin/sshd", "/usr/bin/ssh-keygen"):
        require(b"0755" in debugfs(root, f"stat {binary}"), binary)
    require(b"ssh_host_" not in debugfs(root, "ls -p /etc/ssh"), "Unexpected SSH host keys")
    for directory in ("sockets.target.wants", "ssh.service.requires"):
        if directory.encode() in debugfs(root, f"ls -p {units}"):
            require(b"ssh.socket" not in debugfs(root, f"ls -p {units}/{directory}"), "SSH socket enabled")
    require(b"Include /etc/ssh/sshd_config.d/*.conf" in debugfs(root, "cat /etc/ssh/sshd_config"),
            "Missing sshd configuration include")
    debugfs(root, "stat /home/jz")
    debugfs(root, "stat /dev/console")
    release = (OUTPUT / "kernel.release").read_text().strip()
    require(debugfs(root, "cat /etc/atk-release").decode().strip() == release, "Kernel release")
    manifest = (REPO / "configs/install.tsv").read_text().splitlines()
    for mode, src, dest in csv.reader(manifest, delimiter="\t"):
        stat = debugfs(root, f"stat {dest}")
        require(re.search(rb"Mode:\s+" + mode.encode() + rb"\b", stat), f"Mode mismatch: {dest}")
        require(re.search(rb"User:\s+0\s+Group:\s+0\b", stat), f"Owner mismatch: {dest}")
        require(debugfs(root, f"cat {dest}") == (REPO / src).read_bytes(), f"Stale {dest}")
    for name in ("rtw88/rtw8723d_fw.bin", "rtl_bt/rtl8723ds_fw.bin", "rtl_bt/rtl8723ds_config.bin"):
        require(debugfs(root, f"cat /usr/lib/firmware/{name}") ==
                (REPO / "firmware" / name).read_bytes(), f"Firmware mismatch: {name}")
    for name in ("regulatory.db", "regulatory.db.p7s"):
        debugfs(root, f"stat /usr/lib/firmware/{name}")
    debugfs(root, "stat /usr/sbin/iw")
    require(b"except:type:ethernet" in debugfs(root, "cat /etc/NetworkManager/conf.d/90-atk.conf"),
            "NetworkManager Ethernet policy")
    for name in ("nmcli", "bluetoothctl", "gpiodetect", "v4l2-ctl", "aplay", "candump"):
        debugfs(root, f"stat /usr/bin/{name}")
    dep = debugfs(root, f"cat /usr/lib/modules/{release}/modules.dep")
    for mod in ("g_cdc", "g_ether", "rtw88_8723ds", "hci_uart", "btrtl", "cfg80211", "mac80211", "ov5640", "panel-himax-hx8394", "rpmsg_tty", "w1-gpio", "dht11", "qmi_wwan"):
        require(f"/{mod}.ko".encode() in dep, f"Missing kernel module {mod}")


def check_zip(folder: Path, archive: Path, files: set[str]) -> None:
    with zipfile.ZipFile(archive) as release:
        require(sorted(release.namelist()) == sorted(files), "Unexpected ZIP entries")
        for name in files:
            with release.open(name) as packed, (folder / name).open("rb") as source:
                require(
                    hashlib.file_digest(packed, "sha256").digest()
                    == hashlib.file_digest(source, "sha256").digest(),
                    f"ZIP content differs for {name}",
                )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("archive", type=Path, nargs="?")
    args = parser.parse_args()
    files = check_layout(args.folder)
    subprocess.run(["sha256sum", "--quiet", "-c", "SHA256SUMS"], cwd=args.folder, check=True)
    check_firmware(args.folder)
    check_filesystems(args.folder)
    if args.archive:
        check_zip(args.folder, args.archive, files | {LAYOUT, "SHA256SUMS"})
    print("CubeProgrammer eMMC package checks passed")


if __name__ == "__main__":
    main()
