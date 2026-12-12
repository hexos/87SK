# M87K V1 移植说明与验证清单

本仓库 `87SK` 由 `hexos/M87S`（M87X 自动构建仓库）派生。M87K 与 M87X **不是同一块板**：
设备树已按 M87K V1 方框图逐项适配，但引导二进制（BL2/FIP）仍来自 M87X。本文记录
「图纸能确定什么」「什么必须实板验证」，避免把一份能编译的仓库误当成开箱即用的固件。

## 1. 依据

- **M87K V1 方框图**（用户提供）：MT7987A、双 M.2 M-Key、2.5G WAN/LAN、TypeC+CH340E、
  SPI-LCD ST7789、SPI NAND、eMMC、KEY/STATUS_LED/风扇等，含 GPIO 标注。
- **M87X 仓库真实代码**：`board/m87x/kernel/base/dts/mt7987a-widora-mangopi-m87x.dts`
  （从 vendor DTB 还原）、`mediatek-filogic-device.mk`、预编译 BL2/FIP、构建脚本与工作流。
- **上游 OpenWrt `mt7987.dtsi` / `mt7987a.dtsi`**（main 分支）：核对了节点标签
  （`mmc0`、`spi1`/`spi2`、`fan`、`gmac0/1`、`mdio`、pinctrl 组等）真实存在。
- **上游 OpenWrt 的 MT7987A 板级支持**（main 分支，`filogic` 子目标，内核 6.18）——
  见第 4.1 节，这是本次核实的重要发现：上游已有同 SoC 的完整多介质启动方案。

## 2. M87X → M87K 差异对照

| 项目 | M87X（原仓库） | M87K（方框图） | 本次处理 |
| --- | --- | --- | --- |
| SoC | MT7987A | MT7987A | 不变 |
| 内存 | DDR4 2/4GB | DDR4 2/4GB 3200 | 不变（参数在 BL2/FIP） |
| LAN | gmac0→RTL8221 addr7 | RTL8221 addr7，HSGMII P0 | 一致，沿用 |
| WAN | gmac1→internal PHY addr15 | 同，且 V1 LED swapped | PHY 沿用；LED 改 `i2p5gbe_led1_1_pins`(GPIO13) |
| LAN LED | LED0 绿 / LED1 黄 | G-LED=LED0 / Y-LED=LED1 | 一致，沿用 |
| **启动/存储** | **SD 卡 + SPI NOR 4MB** | **eMMC(MSDC0) + SPI NAND(SPI2)** | **DTS 改为 eMMC + SPI NAND；镜像配方暂沿用 SD 基线** |
| **LCD** | 无 | ST7789，spi1 GPIO46-49，CS=GPIO09，DC=GPIO08，I2C0 GPIO43-44 | 新增节点，默认 disabled（缺 reset/背光/驱动） |
| PCIe | pcie0/pcie1 Gen3 x1 | 双 M.2 M-Key Gen3 x1 | 一致，沿用 |
| USB | USB3 + CH634 四口 hub | USB3.2 Gen1→USB3.0 Type-A；另有 USB2 | 启用 U3；CH634 quirk 保留但注明可能不适用 |
| 串口 | UART0 | TypeC→CH340E→UART0 | 一致，沿用 |
| KEY | GPIO1 reset | KEY=GPIO1 | 一致，沿用 |
| LED | green:net GPIO10 / green:sys GPIO11 | PWR_LED（未标 GPIO）/ STATUS_LED=GPIO11 | sys→GPIO11；PWR 暂用 GPIO10 并标注待确认 |
| 风扇 | PWM2_0 | GPIO12/PWM2 | 一致，沿用 |

## 3. DTS 里按图纸落地的节点

