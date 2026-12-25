#!/usr/bin/env bash
source "$(dirname "$0")/layout.sh"
cd "$work"
# Optional locally unpacked Ubuntu build dependencies.
if [[ -x $work/deps/usr/bin/swig ]]; then
    dep="$work/deps/usr"
    export PATH="$dep/bin:$PATH"
    export PYTHONPATH="$dep/lib/python3/dist-packages${PYTHONPATH:+:$PYTHONPATH}"
    export SWIG_LIB="$dep/share/swig4.0"
    export C_INCLUDE_PATH="$dep/include/python3.12:$dep/include/x86_64-linux-gnu/python3.12:$dep/include${C_INCLUDE_PATH:+:$C_INCLUDE_PATH}"
    export LIBRARY_PATH="$dep/lib/x86_64-linux-gnu${LIBRARY_PATH:+:$LIBRARY_PATH}"
fi
b=$board
a=arm-trusted-firmware-2.14-stm32mp-r1
o=optee_os-4.8.0-stm32mp-r1
u=u-boot-2026.04-stm32mp-r1
for name in "$o" "$u"; do
    prepare_source "$name"
done

# Always build BL2 from the verified ST archive. Keep its board-specific
# settings separate from the vendor cache and from other board builds.
scratch=$(mktemp -d "$work/bl2.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
unzip -q "$sources/$a.zip" -d "$scratch"
a="$scratch/$a"
cp "$boot_dts/tf-a/"*.dts "$boot_dts/atk-rails.dtsi" "$a/fdts/"
python3 "$repo/scripts/configure_bl2.py" "$a"
tfa=(-C "$a" -j"$jobs" PLAT=stm32mp1 ARCH=aarch32 ARM_ARCH_MAJOR=7
     AARCH32_SP=optee STM32MP1_OPTEE_IN_SYSRAM=0 DTB_FILE_NAME="$b.dtb")
# TF-A does not track changes to all platform flags in an existing build.
make "${tfa[@]}" BUILD_BASE=./build-usb LOG_LEVEL=40 STM32MP_USB_PROGRAMMER=1 all
make "${tfa[@]}" BUILD_BASE=./build-emmc STM32MP_EMMC=1 all fiptool

cp "$boot_dts/optee/$b.dts" "$boot_dts/atk-rails.dtsi" "$o/core/arch/arm/dts/"
make -C "$o" -j"$jobs" PLATFORM=stm32mp1 PLATFORM_FLAVOR=157D_ATK \
    CFG_EXT_DTS="$boot_dts/optee" CFG_EMBED_DTB_SOURCE_FILE="$b.dts" \
    CFG_STM32MP_PROFILE=system_services CFG_STPMIC1=n CFG_STPMIC2=n O=out-atk

cp "$boot_dts/u-boot/$b-u-boot.dtsi" "$u/arch/arm/dts/"
{ echo '#define ATK_UBOOT 1'; cat "$repo/dts/$b.dts"; } > "$u/dts/upstream/src/arm/st/$b.dts"
cpu=arch/arm/mach-stm32mp/stm32mp1/cpu.c
cp "$repo/drivers/atk-uboot.h" "$u/${cpu%/*}/"
unzip -p "$sources/$u.zip" "$u/$cpu" | sed \
    -e '/^int arch_misc_init(void)/i #include "atk-uboot.h"' \
    -e '/^[[:space:]]*setup_serial_number();/a\	atk_mac_fallback();' > "$u/$cpu"
grep -q 'atk_mac_fallback();' "$u/$cpu"
board_src=board/st/stm32mp1/stm32mp1.c
cp "$repo/drivers/atk-display.h" "$u/${board_src%/*}/"
unzip -p "$sources/$u.zip" "$u/$board_src" | sed \
    -e '/^int board_late_init(void)/i #include "atk-display.h"' \
    -e '/^int board_late_init(void)/,/^}/s/^	return 0;/	atk_select_panel();\n	return 0;/' > "$u/$board_src"
grep -q 'atk_select_panel();' "$u/$board_src"
sed -e "s|^CONFIG_DEFAULT_DEVICE_TREE=.*|CONFIG_DEFAULT_DEVICE_TREE=\"st/$b\"|" \
    -e '/^CONFIG_DEFAULT_FDT_FILE=/d' -e '/^CONFIG_.*FWU.*=/d' \
    -e '/^CONFIG_ENV_/d' -e '/^CONFIG_CMD_ERASEENV=/d' \
    "$u/configs/stm32mp15_defconfig" > "$u/configs/atk_defconfig"
echo "CONFIG_DEFAULT_FDT_FILE=\"$b.dtb\"" >> "$u/configs/atk_defconfig"
echo '# CONFIG_FWU_MULTI_BANK_UPDATE is not set' >> "$u/configs/atk_defconfig"
cat >> "$u/configs/atk_defconfig" <<'EOF'
CONFIG_PHY_MOTORCOMM=y
CONFIG_ENV_IS_NOWHERE=y
# CONFIG_ENV_IS_IN_MMC is not set
# CONFIG_ENV_IS_IN_SPI_FLASH is not set
# CONFIG_ENV_IS_IN_UBI is not set
# CONFIG_CMD_SAVEENV is not set
# CONFIG_CMD_ERASEENV is not set
EOF
# ATK uses a single external PHY with revision-dependent MDIO straps.
eqos=drivers/net/dwc_eth_qos
unzip -p "$sources/$u.zip" "$u/$eqos.c" | sed \
    '/debug("Failed to find phy-handle");/{n;s/return -ENODEV;/return -1; \/\* scan the bus \*\//;}' > "$u/$eqos.c"
grep -q 'scan the bus' "$u/$eqos.c"
unzip -p "$sources/$u.zip" "$u/${eqos}_stm32.c" | sed \
    -e '/^static int eqos_start_resets_stm32(/,/^}/s/udelay(2);/mdelay(20);/' \
    -e '/dm_gpio_set_value(\&eqos->phy_reset_gpio, 0);/a\		mdelay(100);' > "$u/${eqos}_stm32.c"
grep -q 'mdelay(100)' "$u/${eqos}_stm32.c"
make -C "$u" atk_defconfig
make -C "$u" -j"$jobs" DEVICE_TREE="st/$b"

bl2="$a/build-emmc/stm32mp1/release"
usb="$a/build-usb/stm32mp1/release"
tee="$o/out-atk/core"
tool="$bl2/tools/fiptool/fiptool"
fw="$bl2/fdts/$b-fw-config.dtb"
out="$out/firmware"
mkdir -p "$out"
"$tool" create --fw-config "$fw" --hw-config "$u/u-boot.dtb" \
    --tos-fw "$tee/tee-header_v2.bin" --tos-fw-extra1 "$tee/tee-pager_v2.bin" \
    --nt-fw "$u/u-boot-nodtb.bin" "$out/fip.bin"
"$tool" info "$out/fip.bin"
verify=$(mktemp -d "$work/fip.XXXXXXXX")
"$tool" unpack --out "$verify" --fw-config fw.dtb --hw-config hw.dtb \
    --tos-fw header --tos-fw-extra1 pager --nt-fw bl33 "$out/fip.bin"
cmp "$verify/fw.dtb" "$fw"
cmp "$verify/hw.dtb" "$u/u-boot.dtb"
cmp "$verify/header" "$tee/tee-header_v2.bin"
cmp "$verify/pager" "$tee/tee-pager_v2.bin"
cmp "$verify/bl33" "$u/u-boot-nodtb.bin"
rm "$verify"/{fw.dtb,hw.dtb,header,pager,bl33}
rmdir "$verify"
cp "$usb/tf-a-$b.stm32" "$out/tf-a-$b-usb.stm32"
cp "$usb/fdts/$b-bl2.dtb" "$out/usb-bl2.dtb"
cp "$bl2/tf-a-$b.stm32" "$bl2/fdts/$b-bl2.dtb" "$fw" "$out/"
cp "$tee/arch/arm/dts/$b.dtb" "$out/optee.dtb"
cp "$o/out-atk/conf.mk" "$out/optee.conf"
cp "$u/.config" "$out/u-boot.config"
cp "$u/u-boot.dtb" "$u/u-boot-nodtb.bin" "$tee/tee-header_v2.bin" "$tee/tee-pager_v2.bin" "$out/"
cd "$out"
sha256sum *.stm32 *.dtb *.bin optee.conf u-boot.config > SHA256SUMS
