# buddycompile

OpenWrt 25.12.6 / x86_64 单目标编译库。所有组件都是 `package/` 形态，同时支持 GitHub Actions 在线编译和本地编译。

## 包含的包

| 组 | 包 | 构建方式 |
|---|---|---|
| nexttrace | `luci-app-open_nexttrace`, `open-nexttrace-core` | 前端原样打包；核心用上游预编译 ELF，哈希固定 |
| daeuniverse | `luci-app-daeuniverse`, `honk`, `dae`, `luci-i18n-daeuniverse-zh-cn` | **只重打包官方 25.12.6 x86_64 apk**，不编译、不安装 Rust/zig/Go/BPF 工具链 |
| OpenAppFilter | `luci-app-oaf`, `appfilter`, `kmod-oaf` | 唯一需要交叉编译与内核头文件的组件 |
| oxidns | `luci-app-oxidns`, `oxidns-core`, `oxidns-rules-baseline` | 官方 core + 规则归档，哈希固定 |
| lucky | `luci-app-lucky`, `lucky` | 官网静态二进制，13 架构哈希固定，本地不再下载 |
| hevsocks5 | `luci-app-hevsocks5` | 纯 LuCI，依赖官方 feed 的 `hev-socks5-server` |
| pulse | `luci-app-pulse`, `luci-i18n-pulse-{zh-cn,ko}` | 纯 LuCI 源码快照，来自 `NetForgeCN/openwrt-suite`（上游 `w9315273/luci-app-pulse` 固定 commit），无需二进制/工具链 |
| geodata | `v2ray-geoip`, `v2ray-geosite`, `v2ray-geosite-ir`(空存根) | 替换官方 `v2ray-geodata`，数据来自 `NetForgeCN/v2ray-rules-dat` 固定 tag |

来源与固定 commit 见 `manifest/upstream.lock`。

## 关键设计

- `pins/` 里只有固定 tag + SHA-256，构建期不访问 `latest`。`scripts/pin-*.py` 每天在 CI 里刷新 pin。
- `scripts/prepare.sh` 删除官方 `feeds/packages/net/v2ray-geodata`，注入本库同名替换包，并清理 OpenWrt 缓存。**每次 `feeds update -a` 之后都要重跑**。
- 替换包保留 `PROVIDES:=@v2ray-geodata @xray-geodata @xray-geoip`，所以 honk/dae 的依赖不会断。
- daeuniverse 的 apk 是 ADB 格式，由 OpenWrt 自带的 apk-tools 3.0.5 host build 解包，只是读容器，不是上游编译工具链。

### daeuniverse 二进制为什么 vendored（重要）

GitHub release 资产是**可变的**：上游能在同一 tag/文件名下删掉重传，内容变了但名字不变（2026-11-27 实际发生过，导致构建 hash 校验失败后又误报 404）。只 pin URL + hash 挡不住这种情况。

所以 4 个官方 apk 直接存进本仓库 `vendor/daeuniverse/`（git commit 不可变），`pins/daeuniverse.mk` 的 `DAEU_HASH_*` 指向这些本地文件：

- `scripts/prepare.sh` 把 vendor 文件复制进 OpenWrt 的 `dl/`；
- OpenWrt 下载步骤发现 `dl/` 里文件 hash 匹配就跳过网络下载；
- 结果：**编译期完全不访问上游 release，重建可复现，上游怎么重传都不影响**。

刷新上游版本是显式动作：`python3 scripts/pin-daeuniverse.py`（会重新下载二进制、算 hash、写 pins），CI 每天检查但只在真正变化时提交。验证本地 vendor 一致性用 `sh scripts/check-vendor.sh`。

### 为什么要给每个二进制包固定 hash（必要性）

OpenWrt 的下载机制决定了 hash **不是**可选的装饰：`include/download.mk` 在 `make download` 和编译前都会把 `dl/` 里的现存文件和 `PKG_HASH` 比对，**不匹配就重新下载**，下载地址本身也不带版本完整性保证。所以 hash 在这里承担三件事：

1. **构建期不访问 `latest`**：版本 tag + hash 固定后，同一份 commit 在任何时间、任何机器上编译出的东西字节一致；上游当天发新版也不会中途改变本次构建。
2. **防止供应链投毒/重传覆盖**：GitHub release 资产可被同 tag 删掉重传（2026-11-27 的 daeuniverse 事故就是实例）。光 pin URL 没用，hash 才能发现"文件名没变但内容变了"。
3. **让离线/可复现构建成立**：`dl/` 里有 hash 匹配的文件就跳过网络；lucky/nexttrace/oxidns 的 hash 让预编译二进制在跨机器编译时始终来自同一可信字节。

但 hash **不是所有包都要**：纯源码包（如 pulse、hevsocks5 的 LuCI 前端）源码已 commit 进本库，git 对象本身不可变，没有外部下载就没有 `PKG_HASH` 的需求——它们靠 `manifest/upstream.lock` 的固定 commit 保证可追溯。规则是：**凡构建期要从外部下载字节的，必须固定 hash；源码已入库的，固定 commit 即可**。

## 编译配置：以你的 config 为准

本库**不内置任何包选择**。编译用的 OpenWrt `.config` 由你提供：

- 在线编译：放到仓库固定路径 `configs/user.config` 并 push。
- 本地编译：`./scripts/build.sh --stage config ~/openwrt from /path/to/your.config` 导入，或直接 `menuconfig` 交互生成。

`configs/user.config.example` 只是一份参考样例（**不会被 CI 使用**），可按你的需要改。`make defconfig` 只补齐依赖项，不会替换你勾选的包。