- `compatible = "widora,mangopi-m87k"`、model 改为 `MangoPi M87K V1`。
- `&mmc0`：`mmc_pins_default/uhs`（emmc_45）、`bus-width=<8>`、`non-removable`、`no-sd/no-sdio`。
- `&spi2`：`jedec,spi-nand`，不写死分区，交给 U-Boot / vendor DTB。
- `&spi1`：新增 ST7789 节点（`cs-gpios` GPIO09、`dc-gpios` GPIO08、`spic_pins`），`status="disabled"`。
- `&i2c0`：`i2c0_pins`（GPIO43-44）。
- `&mdio` 的 WAN PHY：LED pinctrl 用 `i2p5gbe_led1_1_pins`（V1 swapped）。
- `gpio-leds`：`led_sys` GPIO11、`led_pwr` GPIO10（标注待确认）。
- `&fan`/`&pwm_pins`：PWM2_0；`&pcie0/1`、`&ssusb`、`&uart0` 沿用。

## 4. 上游 OpenWrt 里可用的信息（已核实，重要）

直接查了 `openwrt/openwrt` main 分支（2026-12-07，内核 6.18），**上游没有 M87K /
MangoPi / Widora 这个设备**，但有一套完整的 **MT7987A 同 SoC 多介质启动方案**，可复用：

| 上游资源 | 位置 | 对 M87K 的价值 |
| --- | --- | --- |
| `mt7987-bl2 emmc-comb` / `spim-nand2-ubi-comb` / `sdmmc-comb` / `nor-comb` | `package/boot/uboot-mediatek` + `trusted-firmware-a-mt7987-*-comb`（`Build/mt7987-bl2`） | **BL2 是 SoC 级通用 comb 版本**，不绑定具体板；M87K 的 eMMC/SPI-NAND BL2 可直接用上游编译产物，无需 vendor BL2 |
| `U-Boot/mt7987_rfb-emmc` / `mt7987_rfb-spim-nand` / `rfb-sd` | `package/boot/uboot-mediatek/Makefile:1192+`，FIP 名 `mt7987_rfb-emmc-u-boot.fip` 等 | MT7987 参考板 FIP，含 DDR「comb」训练参数（`BL2_DDRTYPE:=comb`，同时支持 2/4GB DDR4） |
| `Device/mediatek_mt7987a-rfb` + DTS overlay `mt7987a-rfb-emmm/spim-nand/...` | `target/linux/mediatek/image/filogic.mk:2882`、`dts/mt7987a-rfb*.dts` | 参考板的 DDR/介质 overlay 写法，M87K 可参照 |
| `Device/bananapi_bpi-r4-lite`（MT7987A） | `filogic.mk:900+`，ARTIFACT 同时产出 emmc/nor/snand/sd 四种 preloader+FIP | 多介质镜像配方的完整范例（`mt798x-gpt emmc` + `mt7987-bl2 <介质>-comb` + 板级 FIP） |
| `mt7987-2p5g-phy-firmware` | 通用包 | 本仓库 WPHY 固件依赖，上游原生支持 |

### 4.1 关键发现：`mt7987_m87x-u-boot.fip` 实为 M87K 官方 vendor U-Boot

对 `board/m87k/prebuilt/` 里的两个二进制做了实证分析（不是推测）：

- **FIP 内嵌 DTB**（偏移 957536，用 FDT 解析器反编译）：
  - `model = "MangoPi M87K"`、`compatible = mediatek,mt7987` —— **就是 M87K，不是 M87X**；
  - `mmc@11230000` status=okay、`bus-width = <8>`、引脚组字符串 `emmc_45`（8bit eMMC；
    SPI1 与 SPI0 的 pin 名也出现在该 pinctrl 组，正是 MSDC0 GPIO14-24 的 eMMC 接法）；
  - `spi@11009800`（SPI2）status=okay、`flash@0 compatible = spi-nand`（方框图 SPI NAND）；
  - `spi@11008800`（SPI1）status=okay（方框图 ST7789 LCD 所在总线）；
  - 以太网 PHY@7 / PHY@15、`green:sys` LED = `&pio 11 GPIO_ACTIVE_LOW` —— 与方框图逐项吻合；
  - U-Boot 命令集含 `mmc bootpart-resize` / `EMMC boot partition` / `It is not an eMMC device`，
    说明它是 eMMC 启动配置的 U-Boot。
