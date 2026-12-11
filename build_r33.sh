#!/usr/bin/env bash
# 极路由3 / HiWiFi R33 (HC5861, MT7620A, 128MB RAM / 16MB Flash) OpenWrt 自编译脚本
#
# 用法：
#   ./build_r33.sh passwall    # PassWall（推荐，小内核）
#   ./build_r33.sh passwall2   # PassWall2
#   ./build_r33.sh ssrplus     # SSR-Plus (helloworld)
#
# 说明：不提供 Clash/OpenClash。16MB Flash 塞不下 Meta 内核（单个约 8MB），
#       且本项目只做 PassWall / PassWall2 / SSR-Plus 三种。
# 注意：16MB Flash 装不下多个插件，脚本一次只编一个；需要多个请用 U 盘 extroot。
set -euo pipefail

PLUGIN="${1:-passwall}"
OW_VER="v23.05.5"          # 22.03 已 EOL，且 PassWall 仅保留 main 分支（要求 23.05+）
SRC="$HOME/r33-openwrt"
DL_CACHE="$HOME/dl-cache"  # 源码包缓存，独立于源码目录，避免缓存目录挡住 git clone
JOBS="$(nproc)"

echo ">>> 目标插件: $PLUGIN    源码: $OW_VER    并行: $JOBS"

# ---------- 1. 编译依赖 ----------
if ! command -v gcc >/dev/null; then
  sudo apt update
  sudo apt install -y build-essential ccache ecj fastjar file g++ gawk gettext git \
    java-propose-classpath libelf-dev libncurses5-dev libncursesw5-dev libssl-dev \
    python3 python3-distutils python3-setuptools python3-dev rsync subversion swig \
    time unzip wget zlib1g-dev
fi

# ---------- 2. 拉源码 ----------
# 目录存在但不是 git 仓库（例如上次中断留下的残骸）时先清掉，否则 git clone 会报
# "destination path already exists and is not an empty directory"
if [ -d "$SRC" ] && [ ! -d "$SRC/.git" ]; then
  echo ">>> $SRC 不是有效的源码树，清理后重来"
  rm -rf "$SRC"
fi
if [ ! -d "$SRC/.git" ]; then
  git clone --depth 1 -b "$OW_VER" https://github.com/openwrt/openwrt.git "$SRC"
fi
cd "$SRC"

# 源码包目录指向缓存，命中缓存时省掉重复下载
mkdir -p "$DL_CACHE"
if [ -e "$SRC/dl" ] && [ ! -L "$SRC/dl" ]; then rm -rf "$SRC/dl"; fi
ln -sfn "$DL_CACHE" "$SRC/dl"

# ---------- 3. feeds ----------
sed -i '/passwall/d;/helloworld/d' feeds.conf.default

case "$PLUGIN" in
  passwall)
    echo "src-git passwall_packages https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git;main" >> feeds.conf.default
    echo "src-git passwall          https://github.com/Openwrt-Passwall/openwrt-passwall.git;main"          >> feeds.conf.default
    ;;
  passwall2)
    echo "src-git passwall_packages https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git;main" >> feeds.conf.default
    echo "src-git passwall2         https://github.com/Openwrt-Passwall/openwrt-passwall2.git;main"         >> feeds.conf.default
    ;;
  ssrplus)
    echo "src-git helloworld https://github.com/fw876/helloworld.git;master" >> feeds.conf.default
    ;;
  *) echo "未知参数: $PLUGIN（可选 passwall / passwall2 / ssrplus）"; exit 1 ;;
esac

./scripts/feeds update -a

# 官方 packages 里有同名库，会和插件自带的冲突，先删掉
rm -rf feeds/packages/net/{xray-core,v2ray-core,v2ray-geodata,sing-box,chinadns-ng,dns2socks,\
hysteria,ipt2socks,microsocks,naiveproxy,shadowsocks-rust,shadowsocksr-libev,simple-obfs,\
tcping,v2ray-plugin,xray-plugin,geoview,shadow-tls}

# 只安装需要的 feed，避免包名冲突
./scripts/feeds install -a -p packages
./scripts/feeds install -a -p luci
./scripts/feeds install -a -p routing
case "$PLUGIN" in
  passwall)   ./scripts/feeds install -a -p passwall_packages
              ./scripts/feeds install luci-app-passwall ;;
  passwall2)  ./scripts/feeds install -a -p passwall_packages
              ./scripts/feeds install luci-app-passwall2 ;;
  ssrplus)    ./scripts/feeds install -a -p helloworld
              ./scripts/feeds install luci-app-ssr-plus ;;
esac

# 校验：LuCI 应用必须真的被装进 package/feeds/，否则 .config 里的符号会被 defconfig 悄悄丢掉
case "$PLUGIN" in
  passwall)   APP=luci-app-passwall ;;
  passwall2)  APP=luci-app-passwall2 ;;
  ssrplus)    APP=luci-app-ssr-plus ;;
esac
if ! ls -d package/feeds/*/"$APP" >/dev/null 2>&1; then
  echo "!!! $APP 没有被安装到 package/feeds/，feeds install 阶段有问题"
  ls package/feeds/ 2>/dev/null
  exit 1
fi
echo ">>> 已安装: $(ls -d package/feeds/*/"$APP")"

# ---------- 4. .config ----------
cat > .config <<EOF
CONFIG_TARGET_ramips=y
CONFIG_TARGET_ramips_mt7620=y
CONFIG_TARGET_ramips_mt7620_DEVICE_hiwifi_hc5861=y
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
CONFIG_PACKAGE_kmod-tun=y
CONFIG_PACKAGE_wpad-basic-mbedtls=y
CONFIG_PACKAGE_ppp=y
CONFIG_PACKAGE_ppp-mod-pppoe=y
CONFIG_PACKAGE_openssh-sftp-server=n
CONFIG_PACKAGE_luci-app-attendedsysupgrade=n

