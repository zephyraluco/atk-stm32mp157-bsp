# 正点原子 STM32MP157D ATK eMMC BSP

适用于 1 GiB DDR3 的 STM32MP157D ATK。用 STM32CubeProgrammer 经 USB 写入 eMMC，串口为 UART4（115200 8N1）。仅提供 eMMC 烧录和启动配置。

| 组件 | 版本及用途 |
| --- | --- |
| TF-A | 2.14，分别构建 USB 下载用和 eMMC 启动用 BL2 |
| OP-TEE | 4.8.0，提供 SCMI 系统服务 |
| U-Boot | 2026.04，支持 stm32prog、GPT 和 extlinux |
| Linux | 6.18.37，ARMv7，37 种设备树组合 |
| 根文件系统 | Ubuntu Base 24.04.5 armhf，systemd、udev、D-Bus、kmod 和 sudo |

## 烧录与登录

**供电要求**　USB BL2、eMMC BL2 与 OP-TEE 共用固定 1.35 V VDD_CORE 声明。芯片等级允许时，OP-TEE 可在 Linux 启动前选择 800 MHz。设备树无法改变固定电源的实际输出。原理图标称 1.212 V，实测未确认符合 800 MHz 要求前，请勿烧录此版本。

**烧录会重建 eMMC 分区表，覆盖启动区、系统和原有数据。请先备份。**

1. 解压 `output/stm32mp157d-atk-emmc.zip` 到一个独立目录，保持 TSV 与所有镜像在同一目录。也可直接使用 `output/flash/`。
2. 按板卡手册设置 USB 下载模式，用数据线连接 USB OTG，重新上电。在 STM32CubeProgrammer 选择 USB 并连接。
3. 打开 `FlashLayout_emmc.tsv`，检查目标为 `mmc1`，确认备份后执行 Download。等待全部阶段完成。
4. 断电切换到 eMMC 启动。连接 UART4（PG11/PB2，115200 8N1），上电后按提示登录。

默认用户为 `jz`，属于 `sudo` 和 `dialout` 组。串口直接显示登录提示，不自动登录，不要求首次设密。root 密码登录锁定。镜像使用项目约定的开发密码，部署到共享环境前请执行 `passwd` 修改。NetworkManager 统一管理有线网络与 Wi-Fi。蓝牙使用 BlueZ。完整镜像默认启动 OpenSSH 服务，监听 TCP 22，沿用 Ubuntu 的 OpenSSH 认证默认值。`jz` 支持密码和公钥，root 仅可使用已授权的密钥，镜像不预置授权密钥。接入共享网络前，请先从串口执行 `passwd` 修改开发密码。

### SSH 登录

在板端用 `ip -br addr` 确认地址，用 `systemctl status ssh.service` 查看服务。每次全新烧录后首次启动时，系统会在本机生成独立的 SSH 主机密钥，普通重启沿用已有密钥。通过串口执行 `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` 获取指纹。在电脑执行 `ssh jz@<开发板IP>`，核对指纹后再接受连接。重刷后如果收到主机密钥变化警告，请先通过串口核实新指纹，再用 `ssh-keygen -R <开发板IP>` 清除旧记录。

默认直接启动 HDMI，使用 YT8511（MDIO 4）。所有 Linux 设备树均启用 RTL8723DS Wi-Fi 和蓝牙。需要临时选择其他启动项时，请看[串口菜单操作](docs/profiles.md)。V1.2 核心板使用菜单中的 `rtl8211-hdmi`（MDIO 1），也可用 `DTB=stm32mp157d-atk-rtl8211-hdmi.dtb bash build.sh emmc` 重新打包。默认保留 PA13 给 SWD。温控状态范围由实际 OPP 决定，只有一个工作点时无法主动降频。

