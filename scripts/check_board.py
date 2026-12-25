"""Validate ATK default pin selections and required enabled nodes in compiled DTBs."""
import struct
import sys
from pathlib import Path


def nodes(path):
    blob = path.read_bytes()
    magic, size, pos, strings = struct.unpack_from(">4I", blob)
    if magic != 0xd00dfeed or size > len(blob):
        raise ValueError(f"Invalid DTB {path}")
    tree, stack = {}, []
    while pos < strings:
        token, = struct.unpack_from(">I", blob, pos)
        pos += 4
        if token == 1:
            end = blob.index(0, pos)
            stack.append(blob[pos:end].decode())
            tree["/".join(stack)] = {}
            pos = (end + 4) & ~3
        elif token == 2:
            stack.pop()
        elif token == 3:
            length, offset = struct.unpack_from(">II", blob, pos)
            pos += 8
            start = strings + offset
            key = blob[start:blob.index(0, start)].decode()
            tree["/".join(stack)][key] = blob[pos:pos + length]
            pos = (pos + length + 3) & ~3
        elif token == 9 and not stack:
            return tree
        elif token != 4:
            break
    raise ValueError(f"Malformed DTB {path}")


def check(path):
    tree = nodes(path)
    ph = {v["phandle"]: k for k, v in tree.items() if "phandle" in v}
    pins, enabled = {}, set()

    def claim(bank, line, owner):
        pin = f"P{chr(65+bank)}{line}"
        previous = pins.setdefault(pin, owner)
        if previous != owner:
            raise ValueError(f"{path}: {pin} used by {previous} and {owner}")

    # GPIO ports share a single STM32 EXTI mux for each line number.
    irqs = {}

    def irq(handle, line, owner):
        provider = ph.get(handle, "")
        if "/gpio@" not in provider:
            return
        previous = irqs.setdefault(line, (provider, owner))
        if previous[0] != provider:
            raise ValueError(f"{path}: EXTI{line} shared by {previous[1]} and {owner}")

    disabled = set()
    for name, props in tree.items():
        if name.rpartition("/")[0] in disabled or props.get("status", b"okay\0") not in (b"okay\0", b"ok\0"):
            disabled.add(name)
            continue
        enabled.update(props.get("compatible", b"").decode().split("\0"))
        for handle, in struct.iter_unpack("4s", props.get("pinctrl-0", b"")):
            group = ph[handle]
            for child, values in tree.items():
                if child == group or child.startswith(group + "/"):
                    for cell, in struct.iter_unpack(">I", values.get("pinmux", b"")):
                        claim(cell >> 12, cell >> 8 & 15, name)
        if "interrupts" in props and "interrupt-parent" in props:
            handle = props["interrupt-parent"]
            if "/gpio@" in ph.get(handle, ""):
                for line, _ in struct.iter_unpack(">II", props["interrupts"]):
                    irq(handle, line, name)
        parent = tree.get(name.rpartition("/")[0], {})
        uses_irq = (parent.get("compatible") == b"gpio-keys\0" or
                    props.get("compatible") == b"dht11\0")
        for key, data in props.items():
            if key in ("gpio", "gpios") or key.endswith("-gpios"):
                for handle, line, flags in struct.iter_unpack(">4sII", data):
                    if uses_irq and key == "gpios":
                        irq(handle, line, name)
                    gpio = ph[handle]
                    base = int(gpio.rsplit("@", 1)[1], 16)
                    claim(25 if base == 0x54004000 else (base - 0x50002000) // 4096, line, name)
        if "remote-endpoint" in props:
            peer = tree[ph[props["remote-endpoint"]]]
            if peer.get("remote-endpoint") != props.get("phandle"):
                raise ValueError(f"{path}: asymmetric endpoint {name}")
    if not pins.get("PA9", "").endswith("/mmc@58007000"):
        raise ValueError(f"{path}: PA9 must remain on eMMC")
    if "-hdmi" in path.stem:
        for pin in ("PB10", "PB9", "PC3"):
            if not pins.get(pin, "").endswith("/audio-controller@4000b000"):
                raise ValueError(f"{path}: missing I2S2 on {pin}")
    otg = tree["/soc/bus@5c007000/usb-otg@49000000"]
    phy = "/soc/usbphyc@5a006000"
    if ph.get(otg["phys"][:4]) != phy + "/usb-phy@1":
        raise ValueError(f"{path}: USB OTG requires USBPHYC port 1")
    for consumer, rail, index in ((otg, "usb33d", 2), (tree[phy], "vdda1v1", 0),
                                  (tree[phy], "vdda1v8", 1)):
        if ph.get(consumer.get(rail + "-supply")) != f"/firmware/scmi/protocol@17/regulators/regulator@{index}":
            raise ValueError(f"{path}: incorrect SCMI supply for {rail}")
    host = tree["/soc/usb@5800d000"]
    companion = "/soc/usb@5800c000"
    if (ph.get(host.get("companion")) != companion or companion in disabled or
            host.get("status") != b"okay\0" or "wakeup-source" not in host or
            ph.get(host["phys"][:4]) != phy + "/usb-phy@0"):
        raise ValueError(f"{path}: EHCI/OHCI host or wake configuration")
    dual = "-fusb302" in path.stem or "-stusb1600" in path.stem
    if (otg.get("dr_mode") != (b"otg\0" if dual else b"peripheral\0") or
            ("usb-role-switch" in otg) != dual or "wakeup-source" not in otg or
            otg.get("status") != b"okay\0"):
        raise ValueError(f"{path}: invalid OTG role or wake configuration")
    if dual:
        fusb = "-fusb302" in path.stem
        cc = "/soc/bus@5c007000/i2c@40012000/typec@" + ("22" if fusb else "28")
        ctl = tree[cc]
        con = cc + "/connector"
        ep = tree[con + "/port/endpoint"]
        if (ph.get(ep.get("remote-endpoint")) != "/soc/bus@5c007000/usb-otg@49000000/port/endpoint"
                or tree[con].get("power-role") != b"dual\0"
                or not ph.get(ctl.get("interrupt-parent"), "").endswith("/gpio@50008000")
                or ctl.get("interrupts") != struct.pack(">II", 2, 8 if fusb else 2)
                or ph.get(ctl.get("vbus-supply" if fusb else "vdd-supply")) != "/regulator-typec"):
            raise ValueError(f"{path}: invalid Type-C routing")
        if fusb and (pins.get("PZ6") != "/regulator-typec" or
                     "enable-active-high" not in tree["/regulator-typec"]):
            raise ValueError(f"{path}: expected switched VBUS on PZ6")
    if "wakeup-source" not in tree["/gpio-keys/key-1"] or pins.get("PH7") != "/gpio-keys/key-1":
        raise ValueError(f"{path}: KEY1 wake must remain on PH7")
    rtc = tree["/soc/bus@5c007000/i2c@5c002000/rtc@51"]
    if ("wakeup-source" in rtc) != ("-rtc" in path.stem):
        raise ValueError(f"{path}: RTC wake does not match profile")
    seq = tree.get("/wifi-pwrseq", {})
    aliases = tree.get("/aliases", {})
    sdio = tree.get(aliases.get("mmc2", b"").rstrip(b"\0").decode(), {})
    uart = aliases.get("serial3", b"").rstrip(b"\0").decode()
    if "keep-power-in-suspend" not in sdio or not seq.get("phandle") or sdio.get("mmc-pwrseq") != seq["phandle"]:
        raise ValueError(f"{path}: missing SDMMC3 Wi-Fi power sequence")
    if pins.get("PF13") != "/wifi-pwrseq" or any(
            pins.get(pin) != uart + "/bluetooth" for pin in ("PF10", "PI11")):
        raise ValueError(f"{path}: invalid RTL8723DS control pins")
    if "-stusb1600" in path.stem and "-fusb302" in path.stem:
        raise ValueError("Choose one Type-C controller")
    if "-rtc" in path.stem and not irqs.get(3, ("",))[0].endswith("gpio@5000a000"):
        raise ValueError("RTC IRQ must be on PI3")
    if "-wlwake" in path.stem and not irqs.get(1, ("",))[0].endswith("gpio@50008000"):
        raise ValueError("Wi-Fi wake must be on PG1")
    if not pins.get("PI10", "").endswith("/ethernet@5800a000/mdio/ethernet-phy@" + ("1" if "-rtl8211" in path.stem else "4")):
        raise ValueError(f"{path}: PHY reset must use PI10")
    if pins.get("PF12") != "/can-transceiver":
        raise ValueError(f"{path}: TJA1042 STB must use PF12")
    required = {"nxp,tja1042", "st,stm32-thermal", "liteon,ap3216c", "st,stm32-pwm", "nxp,pcf8563",
                "mmc-pwrseq-simple", "realtek,rtl8723ds-bt",
                "cirrus,cs42l51", "invensense,icm20608d", "bosch,m_can"}
    variants = {
        "rtc": {"gpio-keys-polled"},
        "rgb": {"panel-dpi"}, "mipi": {"alientek,atk-hx8394", "st,stm32-dsi"},
        "hdmi": {"sil,sii9022", "st,stm32-cec", "st,stm32h7-i2s"}, "gt9147": {"goodix,gt9147"},
        "ft5206": {"edt,edt-ft5206"}, "camera": {"ovti,ov5640", "st,stm32-dcmi"},
        "stusb1600": {"st,stusb1600"}, "fusb302": {"fcs,fusb302"},
        "dht11": {"dht11"}, "ds18b20": {"w1-gpio"},
        "spdif": {"linux,spdif-dir", "linux,spdif-dit", "st,stm32h7-spdifrx"},
    }
    for variant, compatible in variants.items():
        if "-" + variant in path.stem:
            required.update(compatible)
        elif enabled & compatible:
            raise ValueError(f"{path}: unexpected {variant}")
    if required - enabled:
        raise ValueError(f"{path}: missing {required - enabled}")


if __name__ == "__main__":
    for filename in sys.argv[1:]:
        check(Path(filename))
    print(f"Checked {len(sys.argv)-1} ATK device trees")
