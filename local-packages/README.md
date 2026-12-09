# local-packages

本目录的软件包会由 `scripts/prepare-packages.sh` 复制进 OpenWrt `package/local/` 并参与编译。

| 目录 | 内容 | 来源 |
| --- | --- | --- |
| `fancontrol/` | PWM 风扇守护进程（预编译 aarch64）+ init + 默认配置 + sysfs 路径自适应 | 从 Widora MangoPi M87K 固件提取 |
| `luci-app-fancontrol/` | 风扇控制中心界面（Lua 控制器 + 单页 UI + 样式 + 中文翻译） | 同上 |
| `luci-app-m87k-temp/` | 温度显示：`/sbin/tempinfo` + rpcd ucode 对象 `m87k` + 状态页 include | 同上（重写为不依赖上游 luci 补丁） |
| `luci-app-uninstall/` | VUM 插件库 → 高级卸载（原生 apk 实现） | wukongdaily/store 的 .run 包，Apache-2.0 |

说明：

- `fancontrol` 二进制没有公开源码，故以预编译方式打包（与 `board/m87k/prebuilt` 的 BL2/FIP 同理）；
  它自身会在启动时探测 `pwm-fan` 与 `thermal_zone` 的真实路径并写回 uci。
- `luci-app-fancontrol` 用 Lua 编写，依赖 `luci-compat` + `luci-lib-nixio` + `lua`；
  主线 LuCI 的 `dispatcher.lua` 仍支持 `process_lua_controller`，因此可直接运行。
- 温度显示刻意不改上游 `luci-mod-status`，而是自带 rpcd ucode 对象 + 状态页 include，
  这样上游 luci 升级不会把功能冲掉。
- 高级卸载直接从 `/lib/apk/db/installed` 与 `/etc/apk/world` 读写，不依赖 opkg 兼容层。

蜂窝模组管理仍使用 QModem feed（见 `feeds/third-party.feeds`）；主题使用
`feeds/package-sources.conf` 直接克隆到 `package/custom`；引导二进制走
`board/m87k/prebuilt/`，由 `apply-board-support.sh` 放置。