# --- 省空间 ---
CONFIG_CCACHE=y
CONFIG_STRIP_KERNEL_EXPORTS=y
CONFIG_USE_MKLIBS=y
CONFIG_TARGET_ROOTFS_SQUASHFS=y
CONFIG_TARGET_ROOTFS_EXT4FS=n
CONFIG_TARGET_ROOTFS_ISO=n
EOF

case "$PLUGIN" in
  passwall)
    cat >> .config <<'EOF'
CONFIG_PACKAGE_luci-app-passwall=y
CONFIG_PACKAGE_luci-i18n-passwall-zh-cn=y
# 内核按需裁剪：16MB Flash 只留 C 实现的小内核。
# 注意：shadowsocks-rust 会拉起 host 端 rustc 编译，而 23.05 的 rust 1.80.1 在
# download-ci-llvm 时预编译包已 404，必然失败，所以一律关闭 rust 系内核。
CONFIG_PACKAGE_shadowsocks-rust-sslocal=n
CONFIG_PACKAGE_shadowsocks-rust-ssserver=n
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Shadowsocks_Rust_Client=n
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Shadowsocks_Rust_Server=n
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_ShadowsocksR_Libev_Client=y
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Simple_Obfs=y
CONFIG_PACKAGE_shadowsocksr-libev-ssr-redir=y
CONFIG_PACKAGE_shadowsocksr-libev-ssr-local=y
CONFIG_PACKAGE_trojan-plus=y
CONFIG_PACKAGE_xray-core=n
CONFIG_PACKAGE_v2ray-core=n
CONFIG_PACKAGE_sing-box=n
CONFIG_PACKAGE_hysteria=n
CONFIG_PACKAGE_naiveproxy=n
CONFIG_PACKAGE_microsocks=n
CONFIG_PACKAGE_chinadns-ng=y
CONFIG_PACKAGE_dns2socks=y
CONFIG_PACKAGE_ipt2socks=y
CONFIG_PACKAGE_tcping=y
EOF
    ;;
  passwall2)
    cat >> .config <<'EOF'
CONFIG_PACKAGE_luci-app-passwall2=y
CONFIG_PACKAGE_luci-i18n-passwall2-zh-cn=y
CONFIG_PACKAGE_xray-core=y
CONFIG_PACKAGE_sing-box=n
CONFIG_PACKAGE_v2ray-core=n
CONFIG_PACKAGE_chinadns-ng=y
EOF
    ;;
  ssrplus)
    cat >> .config <<'EOF'
CONFIG_PACKAGE_luci-app-ssr-plus=y
CONFIG_PACKAGE_luci-i18n-ssr-plus-zh-cn=y
# rust 系内核在 23.05 上编不过（llvm 预编译包 404），只留 C 实现
CONFIG_PACKAGE_luci-app-ssr-plus_INCLUDE_Shadowsocks_Rust_Client=n
CONFIG_PACKAGE_luci-app-ssr-plus_INCLUDE_ShadowsocksR_Libev_Client=y
CONFIG_PACKAGE_luci-app-ssr-plus_INCLUDE_V2ray_Plugin=y
EOF
    ;;
esac

make defconfig

# 保险：rust 系包一旦被选中，host 编译阶段必定因 llvm 预编译包 404 失败
if grep -qE "^CONFIG_PACKAGE_(rust|shadowsocks-rust-sslocal|shadowsocks-rust-ssserver)=y" .config; then
  echo "!!! .config 仍选中 rust 系包，编译会失败，请检查内核选择"
  grep -E "^CONFIG_PACKAGE_(rust|shadowsocks-rust-)" .config
  exit 1
fi

# 保险：互斥包不能同时选中，否则会在最后 package/install 阶段文件冲突
for pair in "dnsmasq-full dnsmasq" "ip-full ip-tiny"; do
  set -- $pair
  if grep -q "^CONFIG_PACKAGE_$1=y" .config && grep -q "^CONFIG_PACKAGE_$2=y" .config; then
    echo "!!! $1 与 $2 同时被选中，镜像打包会失败"
    exit 1
  fi
done

# 保险：LuCI 应用必须真的进了 .config，否则 defconfig 会把它悄悄丢掉，编出一个空壳固件
if ! grep -q "^CONFIG_PACKAGE_$APP=y" .config; then
  echo "!!! .config 里没有 $APP=y，说明依赖没满足被 defconfig 丢掉了"
  grep -E "^# CONFIG_PACKAGE_$APP" .config
  exit 1
fi

# ---------- 5. 下载 & 编译 ----------
make -j"$JOBS" download
make -j1 V=s

BIN=$(ls -1t bin/targets/ramips/mt7620/*sysupgrade.bin 2>/dev/null | head -1 || true)
if [ -n "$BIN" ]; then
  SIZE=$(stat -c%s "$BIN")
  echo ">>> 固件: $BIN   大小: $((SIZE/1024/1024))MB"
  if [ "$SIZE" -gt 15000000 ]; then
    echo "!!! 警告：超过 16MB Flash 可容纳范围（约 15.0MB），刷入会失败。请裁剪内核或换 extroot 方案。"
  fi
  MAN=$(ls bin/targets/ramips/mt7620/*.manifest 2>/dev/null | head -1 || true)
  if [ -n "$MAN" ]; then
    if grep -q "^$APP " "$MAN"; then
      echo ">>> 已确认镜像内包含 $APP"
    else
      echo "!!! 镜像里没有 $APP，固件不可用"
      exit 1
    fi
  fi
fi