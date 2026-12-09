#!/usr/bin/env bash
# 温度显示 / 风扇控制中心移植自检（不依赖 OpenWrt 源码）
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
LP="$PROJECT_DIR/local-packages"

# ---- fancontrol 守护进程包 ----
fc="$LP/fancontrol"
[ -f "$fc/Makefile" ] || { echo "缺少 fancontrol/Makefile"; exit 1; }
[ -f "$fc/files/fancontrol" ] || { echo "缺少 fancontrol 二进制"; exit 1; }
[ -f "$fc/files/fancontrol.init" ] || { echo "缺少 init 脚本"; exit 1; }
[ -f "$fc/files/fancontrol.config" ] || { echo "缺少默认配置"; exit 1; }
[ -x "$fc/files/99-fancontrol-paths" ] || { echo "缺少路径自适应脚本或不可执行"; exit 1; }

# 二进制必须是 aarch64
head -c 20 "$fc/files/fancontrol" | grep -q $'\x7fELF' || { echo "fancontrol 不是 ELF"; exit 1; }
if command -v file >/dev/null 2>&1; then
	file "$fc/files/fancontrol" | grep -qi 'aarch64' || { echo "fancontrol 不是 aarch64"; exit 1; }
else
	# ELF e_machine = 183 (EM_AARCH64)，小端，位于文件偏移 18
	machine=$(od -An -t u1 -j 18 -N 1 "$fc/files/fancontrol" | tr -d ' ')
	[ "$machine" = "183" ] || { echo "fancontrol 不是 aarch64"; exit 1; }
fi

grep -q 'DEPENDS:=+kmod-hwmon-pwmfan' "$fc/Makefile" || { echo "fancontrol 缺少 pwmfan 依赖"; exit 1; }
grep -q 'INSTALL_BIN) $(PKG_BUILD_DIR)/fancontrol' "$fc/Makefile" || { echo "fancontrol 未安装二进制"; exit 1; }

# 默认配置不应再写死 vendor 的 thermal 路径
grep -q 'thermal_zone0/temp' "$fc/files/fancontrol.config" || { echo "默认配置缺少热区路径"; exit 1; }
grep -q "fan_rpm_file ''" "$fc/files/fancontrol.config" || { echo "默认配置应留空转速反馈（M87K 无 tach）"; exit 1; }

# ---- LuCI 界面包 ----
ui="$LP/luci-app-fancontrol"
[ -f "$ui/files/fancontrol.lua" ] || { echo "缺少 Lua 控制器"; exit 1; }
[ -f "$ui/files/view/main.htm" ] || { echo "缺少 main.htm"; exit 1; }
[ -f "$ui/files/fancontrol.css" ] || { echo "缺少 fancontrol.css"; exit 1; }
grep -q 'luci-app-fancontrol' "$ui/Makefile" || { echo "界面包 Makefile 异常"; exit 1; }
grep -q '+luci-compat' "$ui/Makefile" || { echo "界面包缺少 luci-compat 依赖"; exit 1; }
grep -q '+luci-lua-runtime' "$ui/Makefile" || { echo "界面包缺少 luci-lua-runtime 依赖（model.uci/template/sys）"; exit 1; }
grep -q 'luci-compat' "$PROJECT_DIR/profiles/m87k/packages.txt" || { echo "packages.txt 缺少 luci-compat"; exit 1; }

# ---- 温度包 ----
tp="$LP/luci-app-m87k-temp"
[ -x "$tp/files/tempinfo" ] || { echo "缺少 tempinfo 或不可执行"; exit 1; }
sh -n "$tp/files/tempinfo" || { echo "tempinfo 语法错误"; exit 1; }
[ -f "$tp/files/m87k.uc" ] || { echo "缺少 rpcd ucode 对象"; exit 1; }
[ -f "$tp/files/acl.json" ] || { echo "缺少 ACL"; exit 1; }
[ -f "$tp/files/11_temperature.js" ] || { echo "缺少状态页 include"; exit 1; }
grep -q "object: 'm87k'" "$tp/files/11_temperature.js" && grep -q "title: '温度'" "$tp/files/11_temperature.js" || { echo "状态页未使用 m87k 对象"; exit 1; }
grep -q 'tempinfo' "$tp/files/m87k.uc" || { echo "ucode 对象缺少 tempinfo"; exit 1; }
python3 -c 'import json,sys;json.load(open(sys.argv[1]))' "$tp/files/acl.json" || { echo "ACL JSON 非法"; exit 1; }

# ---- 板级 DTS：风扇改由用户态控制 ----
dts="$PROJECT_DIR/board/m87k/kernel/base/dts/mt7987a-widora-mangopi-m87k.dts"
grep -q '&fan {' "$dts" || { echo "DTS 缺少 fan 节点"; exit 1; }
grep -q '/delete-node/ cpu-active-high' "$dts" || { echo "DTS 未释放风扇 cooling 映射"; exit 1; }

# ---- 包清单 ----
for p in fancontrol luci-app-fancontrol luci-app-m87k-temp kmod-hwmon-pwmfan luci-lua-runtime; do
	grep -qx "$p" "$PROJECT_DIR/profiles/m87k/packages.txt" || { echo "packages.txt 缺少 $p"; exit 1; }
done

echo "OK: 温度/风扇移植自检通过"