**没有 `configs/user.config` 时，在线编译会自动跳过**（只跑组件静态检查），不会拿任何预设清单编译。

## 在线编译

1. 把你处理好的 `.config` 放到 `configs/user.config` 并 push（或手动触发 workflow 前确保该文件已提交）。
2. Actions 检测到该文件后运行 **Build x86_64 firmware**；`check-config` 步骤确认存在才进入编译。
3. 产物在 workflow 的 `buddycompile-x86_64-firmware` artifact 中，含固件镜像、所有 ipk/apk 包和 `SHA256SUMS`。

## 本地编译（4 阶段，可重入）

正确顺序是 **环境 → 源码/第三方包 → 生成或修改 config → 编译**。config 完全由你掌握，脚本绝不注入包选择。

```sh
# 在编译机上，clone 本库到 ~/buddycompile 后：
cd ~/buddycompile

# 阶段 1：安装基础依赖（幂等）
./scripts/build.sh --stage env ~/openwrt

# 阶段 2：clone OpenWrt v25.12.6 + feeds + 注入第三方包 + vendor 进 dl/
./scripts/build.sh --stage sources ~/openwrt

# 阶段 3：生成/修改 config —— 你自己交互
./scripts/build.sh --stage config ~/openwrt menuconfig   # 进去选目标+包，Save & Exit
# 或导入现成 config：./scripts/build.sh --stage config ~/openwrt from /path/to/config

# 阶段 4：编译（编译前会自动再跑一次 prepare 保证 dl/ 就位）
./scripts/build.sh --stage build ~/openwrt [jobs]
```

- **同步更新**：`git pull` 后跑一次 `./scripts/sync.sh ~/openwrt`。它把"prepare 注入 + vendor 进 dl/ + 清缓存 + 重建菜单"一步做完，并保护你的 `.config` 不被 defconfig 改动。这正是调试期那串手工命令（`git pull` / `prepare.sh` / `rm tmp/info` / `make defconfig`）的脚本化版本——任何在编译机上的操作都应该沉淀成这里的脚本，而不是临时敲命令，这样换台机器或从零重建都能复现。
- **离线构建**：vendor 到位后 `make download` 不会访问上游 release；若其他包下载失败，04-build 会自动串行重试并显示真实错误。
- macOS 上建议在 Linux 容器/虚拟机里跑，避免 OpenWrt 对大小写敏感文件系统和 GNU 工具的依赖问题。

## lucky：以 package 方式安装

`luci-app-lucky` 与核心包 `lucky` 都是普通 OpenWrt 包。前端目录必须叫 `luci-app-lucky`、核心包嵌套为 `luci-app-lucky/lucky/`——不能把前端目录命名成 `lucky`，否则两个 Makefile 的 basename 同为 `lucky`，被 OpenWrt 的 `scan.awk` 按 basename 去重，核心包会从 menuconfig 里消失（2026-11-28 实测并修复）。

```sh
# menuconfig: LuCI -> Applications -> luci-app-lucky
make package/luci-app-lucky/compile V=s
make package/luci-app-lucky/lucky/compile V=s
```

编译产物在 `bin/packages/x86_64/`，安装：

```sh
opkg install lucky_*.ipk luci-app-lucky_*.ipk luci-i18n-lucky-zh-cn_*.ipk
# 25.12 的 apk 系统：
apk add --allow-untrusted lucky-*.apk luci-app-lucky-*.apk luci-i18n-lucky-zh-cn-*.apk
```

`+lucky` 是硬依赖，勾选界面必然带上核心。核心二进制在编译期写入固件，开机没有任何下载动作。版本和 13 个架构的 SHA-256 固定在 `package/luci-app-lucky/lucky/Makefile`，由每日 CI 刷新；要固定版本就停掉上游仓库的 `bump.yml`。

## 校验

```sh
sh scripts/verify.sh
```

检查项包括：官方 geodata 已移除、虚拟依赖保留、pin 格式正确、没有构建期 `latest`、daeuniverse 包内没有编译工具链痕迹、无重复包 basename、lucky/pulse 目录命名正确、`pins/` 与包内 pins 一致。

## 本地环境实测记录（2026-11-28，编译机 v25.12.6 x86/64）

以下不是预估，是在 `ai@192.168.1.211:/home/ai/openwrt` 上跑 `prepare.sh` + `make defconfig` 后的真实结果：

- x86/64 内核配置文件只有 `target/linux/x86/64/config-6.12`（**没有** `config-default`），且已包含 dae/honk 需要的全部 7 个 `CONFIG_*`（CGROUPS/CGROUP_BPF/BPF/BPF_SYSCALL/BPF_EVENTS/KPROBES/KPROBE_EVENTS）。所以 prepare.sh 里追加内核片段的逻辑是死代码，已删除。
- feed 缓存在 `feeds/<name>.tmp/info/`（**没有** `feeds/*.tmp/.packageinfo` 文件），prepare.sh 已按此清理。
- 注入后 `tmp/.config-package.in` 中确认存在 `lucky`、`luci-app-lucky`、`luci-app-pulse`、`luci-i18n-pulse-zh-cn`、`dae`、`honk`、`luci-app-daeuniverse`、`luci-i18n-daeuniverse-zh-cn`、`v2ray-geoip/geosite`、`open-nexttrace-core`、`luci-app-oaf`、`luci-app-oxidns`、`luci-app-hevsocks5` 等全部包符号。
- 编译产物已验证：`dae-2026.11.27-r1.apk`、`honk-2026.11.27-r1.apk`、`luci-app-daeuniverse-2.0.0-r1.apk` 出现在 `bin/packages/x86_64/base/`。