首次切换到本版请使用完整包。增量包不安装 Ubuntu 软件包，也不更新 extlinux 菜单。启动后用 `atk-report` 核对 CPU、网口、Wi-Fi 与蓝牙，插网线确认协商速率，用 `nmcli device wifi list` 扫描，用 `nmcli --ask device wifi connect "SSID"` 连接，使用 `bluetoothctl show` 检查控制器。

## 首次启动与验收

完整镜像的 EXT4 初始大小为 1536 MiB。Ubuntu 自带的 systemd-growfs-root.service 在启动时按已挂载根分区的边界扩展文件系统。分区已经占满时不再扩展。它不修改 GPT。增量包不安装这项服务、启动菜单和登录配置。

本地账号使用本地 home，镜像从 Ubuntu 原始 systemd-user-sessions.service 的 After 列表移除 network.target，保留远程挂载、用户查询和登录控制。NetworkManager 继续正常启动。采用网络账号或网络主目录的部署应重新核对依赖。系统升级后应比较该单元和发行版版本。

运行以下命令检查扩容、调频、IIO 设备和启动时间。首次启动与后续冷启动分开统计，比较串口就绪时间和整个系统启动时间。调试日志入口见[启动菜单](docs/profiles.md)。

~~~bash
atk-report
df -h /
systemctl status systemd-growfs-root.service --no-pager
systemd-analyze critical-chain serial-getty@ttySTM0.service
systemd-analyze critical-chain NetworkManager.service
journalctl -b -o short-monotonic --grep='Reloading|NetworkManager.service'
~~~

## 从源码构建

Windows 入口为 `build.ps1`，使用 WSL 的 Ubuntu-24.04。也可直接在 Ubuntu 24.04 中调用 build.sh。命令均从仓库根目录执行。首次制作根文件系统时，构建脚本通过 sudo 在独立挂载命名空间内运行 ARM chroot 并安装 Ubuntu 软件包。

~~~powershell
.\build.ps1 deps
.\build.ps1 verify-sources
.\build.ps1 full
~~~

~~~bash
bash build.sh deps
bash build.sh verify-sources
bash build.sh full
~~~

在 x86_64 主机上确认 `/proc/sys/fs/binfmt_misc/qemu-arm` 已启用且 flags 含 F。无对应处理器时，ARM chroot 会报 Exec format error。默认构建目录为 `~/atk618-build`。可用 `ATK_WORK`（兼容 `BUILD_DIR`）、`JOBS`、`CROSS_COMPILE` 和 `UBUNTU_MIRROR` 调整构建目录、并发数、交叉编译器前缀和 Ubuntu Ports 镜像源。

| 命令 | 结果 |
| --- | --- |
| `bash build.sh bootloader` | 生成两种 BL2 和 FIP，解包逐项核对 |
| `bash build.sh kernel` | 构建内核、模块与 各板级设备树 |
| `bash build.sh rootfs` | 重新拉取软件包并生成 systemd 根文件系统缓存 |
| `bash build.sh emmc` | 使用已有固件与内核打包，缺少根文件系统缓存时自动生成 |
| `bash build.sh update` | 构建内核并导出含 zImage、设备树、模块和 Realtek 固件的版本化更新包，不写板卡 |
| `bash build.sh verify` | 检查 SCMI、内存、设备树、TSV、ext4、登录账户和 ZIP |
| `python3 -B -m unittest discover -s tests -v` | 运行烧录布局回归测试 |

默认开发密码直接写在 `scripts/provision.sh` 的 chpasswd 命令中。请勿在仓库中保存生产密码。修改后执行 `bash build.sh rootfs` 和 `bash build.sh emmc`。切换镜像源或更新 Ubuntu 软件包时也应主动刷新缓存。

## 目录

VERSION 管理发布标识，当前为 atk-v1，实际内核版本写在 kernel.release。旧的 all、firmware、package 命令仍可用，分别对应 full、bootloader、emmc。

