# buddycompile

OpenWrt **v25.12.7** / x86_64 可复现固件编译库。官方源码树 + 本库的包与固定 pin，不是 OpenWrt fork，也不带内核补丁大礼包。支持本地编译和 GitHub Actions 在线编译。

## 权威来源（改哪个仓库才生效）

本库是固件编译与 pin 汇总层。`package/` 下来自独立仓库的源码快照由每日 `Refresh pins` 自动同步，**不要直接改本库里的快照**；请改对应权威仓库，外部 PR 也一律指向权威仓库：

| 包 / 模块 | 权威仓库 | 同步方式 |
| --- | --- | --- |
| `luci-app-oxidns`、`oxidns-core` | [NetForgeCN/luci-app-oxidns](https://github.com/NetForgeCN/luci-app-oxidns) | 源码快照由 `pin-sources.py` 同步；core 二进制固定自 [svenshi/oxidns](https://github.com/svenshi/oxidns) release + SHA-256 |
| `luci-app-lucky`、`lucky` | [NetForgeCN/luci-app-lucky](https://github.com/NetForgeCN/luci-app-lucky) | 源码快照，由 `pin-sources.py` 同步 |
| `luci-app-hevsocks5` | [NetForgeCN/luci-app-hevsocks5](https://github.com/NetForgeCN/luci-app-hevsocks5) | 源码快照，由 `pin-sources.py` 同步 |
| `luci-app-airplay2` | [NetForgeCN/luci-app-airplay2](https://github.com/NetForgeCN/luci-app-airplay2) | 仅重打包 release apk（无源码快照），由 `pin-airplay2.py` 固定 URL + SHA-256 |
| `luci-app-open_nexttrace`、`open-nexttrace-core` | [haohaoget/luci-app-open_nexttrace](https://github.com/haohaoget/luci-app-open_nexttrace) | 第三方源码快照，由 `pin-sources.py` 同步 |
| `luci-app-pulse` | 本库 `package/luci-app-pulse/` | 本库自持，无上游同步 |
| `daeuniverse` | [QiuSimons/luci-app-daeuniverse](https://github.com/QiuSimons/luci-app-daeuniverse) | 仅重打包官方 release apk，由 `pin-daeuniverse.py` 固定 URL + SHA-256 |
| geodata | [NetForgeCN/v2ray-rules-dat](https://github.com/NetForgeCN/v2ray-rules-dat) | 固定 tag + SHA-256，由 `pin-geodata.py` 同步 |

固定 commit 与 URL 见 `manifest/upstream.lock` 与 `pins/*.mk`。本库只接受编译配置、pin 规则及本库自持包的改动。

## 功能模块

| 模块 | 提供的包 | 来源与构建方式 |
| --- | --- | --- |
| daeuniverse | `luci-app-daeuniverse`、`honk`、`dae`、`luci-i18n-daeuniverse-zh-cn` | 官方 25.12.7 x86_64 apk 原样重打包，payload 与上游逐字节一致 |
| airplay2 | `airplay2`、`nqptp`、`luci-app-airplay2`、`luci-i18n-airplay2-zh-cn` | `NetForgeCN/luci-app-airplay2` release 的 25.12.6 x86_64 apk 原样重打包（上游声明适用 25.12.x；目前无 25.12.7 专属资产）；自带 nqptp 1.2.9（smi11） |
| oxidns | `luci-app-oxidns`、`oxidns-core` | 官方 core；域名规则由 geodata 的 `geosite.dat` 提供，hash 固定 |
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

### 升级编译设备上的 OpenWrt 版本

`git pull` 只更新本库（pin、包、vendor），不会切换已有的 `../openwrt` 源码树；`openwrt-source.sh` 发现树 HEAD 与新 pin 的 commit 不一致会直接报错。跨版本升级时按下面流程换树（在本库目录执行）：

```sh
git pull --ff-only
cp ../openwrt/.config ./openwrt-prev.config            # 1. 备份包选择
mv ../openwrt ../openwrt-prev                          # 2. 挪走旧树，保留以便回滚
sh scripts/build.sh --stage sources ../openwrt          # 3. clone 新 tag + 校验 pin + 注入包
sh scripts/build.sh --stage config ../openwrt from ./openwrt-prev.config  # 4. 导入配置
sh scripts/build.sh --stage build ../openwrt 8          # 5. 编译
```

新树编译成功后再删 `../openwrt-prev`。第 3 步会重新拉 feeds，`prepare.sh` 按 `pins/*.mk` 把固定 URL + SHA-256 的 apk 刷新进本地 `vendor/` 缓存并灌入 `dl/`；配置导入后 `make defconfig` 会按新包集补齐依赖并逐条打印改动。CI 每次从空 tree 构建，不受本地旧树影响。

产物：`../openwrt/bin/targets/x86/64/`，其中 `openwrt-x86-64-generic-squashfs-combined-efi.img.gz` 是主镜像，另有 `kernel.bin`、`rootfs.tar.gz`、`sha256sums` 等；单个 apk 在 `<openwrt>/bin/packages/x86_64/<feed>/`。

## 校验

```sh
sh scripts/verify.sh          # 全量静态断言 + 14 个行为测试；CI 的 Static checks 跑的就是它
make test                     # 只跑行为测试
sh scripts/check-vendor.sh    # 补齐本地 vendor 缓存并校验 hash 与 pins 一致
```

## 发版

打 `v*` tag 推送即触发完整编译并发布 Release；也可在 Actions 手动跑 **Release firmware**。日更的 pin 提交和普通 push 不会发版。详情见完整文档。

**发布构建先并行、失败再单线程**：固件编译优先 `make -j$(nproc)`；若并行 pass 失败，再用 `make -j1 V=s` 重试，完整日志留在 run 里（`timeout-minutes: 360` 容纳冷缓存）。这是真实重试，不是把失败压成 warning；串行重试也失败则发版失败。本地 `04-build.sh` 仍不自动重试，失败时提示用 `1` 作为并发数重跑。

## 完整文档

👉 **[DETAILS.md](DETAILS.md)** — 路径约定与宿主依赖、包的来源与关键设计（注入 / 固定字节 / config / 可复现）、各条编译路径的细节、构建输出与 ccache、发版与权限模型、行为测试清单、config 选项说明与排错。
