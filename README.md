# buddycompile

OpenWrt **v25.12.6** / x86_64 可复现固件编译库。官方源码树 + 本库的包与固定 pin，不是 OpenWrt fork，也不带内核补丁大礼包。支持本地编译和 GitHub Actions 在线编译。

## 功能模块

| 模块 | 提供的包 | 来源与构建方式 |
| --- | --- | --- |
| daeuniverse | `luci-app-daeuniverse`、`honk`、`dae`、`luci-i18n-daeuniverse-zh-cn` | 官方 25.12.6 x86_64 apk 原样重打包，payload 与上游逐字节一致 |
| oxidns | `luci-app-oxidns`、`oxidns-core`、`oxidns-rules-baseline` | 官方 core + 规则归档，hash 固定 |
| geodata | `v2ray-geoip`、`v2ray-geosite`、`v2ray-geosite-ir` | `NetForgeCN/v2ray-rules-dat` 固定 tag + SHA-256 |
| lucky | `luci-app-lucky`、`lucky` | 官网静态二进制，hash 固定 |
| hevsocks5 | `luci-app-hevsocks5` | 纯 LuCI，依赖官方 feed 的 `hev-socks5-server` |
| pulse | `luci-app-pulse`（含 zh_Hans / ko） | 本库自持的 LuCI 源码快照 |
| nexttrace | `luci-app-open_nexttrace`、`open-nexttrace-core` | 前端原样，核心为上游预编译 ELF |

来源与固定 commit 见 `manifest/upstream.lock`。构建阶段只从 `dl/` 或入仓快照取字节，**不查 `latest`**；刷新阶段（每日 Actions）才访问上游 API。

## 编译

前置：Ubuntu 24.04 / 26.04 x86_64、≥16G 内存、≥60G 磁盘、有网络。以下命令全部在**本库目录**执行；OpenWrt 源码树是库外的兄弟目录 `../openwrt`（第 2 步会自己 clone）。

```sh
git clone https://github.com/NetForgeCN/buddycompile.git && cd buddycompile
sh scripts/build.sh --stage env                            # 1. 装依赖（只装 10 个包）
sh scripts/build.sh --stage sources ../openwrt             # 2. clone 官方源码 + feeds，注入全部包
sh scripts/build.sh --stage config  ../openwrt menuconfig  # 3. 选 Target=x86/64 与包，Save & Exit
sh scripts/build.sh --stage build   ../openwrt 8 && cd ../openwrt/bin/targets/x86/64
                                                           # 4. 内核片段 → 下载 → make -j8 → 进固件目录
```

日常一键：拉本库更新 → 重新注入 → `make defconfig` → 下载 → 编译，一步完成：

```sh
sh scripts/build.sh --update ../openwrt 8
```

在线编译：把配置放到 `configs/user.config` 并 push，Actions 跑 **Build x86_64 firmware**，产物在 artifact `buddycompile-x86_64-firmware`（保留 30 天）。`configs/user.config.example` 不会被 CI 使用。

产物：`../openwrt/bin/targets/x86/64/`，其中 `openwrt-x86-64-generic-squashfs-combined-efi.img.gz` 是主镜像，另有 `kernel.bin`、`rootfs.tar.gz`、`sha256sums` 等；单个 apk 在 `<openwrt>/bin/packages/x86_64/<feed>/`。

## 校验

```sh
sh scripts/verify.sh          # 全量校验（86 项，含 13 个行为测试）；CI 的 Static checks 跑的就是它
make test                     # 只跑行为测试
sh scripts/check-vendor.sh    # 校验 vendor 二进制 hash 与 pins 一致（只读）
```

## 发版

打 `v*` tag 推送即触发完整编译并发布 Release；也可在 Actions 手动跑 **Release firmware**。日更的 pin 提交和普通 push 不会发版。详情见完整文档。

## 完整文档

👉 **[DETAILS.md](DETAILS.md)** — 路径约定与宿主依赖、包的来源与关键设计（注入 / 固定字节 / config / 可复现）、各条编译路径的细节、构建输出与 ccache、发版与权限模型、13 个行为测试清单、config 陷阱与排错。
