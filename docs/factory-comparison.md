# ATK STM32MP157D 出厂镜像与 Linux 6.18 适配核查

基准为 E 盘《08、系统镜像》下的 02 出厂系统镜像，版本说明截止 v2.0。以 STM32CubeProg 包中的 eMMC TSV、bootfs 和 Qt rootfs 为准。出厂内核为 5.4.31-g886e225be v1.9，系统为 OpenSTLinux Weston 3.1 snapshot。当前核查对象为 atk-v1 的 eMMC 包、Linux 6.18 配置、U-Boot 配置及 OP-TEE 设备树，根文件系统为 Ubuntu 24.04.5 LTS。教程镜像的 Buildroot 和 BusyBox、其他系统镜像的 Jessie 不作为验收基准。

已从两个 bootfs 读取并逐字节比对出厂目录的 4 个 DTB 和项目构建目录的 16 个 DTB。见 [设备树节点表](factory-dtb.csv) 和 [默认引脚复用表](factory-pins.csv)。节点表列出有 compatible 的节点，启用状态包含祖先状态。引脚表只解码启用节点的 pinctrl-0 中的 STM32 pinmux，不覆盖 GPIO 属性、休眠状态及安全世界。相同名称的 DTB 需按镜像列区分。已查根文件系统目录、固件、命令及服务，未逐包比较所有库或实测电气性能。

> 本文和两份 CSV 保留移植前的基线。当前版本以 [P0～P6 移植说明](port-p0-p6.md) 为准。

## 启动和长期运行

| 项目 | 对比与结论 | 实板验收 |
|---|---|---|
| 启动链 | 出厂 TF-A 2.2、SP_MIN、U-Boot 2020.01 和 uImage、uInitrd。当前 TF-A 2.14、OP-TEE 4.8、SCMI、U-Boot 2026.04、zImage 和 PARTUUID。按项目要求保留新版架构。 | 重新上电至 jz 登录，确认根分区、systemd 状态和重启 |
| eMMC | 两者均用 mmc1 boot1/boot2，基础 DT 都声明 8 位、120 MHz 上限和 no-1-8-v。当前 FIP、bootfs、rootfs 起点 4、8、72 MiB，未设 ENV。只支持 eMMC 启动，Linux 仍启用 SDMMC1 和 SDMMC3 外设。 | 检查实际总线宽度、频率、读写、工业版核心板兼容性 |
| HSEM | 旧日志重复出现 EXTI、pinctrl、UART4、eMMC 探测返回 -517，最后停于时钟清理。最新内核已内置 HWSPINLOCK_STM32。尚无修复后日志。 | 确认 40010000.serial、58007000.mmc 注册，ttySTM0 接管及根分区挂载 |
| CPU 和 OTP | TF-A 正确识别 157DAA，旧 U-Boot 显示 157C??。早期镜像运行于 650 MHz。现版固定 1.35 V 声明保留 800 MHz 工作点。 | 核查 BSEC 读取、芯片修订号和供电，未核实前保持当前频率 |
| 温度与低功耗 | 出厂 thermal@50028000 已启用，当前节点禁用，虽然 STM32_THERMAL 已编入。SDMMC3 缺出厂 keep-power-in-suspend。 | 检查温度读数、热保护、挂起唤醒、关机与复位，不能仅凭 thermal-zones 判断 |
| 看门狗、随机数 | 当前由 OP-TEE 启用 IWDG1 和 RNG1；Linux 走 arm,smc-wdt，已有 32 秒注册日志。出厂直接启用的 HASH 和 CRC 未见等价的 Linux 启用节点。 | 分别测试看门狗、硬件随机数及所需加速功能，避免双重分配安全外设 |

## 外设和系统功能

配置值 y 为内置，m 为模块，n 为未启用。下表中的已配置项仍需运行验证。

