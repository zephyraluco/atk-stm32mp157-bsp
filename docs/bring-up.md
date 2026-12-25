# STM32MP157D ATK 板级配置与验收

## 硬件与固件约定

参考正点原子的 Linux 5.4.31、TF-A 2.2 和出厂 eMMC 布局。新版 DK1 提供 SCMI 架构参考，ATK 使用 AA 封装、固定电源和 1 GiB DDR3。TF-A 配置两颗 4 Gbit DDR3，DDR 基址为 0xc0000000。OP-TEE 使用 system_services 配置，位于 0xfe000000 起的 32 MiB 保留区。USB BL2、eMMC BL2 与 OP-TEE 共用固定 1.35 V VDD_CORE 声明。保留 650/800 MHz 工作点，OP-TEE 按芯片等级选择最高可用默认频率。上板时需核对核心板版本、实际供电和 DDR 参数。

U-Boot 和 Linux 通过 OP-TEE 通道 0 使用 SCMI 时钟、复位、性能和电压域。ATK 上 I2C4 的 PZ4、PZ5 留给 Linux 访问 PCF8563 和 CS42L51。SDMMC2 以 8 位、3.3 V 模式连接 eMMC。U-Boot 禁用 SDMMC1 和 SDMMC3，保留 mmc1 别名。Linux 仍可使用 SD 卡槽和 SDIO 外设。

## STM32CubeProgrammer 布局

参照 [ST 的 FlashLayout 说明](https://wiki.st.com/stm32mpu/wiki/STM32CubeProgrammer_flashlayout)，使用 [FlashLayout_emmc.tsv](../configs/flash/FlashLayout_emmc.tsv)。USB 下载阶段 0x01 运行 tf-a-usb.stm32，0x03 加载 fip.bin。后续阶段全部写入 mmc1。FIP 包含 OP-TEE 头和主体、U-Boot、FW_CONFIG 和 HW_CONFIG。采用单 FIP 布局，未启用 A/B 更新。

| 目标 | 起点 | 内容 |
| --- | --- | --- |
| boot1、boot2 | 两个硬件启动区 | tf-a-emmc.stm32 |
| fip | 4 MiB | fip.bin，最多 4 MiB |
| bootfs | 8 MiB | 64 MiB ext4，含 zImage、DTB 和 extlinux.conf |
| rootfs | 72 MiB | GPT 末分区，写入 1536 MiB 的 Ubuntu ext4 镜像 |

U-Boot 仅使用内存环境，重启后丢弃临时修改。持久启动参数通过 bootfs 的 extlinux.conf 管理。旧版迁移需备份并整包重刷。

镜像检查按至少 2 GiB 的 eMMC 计算。首次启动由 systemd-growfs 将 EXT4 扩展至现有根分区边界，保持 GPT 不变。启动参数的 PARTUUID 对应此版本 U-Boot stm32prog 对 mmc1 上 rootfs 的分配。请保持分区名和编号与 TSV 一致。出厂 5.4 版的 u-boot.stm32、boot.scr 和 uInitrd 不适用于此包。

## RGB 屏和触摸

默认选择 stm32mp157d-atk.dtb，先通过 UART4 验证启动。各 RGB 设备树使用出厂 panel-simple.c 中的时序、panel-dpi 和 PWM4 背光。每款屏均可选择无触摸、GT9147 或 FT5206，两个触摸控制器共用 PI1 和 PH15。

| 后缀 | 屏幕 | 分辨率 |
| --- | --- | --- |
| rgb0 | 4.3 英寸 | 480×272 |
| rgb1 | 7 英寸 | 800×480 |
| rgb2 | 7 英寸 | 1024×600 |
| rgb4 | 4.3 英寸 | 800×480 |
| rgb5 | 10 英寸 | 1280×800 |

例如为 7 英寸 1024×600、GT9147 触屏重新打包，可在已构建的工程目录执行以下命令。

```bash
DTB=stm32mp157d-atk-rgb2-gt9147.dtb bash build.sh emmc
bash build.sh verify
```

## 上板验收

1. 核对板型和启动拨码，备份 eMMC。使用独立供电、USB OTG 数据线和 115200 8N1 串口。烧录步骤见 [README](../README.md)。
2. 若 0x01 下载完成后读取 0xF1 超时，先从上电开始抓取 UART4 日志（115200 8N1，无流控）。USB BL2 的 `ATK BL2: registering supplies`、`starting DDR`、`starting USB FIP transfer` 分别标记开始注册电源、初始化 DDR 和请求 FIP。若已到第三处，检查 USB 重新枚举及 0x03 下载。若写分区时失败，检查 U-Boot 的 `mmc list`、`mmc dev 1`、`mmc info`。
3. 切换 eMMC 冷启动，检查 U-Boot 的 `part list mmc 1`，确认 bootfs 和 rootfs 存在。如果内核停在等待根设备，比较 `part uuid mmc 1:3` 与 extlinux.conf 中的 root 参数。
4. 登录 jz 后核对 PID 1、模块、SCMI 和网络。检查 sudo 能否使用当前用户的密码认证。

```bash
atk-report
uname -r
ps -p 1 -o comm=
id
sudo -v
findmnt /
systemctl --failed
systemctl status serial-getty@ttySTM0.service systemd-networkd systemd-resolved
networkctl list
sudo dmesg | grep -Ei 'optee|scmi|stm32|mmc|phy|defer|error'
```

已验证交叉编译、FIP 解包比对、ARM chroot 内 systemd 版本、账户及服务链接、镜像校验和和 ext4 一致性。USB 下载、实际登录、显示、触摸、网口、音频及低功耗行为仍需上板验证。M4 需另备固件。HDMI、MIPI、摄像头及无线模块的配置和限制见 [P0～P6 移植说明](port-p0-p6.md)。
