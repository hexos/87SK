#!/usr/bin/env bash
# Docker + VUM 高级卸载 配置自检
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PKGS="$PROJECT_DIR/profiles/m87k/packages.txt"
CFG="$PROJECT_DIR/configs/custom.config"
WF="$PROJECT_DIR/.github/workflows/build-openwrt.yml"
LP="$PROJECT_DIR/local-packages/luci-app-uninstall"

# ================= Docker =================
for p in dockerd docker containerd runc docker-compose luci-app-dockerman \
         kmod-veth kmod-ipt-nat kmod-nf-ipvs tini ca-certificates uci-firewall; do
	grep -qx "$p" "$PKGS" || { echo "packages.txt 缺少 $p"; exit 1; }
done

for k in CONFIG_KERNEL_CGROUPS CONFIG_KERNEL_NAMESPACES CONFIG_KERNEL_MEMCG \
         CONFIG_KERNEL_PID_NS CONFIG_KERNEL_NET_NS CONFIG_KERNEL_USER_NS \
         CONFIG_KERNEL_KEYS CONFIG_KERNEL_POSIX_MQUEUE CONFIG_KERNEL_VETH \
         CONFIG_KERNEL_OVERLAY_FS; do
	grep -qx "$k=y" "$CFG" || { echo "custom.config 缺少 $k=y"; exit 1; }
done

if grep -qE '^# CONFIG_KERNEL_CGROUPS is not set$' "$CFG"; then
	echo "custom.config 同时关闭了 CGROUPS"; exit 1
fi

droot="$PROJECT_DIR/files/etc/uci-defaults/96-docker-data-root"
[ -x "$droot" ] || { echo "缺少 docker data-root 脚本"; exit 1; }
sh -n "$droot" || { echo "docker data-root 脚本语法错误"; exit 1; }
grep -q 'dockerd.globals.data_root' "$droot" || { echo "脚本未设置 data_root"; exit 1; }

size=$(grep -oP '(?<=^CONFIG_TARGET_ROOTFS_PARTSIZE=)\d+' "$PROJECT_DIR/profiles/m87k/target.config")
[ "${size:-0}" -ge 2048 ] || { echo "rootfs 分区过小: ${size}MB"; exit 1; }

# ================= VUM 高级卸载 =================
grep -qx 'luci-app-uninstall' "$PKGS" || { echo "packages.txt 缺少 luci-app-uninstall"; exit 1; }
[ -f "$LP/Makefile" ] || { echo "缺少 Makefile"; exit 1; }

for f in usr/lib/lua/luci/controller/uninstall.lua \
         usr/lib/lua/luci/view/uninstall/main.htm \
         usr/share/rpcd/acl.d/luci-app-uninstall.json \
         www/luci-static/resources/view/uninstall/main.js \
         www/luci-static/resources/icons/vumcj.svg; do
	[ -f "$LP/files/$f" ] || { echo "缺少 $f"; exit 1; }
done

# 界面必须是 VUM 插件库 + 高级卸载
grep -q "VUM插件库" "$LP/files/usr/lib/lua/luci/controller/uninstall.lua" \
	|| { echo "控制器缺少 VUM插件库 菜单"; exit 1; }
grep -q "高级卸载" "$LP/files/usr/lib/lua/luci/controller/uninstall.lua" \
	|| { echo "控制器缺少 高级卸载 菜单"; exit 1; }

# 必须是 apk 原生：不得残留任何 opkg 字样或兼容层
if grep -q 'opkg' "$LP/files/usr/lib/lua/luci/controller/uninstall.lua"; then
	echo "控制器仍残留 opkg 引用"; exit 1
fi
[ ! -e "$LP/files/usr/sbin/opkg" ] || { echo "opkg 兼容入口未移除"; exit 1; }
[ ! -e "$LP/files/usr/libexec/opkg-apk-shim" ] || { echo "opkg-apk-shim 未移除"; exit 1; }
[ ! -e "$LP/files/usr/libexec/opkg-status-sync" ] || { echo "opkg-status-sync 未移除"; exit 1; }
[ ! -e "$PROJECT_DIR/files/etc/init.d/opkg-status-sync" ] || { echo "opkg-status-sync init 未移除"; exit 1; }

# apk 数据层与命令
CTRL="$LP/files/usr/lib/lua/luci/controller/uninstall.lua"
CTRL_SRC="$LP/files/usr/lib/lua/luci/controller/uninstall.lua"
for fn in apk_db apk_world status_text pkg_list_installed do_autoremove pkg_files pkg_revdeps; do
	grep -q "function $fn" "$CTRL" || { echo "缺少 apk 函数 $fn"; exit 1; }
done
grep -q "/lib/apk/db/installed" "$CTRL" || { echo "未使用 apk 数据库"; exit 1; }
grep -q "/etc/apk/world" "$CTRL" || { echo "未使用 apk world"; exit 1; }
grep -q "apk del --rdepends" "$CTRL" || { echo "卸载未用 apk del --rdepends"; exit 1; }
grep -q "apk add --allow-untrusted" "$CTRL" || { echo "安装未用 apk add"; exit 1; }
# 文件清单与反向依赖必须从 apk 数据库直接计算，不依赖 apk CLI 输出格式
if grep -q "apk info -L '%s'" "$CTRL"; then echo "仍在 shell 调用 apk info -L"; exit 1; fi
if grep -q "apk info -r '%s'" "$CTRL"; then echo "仍在 shell 调用 apk info -r"; exit 1; fi

# 依赖必须是 apk
grep -q '+apk' "$LP/Makefile" || { echo "Makefile 依赖缺少 +apk"; exit 1; }

# 不得再有任何占位模块：luci.model.ipkg 的 require 必须已移除
[ ! -e "$LP/files/usr/lib/lua/luci/model/ipkg.lua" ] || { echo "ipkg 占位模块未移除"; exit 1; }
if grep -q "require 'luci.model.ipkg'" "$CTRL_SRC"; then
	echo "控制器仍在 require luci.model.ipkg"; exit 1
fi

# 依赖必须含 Lua 运行时
grep -q '+luci-lua-runtime' "$LP/Makefile" || { echo "缺少 luci-lua-runtime 依赖"; exit 1; }
grep -q '+luci-lib-nixio' "$LP/Makefile" || { echo "缺少 luci-lib-nixio 依赖"; exit 1; }
python3 -c 'import json,sys; json.load(open(sys.argv[1]))' \
	"$LP/files/usr/share/rpcd/acl.d/luci-app-uninstall.json" || { echo "ACL JSON 非法"; exit 1; }

# 不应残留旧替代实现
[ ! -d "$PROJECT_DIR/local-packages/luci-app-advanced-uninstall" ] \
	|| { echo "旧的 luci-app-advanced-uninstall 未清理"; exit 1; }
grep -q 'luci-app-uninstall' "$WF" || { echo "workflow 未校验 luci-app-uninstall"; exit 1; }

echo "OK: Docker + VUM 高级卸载 自检通过"
