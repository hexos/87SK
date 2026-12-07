# 快速开始

1. 把本仓库推送到 GitHub。
2. Actions → **编译 OpenWrt M87K 固件** → Run workflow（默认 `openwrt_ref=main`）。
3. 构建完成后，在 Actions 运行页下载 artifact，其中
   `targets/mediatek/filogic/` 下是
   `openwrt-mediatek-filogic-widora_mangopi-m87k-squashfs-sdcard.img.gz`
   （文件名沿用 SD 基线，仅表示构建链路产物）。
4. **刷写方式**：镜像的 BL2/FIP 已核实为 M87K 官方 vendor 引导固件（FIP 内嵌 DTB 为
   `MangoPi M87K`），按 vendor GPT 布局 bl2@17k / fip@6656k / kernel@12M / rootfs@32M 排布。
   M87K 无 TF 卡槽（存储为 eMMC + SPI NAND），**不要 dd 到 TF 卡**。
5. artifact 里的 `m87k-emmc-flash/` 目录是**自动生成的烧录脚本**（从本次镜像的 GPT 实测生成）：
   - 打开 `EMMC-FLASH-GUIDE.md` 看分区表与完整步骤；
   - 把 `emmc-flash-cmds.txt` 的方案 A 命令复制到 U-Boot 串口执行即可整镜像刷入 eMMC。
   镜像载入内存用 TFTP（`tftpboot $loadaddr <镜像名>`）；无网络时用串口 `loady`（ymodem）。
   vendor U-Boot 实测**不支持** `ums`/`dfu`/`fatload`，没有 U 盘直刷或 PC 整盘 `dd` 的路子。
   详见 [docs/M87K-PORTING-NOTES.md](M87K-PORTING-NOTES.md) 第 6 节。

6. **后续升级（推荐，走网络）**：首次按上面用 U-Boot 整镜像刷入后，BL2/FIP 就位；
   以后升级只需在 LuCI「系统 → 备份/升级」上传
   `openwrt-mediatek-filogic-widora_mangopi-m87k-squashfs-sysupgrade.bin`。
   这是标准 sysupgrade-tar 包，设备端 `platform.sh` 把 M87K 归入 eMMC 升级分支，
   按 GPT 标签把 FIT 内核写入 `kernel`、squashfs 写入 `rootfs`（与 airpi 同款）。
   该方式不动引导固件与 factory 分区，无需再接串口。

默认 root 密码：`password`（首次启动设置，见 `files/etc/uci-defaults/96-root-password`）。
LAN = RTL8221 的 2.5G 口，WAN = 内置 PHY 的 2.5G 口（V1 WAN LED 有 swapped，见端口说明）。
