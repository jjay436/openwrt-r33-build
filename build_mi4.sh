#!/usr/bin/env bash
# 小米路由器4（Mi Router 4，ramips/mt7621，128MB RAM / 128MB NAND）OpenWrt 自编译脚本
#
# 方案来源：PassWall-singbox_编译清单.md
#   PassWall（一代）+ sing-box 单内核 + nftables 透明代理 + dnsmasq-full
#   不装 OpenClash / PassWall2 / SSR-Plus，不装 frpc/npc/zerodtier/ddnsto/socat 等杂物
#
# 用法：./build_mi4.sh
# 说明：sing-box 的 ipk 就有 19.3MB，只有 128MB NAND 的机器才放得下（16MB Flash 的 R33 放不下，
#       那种设备请用 build_r33.sh）。
set -euo pipefail

OW_VER="openwrt-24.10"      # 23.05 自带 go 1.21，编不动新版 sing-box，换 24.10（go 1.23）
SRC="$HOME/mi4-openwrt"
DL_CACHE="$HOME/dl-cache"
JOBS="$(nproc)"
APP="luci-app-passwall"
# passwall-packages 里的 sing-box 已经跟到 1.14.x，go.mod 要求 go >= 1.26，
# 而 24.10 的 go 只有 1.23.x。这里把 sing-box 钉在 1.12.8（go.mod 要求 1.23.1）。
SB_VER="1.12.8"

echo ">>> 目标: 小米路由器4 / mt7621    源码: $OW_VER    并行: $JOBS"

# ---------- 1. 编译依赖 ----------
if ! command -v gcc >/dev/null; then
  sudo apt update
  sudo apt install -y build-essential ccache ecj fastjar file g++ gawk gettext git \
    java-propose-classpath libelf-dev libncurses5-dev libncursesw5-dev libssl-dev \
    python3 python3-distutils python3-setuptools python3-dev rsync subversion swig \
    time unzip wget zlib1g-dev
fi

# ---------- 2. 拉源码 ----------
if [ -d "$SRC" ] && [ ! -d "$SRC/.git" ]; then
  echo ">>> $SRC 不是有效的源码树，清理后重来"
  rm -rf "$SRC"
fi
# 源码版本换了（比如从 v23.05.5 换到 openwrt-24.10）必须重拉，否则 .config 与源码不匹配
if [ -d "$SRC/.git" ]; then
  CUR="$(git -C "$SRC" rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)"
  if [ "$CUR" != "$OW_VER" ] && [ "$CUR" != "HEAD" ]; then
    echo ">>> $SRC 当前在 $CUR，需要 $OW_VER，清理后重拉"
    rm -rf "$SRC"
  fi
fi
if [ ! -d "$SRC/.git" ]; then
  git clone --depth 1 -b "$OW_VER" https://github.com/openwrt/openwrt.git "$SRC"
fi
cd "$SRC"

mkdir -p "$DL_CACHE"
if [ -e "$SRC/dl" ] && [ ! -L "$SRC/dl" ]; then rm -rf "$SRC/dl"; fi
ln -sfn "$DL_CACHE" "$SRC/dl"

# ---------- 3. feeds ----------
sed -i '/passwall/d;/helloworld/d' feeds.conf.default
echo "src-git passwall_packages https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git;main" >> feeds.conf.default
echo "src-git passwall          https://github.com/Openwrt-Passwall/openwrt-passwall.git;main"          >> feeds.conf.default

./scripts/feeds update -a

# 官方 packages 里的同名库会和 passwall 自带的冲突，先删掉
rm -rf feeds/packages/net/{xray-core,v2ray-core,v2ray-geodata,sing-box,chinadns-ng,dns2socks,\
hysteria,ipt2socks,microsocks,naiveproxy,shadowsocks-rust,shadowsocksr-libev,simple-obfs,\
tcping,v2ray-plugin,xray-plugin,geoview,shadow-tls}

