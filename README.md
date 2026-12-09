# OpenWrt M87K 自动构建（含 OpenClash + Passwall）

用 GitHub Actions 从**上游** [`openwrt/openwrt`](https://github.com/openwrt/openwrt.git) 源码编译
**Widora MangoPi M87K（MediaTek MT7987A）** 固件，蜂窝模组管理使用 **QModem**（FUjr/QModem），
并内置 **OpenClash**（vernesong/OpenClash）与 **Passwall**（Openwrt-Passwall）两个代理插件。

上游 OpenWrt 已有 MT7987 SoC 支持（`filogic` 子目标），但没有 M87K 这个设备。
本仓库自带 M87K 板级支持层（内核 DTS + 设备/镜像定义 + 引导二进制占位），
在构建前注入到上游源码树。细节见 [docs/OPENWRT-PORTING.md](docs/OPENWRT-PORTING.md)。

> [!NOTE]
> **引导固件已确认可用**：`board/m87k/prebuilt/mt7987_m87k-u-boot.fip` 虽沿用旧文件名，
> 反编译其内嵌 DTB 得到 `model="MangoPi M87K"`、8bit eMMC、SPI NAND、PHY7/15、LED GPIO11，
> 与 M87K 方框图逐项吻合——它就是 M87K 的 vendor U-Boot，DDR/板级配置正确。
> BL2 为 `SDMMC_BOOT`（sdmmc-comb，覆盖 eMMC）。配合仓库已验证的 GPT 布局，
> 这是最贴近 M87K 硬件的启动组合。仍建议上电前读
> [docs/M87K-PORTING-NOTES.md](docs/M87K-PORTING-NOTES.md) 的验证清单（尤其刷写方式）。

---

## 内置代理插件

| 插件 | 来源 | 接入方式 |
| --- | --- | --- |
| OpenClash | `vernesong/OpenClash`（master） | 单包克隆到 `package/custom/luci-app-openclash`（`feeds/package-sources.conf`） |
| Passwall | `Openwrt-Passwall/openwrt-passwall`（main） | feed `passwall_luci` |
| Passwall 核心 | `Openwrt-Passwall/openwrt-passwall-packages`（main） | feed `passwall_packages` |

**为什么 Passwall 的两个 feed 必须置顶**：`./scripts/feeds install` 按 `feeds.conf.default`
顺序处理，同名包先出现者优先。官方 `packages` feed 里的 `xray-core`、`sing-box`、
`chinadns-ng`、`dns2socks`、`microsocks`、`tcping`、`geoview` 等版本过时，Passwall
需要它自己 feed 里的版本。因此它们写在 `feeds/priority.feeds`，由 `scripts/add-feeds.sh`
插到 `feeds.conf.default` **最前面**。

已开启的 Passwall 组件（`profiles/m87k/packages.txt`）：
Nftables 透明代理、Xray、Sing-Box、Shadowsocks-Rust(slocal)、ShadowsocksR-libev、
Simple-Obfs、Geoview、Hysteria、V2ray-Geodata。
`dnsmasq-full` 已启用并禁用基础版 `dnsmasq`（兼容 ipset/nftset）。

代理核心的实际二进制（clash / xray / sing-box 内核）可在插件界面内在线更新，
不占用构建时间；固件内只预置 Passwall 的核心包。

---

## 温度显示 + 风扇控制中心

| 功能 | 实现 | 位置 |
| --- | --- | --- |
| 状态页「温度」 | `/sbin/tempinfo` + rpcd ucode 对象 `m87k` + 状态页 include | `local-packages/luci-app-m87k-temp` |
| 「风扇控制中心」 | 预编译守护进程 + Lua 控制器 + 单页 UI | `local-packages/fancontrol` + `luci-app-fancontrol` |

设计要点：

- 温度显示**不修改上游 luci-mod-status**，而是新增 `view/status/include/11_temperature.js`
  （LuCI 状态页会自动加载该目录下所有 `*.js`），配合自建 rpcd ucode 对象 `m87k`。
  `tempinfo` 按热区 `type`（`cpu-thermal`）查找，不写死 `thermal_zone0`。
- 风扇守护进程会在启动时自行探测 `pwm-fan` 的 `pwm1` 与 CPU 热区路径并写回
  `/etc/config/fancontrol`；另外 `99-fancontrol-paths` 在首次启动做一次同样的校正。
- 为避免内核 thermal 与用户态守护进程同时写 `pwm1`，板级 DTS 删除了
  `mt7987.dtsi` 中把风扇当 cooling-device 的映射（保留 CPU 降频那条）。
- M87K 风扇**没有转速反馈线**，界面会自动从 RPM 退化为显示占空比百分比。
- 若插的 M.2 网卡带温度传感器，温度行会显示 `CPU: xx°C, WiFi: xx°C`。

---

## Docker + 高级卸载

| 功能 | 组成 |
| --- | --- |
| Docker | `dockerd` / `docker` / `containerd` / `runc` / `docker-compose`，LuCI 界面用 `luci-app-dockerman` |
| 高级卸载 | `local-packages/luci-app-uninstall`（VUM 插件库原版，从 wukongdaily/store 的 .run 提取，Apache-2.0，v1.2.0） |

**Docker 内核要求**：OpenWrt 通用内核配置默认关掉了 cgroups 和部分 namespace，
Docker 起不来。`configs/custom.config` 里已显式打开 cgroups、各 cgroup 子系统、
namespaces（UTS/IPC/PID/NET/USER）、`KEYS`、`POSIX_MQUEUE`、`SECCOMP`、
`VETH`、`OVERLAY_FS`。这些不是可选优化，缺一个 Docker 就报错。

**存储**：`dockerd` 默认数据目录是 `/opt/docker/`（在 overlay 上）。
`files/etc/uci-defaults/96-docker-data-root` 首次启动会优先挑一个独立挂载、
可用空间 ≥4GB 的分区（如 `/mnt/*` 的外接盘或 NVMe）作为数据目录，
找不到才退回 `/opt/docker/`。容器镜像建议放外接存储。

**分区**：`profiles/m87k/target.config` 的 rootfs 分区已从 1GB 提升到 **2GB**
（Docker 引擎本身约 150MB，容器镜像还要可写空间）。GPT 的 rootfs 起始仍是 32M，
烧录脚本会从镜像 GPT 实测分区布局，不受影响。

**高级卸载**：菜单在「VUM插件库 → 高级卸载」。从 `wukongdaily/store` 的
`luci-app-uninstall-v1.2.0.run` 解出后固化进 `local-packages/luci-app-uninstall`，
**不需要 iStore**。

**已完整 apk 化**：

| 层面 | 做法 |
| --- | --- |
| 数据源 | Lua 直接解析 `/lib/apk/db/installed` 与 `/etc/apk/world` |
| 卸载 | `apk del --rdepends`（连带反向依赖）、`apk del --purge`（清配置） |
| 安装 | `apk add --allow-untrusted`，支持 `.apk` 与 `.run` |
| 孤儿清理 | 自实现：已安装 − world − world 的传递依赖，再 `apk del` |
| 依赖 | `DEPENDS` 声明 `+apk` |

不再有任何 opkg 兼容层或占位模块。

---

## 快速使用

1. Fork / 推送本仓库到你的 GitHub。
2. Actions → **编译 OpenWrt M87K 固件** → Run workflow。
3. 保持默认（`openwrt_ref=main`，`profile=m87k`）即可。
4. 编译完成后在 Actions 运行页下载 artifact，`targets/mediatek/filogic/` 下是
   `openwrt-mediatek-filogic-widora_mangopi-m87k-squashfs-sdcard.img.gz`
   （文件名沿用 SD 基线，仅作产物标识；实际布局见下）。

刷写：镜像按 vendor GPT 布局 bl2@17k / fip@6656k / kernel@12M / rootfs@32M 排布，
M87K 无 TF 卡槽（存储为 eMMC + SPI NAND），不要直接 dd 到 TF 卡。artifact 里的
`m87k-emmc-flash/` 目录含**自动生成的 U-Boot 烧录脚本**（从本次镜像 GPT 实测生成）：
`emmc-flash-cmds.txt`（`mmc write` 命令序列）与 `EMMC-FLASH-GUIDE.md`（中文指南）。
把镜像用 TFTP 载入内存后执行方案 A 命令即可整镜像刷入 eMMC（**首次刷机**用这个）。

**后续升级（走网络、LuCI 后台上传）**：artifact 里另有
`openwrt-mediatek-filogic-widora_mangopi-m87k-squashfs-sysupgrade.bin`（标准 sysupgrade-tar
包：CONTROL + kernel FIT + root squashfs）。系统跑起来后，进 LuCI「系统 → 备份/升级」
上传该文件即可升级——设备端 `files/lib/upgrade/platform.sh` 把 M87K 纳入 eMMC 升级分支，
`emmc_do_upgrade` 会把 FIT 内核按 GPT 标签写入 `kernel` 分区、squashfs 写入 `rootfs` 分区，
与 airpi 等 eMMC 设备同款。此方式**只升级系统、不动 BL2/FIP/factory**，刷 U-Boot 只需一次。
默认 root 密码：`password`。LAN = RTL8221 2.5G 口（eth0），WAN = 内置 PHY 2.5G 口（eth1）。

带私人配置仓库的入口是 **编译 OpenWrt M87K 固件（支持私人配置仓库）**，参数完全一致。

### 工作流输入

| 输入 | 默认 | 说明 |
| --- | --- | --- |
| `openwrt_ref` | `main` | 分支 / 标签 / 提交 |
| `profile` | `m87k` | 编译配置方案，对应 `profiles/<profile>/` |
| `custom_config_repo` | 空 | 私人配置仓库 URL；留空只用本地 overlay |
| `custom_config_branch` | `main` | 私人仓库分支 / 标签 |
| `custom_config_required` | `false` | 私人仓库拉取失败是否终止构建 |
| `extra_feeds` | 空 | 追加 feeds，每行一个 `src-git ...` |
| `extra_packages` | 空 | 追加软件包；`-包名` 表示禁用 |
| `extra_config` | 空 | 追加原始 `.config` 行 |
| `upload_packages` | `false` | 是否把 `bin/packages` 一起归档 |
| `verbose_fallback` | `true` | 失败后用 `make -j1 V=s` 重试一次 |
| `enable_bbrv3` | `true` | 注入内置 BBRv3 补丁；关掉就用上游 BBR v1 |

---

## 目录结构

```text
.github/workflows/
  build-openwrt.yml                     # 主构建（dispatch + workflow_call）
  build-openwrt-with-private-config.yml # 私人配置入口包装
  validate.yml                          # bash -n / shellcheck / 回归测试
board/m87k/
  kernel/base/dts/
    mt7987a-widora-mangopi-m87k.dts     # 内核 DTS（从 vendor 固件 DTB 还原并适配主线）
  mediatek-filogic-device.mk            # 追加到 image/filogic.mk 的设备/镜像定义
  prebuilt/
    mt7987-sdmmc-comb-bl2.img           # vendor BL2（SDMMC_BOOT，覆盖 eMMC 启动）
    mt7987_m87k-u-boot.fip              # M87K vendor BL31+U-Boot FIP（内嵌 DTB 已核实）
configs/custom.config                   # 原始 Kconfig 覆盖区（QModem 厂商 QMI 驱动）
feeds/
  third-party.feeds                     # QModem feed
  package-sources.conf                  # argon 主题等单包源码
files/                                  # rootfs overlay（board.d 网络、root 密码等）
profiles/m87k/
  target.config                         # 目标平台 / 文件系统 / 镜像选项
  packages.txt                          # 软件包清单
scripts/                                # feeds / 包 / 补丁 / overlay / 板级支持
patches/kernel/                         # BBRv3、USB serial 等内核补丁
tests/                                  # 回归测试
docs/                                   # 移植说明
```

## 构建流程（工作流步骤）

1. 拉取本仓库 → 解析 `openwrt_ref` → 释放磁盘 → 装编译依赖
2. `git init` + `git fetch --depth=1` 上游 OpenWrt，检出对应提交
3. 打印内核信息（`KERNEL_PATCHVER` + `LINUX_VERSION`）
4. 恢复 `dl/` 与 ccache 缓存
5. `add-feeds.sh` 合并 feeds → `feeds update/install -a` → `prepare-packages.sh` → 编译优化
6. **`apply-board-support.sh` 注入 M87K 板级支持**（DTS + 设备定义 + 预编译引导二进制）
7. 注入内核补丁（BBRv3 + generic hack）→ 计算 BBRv3 实际生效状态
8. 放置 overlay（本地 `files/` 优先，其次私人配置仓库）
9. 生成 `.config` → `make defconfig` → **配置审计**（设备符号 / 必需包 / 禁用包）
10. **内核预检（尽力而为）**：`make target/linux/prepare` + `check-dts-labels.sh`
11. `make download` → `make -j$(nproc)`（失败可 `-j1 V=s` 重试）
12. 对比编译前后 BBR 版本 → 收集产物 → **解析镜像 GPT 生成 eMMC 烧录脚本** → 上传 artifact

## 已知缺口 / 说明

- **启动链路（已核实）**：`board/m87k/prebuilt/` 的 FIP 内嵌 DTB 为 `model="MangoPi M87K"`、
  8bit eMMC + SPI NAND + PHY7/15，即 M87K 官方 vendor U-Boot；配合 SDMMC_BOOT 的 BL2
  和仓库已验证 GPT 布局，是最贴近硬件的启动组合。仍需实板确认的是刷写方式（eMMC 无 TF 槽）、
  DDR 颗粒与 LCD，见 [docs/M87K-PORTING-NOTES.md](docs/M87K-PORTING-NOTES.md)。
- **BBRv3 补丁集绑定内核小版本**：内置 BBRv3 补丁在 `patches/kernel/bbrv3/kernel-6.18/`，
  已针对上游 **6.18.66** 校准（0011 补丁的 `tcp_disconnect()` 上下文随内核变化而修正，全套 20 个
  补丁已在 6.18.66 源码上验证可应用）。若上游推进到 6.18.67/6.19 导致补丁 hunk 再次失败，
  触发工作流时把 `enable_bbrv3` 设为 `false` 即可用内核自带 BBR v1 正常编译，不受影响。
- **LCD 默认禁用**：ST7789 节点已按图纸加入（spi1 / CS GPIO09 / DC GPIO08），但复位脚、背光、
  供电图纸未标注，且需确认内核驱动，故 `status="disabled"`，启用方法见端口说明。
- M87K 无板载 Wi-Fi（Wi-Fi 走 M.2 卡），固件默认不带 Wi-Fi 驱动。
- QModem 默认启用厂商 QMI 驱动（Quectel RM520N 等实测更稳），见 `configs/custom.config`。
- **ttyd 用官方静态二进制覆盖**：固件里的 `libwebsockets` 把事件库编成运行时插件
  （`LWS_WITH_EVLIB_PLUGINS=ON`）且开启了 `LWS_WITH_EXTERNAL_POLL`，ttyd 1.7.x 拿不到
  libuv 循环时会静默退出（退出码 0、7681 不监听、日志为空），LuCI 终端因此打不开。
  构建时由 `scripts/fetch-ttyd-prebuilt.sh` 把官方静态 ttyd 放进 overlay 覆盖包内二进制，
  详见 [docs/TTYD-STATIC.md](docs/TTYD-STATIC.md)。
- **USB3 依赖 NO_LPM quirk**：板载 WCH CH634 hub 的 SuperSpeed 上行在
  U1/U2 下会掉线并拖死 xHCI，因此默认启用 U3 端口，同时用
  `files/etc/modules.d/20-usb-core` 里的 `usbcore autosuspend=-1` 和
  `USB_QUIRK_NO_LPM`（`1a86:80a0/80a1`）压住。详见 [docs/USB3-CH634.md](docs/USB3-CH634.md)。

## 来源与许可

- 本仓库由 `hexos/M87S`（M87X 自动构建仓库）派生；M87K 板级 DTS 以 M87X 的 vendor DTB
  还原版本为基线，按 M87K V1 方框图逐项适配（GPL-2.0 OR MIT）。
- `board/m87k/prebuilt/` 的 BL2/FIP 提取自 **M87X** vendor 固件，仅作为编译基线占位，
  并非 M87K 的引导二进制；正式使用请替换为 M87K 对应文件，属固件再分发。
- 第三方软件包来自各自上游仓库（见 `feeds/package-sources.conf` / `feeds/third-party.feeds`）。
