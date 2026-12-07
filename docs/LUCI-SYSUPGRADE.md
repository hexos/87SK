# M87K 走网络升级（LuCI 后台上传 sysupgrade.bin）

参考 ImmortalWrt/AirPi 的做法：U-Boot 只需用串口/TFTP 刷一次，此后系统升级走网络，
在 LuCI Web 后台上传 `sysupgrade.bin` 即可，不用再接串口或重刷整块 eMMC。

## 1. 两种镜像的分工

| 镜像 | 用途 | 写入范围 | 入口 |
| --- | --- | --- | --- |
| `*-squashfs-sdcard.img.gz` | **首次刷机** | 整块 eMMC（GPT + BL2 + FIP + kernel + rootfs） | U-Boot 串口/TFTP，`mmc write`；见 `flash-guide/` |
| `*-squashfs-sysupgrade.bin` | **后续升级** | 仅 `kernel` + `rootfs` 两个 GPT 分区 | LuCI「系统 → 备份/升级」上传 |

`sysupgrade.bin` 是标准 **sysupgrade-tar** 包，结构（与参考的 ImmortalWrt 固件一致）：

```
sysupgrade-widora_mangopi-m87k/
├── CONTROL          BOARD=widora_mangopi-m87k
├── kernel           带 DTB 的 FIT（与 kernel.itb 同一份）
└── root             squashfs 根文件系统
（尾部附 metadata，供 LuCI/validate_firmware_image 校验板型）
```

## 2. 为什么能直接后台上传

OpenWrt 的 `emmc_do_upgrade`（`package/base-files/files/lib/upgrade/emmc.sh`）
对 sysupgrade-tar 的处理是：按 GPT **分区标签**找到设备，用 `dd` 分别写入：

- `CI_KERNPART="kernel"` → tar 里的 `kernel`（FIT）→ eMMC 的 `kernel` 分区
- `CI_ROOTPART="rootfs"` → tar 里的 `root`（squashfs）→ eMMC 的 `rootfs` 分区

M87K 的 GPT 布局（`kernel`@12M / `rootfs`@32M）与之完全吻合。本仓库在
`files/lib/upgrade/platform.sh` 把 `widora,mangopi-m87k` 加入三个分支：

1. `platform_check_image()`：校验 tar magic `ustar`；
2. `platform_do_upgrade()`：设 `CI_KERNPART/CI_ROOTPART` 后调 `emmc_do_upgrade`；
3. `platform_copy_config()`：调 `emmc_copy_config` 保留配置。

与 airpi（`airpi,ap3000m`）、gl-mt6000 等 eMMC 设备走的是同一条路径。

## 3. 操作步骤

1. 编译完成后，在 Actions 运行页下载 artifact，解压得到
   `openwrt-mediatek-filogic-widora_mangopi-m87k-squashfs-sysupgrade.bin`。
2. 用浏览器打开路由器管理页（默认 `http://192.168.1.1`），登录 LuCI。
3. 进入 **系统 → 备份/升级（System → Backup / Flash Firmware）**。
4. 在「刷写新固件」区域点「选择文件」，选中上面的 `sysupgrade.bin`。
5. 勾选「保留配置」（升级）/ 不勾选（恢复出厂），点「上传并刷写」。
6. 等待上传、校验、写入完成，设备自动重启；首次启动约需 1–2 分钟。

命令行等价方式（已 SSH 登录设备）：

```sh
# 把 sysupgrade.bin 传到 /tmp 后
sysupgrade -n /tmp/openwrt-mediatek-filogic-widora_mangopi-m87k-squashfs-sysupgrade.bin
# -n 表示不保留配置；去掉 -n 则保留
```

## 4. 注意事项

- **首次必须先用整镜像刷入**：`sysupgrade.bin` 依赖设备上已有能启动的 OpenWrt
  （需要 `/lib/upgrade/*` 脚本和 GPT 分区）。全新/空板先用 `sdcard.img.gz` 走 U-Boot
  整镜像刷写，见 `flash-guide/EMMC-FLASH-GUIDE.md`。
- **只升级系统**：该方式不动 BL2/FIP/factory（校准数据），因此比整镜像刷写更安全；
  U-Boot 不需要重复刷。
- **板型校验**：metadata 的 `supported_devices` 为 `widora,mangopi-m87k`，与 DTS
  compatible 一致；跨型号（如刷成 ImmortalWrt 的 `mangopi,m87k`）会校验失败，
  需用 `sysupgrade -F` 强制，一般不建议。
- **掉电风险**：写入过程中请勿断电；`emmc_upgrade_tar` 会先清零 kernel 分区首块
  再写 rootfs、最后写 kernel，中途掉电可能导致无法启动，此时用整镜像恢复即可。
- **换镜像要重编译**：`kernel`/`root` 与本次内核配置绑定，换内核或大改 packages 后
  请重新编译，不要混用不同构建的 `sysupgrade.bin`。

## 5. 校验产物

artifact 中应包含（以 main 分支为例）：

```
openwrt-mediatek-filogic-widora_mangopi-m87k-squashfs-kernel.itb
openwrt-mediatek-filogic-widora_mangopi-m87k-squashfs-sysupgrade.bin   ← 新增
openwrt-mediatek-filogic-widora_mangopi-m87k-squashfs-sdcard.img.gz
```

可在 PC 上验证 tar 结构：

```sh
tar -tvf openwrt-mediatek-filogic-widora_mangopi-m87k-squashfs-sysupgrade.bin
# 应看到 sysupgrade-widora_mangopi-m87k/{CONTROL,kernel,root}
```