./scripts/feeds install -a -p packages
./scripts/feeds install -a -p luci
./scripts/feeds install -a -p routing
./scripts/feeds install -a -p passwall_packages
./scripts/feeds install luci-app-passwall

# 把 sing-box 钉到能和当前 go 工具链编过的版本（不钉会因 go.mod 要求 1.26 直接失败）
SB_MK=""
for f in feeds/passwall_packages/sing-box/Makefile package/feeds/*/sing-box/Makefile; do
  [ -f "$f" ] && SB_MK="$f"
done
if [ -z "$SB_MK" ]; then
  echo "!!! 找不到 sing-box 的 Makefile，passwall_packages feed 有问题"
  exit 1
fi
SUP_VER="$(sed -n 's/^PKG_VERSION:=//p' "$SB_MK" | head -1)"
if [ "$SUP_VER" != "$SB_VER" ]; then
  echo ">>> sing-box 上游版本 $SUP_VER，改为 $SB_VER"
  sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=$SB_VER/" "$SB_MK"
  sed -i "s/^PKG_HASH:=.*/PKG_HASH:=skip/" "$SB_MK"
fi
grep -q "^PKG_VERSION:=$SB_VER" "$SB_MK" || { echo "!!! sing-box 版本改写失败"; exit 1; }
echo ">>> sing-box 版本: $(sed -n 's/^PKG_VERSION:=//p' "$SB_MK" | head -1)  ($SB_MK)"
echo ">>> go 工具链: $(sed -n 's/^GO_VERSION_MAJOR_MINOR:=//p' feeds/packages/lang/golang/golang/Makefile | head -1).$(sed -n 's/^GO_VERSION_PATCH:=//p' feeds/packages/lang/golang/golang/Makefile | head -1)"

if ! ls -d package/feeds/*/"$APP" >/dev/null 2>&1; then
  echo "!!! $APP 没有被安装到 package/feeds/，feeds install 阶段有问题"
  ls package/feeds/ 2>/dev/null
  exit 1
fi
echo ">>> 已安装: $(ls -d package/feeds/*/"$APP")"

# ---------- 4. .config ----------
cat > .config <<EOF
CONFIG_TARGET_ramips=y
CONFIG_TARGET_ramips_mt7621=y
CONFIG_TARGET_ramips_mt7621_DEVICE_xiaomi_mi-router-4=y
CONFIG_TARGET_MULTI_PROFILE=n

# --- 基础系统 ---
CONFIG_PACKAGE_luci=y
CONFIG_PACKAGE_luci-compat=y
CONFIG_PACKAGE_luci-theme-bootstrap=y
CONFIG_PACKAGE_luci-i18n-base-zh-cn=y
CONFIG_PACKAGE_luci-mod-admin-full=y
CONFIG_PACKAGE_dnsmasq-full=y
CONFIG_PACKAGE_dnsmasq=n
CONFIG_PACKAGE_curl=y
CONFIG_PACKAGE_ca-bundle=y
CONFIG_PACKAGE_ip-full=y
CONFIG_PACKAGE_ip-tiny=n
CONFIG_PACKAGE_wpad-basic-mbedtls=y
CONFIG_PACKAGE_openssh-sftp-server=y
CONFIG_PACKAGE_luci-app-attendedsysupgrade=n

# --- nftables 透明代理后端（23.05 默认 firewall4/nftables）---
CONFIG_PACKAGE_kmod-nft-core=y
CONFIG_PACKAGE_kmod-nft-nat=y
CONFIG_PACKAGE_kmod-nft-tproxy=y
CONFIG_PACKAGE_kmod-tun=y
CONFIG_PACKAGE_nftables=y