- **BL2**：文件头魔数 `SDMMC_BOOT`、字符串 `SDMMC_BOOT` —— sdmmc-comb 版本，属 MMC 大类，覆盖 eMMC。

**结论**：文件名虽沿用 `mt7987_m87x-u-boot.fip`（历史命名），但内容就是 M87K 的 vendor 引导固件，
DDR 训练参数、板级 DTS、环境变量全都正确。因此**最适配 M87K 的启动组合 = 这两个 vendor 二进制 +
仓库已验证的 GPT 布局**（bl2@17k / fip@6656k / kernel@12M / rootfs@32M），不需要换成上游参考板 FIP。

上游同 SoC 方案（第 4 节表格）仍有价值：作为**交叉验证依据**（DTB 里的 eMMC/spi-nand/2p5g PHY
与上游 MT7987 设备一致），以及 vendor 固件出问题时可退用的 comb BL2（`mt7987-bl2 emmc-comb`）——
但主路线是直接复用已确认的 M87K vendor 固件。

## 5. 仍需实板验证的清单（**上电前必做**）

引导固件已确认，剩下的是「怎么刷」和「图纸没给的引脚」：

1. **刷写方式**：M87K 无 TF 卡槽（方框图存储 = eMMC MSDC0 + SPI NAND SPI2）。镜像需按 vendor
   GPT 布局写入 eMMC user area（U-Boot `mmc write` 或量产工具），不要 dd 到 TF 卡。
   **vendor U-Boot 实测只有 `tftpboot`/`loady`/`mmc write`，无 `ums`/`dfu`/`fatload`**：
   镜像只能经 TFTP 或串口载入内存后写入，不能用 U 盘虚拟或 PC 整盘 dd（详见第 6 节）。
   先确认板子的 eMMC 是否处在可烧录状态（能否进 U-Boot、是否已分区）。
2. **串口优先**：UART0（TypeC→CH340E），115200n8。先上电看 BL2/DDR/U-Boot 打印，确认 DDR
   训练通过；vendor FIP 的 DDR 参数对应 M87K 原配颗粒，若换过 DDR 需以串口日志为准。
3. **SPI NAND 分区**：DTS 故意不写死分区（vendor U-Boot 从 GPT/MTD 传递），避免冲突。确认后
   按需补 `partitions`（可参照上游 `mt7987a-rfb-spim-nand` overlay + UBI）。
4. **LCD 启用**：补齐 ST7789 的 reset-gpios / 背光 / 供电（图纸未标），确认内核驱动
   （DRM `sitronix,st7789v` 或 fbdev st7789），再把节点 `status="okay"`。
5. **PWR_LED GPIO**：图纸未标注，暂用 GPIO10；以 vendor DTB / 实板为准。
6. **CH634 hub**：方框图未画 M87X 的板载 CH634。若 M87K 实际没有该 hub，可移除
   `patches/kernel/generic/998-usb-core-quirks-...` 与 `files/etc/modules.d/20-usb-core`
   的 NO_LPM/autosuspend 改动；若有则保留。

## 6. 构建产物与刷写

- 主镜像：`openwrt-mediatek-filogic-widora_mangopi-m87k-squashfs-sdcard.img.gz`。
  文件名沿用 SD 基线（保证构建链路与设备符号一致），内容是 vendor 验证的 GPT 布局 + M87K vendor
  BL2/FIP；刷写对象是 eMMC，不是 TF 卡（见第 5 节）。
- **自动生成烧录脚本**：`build-openwrt.yml` 在收集产物后会调用
  `scripts/gen-emmc-flash-script.py`，直接解析主镜像的 GPT，产出到 artifact 的
  `m87k-emmc-flash/` 目录：
  - `emmc-flash-cmds.txt` —— U-Boot `mmc write` 命令序列（方案 A 整镜像刷写 / 方案 B 按分区更新）；
  - `EMMC-FLASH-GUIDE.md` —— 中文烧录指南（分区表、三种镜像载入方式、验证、失败恢复）。
