# buddycompile

OpenWrt 25.12.6 / x86_64 编译库。所有组件都是 `package/` 形态，支持 GitHub Actions 在线编译和本地编译。

**路径约定**：`<kit-dir>` = 本仓库目录（如 `~/buddycompile`）；`<openwrt-dir>` = OpenWrt 源码树（如 `~/openwrt`）。脚本均以参数接收路径，不含机器特定绝对地址。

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
- **geodata 替换**：`prepare.sh` 删官方包、注入同名替换包（保留 `PROVIDES:=@v2ray-geodata @xray-geodata @xray-geoip`，依赖不断）、清缓存。每次 `feeds update -a` 后都要重跑。

## 本地编译（4 阶段）

顺序：**环境 → 源码/包 → config → 编译**，可重入。

```sh
cd <kit-dir>
./scripts/build.sh --stage env <openwrt-dir>                          # 1. 基础依赖（幂等）
./scripts/build.sh --stage sources <openwrt-dir>                      # 2. clone OpenWrt+feeds、注入包、vendor 进 dl/
./scripts/build.sh --stage config <openwrt-dir> menuconfig            # 3. 选目标+包，Save & Exit
#   或导入现成 config：--stage config <openwrt-dir> from /path/to/config
./scripts/build.sh --stage build <openwrt-dir> [jobs]                 # 4. 下载+编译（编译前自动 prepare）
```

## 日常更新

**流程**：① 刷新 pin（有网机器）→ ② 编译机 `sync.sh` → ③ 可选 menuconfig → ④ 编译。只有①访问 GitHub 上游。

| 步 | 在哪 | 命令 | 成功标志 |
|---|---|---|---|
| ① | 有网机器，`<kit-dir>` | `python3 scripts/pin-daeuniverse.py`<br>`sh scripts/check-vendor.sh`<br>`git add -A && git commit && git push` | 输出 `vendored`；产生新 commit 并 push |
| ② | 编译机，`<kit-dir>` | `sh scripts/sync.sh <openwrt-dir>` | `git pull` 拉到新 commit，或 `prepare: vendored ...` 出现新文件名 |
| ③ | 编译机，`<kit-dir>` | `sh scripts/build.sh --stage config <openwrt-dir> menuconfig` | 新包（如新版 i18n）已勾选；不改包选择可跳过 |
| ④ | 二选一 | a：`cd <openwrt-dir> && make -j$(nproc) download && make -j8 V=s`<br>b：`cd <kit-dir> && sh scripts/build.sh --build <openwrt-dir> 8` | `bin/targets/x86/64/` 出现新镜像 |

要点：

- **① 何时可省**：若 `pin.yml` 已成功 commit + push（日更理想态），本地免①、直接从②开始。但它只 push 到 GitHub，**不会推到编译机**——编译机仍必须自己跑②。当前 `pin.yml` 从未运行过（scheduled workflow 调度延迟），收到更新先手动①。
- **② 只拉本库**：`sync.sh` 拉的是 `<kit-dir>`，不是 `<openwrt-dir>`（后者 `git pull` 拉的是 OpenWrt 官方源码，不碰注入的包）。它重新注入包、灌 vendor、清缓存、重建菜单，且 `.config` 逐字节还原。`Already up to date` = 本库没更新，回头查①。
- **③ 不是必须**：但新版若带来新包，必须在 menuconfig 勾选才进固件。②③④(b) 可在 `<kit-dir>` 一条龙执行，不切目录。
- **④ 区别**：a 透明、带 `V=s` 便于排错，但须在 `<openwrt-dir>` 跑；b 一键（自动 prepare + download + build，失败串行重试），但不透传 `V=s`。**别在 `<kit-dir>` 直接 `make`**——那里只有 verify/pin/check-vendor/prepare 四个包装目标，不会编译固件。

一句话：**buddycompile 负责进货+搬运，openwrt 目录负责施工。**

## 在线编译

把 config 放到 `configs/user.config` 并 push → Actions 运行 **Build x86_64 firmware** → 产物在 artifact `buddycompile-x86_64-firmware`。`configs/user.config.example` 只是样例，不会被 CI 使用。

## 校验与排错

```sh
sh scripts/verify.sh          # 静态校验：geodata 移除、pin 格式、无构建期 latest、无重复包 basename、lucky/pulse 目录名等
sh scripts/check-vendor.sh    # 校验 vendor 二进制 hash 与 pins 一致
```

- `prosody` 依赖警告、`weechat recursive dependency` 是 OpenWrt 官方 feed 自身问题，与本库无关，不影响编译。
- macOS 建议用 Linux 容器/虚拟机跑（OpenWrt 依赖大小写敏感文件系统和 GNU 工具）。
