#!/usr/bin/env bash
source "$(dirname "$0")/layout.sh"
cd "$out"
b=$board
bl2=firmware/$b-bl2.dtb
fw=firmware/$b-fw-config.dtb
tee=firmware/optee.dtb
ub=firmware/u-boot.dtb
scmi=/firmware/scmi
i2c=/soc/bus@5c007000/i2c@5c002000

check() {
    local value
    value=$(fdtget -t "$1" "$2" "$3" "$4")
    if [[ $value != "$5" ]]; then
        echo "$2 $3 $4 expected '$5', got '$value'" >&2
        exit 1
    fi
}

sha256sum --quiet -c SHA256SUMS
(cd firmware && sha256sum --quiet -c SHA256SUMS)
for stage in "registering supplies" "starting DDR" "starting USB FIP transfer"; do
    grep -aFq "ATK BL2: $stage" "firmware/tf-a-$b-usb.stm32" || {
        echo "Missing USB BL2 trace: $stage" >&2
        exit 1
    }
done
for tree in "$bl2" firmware/usb-bl2.dtb; do
    rails=$(dtc -q -I dtb -O dts "$tree" | grep -c 'compatible = "regulator-fixed"' || true)
    [[ $rails == 5 ]] || { echo "Expected 5 fixed supplies in $tree, found $rails" >&2; exit 1; }
done
check x "$fw" /dtb-registry/tos_fw load-address "0 fe000000"
check x "$fw" /dtb-registry/tos_fw max-size 2000000
check x "$bl2" /soc/ddr@5a003000 st,mem-size 40000000
check x "$bl2" /soc/mmc@58007000 bus-width 8
check x "$tee" /scmi-regu scmi-channel-id 0
grep -Fxq CFG_STM32_CPU_OPP=y firmware/optee.conf
for tree in "$bl2" firmware/usb-bl2.dtb "$tee"; do
    check s "$tree" /regulator-vddcore compatible regulator-fixed
    fdtget "$tree" /regulator-vddcore regulator-always-on >/dev/null
    check u "$tree" /regulator-vddcore regulator-min-microvolt 1350000
    check u "$tree" /regulator-vddcore regulator-max-microvolt 1350000
    if [[ $tree != "$tee" ]]; then
        fdtget "$tree" /regulator-vddcore regulator-off-in-suspend >/dev/null
    fi
done
for hz in 650000000 800000000; do
    node=/cpu0-opp-table/opp-$hz
    check u "$tee" "$node" opp-hz "0 $hz"
    fdtget "$tee" "$node" st,opp-default >/dev/null
done
check u "$tee" /cpu0-opp-table/opp-650000000 opp-microvolt 1200000
check u "$tee" /cpu0-opp-table/opp-800000000 opp-microvolt 1350000
check u "$tee" /cpu0-opp-table/opp-800000000 opp-supported-hw 2
tim15=/soc/etzpc@5c007000/timer@44006000
check s "$tee" "$tim15" status okay
check s "$tee" "$tim15/counter" status okay
timer_id=$(fdtget -tx "$tee" "$tim15" phandle)
check x "$tee" /osc-calibration/csi-calibration counter "$timer_id 0 8"
check x "$tee" /osc-calibration/hsi-calibration counter "$timer_id 0 7"
grep -Fxq CFG_STM32_TIM=y firmware/optee.conf
check s "$tee" /soc/rcc@50000000 compatible st,stm32mp1-rcc-secure
check u "$tee" /soc/pwr@50001000 system_suspend_supported_soc_modes "0 1"
for key in PM_ARM32 PSCI_ARM32 DDR_LOWPOWER; do
    grep -Fxq "CFG_$key=y" firmware/optee.conf
done
for key in SCMI_PTA SCMI_MSG_CLOCK SCMI_MSG_RESET_DOMAIN SCMI_MSG_PERF_DOMAIN SCMI_MSG_VOLTAGE_DOMAIN; do
    grep -Fxq "CFG_$key=y" firmware/optee.conf
done
for key in PHY_MOTORCOMM PHY_REALTEK CMD_MDIO SCMI_AGENT_OPTEE CLK_SCMI RESET_SCMI DM_REGULATOR_SCMI CMD_STM32PROG_USB DFU_MMC CMD_GPT MMC_WRITE SUPPORT_EMMC_BOOT BOOTMETH_EXTLINUX USB_GADGET_DWC2_OTG; do
    grep -Fxq "CONFIG_$key=y" firmware/u-boot.config
