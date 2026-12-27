#!/bin/bash
#========================================================================================================================
# https://github.com/ophub/amlogic-s9xxx-openwrt
# Description: Automatically Build OpenWrt
# Function: Diy script (After Update feeds, Modify the default IP, hostname, theme, add/remove software packages, etc.)
# Source code repository: https://github.com/coolsnowwolf/lede / Branch: master
#========================================================================================================================

# ------------------------------- Main source started -------------------------------
#
# Set default IP address
default_ip="192.168.1.1"
ip_regex="^((25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\.){3}(25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)$"
# Modify default IP if an argument is provided and it matches the IP format
[[ -n "${1}" && "${1}" != "${default_ip}" && "${1}" =~ ${ip_regex} ]] && {
    echo "Modify default IP address to: ${1}"
    sed -i "/lan) ipad=\${ipaddr:-/s/\${ipaddr:-\"[^\"]*\"}/\${ipaddr:-\"${1}\"}/" package/base-files/*/bin/config_generate
}

# Modify default theme（FROM uci-theme-bootstrap CHANGE TO luci-theme-material）
# sed -i 's/luci-theme-bootstrap/luci-theme-material/g' ./feeds/luci/collections/luci/Makefile

# Add autocore support for armsr-armv8
sed -i 's/TARGET_rockchip/TARGET_rockchip\|\|TARGET_armsr/g' package/lean/autocore/Makefile

# Set etc/openwrt_release
sed -i "s|DISTRIB_REVISION='.*'|DISTRIB_REVISION='R$(date +%Y.%m.%d)'|g" package/lean/default-settings/files/zzz-default-settings
echo "DISTRIB_SOURCEREPO='github.com/coolsnowwolf/lede'" >>package/base-files/files/etc/openwrt_release
echo "DISTRIB_SOURCECODE='lede'" >>package/base-files/files/etc/openwrt_release
echo "DISTRIB_SOURCEBRANCH='master'" >>package/base-files/files/etc/openwrt_release

# Set ccache
# Remove existing ccache settings
sed -i '/CONFIG_DEVEL/d' .config
sed -i '/CONFIG_CCACHE/d' .config
# Apply new ccache configuration
if [[ "${2}" == "true" ]]; then
    echo "CONFIG_DEVEL=y" >>.config
    echo "CONFIG_CCACHE=y" >>.config
    echo 'CONFIG_CCACHE_DIR="$(TOPDIR)/.ccache"' >>.config
else
    echo '# CONFIG_DEVEL is not set' >>.config
    echo "# CONFIG_CCACHE is not set" >>.config
    echo 'CONFIG_CCACHE_DIR=""' >>.config
fi
#
# ------------------------------- Main source ends -------------------------------

# ------------------------------- Other started -------------------------------
#
# Add luci-app-amlogic
rm -rf package/luci-app-amlogic
git clone -b main https://github.com/ophub/luci-app-amlogic.git package/luci-app-amlogic
#
# Apply patch
# git apply ../config/patches/{0001*,0002*}.patch --directory=feeds/luci
#
# ------------------------------- Other ends -------------------------------

# ------------------------------- Docker support started -------------------------------
# Docker engine + CLI + compose + LuCI. Remove 'not set' lines first so
# defconfig does not drop the packages, then enable explicitly with deps.
# Classic Lua dockerman (independent Docker menu), replace JS version in luci feed
rm -rf feeds/luci/applications/luci-app-dockerman package/luci-app-dockerman /tmp/lisaac-dockerman
git clone --depth 1 https://github.com/lisaac/luci-app-dockerman.git /tmp/lisaac-dockerman
cp -rf /tmp/lisaac-dockerman/applications/luci-app-dockerman package/luci-app-dockerman
rm -rf package/luci-lib-docker /tmp/lisaac-lib-docker
git clone --depth 1 https://github.com/lisaac/luci-lib-docker.git /tmp/lisaac-lib-docker
cp -rf /tmp/lisaac-lib-docker/collections/luci-lib-docker package/luci-lib-docker
for pkg in dockerd docker containerd runc tini docker-compose luci-app-dockerman luci-lib-docker cgroupfs-mount kmod-br-netfilter kmod-veth; do
  sed -i "/^# CONFIG_PACKAGE_${pkg} is not set$/d" .config
  sed -i "/^CONFIG_PACKAGE_${pkg}=/d" .config
  echo "CONFIG_PACKAGE_${pkg}=y" >> .config
done
for kcfg in CGROUP_DEVICE CGROUP_FREEZER OVERLAY_FS BRIDGE BR_NETFILTER VETH; do
  sed -i "/^# CONFIG_KERNEL_${kcfg} is not set$/d" .config
  echo "CONFIG_KERNEL_${kcfg}=y" >> .config
done
#
# ------------------------------- Docker support ends -------------------------------
enable_pkg() { sed -i "/^# CONFIG_PACKAGE_$1 is not set$/d" .config; sed -i "/^CONFIG_PACKAGE_$1=/d" .config; echo "CONFIG_PACKAGE_$1=y" >> .config; }
NGINX_TPL="feeds/packages/net/nginx-util/files/uci.conf.template"
grep -q "large_client_header_buffers" "$NGINX_TPL"
sed -i 's/large_client_header_buffers 2 1k;/client_header_buffer_size 32k;\n\tlarge_client_header_buffers 4 32k;/' "$NGINX_TPL"
grep -q "large_client_header_buffers 4 32k;" "$NGINX_TPL"
DOCKERD_CFG="feeds/packages/utils/dockerd/files/etc/config/dockerd"
grep -q "option data_root" "$DOCKERD_CFG"
sed -i "s|option data_root '.*'|option data_root '/opt/docker/'|" "$DOCKERD_CFG"
grep -q "option data_root '/opt/docker/'" "$DOCKERD_CFG"
rm -rf /tmp/istore package/luci-app-store package/luci-lib-taskd package/taskd package/luci-lib-xterm
git clone --depth 1 https://github.com/linkease/istore.git /tmp/istore
cp -rf /tmp/istore/luci/luci-app-store package/luci-app-store
cp -rf /tmp/istore/luci/luci-lib-taskd package/luci-lib-taskd
cp -rf /tmp/istore/luci/taskd package/taskd
cp -rf /tmp/istore/luci/luci-lib-xterm package/luci-lib-xterm
rm -rf /tmp/nas-packages /tmp/nas-packages-luci package/quickstart package/luci-app-quickstart package/unishare package/webdav2 package/luci-app-unishare
git clone --depth 1 --filter=blob:none --sparse https://github.com/linkease/nas-packages.git /tmp/nas-packages
git -C /tmp/nas-packages sparse-checkout set network/services/quickstart network/services/unishare network/services/webdav2
cp -rf /tmp/nas-packages/network/services/quickstart package/quickstart
cp -rf /tmp/nas-packages/network/services/unishare package/unishare
cp -rf /tmp/nas-packages/network/services/webdav2 package/webdav2
sed -i '/quickstart.hotplug/d' package/quickstart/Makefile
git clone --depth 1 --filter=blob:none --sparse https://github.com/linkease/nas-packages-luci.git /tmp/nas-packages-luci
git -C /tmp/nas-packages-luci sparse-checkout set luci/luci-app-quickstart luci/luci-app-unishare
cp -rf /tmp/nas-packages-luci/luci/luci-app-quickstart package/luci-app-quickstart
cp -rf /tmp/nas-packages-luci/luci/luci-app-unishare package/luci-app-unishare
rm -rf /tmp/OpenClash package/luci-app-openclash
git clone --depth 1 https://github.com/vernesong/OpenClash.git /tmp/OpenClash
cp -rf /tmp/OpenClash/luci-app-openclash package/luci-app-openclash
for pkg in luci-app-store luci-lib-taskd taskd luci-lib-xterm quickstart luci-app-quickstart luci-app-openclash luci-compat; do enable_pkg "$pkg"; done
rm -rf /tmp/luci-theme-kucat package/luci-theme-kucat
git clone --depth 1 -b master https://github.com/sirpdboy/luci-theme-kucat.git /tmp/luci-theme-kucat
cp -rf /tmp/luci-theme-kucat package/luci-theme-kucat
rm -rf package/luci-theme-kucat/.git
rm -rf /tmp/luci-app-kucat-config package/luci-app-kucat-config
git clone --depth 1 -b master https://github.com/sirpdboy/luci-app-kucat-config.git /tmp/luci-app-kucat-config
cp -rf /tmp/luci-app-kucat-config package/luci-app-kucat-config
rm -rf package/luci-app-kucat-config/.git
if [ -d package/luci-app-store/src/po/zh-cn ] && [ ! -d package/luci-app-store/src/po/zh_Hans ]; then cp -rf package/luci-app-store/src/po/zh-cn package/luci-app-store/src/po/zh_Hans; fi
if [ -d package/luci-app-store/src/po/zh-tw ] && [ ! -d package/luci-app-store/src/po/zh_Hant ]; then cp -rf package/luci-app-store/src/po/zh-tw package/luci-app-store/src/po/zh_Hant; fi
grep -q "LUCI_LANGUAGES" package/luci-app-store/src/Makefile
sed -i '/^# CONFIG_LUCI_LANG_zh_Hans is not set$/d' .config
grep -q '^CONFIG_LUCI_LANG_zh_Hans=y' .config || echo 'CONFIG_LUCI_LANG_zh_Hans=y' >> .config
for f in package/luci-app-quickstart/htdocs/luci-static/quickstart/style.css; do if [ -f "$f" ]; then echo '.natural-home .layout-widget header,.natural-home .layout-widget h2{position:static!important;transform:none!important}' >> "$f"; fi; done
# iStore zh-cn lmo + LuCI default lang zh-cn
[ -d package/luci-app-store/src/po/zh_Hans ] || cp -rf package/luci-app-store/src/po/zh-cn package/luci-app-store/src/po/zh_Hans
grep -q 'iStore.zh-cn.lmo' package/luci-app-store/src/Makefile || sed -i 's#\(\.lmo;))\)$#\1\n\t[ -f "$(DESTDIR)$(LUCI_LIBRARYDIR)/i18n/iStore.zh_Hans.lmo" ] \&\& cp -f "$(DESTDIR)$(LUCI_LIBRARYDIR)/i18n/iStore.zh_Hans.lmo" "$(DESTDIR)$(LUCI_LIBRARYDIR)/i18n/iStore.zh-cn.lmo" || true#' package/luci-app-store/src/Makefile
mkdir -p package/base-files/files/etc/uci-defaults
printf '%s\n' "uci -q set luci.main.lang='zh-cn'" 'uci -q commit luci' 'exit 0' > package/base-files/files/etc/uci-defaults/99-luci-lang-zh-cn
[ -f feeds/luci/modules/luci-base/root/etc/config/luci ] && sed -i "s/option lang .*/option lang 'zh-cn'/" feeds/luci/modules/luci-base/root/etc/config/luci || true
# UniShare unified file sharing (samba4-server via unishare DEPENDS)
for pkg in luci-app-unishare unishare webdav2; do enable_pkg "$pkg"; done
for pkg in luci-theme-kucat luci-app-kucat-config luci-i18n-kucat-config-zh-cn luci-i18n-store-zh-cn; do enable_pkg "$pkg"; done
# iStore frontend: controller reads istore_vue_lang from iStore.<lang>.lmo, then loads /luci-static/istore/i18n/<lang>.json
for _po in package/luci-app-store/src/po/zh-cn/iStore.po package/luci-app-store/src/po/zh_Hans/iStore.po; do [ -f "$_po" ] && { grep -q 'msgid "istore_vue_lang"' "$_po" || printf '\nmsgid "istore_vue_lang"\nmsgstr "zh-cn"\n' >> "$_po"; }; done
grep -q 'zh-cn.lmo.*zh_Hans.lmo' package/luci-app-store/src/Makefile || sed -i 's#\(\.lmo;))\)$#\1\n\t[ -f "$(DESTDIR)$(LUCI_LIBRARYDIR)/i18n/iStore.zh-cn.lmo" ] \&\& cp -f "$(DESTDIR)$(LUCI_LIBRARYDIR)/i18n/iStore.zh-cn.lmo" "$(DESTDIR)$(LUCI_LIBRARYDIR)/i18n/iStore.zh_Hans.lmo" || true#' package/luci-app-store/src/Makefile
# kmod-lib-xor on kernel 6.18.69 (arm64): crypto/xor.ko depends on
# arch/arm64/lib/xor-neon-arm64.ko (arch/arm64/lib/Makefile:
# obj-$(CONFIG_XOR_BLOCKS) += xor-neon-arm64.o), but lede lib.mk still
# probes/includes xor-neon.ko, leaving the dependency module out of the
# package. Point FILES/AUTOLOAD at the renamed module; both modules stay
# in kmod-lib-xor, so no extra DEPENDS is needed.
LIB_XOR_MK="package/kernel/linux/modules/lib.mk"
if grep -Fq 'arch/$(LINUX_KARCH)/lib/xor-neon*.ko' "$LIB_XOR_MK"; then
  echo "kmod-lib-xor: upstream wildcard xor-neon*.ko already covers xor-neon-arm64.ko, no patch needed"
elif grep -q 'xor-neon\.ko' "$LIB_XOR_MK"; then
  sed -i 's#xor-neon\.ko#xor-neon-arm64.ko#g; s#AutoProbe,xor-neon xor#AutoProbe,xor-neon-arm64 xor#' "$LIB_XOR_MK"
  grep -Fq 'arch/$(LINUX_KARCH)/lib/xor-neon-arm64.ko' "$LIB_XOR_MK" || { echo "ERROR: xor-neon-arm64 FILES patch failed" >&2; exit 1; }
  grep -Fq 'AutoProbe,xor-neon-arm64 xor' "$LIB_XOR_MK" || { echo "ERROR: xor-neon-arm64 AUTOLOAD patch failed" >&2; exit 1; }
else
  echo "ERROR: kmod-lib-xor xor-neon pattern not found in $LIB_XOR_MK, upstream changed again" >&2
  exit 1
fi
