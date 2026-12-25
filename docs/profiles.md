# ATK 板级组合和验收

本版包含 28 份单项或基础设备树、9 份叠加后的设备树、一个自动识屏入口和一个串口调试入口。默认直接启动 HDMI，旧版 RTL8211 板可选 rtl8211-hdmi。所有配置均包含 Wi-Fi 和蓝牙。组合在构建主机用 fdtoverlay 生成，启动时由 U-Boot 的 extlinux 菜单选择，Ubuntu 无需安装工具和服务。更改 U-Boot、设备树和菜单后须使用完整烧录包，先备份 eMMC。

## 选择组合

正常启动跳过菜单。需要临时切换时，在 U-Boot 倒计时期间按键停止自动启动，执行以下命令。分区号对应本版 eMMC 布局，旧布局先用 `part list mmc 1` 核对 bootfs。

```text
sysboot -p mmc 1:2 any ${pxefile_addr_r} /extlinux/extlinux.conf
```

菜单等待 5 秒。最后一项 Debug UART4 使用默认设备树，并开启 earlycon、ignore_loglevel 和时间戳。选择只对本次启动有效。无屏模式选择 serial。自动识屏入口仍使用板载屏幕识别引脚。

| 菜单后缀 | 适用范围 |
|---|---|
| rtc | PCF8563 闹钟中断 PI3，KEY0 改为 25 ms 轮询，KEY1 保留中断和唤醒 |
| hdmi | HDMI 显示和音频，默认使用 YT8511（地址 4） |
| rtl8211-hdmi | HDMI 显示和音频，使用 RTL8211（地址 1） |
| wlwake | 加入 PG1 主机唤醒，使用 GPIO 唤醒键 |
| hdmi-rtc | 保留 HDMI 和固定 USB 外设模式，启用 RTC 闹钟 |
| hdmi-fusb302-rtc | HDMI、RTC 和 FUSB302 双角色，不启用相机 |
| hdmi-stusb1600-rtc | HDMI、RTC 和 STUSB1600 双角色，不启用相机 |
| hdmi-camera-fusb302-wlwake-rtc | 标准底板 V1.5，外接 HDMI、OV5640，启用无线唤醒与 RTC 闹钟 |
| hdmi-camera-stusb1600-wlwake-rtc | 标准底板 V1.4，Type-C 使用 STUSB1600 |
| rgb2-gt9147-camera-fusb302-rtc | 1024×600 RGB 和 GT9147，保留 PI1 触摸中断 |
| mipi-ft5206-camera-fusb302-rtc | HX8394 和 FT5206，保留 PI1 触摸中断 |

板号仅作参考。以实物 Type-C 芯片和模块为准。所有配置将 UART7 分配给蓝牙，普通串口应用请避开 UART7。PA13 可能用于调试，未分配给蓝牙主机唤醒。蓝牙控制使用 PF10 和 PI11，Wi-Fi 使用 PF13。完整镜像安装 Realtek 无线固件、监管数据库、NetworkManager 与 BlueZ。PG1 唤醒和 RTC 从低功耗恢复需要额外核对板上电平、模块固件、唤醒源及安全电源配置。

## 新增组合

在 [configs/board/profiles](../configs/board/profiles) 每行指定一个基础名和一个或多个 [overlay](../dts/overlays)。基础名可用 base 或现有原生设备树后缀。例如为 V1.4 增加触摸屏和相机可写入以下一行。

```text
rgb2-gt9147 camera stusb1600 rtc
```

执行 `bash build.sh kernel`、`bash build.sh emmc`、`bash build.sh verify`。每个组合对应一个直接可启动的 DTB。带触摸时禁用 wlwake；fusb302、stusb1600 不能同时使用。检查覆盖默认 pinctrl、GPIO 属性、显式 GPIO 中断、按键与 DHT11 中断、端点及板级关键引脚，不覆盖运行时动态申请的所有资源。

## 各配置共有的改动

- U-Boot 继续扫描。Linux 默认绑定 YT8511 地址 4，rtl8211 和 rtl8211-hdmi 绑定地址 1。PI10 低有效，复位脉冲 20 ms，释放后等待 100 ms。U-Boot 启用 Realtek 和 Motorcomm。若同一 PHY 响应多个地址，需比较 PHY ID 和链路。验收可在 U-Boot 执行 `mdio list`、`mii device`、`mii info 0`、`mii info 1`、`mii info 4`，Linux 核对 `/sys/bus/mdio_bus/devices`，测试冷启动和热重启。
- TJA1042 使用单 STB 控制，Linux M_CAN 通过通用 PHY 驱动在接口启停时控制 PF12。验证接口关闭时高电平、打开时低电平，再验收实际总线收发。断电时的电平由板上电路决定。
- 非 rtc 配置仍使用 PG3 按键中断，PCF8563 只提供时间读写。rtc 组合可检查 `/sys/class/rtc/rtc*/name` 和对应的 wakealarm。实际闹钟触发、挂起唤醒、冷启动登录和网络吞吐尚需实板验收。

## P0 实板验收

1. 自动识屏时，出厂 U-Boot v1.6 的 common/board_r.c 对低有效 GPIO 读数取反。本项目直接读取 PJ6、PK2、PK6 的高有效电平。MIPI 屏应打印 `ATK panel straps 7 lcd_id=3`，原始值 3 和 6 仍回退基础板。串口用 `printenv lcd_id fdtfile` 核对。手选启动项继续使用指定 DTB。
2. 根据实物选择上表的 HDMI 组合。记录 `atk-report`，检查 Host 根集线器及 USB 角色。用已知高速 USB 设备接 Host 口并运行 `lsusb -t`，检查实际设备速率。Type-C 接电脑时检查 device 和 configured，拔线后接 U 盘检查 host 和枚举，再切回电脑。禁止强制切换角色或向 PC 反向供电。
3. 在串口下保存工作，确认 KEY1 可用并备好恢复供电手段。OP-TEE 允许 CSLEEP_RUN 与 CSTOP_ALLOW_STOP，保留固定电源，不打开待机断电。检查 `cat /sys/power/mem_sleep`，仅在列出 deep 时测试深度挂起。用 `sudo systemctl suspend` 挂起后以 KEY1 唤醒，检查 `journalctl -k -b`、`atk-report`、无线重连及 USB 再枚举。s2idle 通过不能证明 STOP 已生效。
4. 选择带 rtc 的组合，确认 PCF8563 时间可靠、wakealarm 可用且无待用闹钟。若对应 rtc0 且已安装 rtcwake，可用 `sudo rtcwake -d /dev/rtc0 -m mem -s 120` 单独测试。该芯片按分钟计时。保留 KEY1 作为备用，KEY0 轮询无法唤醒。wlwake 组合仅接入 PG1，实际唤醒还依赖 Wi-Fi 固件和驱动。
5. 最后在串口执行 `sudo systemctl poweroff`，观察至少 60 秒并检查是否重新进入 BL2。固定供电板停止运行后可能仍有电压。关机、实际功耗及唤醒可靠性需硬件验收。
