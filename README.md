# openwrt-r33-build

为 **极路由3 / HiWiFi R33（HC5861，MT7620A，128MB RAM / 16MB Flash）** 编译带代理插件的 OpenWrt 固件。

## 重要前提

R33 只有 16MB Flash，**装不下 Clash + PassWall + SSR-Plus 三件套**。固件本体占 6～7MB，OpenClash 的 Meta 内核单个就约 8MB。
本仓库的脚本一次只编一个插件；要同时用多个，先做 U 盘 / TF 卡 extroot。

## 支持的插件

| 参数 | 插件 | 说明 |
|---|---|---|
| `passwall` | PassWall | 默认只带 ssr-libev / trojan-plus 等 C 实现小内核 |
| `passwall2` | PassWall2 | 带 xray-core |
| `ssrplus` | SSR-Plus | 来自 fw876/helloworld |
| `openclash` | OpenClash | 内核需另外下载，建议放 TF 卡 |

## 用法

```bash
git clone https://github.com/jjay436/openwrt-r33-build.git
cd openwrt-r33-build
chmod +x build_r33.sh
./build_r33.sh passwall
```

需要 Ubuntu 22.04 / WSL2，磁盘 ≥ 25GB，内存 ≥ 8GB。首次编译约 1～2 小时（视 CPU）。

产物在 `~/r33-openwrt/bin/targets/ramips/mt7620/*sysupgrade.bin`，脚本结束会打印体积，超过 15MB 会告警。

## 云端编译

把 `.github/workflows/build.yml` 推到自己的仓库，在 Actions 页面手动触发，选择插件，编完从 Artifacts 下载，不用本地装环境。

## 版本说明

- 源码：`openwrt/openwrt` `v23.05.5`（22.03 已 EOL，且 PassWall 仅保留 main 分支，要求 23.05+）
- 设备：`ramips/mt7620`，profile `hiwifi_hc5861`
- PassWall：`Openwrt-Passwall/openwrt-passwall`（原 xiaorouji 仓库已迁移）
- SSR-Plus：`fw876/helloworld` master
- OpenClash：`vernesong/OpenClash` master

## 刷机注意

- 备份 `/etc/config`，尤其 `network`、`wireless`。
- 22.03 → 23.05 跨大版本，不建议“保留配置”升级。
- 刷完先看 `df -h`，overlay 剩余空间小于 1MB 时不要装任何插件。

## 已踩的坑

**rust 系内核（shadowsocks-rust）在 23.05 上编不过。** `shadowsocks-rust` 会拉起 host 端 rustc 编译，而 rust 1.80.1 的 bootstrap 会去 `ci-artifacts.rust-lang.org` 下载预编译 LLVM，那个包已被官方删除，报：

```
curl: (22) The requested URL returned error: 404
ERROR: failed to download llvm from ci
```

所以脚本里把所有 rust 系内核（`shadowsocks-rust-sslocal`、`INCLUDE_Shadowsocks_Rust_Client` 等）都设为 `n`，只保留 ssr-libev、trojan-plus 这类 C/C++ 实现。`make defconfig` 后脚本还会校验一次，防止被其他包间接勾上。