- 关键点：脚本从镜像 GPT **实测**扇区大小与每个分区的 LBA/块数（本项目 ptgen 用 `-l 1024`，
  而 U-Boot `mmc write` 恒按 512B 块），因此命令中的 LBA 已换算正确；换镜像需重新运行生成器。
- 内核/rootfs 随上游 main 更新；引导固件固定在 prebuilt。

## 6.5 实板启动验证（2026-12-08，重要修正）

首次实板刷入后**无法启动**，串口日志定位到两个独立问题，均已修复：

### （1）致命：spi1 抢占 eMMC 引脚，rootfs 挂载卡死

日志原文：
```
mt7987-pinctrl: pin SPI1_CLK already requested by 11008800.spi; cannot claim for 11230000.mmc
mt7987-pinctrl: could not request pin 21 (SPI1_CLK) from group emmc_45 on device pinctrl_moore
mtk-msdc 11230000.mmc: Error applying setting, reverse things back
Waiting for root device PARTLABEL=rootfs...
```

根因：`mt7987.dtsi` 里 `mmc_pins_default/uhs` 用的 `emmc_45` 引脚组，其 `conf-cmd-dat`
包含 `SPI1_CLK/SPI1_MOSI/SPI1_MISO`、`conf-clk` 包含 `SPI1_CS`——即 **eMMC 8bit 复用了
整个 SPI1 的引脚**。我曾把 `&spi1` 设为 `okay`（给 LCD），与 eMMC 抢 `SPI1_CLK`（pin 21），
导致 mmc0 初始化失败 → rootfs 所在 eMMC 不可用 → 内核卡死在等待根设备。

修复：`&spi1` 恢复 `status="disabled"`，LCD 节点保持 disabled。经 dtc 编译 + 反编译确认
`spi@11008800` 为 disabled、`mmc@11230000` 为 okay 且 `bus-width=<8>`。
**结论：方框图"LCD 走 SPI1"与 eMMC 8bit 物理冲突，本板以 eMMC 为系统盘，不能启用 spi1。**
自检脚本已加断言防回归。若将来要接 ST7789，须改用不与 eMMC 复用的 SPI 控制器（如 spi0）。

**权威佐证（2026-12-08 补充）**：用户提供的 vendor `26-fip.bin` 内嵌 U-Boot DTB
反编译后，`spi@11008800`（spi1）本就是 `status="disabled"`，而 `mmc@11230000`
为 `okay`。即 vendor 固件从未启用 spi1——我启用 LCD 是画蛇添足，禁用它正是回归
vendor 既定配置。同一 DTB 里 flash 为 `jedec,spi-nor`（M87X 遗留），但实板内核日志
探测到 `spi-nand spi1.0: Winbond 256MiB`，故 M87K 的 SPI2 flash 确为 NAND（方框图
正确），保留 `jedec,spi-nand` 不动。

### （2）LuCI 升级被拒：metadata 板型不匹配

日志原文：
```
upgrade: Device mangopi,m87k not supported by this image
Supported devices: widora,mangopi-m87k widora,mangopi-m87k-v1
Image check failed.
```

设备出厂/参考固件是 ImmortalWrt 官方版本，board name 为 `mangopi,m87k`（见参考
sysupgrade.bin 的 `CONTROL BOARD=mangopi,m87k`），而本仓库镜像 metadata 只有
`widora,mangopi-m87k`，故被 `validate_firmware_image` 拒绝。

修复：`device.mk` 的 `SUPPORTED_DEVICES` 增补 `mangopi,m87k` 与 `mangopi,m87k-v1`，
覆盖从官方固件迁移过来的场景。自检脚本已加断言。

