# STM32MP157D ATK 硬件适配和实板验收

## 功能验收原则

在 ATK 硬件和既定项目范围内，取 ST 官方支持能力与正点原子出厂能力的并集。保留 eMMC 专用、无持久 ENV、SCMI 及现有 Ubuntu 用户空间。不同板卡和互斥外设使用可选变体。原理图优先于旧设备树中的引脚假设。仅有驱动配置、设备树或编译成功不能替代实板验收。

## 核心板与频率

正点原子核心板 V1.2、V1.4/V1.5、V1.6 的原理图首页标注 VDD_CORE=1.212 V。V1.6 中 TP2 对应 VDD_CORE，TP1 对应 DDR，不能用 DDR 电压判断 CPU 供电。STM32MP157A/D 数据手册表 13（本地版第 127 页）给出的高于 650 MHz 运行电压范围为 1.30～1.38 V。出厂 TF-A 的 OPP 表不能证明单块板子的实际电压。

保留 ST OP-TEE 的 650 MHz / 1.20 V 和 800 MHz / 1.35 V 定义。stm32_cpu_opp.c 在选择最高默认工作点前检查芯片支持位和稳压器能力。USB BL2、eMMC BL2 与 OP-TEE 共用固定 1.35 V VDD_CORE 声明。固定电源驱动只报告一个电压档位。对支持两个工作点的芯片，OP-TEE 将 650 MHz 工作点所需的电压向上匹配至 1.35 V，切换频率时无需软件调压。该配置只适用于已确认实际供电符合要求的板卡。实板可通过 U-Boot 的 MPU 时钟日志和 Linux 的 /sys/devices/system/cpu/cpufreq/policy0/scaling_available_frequencies 交叉验证。

## 固件范围

本轮基于 ST Linux 6.18.37、U-Boot 2026.04、TF-A 2.14、OP-TEE 4.8，使用正点原子出厂 v1.9 内核、U-Boot v1.6 和实机日志核对。只支持 eMMC 烧录，保留七条 TSV 记录、8 位 SDMMC2、无持久 ENV 的布局。出厂原理图或具体硬件版本未确认的部分仍需实测。

## 使用

完整包为 `output/stm32mp157d-atk-emmc.zip`。先备份 eMMC，解压后使用 STM32CubeProgrammer 加载同目录的 FlashLayout_emmc.tsv。整包重写分区和文件系统。只换内核的更新包不包含本轮 U-Boot、FIP 和 extlinux 菜单修改。

UART4 使用 115200 8N1。默认直接进入 HDMI。手动打开菜单后可在 5 秒内选择其他设备树或调试启动。每次只选一份完整 DTB，多外设组合通过 [configs/board/profiles](../configs/board/profiles) 在构建时叠加，详见[底板组合](profiles.md)。编译时可用下列方式改变默认选择。

```bash
bash build.sh full
DTB=stm32mp157d-atk-rgb2-gt9147.dtb bash build.sh emmc
bash build.sh verify
python3 -B -m unittest discover -s tests
```

| 名称或后缀 | 用途 |
|---|---|
| 基础板 | 无屏，优先验收串口、存储和网络 |
| Panel ID (no touch) | U-Boot 按 PJ6、PK2、PK6 原始电平从低位到高位组成编号。0、1、2、4、5 对应 RGB，7 对应 MIPI，读取失败、采样不一致或未知值回退基础板。未接屏时悬空也可能形成有效编号，故不默认启用。 |
| rgb0、rgb1、rgb2、rgb4、rgb5、mipi | 各有无触摸、-gt9147、-ft5206 三种选择。自动菜单不探测触摸芯片。 |
| hdmi | LTDC、SiI9022 和 PB6 CEC。I²S2 经 PB10、PB9、PC3 接入 SiI9022 的 port@3，保留 PA9 给 eMMC D5。对应正点原子底板 V1.4/V1.5 原理图第 2、4 页。 |
| spdif | 保留 CS42L51 双向声卡，另接 SPDIFRX 和 SAI4A 数字输出 |
| camera | OV5640 并口，24 MHz 外部时钟、I²C5、PE11 掉电、PE1 复位，DCMI 只使用 D0～D7 |
| dht11、ds18b20 | PF2 二选一，按实际硬件使用相应上拉 |
| stusb1600、fusb302 | 按主板实际芯片二选一，PG2 中断。FUSB302 变体用 PZ6 控制 VBUS，5 V、500 mA。先核对开关极性及供电能力。其余配置保留 peripheral 模式。 |

## 适配内容与验收

| 阶段 | 已实现 | 还需验证 |
|---|---|---|
| P0 | 保留 HSEM、TIM15、SCMI 和 32 秒 SMC 看门狗。启用温度节点，U-Boot 在重定位前保留 BSEC 节点。 | 首先检查芯片型号与 TF-A 一致、ttySTM0 接管、mmc1 的第 3 分区挂载、systemd 登录、温度读数、软重启、断电冷启动、挂起恢复。没有写 OTP 或开启调试权限。核对实测 VDD_CORE、MPU 启动频率、SCMI 可用频率和温控降频。 |
| P1 | 增加 PA10 TIM1_CH3、I²C5 和 SDMMC3 挂起保电。保留 GPIO、四串口、RTC、ADC/DAC、CAN、SPI1。 | 核对 GPIO 中断、串口回环、RTC 掉电保持、PWM 和 CAN 波形。 |
| P2 | 先使用有效 OTP MAC；缺失时由有效 24 字符序列号的 SHA-256 摘要生成本地单播地址，放入内存环境。保留 EHCI/OHCI、ConfigFS ECM，增加 Type-C 变体。 | 冷启动两次比对 MAC 并排查批量冲突。空 UID 不生成公共地址。测试千兆链路、USB 高速枚举、角色切换。默认由 atk-usb.service 加载 g_cdc，提供 ACM 和 ECM。 |
| P3 | 新增 HX8394 720×1280 双通道 DSI 屏的厂商命令及模式，HDMI、触摸选择和自动识屏入口。保留 Etnaviv。 | 验收 LTDC 时钟、面板复位、背光、触摸坐标、EDID、热插拔和 CEC。未集成图形会话或开机 Logo。 |
| P4 | AP3216C 内置 IIO，输出光照、接近和红外原始值；SPI 使用实板 WHO_AM_I 为 0xae 的 ICM20608D。增加相机和单总线变体。 | 检查采样和过量程行为。确认摄像头模块上电、方向、DVP 极性和采帧。未复刻旧私有字符设备。 |
| P5 | SAI2、CS42L51、SAI4A 和 SPDIFRX 音频图。 | 检查 ALSA 声卡、MCLK、录放、数字音频锁定。选择 hdmi 变体验证 HDMI 声卡和接收端音频，复核同时读写 eMMC 的稳定性。 |
| P6 | BRCMFMAC、RTL8XXXU、RTW88 8723DS、蓝牙 HCI UART/USB、Option、QMI、MBIM、RPMsg TTY 和原有 remoteproc、IPCC。 | 核实实际模块、固件版本、上电复位和通信。RTL8723DS 固件由镜像打包，Ubuntu 提供 NetworkManager、BlueZ 与监管数据库。未附带 M4 应用 ELF。 |

## 离线检查与限制

设备树数量及菜单选择见[组合说明](profiles.md)。验证默认 pinctrl、单 GPIO 占用、PA9、端点双向引用、HSEM、驱动、烧录分区、各菜单 DTB 与镜像内容、模块索引和 ZIP。引脚检查未覆盖所有低功耗状态和安全世界。离线通过不代表实板电气、时序及长期稳定性已验证。