| 路径 | 用途 |
| --- | --- |
| configs/board/ | modes 定义 RGB 屏型，profiles 定义预合并的设备树组合 |
| configs/linux/ | 针对固定 Linux 源码版本生成的 atk_defconfig |
| configs/flash/ | eMMC 分区表和 extlinux 启动模板 |
| configs/network/ | NetworkManager 管理策略和 USB 网卡连接 |
| configs/systemd/、configs/udev/ | 服务单元与设备事件规则 |
| configs/install.tsv | 目标机静态文件的权限、仓库路径、安装路径，打包和校验共用 |
| dts/ | Linux 板级设备树和可选硬件配置 |
| configs/packages/ | Ubuntu 基础包、网络与硬件工具清单 |
| firmware/ | Realtek 无线固件、许可与 SHA256 清单 |
| drivers/ | AP3216C、HX8394 与 U-Boot 板级扩展 |
| dts/boot/ | TF-A、OP-TEE 和 U-Boot 板级文件 |
| sources/ | TF-A、OP-TEE、U-Boot 和 Linux 的 ST 原始源码 ZIP |
| sources/ubuntu/ | Ubuntu Base 原始归档，五个输入包的摘要位于 sources/SHA256SUMS |
| scripts/layout.sh | 统一解析版本、构建目录、输出路径和设备树列表 |
| scripts/ | 引导链、内核、系统制作、eMMC 烧录包及更新包的分步脚本 |
| tools/atk-report | 装入目标机 /usr/local/bin，查看系统和外设状态 |
| scripts/check-kernel.sh | 内核构建及发布校验共用的内置项和驱动要求 |
| tests/ | 分区、启动菜单、设备树、镜像清单和板端工具回归测试 |
| output/artifacts/atk-v1/ | 固件、内核、设备树、模块及配置快照 |
| output/flash/ | 可直接由 STM32CubeProgrammer 打开的 eMMC 烧录目录 |
| output/update/ | 独立内核更新包和校验和，不含引导链和根文件系统 |

完整构建同时生成烧录包和增量包。无线固件来自本地 BSP-1 的 Realtek 固件归档，打包前核对摘要。监管数据库及签名由 Ubuntu wireless-regdb 提供。

组合菜单来自 [configs/board/profiles](configs/board/profiles)，构建时用 fdtoverlay 合并。配置选择和硬件限制见 [底板组合](docs/profiles.md)。

各硬件变体、适配边界及验收步骤见 [P0～P6 移植说明](docs/port-p0-p6.md)。

详见[板级配置、分区和实板验收](docs/bring-up.md)。目前已完成交叉构建与离线校验，尚未在开发板上验证 USB 下载、eMMC 冷启动及外设。

## USB OTG 与 Gadget

默认使用 USB 外设模式。带 FUSB302 或 STUSB1600 的配置由 Type-C 控制器切换角色。USBPHYC 使用 SCMI 的 1.1 V、1.8 V 电源，OTG 比较器使用 usb33d。此配置不控制外部 5 V VBUS 开关。

Linux 注册 UDC 后，udev 触发 `atk-usb.service`。已有 Gadget 占用时保持原状。在 extlinux 对应启动项的 `APPEND` 行可选择以下模式。

| 启动参数 | 功能 |
| --- | --- |
| 默认 | `g_cdc` 提供 ACM 串口和 ECM 网卡。板端为 `/dev/ttyGS0` 和 `usb0`，串口不自动开放登录 |
| `atk.gadget=rndis` | `g_ether` 提供 RNDIS/ECM 网络，无串口，具体协议取决于主机 |
| `atk.gadget=off` | 禁用自动加载，留给自定义 Gadget |

USB 网卡使用 IPv4 和 IPv6 链路本地地址，不接管默认路由。接上数据线后运行 `atk-report` 查看状态和速率，主机完成配置后应显示 `configured`。用 `ip -br addr show usb0` 查看地址。仅更新内核不会安装自动加载服务和网络配置。
