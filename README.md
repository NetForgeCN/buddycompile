# buddycompile

OpenWrt 25.12.6 / x86_64 编译库。所有组件都是 `package/` 形态，支持 GitHub Actions 在线编译和本地编译。

**路径约定**：`<kit-dir>` = 本仓库目录；`<openwrt-dir>` = OpenWrt 源码树。脚本均以参数接收路径，不含机器特定绝对地址。

## 包含的包

| 组 | 包 | 构建方式 |
|---|---|---|
| nexttrace | `luci-app-open_nexttrace`, `open-nexttrace-core` | 前端原样打包；核心用上游预编译 ELF，hash 固定 |
| daeuniverse | `luci-app-daeuniverse`, `honk`, `dae`, `luci-i18n-daeuniverse-zh-cn` | 只重打包官方 25.12.6 x86_64 apk，不装 Rust/zig/Go/BPF 工具链 |
| OpenAppFilter | `luci-app-oaf`, `appfilter`, `kmod-oaf` | 唯一需交叉编译与内核头文件的组件 |
| oxidns | `luci-app-oxidns`, `oxidns-core`, `oxidns-rules-baseline` | 官方 core + 规则归档，hash 固定 |
| lucky | `luci-app-lucky`, `lucky` | 官网静态二进制，hash 固定 |
| hevsocks5 | `luci-app-hevsocks5` | 纯 LuCI，依赖官方 feed 的 `hev-socks5-server` |
| pulse | `luci-app-pulse`, `luci-i18n-pulse-{zh-cn,ko}` | 纯 LuCI 源码快照，来自 openwrt-suite 固定 commit |
| geodata | `v2ray-geoip`, `v2ray-geosite`, `v2ray-geosite-ir`(空存根) | 替换官方 `v2ray-geodata`，数据来自 `NetForgeCN/v2ray-rules-dat` 固定 tag |

来源与固定 commit 见 `manifest/upstream.lock`。

## 关键设计

- **config 由你掌握**：本库不内置包选择。本地用 `menuconfig` 或导入自己的 config；在线用 `configs/user.config`（无此文件则跳过编译）。
- **构建期不访问 `latest`**：`pins/` 固定 tag + SHA-256。凡要从外部下载字节的包必须固定 hash（防供应链重传 + 离线可复现）；源码已入库的（pulse、hevsocks5）靠固定 commit 即可。
- **daeuniverse 二进制 vendored**：GitHub release 资产可在同 tag 下删掉重传（2026-11-27 发生过），只 pin URL+hash 挡不住。故 4 个官方 apk 存进 `vendor/daeuniverse/`，`prepare.sh` 复制进 `dl/`，hash 匹配就跳过下载——编译期完全不碰上游 release。
- **geodata 替换**：`prepare.sh` 删官方包、注入同名替换包（保留 `PROVIDES:=@v2ray-geodata`，依赖不断）、清缓存。每次 `feeds update -a` 后都要重跑。
- **oxidns 源码快照**：上游 `NetForgeCN/luci-app-oxidns` 整棵树 vendored 在 `package/oxidns/`，commit 记在 `manifest/upstream.lock`。`pin-oxidns.py` 同步上游 main HEAD（接入日更 workflow）；本库不内置源码编译逻辑，构建期不访问上游。

## 新机器首次编译：从装依赖到出固件

前置：一台 Linux 机器（建议 Ubuntu 24.04 / x86_64，≥16G 内存、≥60G 磁盘），有网络。以下命令全部在编译机的 `<kit-dir>` 执行，脚本内部自动切到 `<openwrt-dir>`，不用手动切目录。

**第 1 步 · 安装依赖（一次性）**

```sh
cd <kit-dir>
sh scripts/build.sh --stage env <openwrt-dir>
```

装 bzip2 / g++ / gawk / gcc / git / libncurses-dev / make / unzip / flex / bison / gettext / build-essential 等；已装则自动跳过。

**第 2 步 · 拉源码 + 注入第三方包（可重入）**

```sh
sh scripts/build.sh --stage sources <openwrt-dir>
```

clone OpenWrt v25.12.6 + feeds，删官方 geodata、注入全部包、把 `vendor/` 二进制灌进 `dl/`。

> 第 1+2 步可合并：`sh scripts/build.sh --all <openwrt-dir>`（跑完停在 menuconfig 前）。

**第 3 步 · 生成 / 修改 config（包选择完全由你决定）**