| 功能 | 出厂依据 | 当前差距和验收要点 |
|---|---|---|
| 千兆网 | RGMII-ID、PHY 地址 0、上限 1000 Mbps | 引脚与模式相符，Motorcomm、Realtek、Micrel 驱动内置。板上 OTP MAC 全零，U-Boot 无有效 MAC，未启用随机回退。核实每板唯一且跨重启稳定的地址、PHY 型号、DHCP、双向吞吐。Linux 链路状态未知 |
| 串口、输入、GPIO | UART4、USART3、UART5、UART7、两个按键、两个 LED、蜂鸣器 | 默认串口引脚、按键码、GPIO 和有效电平匹配。需验证收发、中断、LED 和蜂鸣器 |
| RGB 与触摸 | 出厂基础 DT 启用 LTDC、RGB、GT9147 和 FT5206，有多分辨率 BMP | 当前基础 DT 无屏。五种 RGB 时序各有无触摸、GT9147、FT5206 三种组合，需指定 DTB，未见等价自动选择和开机画面。测试触摸方向、复位、背光和冷启动 |
| HDMI、MIPI | 独立 DTB，SiI9022@39、DSI 和 HX8394，另有 CEC 节点 | 缺对应板级显示链路和启动选择。DRM_SII902X=m、DRM_STM_DSI=m、DRM_PANEL_HIMAX_HX8394=n。需核对屏初始化序列、DDC、HPD 和供电 |
| 模拟音频 | SAI2、CS42L51@4a、PZ7 复位 | 当前有双向端点，编解码器为模块。缺出厂 PulseAudio 服务和 aplay 等工具。需查声卡、MCLK、播放录音和路由 |
| 数字音频 | I²S@4000b000、SPDIFRX@4000d000、SAI4、独立 SPDIF DTB | 当前缺这些板级通路。出厂 DTB 声明 I²S 使用 PA9 AF5，但底板原理图实际使用 PB10 AF5。新版已按原理图修正，SDMMC2 使用 PA9 AF10。出厂基础 DT 声明 8 位但默认仅引用 b4 引脚组，当前显式加入 d47。保留 eMMC 引脚优先，先核原理图再做音频变体 |
| USB Host、Type-C | 出厂 OTG、I²C1 上 STUSB1600@28 和 FUSB302@22、连接器、usbotg-config.service | 当前 OTG 固定 peripheral，缺两个控制器的板级节点与角色切换服务，FUSB302=y、STUSB160X=m。OHCI 有 7 口 Hub 枚举记录，EHCI 高速与 ECM 尚未验收。两种 Type-C 方案共用 PG2，要按硬件版本选型 |
| Wi-Fi、蓝牙 | brcm、rtlbt、rtlwifi 固件，含 43430、8723D、8188EU 文件及配置脚本 | 当前 SDMMC3 已配，BRCMFMAC=m，RTL8XXXU=n，BT_HCIUART_RTL=n。缺出厂无线固件及连接工具。先识别所装模块，再选择匹配固件与校准文件 |
| 4G | 版本说明列出 EC20，出厂有 /home/root/shell/4G | USB_SERIAL 和 USB_NET_QMI_WWAN 未启用，缺拨号流程。按实际模块 USB 接口组合验证 |
| 摄像头 | I²C5 OV5640@3c、DCMI、PE11 掉电和 PE1 复位 | I²C5 与 DCMI 未启用，缺传感器节点，VIDEO_STM32_DCMI=m、VIDEO_OV5640=n。需配时钟、端点和极性，验证采帧 |
| 环境传感器 | I²C5 AP3216C@1e，DHT11 与 DS18B20 均引用 PF2 | 均缺板级节点，DHT11=n、W1=n。PF2 只能按接入类型选择。AP3216C 要核实驱动及与旧应用的接口 |
| IMU、RTC、ADC、DAC | SPI1 ICM20608、I²C4 PCF8563、ADC1、DAC1 | 当前已有节点。IMU 改为 invensense,icm20608 和 IIO，旧应用接口需重验。检查采样轴向、RTC 掉电、ADC 通道 19 和 DAC 输出 |
| CAN 与 PWM | M_CAN、TIM1 PWM 测试输出 PA10、背光 PWM | CAN_M_CAN_PLATFORM=y，缺 candump/cansend。TIM1 测试输出未启用，RGB 变体有背光 PWM。验收实际收发及波形 |
| Cortex-M4 | RPMsg_UART_CM4.elf 和 rpmsg 脚本 | 有 remoteproc、共享内存、IPCC、RPMSG_CHAR=m，缺示例固件和 RPMSG_TTY。按目标选择字符接口或 TTY，测试固件加载与双向通信 |
| 图形与应用 | Weston、Qt、/opt/ui/systemui、systemui.service、GStreamer、OpenCV 资源 | 当前 GPU 节点启用，ETNAVIV=m，Ubuntu 默认 multi-user.target。缺出厂图形会话、Qt 应用和媒体工具。验证 DRM、EGL 和触摸后再集成界面 |
| 服务与工具 | 出厂有 Avahi、NFS、vsftpd、iiod 等服务以及 evtest、v4l2-ctl、iperf3 | 当前以 systemd-networkd、串口登录和基础命令为主。测试工具可按需加入，网络服务按产品要求单独决定 |

## 推荐顺序

1. 获取 HSEM 修复后的冷启动串口日志，验证 ttySTM0、eMMC 和 systemd。确认实际板号、MAC 来源、温度与看门狗。
2. 验证以太网、USB Host 和目标主板 Type-C 控制器，然后按实际屏型验收 RGB 与触摸。保留 eMMC 专用烧录策略。
3. 优先补齐共用 I²C5 的摄像头和光感，再做 PF2 传感器、M4、无线、音频和显示变体。分别评估是否需要复现出厂应用及服务。