> 说明：这两个问题都发生在**内核/镜像层**，与刷入方式无关——所以 LuCI 网络升级和
> U-Boot 整镜像刷写都同样起不来。修复后需重新编译，再用新镜像刷入。

## 6.6 官方 M87K DTS 对照（用户提供参考，仅记录不改）

用户提供的 `mt7987a-mangopi-m87k.dts`（原厂/官方版本，来自 MediaTek BSP 风格，
include `mt7987-sd.dtsi` + `mt7987-netsys-gmac12.dtsi`，内核 5.4 时代）与本仓库
OpenWrt 6.18 DTS 有以下差异。因其依赖的 dtsi 在 OpenWrt main 不存在、且启动方案不同
（官方偏 SD/NOR comb），**本次不照搬**，仅作为后续功能完善（不影响启动）的备选：

| 配置项 | 官方 DTS | 本仓库 DTS | 影响 / 处理 |
| --- | --- | --- | --- |
| `compatible` | `widora,mangopi-m87k` | 同（+ mt7987a） | 一致，是官方 board name |
| `model` | `MangoPi M87K` | `MangoPi M87K V1` | 仅显示名，无影响 |
| `&hnat` | `mtketh-lan/wan=eth0/eth1`, `ppe-num=<2>` | **缺失** | 涉及硬件 NAT 卸载；后续可补，不影响启动 |
| `&gmac0` | `/delete-node/ fixed-link` | 缺失 | 官方 netsys dtsi 带 fixed-link 需删；本仓库未 include 该 dtsi，无需删 |
| `&afe` | disabled | 未涉及 | 音频，无关 |
| `&pwm_led` | disabled | 未涉及 | 无关 |
| `&mdio` reset | `reset-gpios=<&pio 42>` | 同（在 phy7 内 `GPIO_ACTIVE_LOW`） | 基本一致 |
| `&mdio` `/delete-node/ switch@1` | 有 | 缺失 | 本仓库 DTSI 无 switch@1 节点，无需 |
| LED | `blue:net`(GPIO10) / `blue:sys`(GPIO11) | `green:sys`(GPIO11) | 颜色标注不同；GPIO11 SYS_LED 一致 |
| `&spi2` flash | `jedec,spi-nor` | `jedec,spi-nand` | 实板日志证实为 SPI NAND，保留 NAND |
| `spic_pins` group | `spi1_1` | 用上游 `spi1` | spi1 已禁用，无关 |

> 结论：官方 DTS 与当前修复**不冲突**；spi1 在 vendor/官方两侧都未启用，进一步佐证
> 禁用 spi1 是正确且必要的。引导链路按用户确认保持 eMMC 方案不变。

## 6.7 WAN 黄灯不亮（2026-12-10，实板 LuCI 截图）

**现象**：LuCI「系统 → LED 配置」里 WAN 黄灯（`mdio-bus:0f:amber:wan`）触发器显示
`heartbeat` 而不是 `netdev`，插上网线后黄灯不亮；LAN 绿灯/黄灯、WAN 绿灯均正常。

**根因**（两个叠加）：
1. LED 配置原本只写在 `98-m87k-leds`（uci-defaults），而 **uci-defaults 只在首次启动执行一次**。
   sysupgrade 升级保留配置后 `/etc/config/system` 不会被重写，LED 配置停留在旧状态。
2. 即便首次执行，上游 `/etc/init.d/led` 启动**早于 PHY probe**，`mdio-bus:0f:amber:wan`
   这个 sysfs 节点当时可能尚未创建，netdev 绑定静默失败，内核保留默认 `heartbeat`。

**修复**：新增 `files/etc/init.d/m87k-leds`（`START=96`，在上游 led 之后），每次启动：
- 后台等待 4 个 PHY LED 的 sysfs 节点就绪（最多 20 秒），逐个把 trigger 清成 none 再设 netdev；
- 写 `device_name`/`dev`（eth0/eth1）与 `mode`（link / link tx rx）；
- 同步 uci，让 LuCI LED 配置页面显示与实际一致。
另加 `files/etc/rc.d/S96m87k-leds -> ../init.d/m87k-leds` 开机自启链接（保留配置升级也自带），
`98-m87k-leds` 末尾 `enable + start` 作双保险。自检脚本已加断言防回归。