```sh
sh scripts/build.sh --stage config <openwrt-dir> menuconfig
```

选 `Target = x86/64`、勾选要的包，Save & Exit。也可导入现成 config：`sh scripts/build.sh --stage config <openwrt-dir> from /path/to/config`。

> daeuniverse 中文包跟随 LuCI 语言选择：`LuCI → Translations` 勾中文即自动带上，无需单独勾。

**第 4 步 · 下载 + 编译**

```sh
sh scripts/build.sh --stage build <openwrt-dir> 8
```

自动 `prepare → make download → make -j8`，失败则串行 `make -j1 V=s` 重试。

**产出**：`<openwrt-dir>/bin/targets/x86/64/` 下的 `*-combined-efi.img.gz`、`*-kernel.bin` 等镜像。

> 只重编一次（config 和源码都现成）：`sh scripts/build.sh --build <openwrt-dir> 8`。
> 想看详细日志：进 `<openwrt-dir>` 直接 `make -j8 V=s`（不要在 `<kit-dir>` 跑 `make`，那里只有包装目标，不会编译固件）。

## 日常更新（已出固件后收到上游更新）

流程：① 刷新 pin（有网机器）→ ② 编译机 `sync.sh` → ③ 可选 menuconfig → ④ 编译。只有①访问 GitHub 上游。

| 步 | 在哪 | 命令 | 成功标志 |
|---|---|---|---|
| ① | 有网机器，`<kit-dir>` | `python3 scripts/pin-daeuniverse.py`<br>`python3 scripts/pin-oxidns.py`<br>`sh scripts/check-vendor.sh`<br>`git add -A && git commit && git push` | 脚本输出 `vendored` / `synced ... files`；产生新 commit 并 push |
| ② | 编译机，`<kit-dir>` | `sh scripts/sync.sh <openwrt-dir>` | `git pull` 拉到新 commit，或 `prepare: vendored ...` 出现新文件名 |
| ③ | 编译机，`<kit-dir>` | `sh scripts/build.sh --stage config <openwrt-dir> menuconfig` | 新包已勾选；不改包选择可跳过 |
| ④ | 二选一 | a：`<openwrt-dir>` 里 `make -j$(nproc) download && make -j8 V=s`<br>b：`<kit-dir>` 里 `sh scripts/build.sh --build <openwrt-dir> 8` | `bin/targets/x86/64/` 出现新镜像 |

- **① 只跑 check-vendor 不产生改动**：`check-vendor.sh` 是只读校验；只跑它再 `git commit` 会报 `nothing to commit`。要产生改动必须先跑对应 pin 脚本：`pin-daeuniverse.py`（官方 apk）、`pin-oxidns.py`（oxidns 源码快照，同步上游 main HEAD 并更新 `manifest/upstream.lock`）。`pin-geodata.py` 刷规则数据，与这两者无关。
- **① 何时可省**：`pin.yml` 已成功 commit+push（日更理想态）则免①。它只 push 到 GitHub，**不会推到编译机**——编译机仍必须跑②。定时（北京 10:17）有调度延迟，收到更新先看日志。
- **② 只拉本库**：`sync.sh` 拉的是 `<kit-dir>`；`<openwrt-dir>` 里 `git pull` 拉的是 OpenWrt 官方源码，不碰注入的包。`Already up to date` = 本库没更新，回头查①。
- **④ 区别**：a 带 `V=s` 便于排错但须在 `<openwrt-dir>` 跑；b 一键但不透传 `V=s`。

一句话：**buddycompile 负责进货+搬运，openwrt 目录负责施工。**

## 在线编译

把 config 放到 `configs/user.config` 并 push → Actions 运行 **Build x86_64 firmware** → 产物在 artifact `buddycompile-x86_64-firmware`。`configs/user.config.example` 只是样例，不会被 CI 使用。

## 校验与排错

```sh
sh scripts/verify.sh          # 静态校验：pin 格式、无重复包 basename、lucky/pulse 目录名、dae i18n 跟随语言等
sh scripts/check-vendor.sh    # 校验 vendor 二进制 hash 与 pins 一致（只读，不产生改动）
```

- `prosody` 依赖警告、`weechat recursive dependency` 是 OpenWrt 官方 feed 自身问题，与本库无关，不影响编译。
- macOS 建议用 Linux 容器/虚拟机跑（OpenWrt 依赖大小写敏感文件系统和 GNU 工具）。
