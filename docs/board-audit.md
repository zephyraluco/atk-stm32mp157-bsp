# ATK 第二轮对照检查

> 本文记录实现前的基线。最新实现见[底板组合说明](profiles.md)。

本次核对 atk-v1 的 U-Boot DTB、26 份 Linux DTB、编译配置、出厂四份 Linux DTB 和 ST 驱动。原理图位于 E 盘 STM32MP157 的 ATK-CLMP157B 核心板资料第 08 目录。页码按 PDF 顺序。下表描述配置和布线，运行情况以实板为准。

[当前设备树引脚清单](atk-routing.csv) 含默认 pinmux、显式 GPIO 属性和直接连接 GPIO 控制器的中断。未列出休眠复用、由驱动动态申请的中断和安全世界占用。不同 DTB 是互斥选项，不可把全部清单合并为一块板子的引脚占用。

## 优先核对有线网络

以下是改动前的硬件审计记录。现版已启用 U-Boot Motorcomm 和 Linux 分板型 PHY 地址，详情见 [组合与验收](profiles.md)。

| 硬件 | 第 7 页原理图标注 | 当前情况 |
|---|---|---|
| 核心板 V1.2 | RTL8211F-CG，PHY 地址 1 | U-Boot 和 Linux 含 Realtek 驱动 |
| 核心板 V1.4/V1.5、V1.6 | YT8511C/H，PHY 地址 00100b，即 4 | Linux 已编入 Motorcomm，U-Boot 未启用 CONFIG_PHY_MOTORCOMM。ST 源码 drivers/net/phy/motorcomm.c 支持 YT8511 |
| 各版核心板 | PI10 连接 ETH_NRST，经 R140 到 PHY，另有上拉和电容 | 当前 MDIO、PHY 节点未配置复位 GPIO。硬件有上电复位，冷启动与热重启需要分别验证 |

出厂四份 Linux DTB、本项目 26 份 Linux DTB 及 U-Boot 都指定地址 0。地址 0 也可能响应，不能根据图纸直接认定实板地址错误。U-Boot 的 dwc_eth_qos.c 从 phy-handle 读取地址，phy.c 对指定地址构造单地址掩码。Linux 6.18 的 stmmac_mdio.c 遇到 phy_node 或 mdio_node 时跳过自行扫描的分支。原先 MAC 全零是独立问题，生成本地 MAC 无法解决 MDIO 通信问题。

中断 U-Boot 倒计时，执行以下只读检查。先确认总线可用。若有多个总线，使用 mii device 加实际名称选择。

```text
printenv ethaddr
mdio list
mii device
mii info 0
mii info 1
mii info 4
```

若多个地址有响应，分别读取寄存器 2 和 3 比对 PHY ID，结合绑带值确认地址。若总线未注册，先查 U-Boot 网络设备初始化。启动 Linux 后由 /sys/bus/mdio_bus/devices 和内核日志核对。未确认前保留原地址，后续按板型或启动时实测结果统一 U-Boot 与 Linux，避免仅修一侧。

## 底板版本与控制线

| 项目 | 图纸依据 | 当前结论 |
|---|---|---|
| USB-C | 标准底板 V1.4 第 5 页 STUSB1600，V1.5 第 5 页 FUSB302MPX，Mini V1.3 第 3 页 FUSB302MPX | 按芯片选择 stusb1600 或 fusb302。两者均用 PG2。FUSB302 经 PZ6 控制 VBUS，菜单默认仍为 peripheral。不能凭核心板版本推断底板型号。 |
| CAN | 标准底板 V1.5 第 3 页 TJA1042T/3，PF12 为 STBY，R35 为 10 kΩ 下拉 | PH13、PI9 与当前 CAN1 相符。下拉默认允许工作，未建模 PF12 主要影响软件待机。 |
| 外部 RTC | 第 2、6 页 PCF8563 地址 0x51，INT 接 PI3。KEY0 在 PG3 | 已配时间读写，未配闹钟中断。Linux pinctrl-stm32.c 的 irqmux_map 按线号互斥，PI3 与 PG3 共用 EXTI3。保留 KEY0 中断时不能同时直接接入 RTC IRQ。可评估按键轮询变体，届时需重新评估按键唤醒。 |
| 无线 | 第 2、5 页 RTL8723DS。Wi-Fi 使用 SDMMC3、PF13 使能、PG1 唤醒；蓝牙使用 UART7、PF10 使能、PI11 和 PA13 唤醒。R64、R67 为上拉 | SDIO 和 UART7 引脚匹配，模块有硬件使能上拉。当前缺板级复位时序、蓝牙子节点和唤醒管理。PG1 与触摸 PI1 共用 EXTI1，PA13 还需检查调试口占用。无线固件不随 Ubuntu 提供。 |
| 串口 | 第 3 页 JP4 选择 USART3 的 RS232 或 RS485，JP5 选择 UART5 通路 | 串口节点启用不等同于跳帽接通。先核对 JP4、JP5，再做回环。 |
| PWM | 第 2 页 PA10 为 OTG_ID，PD13 为 LCD_BL | TIM1 测试复用 PA10，不能再同时当作 OTG ID 输入。当前 Type-C 变体用外部控制器切换角色。RGB、MIPI 背光均用 PD13。 |
| 变体组合 | USB、显示、传感器属于不同外设 | 当前启动菜单一次选择一份完整 DTB。HDMI、相机和 Type-C 双角色等单项可选，不能据此推断能够在同一配置同时工作。建议按实际板型生成经过冲突检查的组合。 |

## 已核对的连接

- 标准底板第 2、4 页 HDMI 的 PB10、PB9、PC3 与新 HDMI DTB 一致。PA9 保留给 eMMC D5。模拟音频 SAI2 使用 PI5、PI6、PI7、PE0、PF11，编解码器复位在 PZ7。
- 相机变体 D0～D7 为 PH9、PH10、PH11、PH12、PH14、PI4、PB8、PE6，行同步 PH8、帧同步 PB7、像素时钟 PA6，复位 PE1、掉电 PE11。与第 2 页一致。
- SPI1 使用 PZ0～PZ3。ADC 输入 PA5、DAC 输出 PA4。I²C1、2、4、5 分别为 PF14/PF15、PH4/PH5、PZ4/PZ5、PA11/PA12。布线一致不代表外设已经成功探测。
- 下次验收优先记录核心板和底板的独立版本、PHY ID、HSEM 修复后的启动日志，以及实际需要同时使用的外设。