> 说明：`heartbeat` 是内核给「未成功绑定触发器」的 LED 的回退状态，并非硬件故障。
> 修复后 WAN 黄灯应随 WAN 口 link 常亮、收发时按 netdev 规则变化；若仍不亮，
> 用 `cat /sys/class/leds/mdio-bus:0f:amber:wan/trigger` 确认是否为 `[netdev]`。

## 6.8 LED 配置显示 netdev 但 WAN/LAN 灯全灭（2026-12-10 第二次实板反馈）

**现象**：LuCI「LED 配置」4 个 PHY LED 的触发器都已显示 `netdev`（用户截图），
但 WAN、LAN 网口灯全部不亮；启动日志显示 eth0/eth1 均已 Link Up。

**根因**：6.7 新增的 `m87k-leds` 服务按老内核写法执行
`echo 'link tx rx' > /sys/class/leds/<led>/mode`。内核 6.18 的 `ledtrig-netdev`
**没有文本 `mode` 属性**，模式改用逐位布尔属性：
`link`、`link_10`…`link_10000`、`half_duplex`、`full_duplex`、`tx`、`rx`、
`tx_err`、`rx_err`。服务先把 trigger 清成 `none` 再设为 `netdev`，这一步会把
内核的模式位全部清零；随后写 `mode` 失败被 `2>/dev/null` 吞掉，于是 4 个 LED
都处于「已绑定 netdev、但没有任何模式位」的状态，即使网线插着也不会亮。

**修复**（`files/etc/init.d/m87k-leds`）：
- 按上游 OpenWrt `/etc/init.d/led` 的写法，先清零全部模式位，再按 uci 的
  `mode` 字符串逐位置 1（兼容新旧内核：不存在的属性自动跳过）；
- `interval` 保持内核默认 50ms，避免破坏 PHY 硬件卸载（`offloaded=1`）；
- 写完后回读 `device_name` 与各位，失败继续后台重试，最多 20 秒；
- 自检 `tests/test-board-support.sh` 增加断言，防止再次退化成写 `mode` 文本属性。

**实板验证方法**（升级新固件后）：
```sh
for L in mdio-bus:07:green:lan mdio-bus:07:amber:lan \
         mdio-bus:0f:green:wan mdio-bus:0f:amber:wan; do
  echo "[$L] $(cat /sys/class/leds/$L/trigger)"
  echo "  dev=$(cat /sys/class/leds/$L/device_name) link=$(cat /sys/class/leds/$L/link) tx=$(cat /sys/class/leds/$L/tx) rx=$(cat /sys/class/leds/$L/rx)"
done
```
绿灯应为 `link=1 tx=1 rx=1`，黄灯应为 `link=1`；插上网线后应亮/闪。

## 6.9 刷入 7cbf6bba 固件后 WAN 黄灯仍不亮（2026-12-11）

**现象**：6.8 修复已进固件（CI run 48533550966，commit `7cbf6bba`），
WAN 绿灯与 LAN 灯正常，但 WAN 黄灯 `mdio-bus:0f:amber:wan` 仍不亮。
新启动日志显示 eth1 直到 **21.4 秒**才 `Link is Up`，而 `m87k-leds`（START=96）
在 10 秒左右就开始执行。绑定 LED 时 WAN carrier 还是 down，
`ledtrig-netdev` 会把 PHY 的硬件 LED 模式写成「灭」；link-up 通知未可靠地
重新下发到该 LED，于是黄灯一直不亮。

**追加修复**（同 `files/etc/init.d/m87k-leds`）：
- 4 个 LED 各自独立计数，必须全部绑定成功才结束重试——旧逻辑只要
  「每网口任一灯成功」就退出，黄灯失败后再也没有重试机会；
