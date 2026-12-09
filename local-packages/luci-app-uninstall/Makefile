# VUM 插件库 → 高级卸载（luci-app-uninstall）
#
# 来源：wukongdaily/store 的 luci-app-uninstall-v1.2.0.run（Apache-2.0），
#       解包取出 ipk 内的全部文件后固化到此，界面与截图一致。
#
# 已完整 apk 化：
#   * 数据源改为 /lib/apk/db/installed 与 /etc/apk/world（Lua 直接解析）
#   * 操作命令改为 apk add / apk del --rdepends / apk update / apk info
#   * 依赖声明为 +apk，不再需要任何 opkg 兼容层
include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-uninstall
PKG_VERSION:=1.2.0
PKG_RELEASE:=1
PKG_LICENSE:=Apache-2.0
PKG_MAINTAINER:=OpenWrt LuCI community
PKGARCH:=all

include $(INCLUDE_DIR)/package.mk

define Package/luci-app-uninstall
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=VUM 插件库 - 高级卸载
  DEPENDS:=+luci-base +rpcd +luci-compat +luci-lua-runtime +luci-lib-nixio +lua +curl +apk
endef

define Package/luci-app-uninstall/description
 VUM 插件库中的高级卸载：卡片式插件列表，可批量卸载，卸载时可选
 删除配置文件、卸载相关依赖、清空插件缓存、清理关联 Docker 容器，
 并支持从 URL / 本地安装 ipk、apk、run 包。
 原生 apk 实现，直接读写 /lib/apk/db/installed 与 /etc/apk/world。
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	$(CP) ./files/. $(PKG_BUILD_DIR)/
endef

define Build/Compile
endef

define Package/luci-app-uninstall/install
	$(INSTALL_DIR) $(1)/usr/lib/lua/luci/controller
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/usr/lib/lua/luci/controller/uninstall.lua \
		$(1)/usr/lib/lua/luci/controller/uninstall.lua
	$(INSTALL_DIR) $(1)/usr/lib/lua/luci/view/uninstall
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/usr/lib/lua/luci/view/uninstall/main.htm \
		$(1)/usr/lib/lua/luci/view/uninstall/main.htm
	$(INSTALL_DIR) $(1)/usr/share/rpcd/acl.d
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/usr/share/rpcd/acl.d/luci-app-uninstall.json \
		$(1)/usr/share/rpcd/acl.d/luci-app-uninstall.json
	$(INSTALL_DIR) $(1)/www/luci-static/resources/view/uninstall
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/www/luci-static/resources/view/uninstall/main.js \
		$(1)/www/luci-static/resources/view/uninstall/main.js
	$(INSTALL_DIR) $(1)/www/luci-static/resources/icons
	for f in vum.svg vumc.png vumcj.svg; do \
		$(INSTALL_DATA) $(PKG_BUILD_DIR)/www/luci-static/resources/icons/$$$$f \
			$(1)/www/luci-static/resources/icons/$$$$f; \
	done
endef

$(eval $(call BuildPackage,luci-app-uninstall))