done
check s firmware/usb-bl2.dtb /soc/usb-otg@49000000 status okay
grep -Fxq CONFIG_ENV_IS_NOWHERE=y firmware/u-boot.config
if grep -Eq '^CONFIG_(ENV_IS_IN_.*|CMD_SAVEENV|CMD_ERASEENV)=y$' firmware/u-boot.config ||
   fdtget "$ub" /config u-boot,mmc-env-partition >/dev/null 2>&1; then
    echo "Unexpected persistent U-Boot environment" >&2
    exit 1
fi
check s "$ub" /aliases mmc1 /soc/mmc@58007000
check s "$ub" /soc/mmc@58005000 status disabled
check s "$ub" /soc/mmc@58007000 status okay
check s "$ub" "$(fdtget "$ub" /aliases usb0)" dr_mode peripheral
for f in "$ub" "${dtbs[@]}"; do
    net=$(fdtget "$f" /aliases ethernet0)
    pi=$(fdtget -tx "$f" /soc/pinctrl@50002000/gpio@5000a000 phandle)
    check s "$f" /soc/mmc@58007000 status okay
    if fdtget "$f" /soc/mmc@58007000 no-mmc >/dev/null 2>&1; then exit 1; fi
    if [[ $f == "$ub" ]]; then
        check x "$f" "$net" phy-reset-gpios "$pi a 1"
        continue
    fi
    addr=4
    if [[ $f == *-rtl8211* ]]; then addr=1; fi
    phy="$net/mdio/ethernet-phy@$addr"
    check x "$f" "$net" phy-handle "$(fdtget -tx "$f" "$phy" phandle)"
    check x "$f" "$phy" reg "$addr"
    check x "$f" "$phy" reset-gpios "$pi a 1"
    if fdtget "$f" "$net" nvmem-cells >/dev/null 2>&1; then exit 1; fi
    check x "$f" /thermal-zones/cpu-thermal/cooling-maps/map0 cooling-device \
        "$(fdtget -tx "$f" /cpus/cpu@0 phandle) ffffffff ffffffff"
done
bash "$repo/scripts/check-kernel.sh" .config
for f in "${dtbs[@]}"; do
    hsem=/soc/hwspinlock@4c000000
    check s "$f" "$hsem" compatible st,stm32-hwspinlock
    lock=$(fdtget -tx "$f" "$hsem" phandle)
    check x "$f" /soc/pinctrl@50002000 hwlocks "$lock 0 0"
    check x "$f" /soc/interrupt-controller@5000d000 hwlocks "$lock 1 0"
done
for f in "$bl2" "$tee" "$ub" "${dtbs[@]}"; do
    check x "$f" /memory@c0000000 reg 'c0000000 40000000'
    check s "$f" /chosen stdout-path serial0:115200n8
    uart=$(fdtget "$f" /aliases serial0)
    check x "$f" "$uart" reg "40010000 400"
    check s "$f" "$uart" compatible st,stm32h7-uart
    check s "$f" "$uart" status okay
done
for f in "$ub" "${dtbs[@]}"; do
    check x "$f" /reserved-memory/optee@fe000000 reg 'fe000000 2000000'
    check s "$f" "$scmi" compatible linaro,scmi-optee
    check x "$f" "$scmi" linaro,optee-channel-id 0
    for id in 13 14 16 17; do
        check x "$f" "$scmi/protocol@$id" reg "$id"
    done
    for id in 0 1 2 6 7; do
        check x "$f" "$scmi/protocol@17/regulators/regulator@$id" reg \
            "$(fdtget -tx "$tee" "/scmi-regu/voltd@$id" reg)"
    done
    check x "$f" "$i2c" clocks "$(fdtget -tx "$f" "$scmi/protocol@14" phandle) d"
    check x "$f" "$i2c" resets "$(fdtget -tx "$f" "$scmi/protocol@16" phandle) 1"
    check s "$f" "$i2c" status okay
    check x "$f" /soc/mmc@58007000 bus-width 8
    check x "$f" /soc/mmc@58007000 vmmc-supply \
        "$(fdtget -tx "$f" "$scmi/protocol@17/regulators/regulator@6" phandle)"
done
python3 "$repo/scripts/check_board.py" "${dtbs[@]}"
grep -aFq 'ATK panel straps %d lcd_id=%s' firmware/fip.bin
grep -aFq 'ATK: using local MAC' firmware/fip.bin
fdtget "$ub" /soc/efuse@5c005000 bootph-all >/dev/null
echo "ATK DDR, OP-TEE, SCMI, I2C4 and eMMC checks passed"
if [[ ${1:-} != --components ]]; then
    python3 "$repo/scripts/check_images.py" "$flash" "$output/$board-emmc.zip"
fi