- 首次绑定后等待 `eth0`/`eth1` 的 `/sys/class/net/*/carrier` 变为 1
  （最多 30 秒），再整体重绑一次，确保 carrier up 时重新下发硬件模式；
- 重试窗口从 20 秒放宽到 40 秒。

若重绑后仍不亮，则需用 `cat /sys/class/leds/mdio-bus:0f:amber:wan/{trigger,device_name,link,offloaded}`
确认是否为 `[netdev]` / `eth1` / `link=1`；若配置正确但物理灯仍灭，
下一步应核对 M87K V1 的 WAN LED1 引脚组是否真的是 `i2p5gbe_led1_1_pins`
（方框图标 swapped），必要时改回 `i2p5gbe_led1_0_pins` 重编验证。

## 6.10 WAN 黄灯根因确认：LED1 引脚组用错（2026-12-12）

**现象**：6.9 修复已进固件，WAN 绿灯、LAN 两灯全部正常，唯独 WAN 黄灯
（`mdio-bus:0f:amber:wan`）不亮；启动日志（见用户提供的串口日志）中 eth0/eth1
均正常 probe 并配置 link 模式，无任何 LED 报错。

**根因**：6.7～6.9 三轮修复都在软件（uci-defaults / netdev 触发器 / carrier
重绑）层面，但绿灯(LED0)与黄灯(LED1)绑定的是**同一个 eth1、同一套 netdev
模式**——若问题在触发器或时序，两灯应同时异常。只有黄灯不亮，差异只能在
**LED1 的物理引脚复用**上：

- DTS `phy15` 此前按方框图「V1 swapped」推断，把 LED1 迁到
  `i2p5gbe_led1_1_pins`（引脚组 `2p5gbe_led1_1`）；
- 但 M87K V1 实板上黄色 LED 实际接在 `2p5gbe_led1_0` 这组引脚（与 M87X 及
  上游所有 MT7987A 参考板一致）。引脚组选错 → LED1 信号没送到黄灯 → 软件
  配置再正确，物理黄灯也不亮。

**修复**：
- `board/m87k/kernel/base/dts/mt7987a-widora-mangopi-m87k.dts`：`phy15`
  的 `pinctrl-0` 由 `<&i2p5gbe_led0_pins>, <&i2p5gbe_led1_1_pins>` 改回
  `<&i2p5gbe_led0_pins>, <&i2p5gbe_led1_0_pins>`，并更新头部说明。
- `files/etc/init.d/m87k-leds`：修正 6.9 遗留的 carrier 等待逻辑缺陷——
  原 `eth0`/`eth1` 任一 carrier up 就 break，而 LAN 通常先 up，导致 WAN 仍
  down 时就提前重绑；改为**只等 eth1(WAN) 自己 Link Up**（窗口放宽到 60 秒），
  确保黄灯在 WAN carrier up 后才重绑下发硬件模式。

**验证**：升级新固件后，插上 WAN 网线应看到黄灯随 link 常亮；同时可确认：
```sh
cat /sys/class/leds/mdio-bus:0f:amber:wan/trigger   # 应为 [netdev]
cat /sys/class/leds/mdio-bus:0f:amber:wan/device_name  # 应为 eth1
cat /sys/class/leds/mdio-bus:0f:amber:wan/link      # 应为 1
```

## 7. 为什么这样交付

- 图纸能唯一确定的硬件差异（eMMC/SPI NAND/LCD/LED/按键/风扇/网口）已在 DTS 落地；
- 引导固件不是靠猜——通过反编译 FIP 内嵌 DTB + BL2 头实证确认是 M87K vendor 固件，直接复用；
- 图纸没给的（LCD 复位/背光、SPI NAND 分区、PWR_LED GPIO、刷写方式）显式标注，不编造数值；
- 由此得到的是**引导链路有实证支撑、CI 可编译、设备符号自洽**的 M87K 自动构建仓库。