# --- PassWall + sing-box 单内核 ---
CONFIG_PACKAGE_luci-app-passwall=y
CONFIG_PACKAGE_luci-i18n-passwall-zh-cn=y
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_SingBox=y
CONFIG_PACKAGE_sing-box=y
# 只留一个内核：其余全部关掉，省镜像也省内存
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Xray=n
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_V2ray_Plugin=n
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Hysteria=n
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_NaiveProxy=n
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Trojan_Plus=n
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_ShadowsocksR_Libev_Client=n
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Shadowsocks_Rust_Client=n
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Simple_Obfs=n
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Geoview=n
CONFIG_PACKAGE_xray-core=n
CONFIG_PACKAGE_v2ray-core=n
CONFIG_PACKAGE_hysteria=n
CONFIG_PACKAGE_naiveproxy=n
CONFIG_PACKAGE_trojan-plus=n
CONFIG_PACKAGE_shadowsocks-rust-sslocal=n
CONFIG_PACKAGE_shadowsocks-rust-ssserver=n
CONFIG_PACKAGE_shadowsocksr-libev-ssr-redir=n
CONFIG_PACKAGE_shadowsocksr-libev-ssr-local=n
# PassWall 基础组件（sing-box 走哪个后端都要用）
CONFIG_PACKAGE_chinadns-ng=y
CONFIG_PACKAGE_dns2socks=y
CONFIG_PACKAGE_ipt2socks=y
CONFIG_PACKAGE_tcping=y
CONFIG_PACKAGE_microsocks=y

# --- 编译优化 ---
CONFIG_CCACHE=y
CONFIG_STRIP_KERNEL_EXPORTS=y
CONFIG_USE_MKLIBS=y
CONFIG_TARGET_ROOTFS_SQUASHFS=y
CONFIG_TARGET_ROOTFS_EXT4FS=n
CONFIG_TARGET_ROOTFS_ISO=n
EOF

make defconfig

# 保险：rust 系包一旦被选中，host 编译阶段必定因 llvm 预编译包 404 失败
if grep -qE "^CONFIG_PACKAGE_(rust|shadowsocks-rust-sslocal|shadowsocks-rust-ssserver)=y" .config; then
  echo "!!! .config 仍选中 rust 系包，编译会失败"
  grep -E "^CONFIG_PACKAGE_(rust|shadowsocks-rust-)" .config
  exit 1
fi

# 保险：互斥包不能同时选中
for pair in "dnsmasq-full dnsmasq" "ip-full ip-tiny"; do
  set -- $pair
  if grep -q "^CONFIG_PACKAGE_$1=y" .config && grep -q "^CONFIG_PACKAGE_$2=y" .config; then
    echo "!!! $1 与 $2 同时被选中，镜像打包会失败"
    exit 1
  fi
done

# 保险：核心包必须真的进了 .config，否则 defconfig 会悄悄丢掉，编出一个空壳固件
for want in "$APP" "sing-box"; do
  if ! grep -q "^CONFIG_PACKAGE_$want=y" .config; then
    echo "!!! .config 里没有 CONFIG_PACKAGE_$want=y"
    grep -E "^# CONFIG_PACKAGE_$want" .config || true
    exit 1
  fi
done

# ---------- 5. 下载 & 编译 ----------
make -j"$JOBS" download
make -j1 V=s

BIN=$(ls -1t bin/targets/ramips/mt7621/*xiaomi_mi-router-4*sysupgrade*.bin 2>/dev/null | head -1 || true)
if [ -n "$BIN" ]; then
  SIZE=$(stat -c%s "$BIN")
  echo ">>> 固件: $BIN   大小: $((SIZE/1024/1024))MB"
  if [ "$SIZE" -gt 121000000 ]; then
    echo "!!! 警告：超过 NAND 镜像上限（124416k），刷入会失败。"
  fi
  MAN=$(ls bin/targets/ramips/mt7621/*.manifest 2>/dev/null | head -1 || true)
  if [ -n "$MAN" ]; then
    for want in "$APP" "sing-box"; do
      if grep -q "^$want " "$MAN"; then
        echo ">>> 已确认镜像内包含 $want"
      else
        echo "!!! 镜像里没有 $want，固件不可用"
        exit 1
      fi
    done
  fi
fi