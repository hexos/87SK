# M87K 移植说明（OpenWrt mainline）

## 现状

- 上游 `openwrt/openwrt` 已支持 MediaTek MT7987 SoC（`target/linux/mediatek/dts/mt7987.dtsi`、
  `mt7987a.dtsi`），并且 `filogic` 子目标已有多块 MT7987 设备（如 BPI-R4 Lite）。
- 上游没有 **Widora MangoPi M87K** 这个设备。本仓库补齐板级支持并自动构建。

## 板级信息（按 M87K V1 方框图适配）

**本板不是 M87X**：命名虽然是 M87K，但方框图明确它的存储、显示和 LED 接法都不同。
完整的「图纸能确定项 / 必须实板确认项」对照见 [M87K-PORTING-NOTES.md](M87K-PORTING-NOTES.md)。

| 项目 | 值 | 来源 |
| --- | --- | --- |
| SoC | MediaTek MT7987A（Quad A53 2.0GHz, HNAT, HQoS） | 方框图 |
| 内存 | DDR4 2GB/4GB 3200（DDR 参数在 BL2/FIP 中） | 方框图 |
| LAN | gmac0 -> HSGMII(2500base-x, P0) -> RTL8221 2.5G PHY（MDIO addr 7） | 方框图 + vendor DTB |
| WAN | gmac1 -> internal 2.5G PHY（MDIO addr 15）；V1 LED swapped，LED1 走 GPIO13 | 方框图 + vendor DTB |
| eMMC | mmc0 / MSDC0（GPIO14-24，8bit，non-removable） | 方框图（替代 M87X 的 SD 卡） |
| SPI NAND | spi2（QSPI），分区由 U-Boot / vendor DTB 传递 | 方框图（替代 M87X 的 SPI NOR） |
| LCD | ST7789 IPS，spi1（GPIO46-49），CS=GPIO09，DC=GPIO08，I2C0=GPIO43-44 | 方框图（默认 disabled，待补驱动） |
| PCIe | pcie0 / pcie1 双 M.2 M-Key（Gen3 x1） | 方框图 + vendor DTB |
| USB | USB3.2 Gen1 -> USB3.0 Type-A，另有 USB2；TypeC -> CH340E -> UART0 | 方框图 |
| 其他 | KEY=GPIO1；STATUS_LED=GPIO11；PWR_LED（GPIO 待确认）；风扇 PWM2_0(GPIO12) | 方框图 + vendor DTB |

## 网口 LED

两颗 PHY 各有两个 LED 通道（LED0 / LED1），对应网口上的两个灯窗。**DTS 里必须
把两个都写成 `led@N` 子节点**，否则 phylib 不会为缺失的那个注册 LED 设备，
PHY 只能沿用上电 strapping 的默认配置，现象就是「插了网线只亮一个灯」。

| 灯 | 节点 | 触发 |
| --- | --- | --- |
| 绿 | `led@0` | `link tx rx`，链路常亮、有收发时闪烁 |
| 黄 | `led@1` | `link`，链路常亮 |

sysfs 名称为 `mdio-bus:<phy_addr>:<color>:<function>`（LAN 是 `mdio-bus:07:*:lan`，
WAN 是 `mdio-bus:0f:*:wan`）。netdev 触发由 `files/etc/uci-defaults/98-m87k-leds`
写入 UCI：必须绑定到物理口 `eth0` / `eth1`，内核默认绑到 `br-lan`，而网桥没有
carrier，会出现「有 link 但灯不亮」。


## 注入方式

`scripts/apply-board-support.sh` 在构建前执行：

1. 把 `board/m87k/kernel/base/dts/mt7987a-widora-mangopi-m87k.dts` 复制到
   `target/linux/mediatek/dts/`（内核版本专用目录存在时优先）。
2. 把 `board/m87k/mediatek-filogic-device.mk` 追加到
   `target/linux/mediatek/image/filogic.mk`，注册 `widora_mangopi-m87k` 设备、
   自定义 GPT（`m87k-gpt`）与镜像配方（`squashfs-sdcard.img.gz`，编译基线）。
3. 把 `board/m87k/prebuilt/` 下的 BL2/FIP 复制到 `board-support/m87k/`。

## U-Boot 与启动链路（已核实为 M87K vendor 固件）

上游 `uboot-mediatek` 目前没有 M87K 的板级 defconfig / DDR 训练 / DTS config，
但 `board/m87k/prebuilt/` 里保存着 M87K 官方 vendor 引导二进制。反编译 FIP 内嵌 DTB 得到：

- `model = "MangoPi M87K"`，`compatible = mediatek,mt7987`；
- `mmc@11230000` status=okay、`bus-width = <8>`、引脚组 `emmc_45`（8bit eMMC）；
- `spi@11009800` status=okay、`flash@0 compatible = spi-nand`（与方框图 SPI NAND 一致）；
- `spi@11008800`（SPI1）status=okay（对应方框图 LCD）；
- 以太网 PHY@7 / PHY@15、LED `green:sys` = GPIO11 —— 全部与 M87K 方框图吻合。

即：**文件名虽沿用 `mt7987_m87x-u-boot.fip`，内容就是 M87K 的 vendor U-Boot**，
DDR 训练参数和板级配置都正确。BL2 头为 `SDMMC_BOOT`（sdmmc-comb，属 MMC 大类，覆盖 eMMC）。
镜像配方中的 `m87k-bl2` / `m87k-fip` 直接 `cat` 这两个文件，配合仓库已验证的 GPT 布局
（bl2@17k / fip@6656k / kernel@12M / rootfs@32M），是最贴近 M87K 硬件的启动组合。

**仍需实板确认**：刷写方式（M87K 无 TF 槽，走 eMMC）、DDR 颗粒是否与 vendor 固件一致、
LCD 复位/背光。验证清单见 [M87K-PORTING-NOTES.md](M87K-PORTING-NOTES.md)。

若未来上游合并了 M87K 的 U-Boot 支持，可删掉 prebuilt 并改用
`mt7987-bl2` / `mt7987-bl31-uboot` 标准命令。

## 内核版本跟随 main

`scripts/apply-board-support.sh` 每次从 `target/linux/mediatek/Makefile` 读取
`KERNEL_PATCHVER`。main 换内核后，构建自动使用新内核；若新内核 DTS 标签变化，
`scripts/check-dts-labels.sh` 会在预检阶段报出缺失项，此时新增
`board/m87k/kernel/<新版本>/dts/` 覆盖副本即可。
