# buddycompile 完整文档

这是 buddycompile 的**完整技术文档**。只想看「这个库能做什么、怎么快速编出固件」，请读精简入口 [README.md](README.md)。

OpenWrt 25.12.7 / x86_64 固件编译库。本库不是 OpenWrt fork，也不带内核补丁大礼包：官方源码树 + 本库的包与固定 pin，组成一套可复现的固件。支持 GitHub Actions 在线编译和本地编译。

**先看目录**

| 你想做什么 | 去哪 |
| --- | --- |
| 这个库动了 OpenWrt 什么、包含哪些包 | [一、这个库做什么](#一这个库做什么) |
| 路径约定、宿主依赖与工具链边界 | [二、路径约定与依赖](#二路径约定与依赖) |
| 第一次编译 / 日常同步编译 / 在线编译 | [三、怎么编](#三怎么编) |
| 看懂构建日志、找固件、看 ccache | [四、构建输出怎么看](#四构建输出怎么看) |
| 发 Release | [五、发版](#五发版) |
| 报错了 | [六、校验与排错](#六校验与排错)、[附录：config 陷阱](#附录config-陷阱) |

---

## 一、这个库做什么

### 1.1 只做三件事

1. **注入包**：把 `package/` 下的 LuCI 应用与核心程序塞进 `<openwrt>/package/`（详见 [1.3](#13-关键设计)）。
2. **固定字节**：每个二进制要么来自入仓的源码快照，要么按 `pins/*.mk` 的固定 release URL + SHA-256 下载到 `dl/`（`vendor/` 只是 gitignored 的本地缓存）；构建期不查 `latest`。
3. **规范化 config**：保留 `make defconfig` 的结果，让新增的依赖 `select` 能落进 `.config`。

### 1.2 包含的包

| 组 | 包 | 构建方式 |
| --- | --- | --- |
| nexttrace | `luci-app-open_nexttrace`, `open-nexttrace-core` | 前端原样打包；核心用上游预编译 ELF，hash 固定 |
| daeuniverse | `luci-app-daeuniverse`, `honk`, `dae`, `luci-i18n-daeuniverse-zh-cn` | 只重打包官方 25.12.7 x86_64 apk；解包后不打本地补丁，payload 与上游逐字节一致 |
| airplay2 | `airplay2`, `nqptp`, `luci-app-airplay2`, `luci-i18n-airplay2-zh-cn` | 只重打包 `NetForgeCN/luci-app-airplay2` release 的 25.12.6 x86_64 apk（上游声明适用 25.12.x，目前无 25.12.7 专属资产）；自带 nqptp 1.2.9（smi11），运行依赖（alsa/ffmpeg 等）由官方 feed 解析；payload 与上游逐字节一致 |
| oxidns | `luci-app-oxidns`, `oxidns-core` | 官方 core；域名规则由 geodata 的 `geosite.dat` 提供，hash 固定 |
| lucky | `luci-app-lucky`, `lucky` | 官网静态二进制，hash 固定 |
| hevsocks5 | `luci-app-hevsocks5` | 纯 LuCI，依赖官方 feed 的 `hev-socks5-server` |
| pulse | `luci-app-pulse`（含 zh_Hans/ko 语言） | 纯 LuCI 自持源码快照，不跟随 openwrt-suite |
| geodata | `v2ray-geoip`, `v2ray-geosite`, `v2ray-geosite-ir`（空存根） | 替换官方 `v2ray-geodata`，数据来自 `NetForgeCN/v2ray-rules-dat` 固定 tag（Loyalsoldier 全集 + netforge-* 广告标签） |

来源与固定 commit 见 `manifest/upstream.lock`。nexttrace / oxidns / lucky / hevsocks5 跟随上游源码快照，`pin-sources.py` 同步；pulse 本库自持；daeuniverse 与 airplay2 的 apk 由 `pin-daeuniverse.py` / `pin-airplay2.py` 固定 release URL + SHA-256，`fetch-vendor.sh` 按需缓存到 gitignored 的 `vendor/`；geodata 固定 tag。OpenAppFilter 已移除：上游为第三方库且两处 root 命令注入未修，本固件不再集成。

**geodata 的两层上游，别混为一谈**：`NetForgeCN/v2ray-rules-dat` 生成规则数据（以 `Loyalsoldier/v2ray-rules-dat` 全集为基础，另把 anti-AD / AdRules / neodevhost 的 `netforge-*` 标签并入 `category-ads-all`）；`NetForgeCN/Loyalsoldier` 是把这份数据打成 `v2ray-geoip` / `v2ray-geosite` 两个 OpenWrt 包的**打包层**。本库不直接 vendor 那个打包层——它从 `releases/latest` 取数据，与本库「固定字节」的原则冲突——而是用 `package/net/v2ray-geodata/Makefile` 按 `GEO_TAG` + SHA-256 取同一 release 的固定 tag，并额外提供 `@xray-*` 虚拟 provides 与 `/usr/share/xray/` 软链。许可按上游：`geoip.dat` 是 CC-BY-SA-4.0，`geosite.dat` 是 GPL-3.0，来源与归属见 `package/net/v2ray-geodata/NOTICE`。

**固件与运行时的 geodata 必须同一个 tag**：`v2ray-geodata` 把两个 `.dat` 装进 `/usr/share/v2ray/`，OxiDNS 的「Geo 数据」页则按 `runtime-pins.json` 生成默认下载地址和强制 SHA-256。`scripts/pin-geodata.py` 在**同一个事务**里更新 `pins/rules-dat.mk`、包内副本以及 `package/oxidns/root/usr/share/oxidns/runtime-pins.json`，`test-geodata-sync.py` 断言三者一致。少同步一处，用户在页面上点一次「更新」就会把固件里的新规则降级成旧 tag。

### 1.3 关键设计

**config 的边界**：本库不内置包选择。本地用 `menuconfig` 或导入自己的 config；在线用 `configs/user.config`（没有就跳过编译）。所有入口（`sync.sh` / `04-build.sh` / `03-config.sh` / `build.yml`）都**保留 `make defconfig` 的结果**——这是唯一能把新依赖（包 Makefile 里 `DEPENDS:=+foo` 生成的 kconfig `select`）写进 `.config` 的机制。差异只在是否报告：`sync.sh` / `04-build.sh` 逐条打印被翻转的符号，转成 `is not set` 的额外 WARNING 提示去 `menuconfig` 复核；`03-config.sh ... from` 先把文件复制成 `.config` 再 defconfig，因此不会丢符号。历史教训：旧版在这里“逐字节还原”`.config`，把 `luci-app-oxidns` 新增的 `+coreutils-stat` 静默丢掉，产出过没有 `stat` 的固件。

**注入（prepare.sh）**:删官方 `v2ray-geodata`、清改名前的旧包残留、把 `package/` 下 7 组源码拷进 `<openwrt>/package/`、按 `pins/*.mk` 把固定 hash 的 daeuniverse/airplay2 apk 缓存进 `vendor/` 并拷进 `dl/`、清 `tmp/info` 等包元数据缓存、装 uutils `cp` 垫片。清缓存是必要的一步：菜单由这些缓存生成，包源码变了必须重建菜单，否则新包的 `select` 进不了 `.config`。每次 `feeds update -a` 后也要重跑（sync/build 会自动调）。

**下载字节一律固定 hash**：`pins/` 给二进制固定 tag + SHA-256，防供应链重传；源码已入库的包靠 `manifest/upstream.lock` 的固定 commit。区分两个阶段：**刷新阶段**（每日 `pin.yml` / 手动 pin 脚本）访问上游 API 查最新；**构建阶段**从 `dl/`、本地 `vendor/` 缓存或已入库快照取字节，不查 `latest`。注意部分 vendored 包**运行时**（在路由器上）有自己的更新逻辑，不受本库 pins 约束。

**OpenWrt 源码按 commit 固定**：`pins/openwrt.mk` 记录 `OPENWRT_TAG` 与 `OPENWRT_COMMIT`，CI 和本地（`02-sources.sh`）都只经 `scripts/openwrt-source.sh` 取源码：clone 该 tag，再比对 `HEAD` 与 pin 的 commit，不一致就硬失败。上游“同 tag 重发”时构建会停下，而不是悄悄编译另一份源码。

**升级 OpenWrt 版本时编译设备必须换源码树**：`build.sh --update` / `sync.sh` 只 `git pull` 本库并重新注入包，**不会**切换已经存在的 `../openwrt` 源码树；`openwrt-source.sh` 对 HEAD 不匹配的旧树直接报错（见其「不是 pin 的那个提交」）。因此从 v25.12.6 升到 v25.12.7 时，先备份 `.config`，把旧树移到一旁（例如 `mv ../openwrt ../openwrt-25.12.6`），再跑 `sh scripts/build.sh --stage sources ../openwrt` 让它 clone 新 tag 并校验 commit，最后用 `sh scripts/build.sh --stage config ../openwrt from <备份的.config>` 导入配置并编译。不要只 `git pull` 后直接 `--update`：那会用旧的 25.12.6 源码树编出「自称 v25.12.7」的固件。CI 每次从空 tree 构建，不受此问题影响。

**可复现构建**：`SOURCE_DATE_EPOCH` 取本库当前提交时间、`GZIP=-n` 去掉归档里的时间戳与文件名，所以同一提交重复构建的镜像字节一致。`04-build.sh` 与 CI 共用 `scripts/lib-repro.sh`（CI 经 `scripts/repro-env.sh` 写进 `$GITHUB_ENV`）。复验旧镜像时显式传 `SOURCE_DATE_EPOCH=<当时的提交时间>`。

**pin 刷新是事务式的**：三个 `pin-*.py` 先把产物落到 `.pin-staging-*`（同文件系统），全部下载 + 校验通过后才用 `os.replace` 原子发布（`scripts/lib_atomic.py`）。任一资产失败整批回滚：被替换的旧内容先备份到 staging，回滚时原样搬回，不会出现“新二进制配旧哈希”。若连回滚都失败（磁盘满、权限），staging 目录会**保留并打印路径**——那里面是旧内容的唯一副本，删掉就把可恢复的故障变成数据丢失。多余旧 apk 在提交之后才删。

---

## 二、路径约定与依赖

### 2.1 路径约定

`<kit-dir>` = 本仓库目录（下文示例用 `buddycompile`），**所有命令都在这里执行**。OpenWrt 源码树放在库外，默认是它的兄弟目录：

```
<parent>/
├── buddycompile/     # 本库
└── openwrt/          # OpenWrt 源码树（源码约 2G，编完约 19G）
```

所以路径参数一律写 `../openwrt`。`build.sh` 会先 `cd` 到 `<kit-dir>`，相对路径**总是相对库目录**，在哪个 shell 里敲都一样。

> **为什么不放在库内**：`openwrt/` 自带 `.git`，一旦被 `git add -f`（或忽略规则哪次被改掉）就会以 gitlink 形式进仓库，二进制/上游源码也会被一起扫进去。`.gitignore` 里的 `/openwrt/` 只是第二道保险——`02-sources.sh` 会**直接拒绝**在库内创建源码树：误敲 `--stage sources openwrt` 立刻报错并给出正确命令，不会先 clone 出 2G 再让你清理。

`../openwrt` 与 `~/openwrt` 都可行，本库默认前者：它不含用户名/家目录假设，clone 到任何路径都成立，也不会因为换账号执行就指到别处（`~` 只在交互 shell 展开，写进脚本或加引号就不展开）。想要机器级固定位置时再换成绝对路径，但同一条流水线里始终用同一个写法。全库脚本只接收路径参数，不含机器特定绝对地址。

### 2.2 宿主依赖：只有十个包

```
bzip2 g++ gawk gcc git glibc-source libncurses-dev make unzip ccache
```

`sh scripts/build.sh --stage env` 安装并校验这一份，CI 装同一份。**本库不编译 daeuniverse / airplay2 上游源码**：honk、dae、airplay2、nqptp 及其 LuCI 前端直接重打包官方 `openwrt-25.12.6` 的 x86_64 apk（`Build/Compile` 是空的，只用 `apk extract` 读容器再拷 payload）。

**airplay2 的运行依赖仍由官方 feed 编译**：`airplay2` 的 `DEPENDS` 含 `alsa-lib`、`libffmpeg-full`、`libsoxr`、`libplist` 等 userspace 库，本库只重打包 airplay2/nqptp 本体，不 vendor 这些库，它们由官方 `openwrt-25.12` feed 正常解析编译；声卡还需在 config 里选 `kmod-sound-core` / `kmod-usb-audio` 与 `alsa-utils`。这与 daeuniverse 不同（后者的依赖几乎都是内核模块）。

| 上游组件 | 上游自己编译要什么 | 本库 |
| --- | --- | --- |
| honk-core | Rust、zig、bpf-linker、cargo-zigbuild、clang、llvm、file | 不装 |
| dae（kdae） | Go 1.26.10+（或 `GOTOOLCHAIN=auto`）、clang、`llvm-strip`、file | 不装 |

**已实测**（2026-12-03）：不装 clang/llvm/file、不装 Rust/zig/Go，从 `make[2] checksum` 一路到 `images in bin/targets/` 全部通过。`01-env.sh` 里没有“待定”的注释项。nexttrace core、oxidns core、lucky 同样直接取上游已编好的二进制，不触发 Go/C/Rust 交叉编译。上游工具链只存在于**上游自己的 CI**：`pin-daeuniverse.py` 从 QiuSimons 的 release 取成品回来；要换版本改 `pins/daeuniverse.mk` 的 tag（或跑一次 pin 脚本）。

唯一遗留的关联点：`configs/user.config` 里有 `CONFIG_BPF_TOOLCHAIN_HOST=y`（用宿主 LLVM 编 eBPF）。当前包集没有任何包编 BPF（`CONFIG_NEED_BPF_TOOLCHAIN` 未设，只有 uspot / tcp-in-udp 会 include `bpf.mk`），所以今天不需要 clang；哪天重新选中这两个包之一，`bpf.mk` 会报 `LLVM/clang version too old`，那时要么装回 clang≥12，要么把选项改成 `BPF_TOOLCHAIN_BUILD_LLVM` / `BPF_TOOLCHAIN_NONE`。

---

## 三、怎么编

### 3.1 新机器首次编译

前置：Ubuntu 24.04 / 26.04 x86_64，≥16G 内存、≥60G 磁盘、有网络。以下命令全部在编译机的 `<kit-dir>` 执行；OpenWrt 源码树是兄弟目录 `../openwrt`（不存在时第 2 步自己 clone）。

```sh
git clone https://github.com/NetForgeCN/buddycompile.git && cd buddycompile \
  && echo "== 本库已就位：$(pwd)，下一步装依赖"

sh scripts/build.sh --stage env                           # 1. 装依赖（幂等，不需要 OpenWrt 目录）
sh scripts/build.sh --stage sources ../openwrt            # 2. clone OpenWrt+feeds、注入全部包
sh scripts/build.sh --stage config  ../openwrt menuconfig # 3. 选 Target=x86/64 与包，Save & Exit
sh scripts/build.sh --stage build   ../openwrt 8 && cd ../openwrt/bin/targets/x86/64
                                                          # 4. 内核片段 → 下载 → make -j8，完工后进固件目录
```

- `../openwrt` 相对**本库目录**解析，四处命令必须同一写法。源码树不允许放在库内（[2.1](#21-路径约定)）。
- **别在 `<kit-dir>` 跑 `git clean -xdf`**：它会删掉 `.config` 备份等本地状态（兄弟目录里的源码树清不掉）。
- 第 1+2 步可合并为 `sh scripts/build.sh --all ../openwrt`（跑完停在 menuconfig 前）；第 3 步也可导入现成配置：`sh scripts/build.sh --stage config ../openwrt from configs/user.config`（相对路径按库目录解析，所以直接写仓库里的文件）。
- 第 4 步自动把三项内核片段写进 `<openwrt>/target/linux/x86/config-<版本>`：`CONFIG_NETKIT=y`、`# CONFIG_X86_NATIVE_CPU is not set`、`# CONFIG_X86_SGX is not set`。这是内核 `oldconfig` 的非交互补丁，避免构建中途停下来问；状态写入 `<openwrt>/.buddy-diy-state.env`，`KERNEL_CHANGED=1` 时先 `make target/linux/clean`。要改清单改 `scripts/kernel-config.sh` 里的 `set --`。
- 第 4 步失败会自动串行 `make -j1 V=s` 重试以暴露真实错误。
- 只重编（config 和源码都现成）：`sh scripts/build.sh --build ../openwrt 8`。想看详细日志，进 `../openwrt` 先 `make defconfig` 再 `make -j8 V=s`（**别在 `<kit-dir>` 跑 `make`**，那里只有包装目标，不会编译固件）；`defconfig` 不能省，注入包后菜单会变，不规范化会残留失效符号、漏解新包依赖。

**产物**：`../openwrt/bin/targets/x86/64/` 下有 `openwrt-x86-64-generic-squashfs-combined-efi.img.gz`（主镜像）、`rootfs.img.gz`、`kernel.bin`、`rootfs.tar.gz`、`manifest`、`sha256sums`、`profiles.json`。单个 apk 在 `<openwrt>/bin/packages/x86_64/<feed>/`。

### 3.2 刷新上游（有网的机器）

| 上游类型 | 刷新脚本 | 更新内容 |
| --- | --- | --- |
| 源码快照（nexttrace / oxidns / lucky / hevsocks5） | `python3 scripts/pin-sources.py` | 按 `manifest/upstream.lock` 的分支查 HEAD，变了就同步源码 + 改 manifest。`--check` 只看不写；`--only NAME` 只刷一个。pulse 不在此列 |
| daeuniverse 官方 apk | `python3 scripts/pin-daeuniverse.py` | 下载 release 资产到 `vendor/` 缓存，算 hash、写 pins |
| geodata 规则 | `python3 scripts/pin-geodata.py` | 实下两个 `.dat` 并核对 SHA-256 → 写固定 tag 的 pins → 同步 OxiDNS 运行时信任根 |

```sh
python3 scripts/pin-sources.py
python3 scripts/pin-daeuniverse.py
python3 scripts/pin-geodata.py
sh scripts/check-vendor.sh
git add -A && git commit && git push
```

GitHub 的 **Refresh pins** workflow 每天（北京 10:17）自动做同样的事并 push；手动触发也可。判断更新是否真进本库，以**是否产生新 commit / `pins/daeuniverse.mk` 是否变化**为准：`pin-sources.py` 输出 `UPDATED` 或 `SAME`；`pin-daeuniverse.py` 对选中的每个资产都打印 `vendored`（每次都会重新下载校验），所以要看资产文件名或 `pins/daeuniverse.mk` 是否变了；`pin-geodata.py` 固定打印 `pinned ...`。编译机 `--update` 里 `git pull` 显示 `Already up to date`，说明 workflow 还没 push。

### 3.3 同步到编译机 / 一键更新并编译

workflow 只 push 到 GitHub，**不会推到编译机**。同步本库用：

```sh
sh scripts/sync.sh ../openwrt
# 或一条命令同步 + 编译：
sh scripts/build.sh --update ../openwrt 8      # 等价：sh scripts/update-build.sh ../openwrt 8
```

`sync.sh`：`git pull` **本库** → 重新注入包、灌 vendor → 重建菜单 → `make defconfig` 规范化 `.config`（被翻转的符号逐条打印）。源码树本身不做 `git pull`：在 `../openwrt` 里跑 `git pull` 拉的是 OpenWrt 官方源码，不是同步本库。

`--update` 再做 `make download` + `make -j8`。注入包与 `defconfig` 只在 `sync.sh` 里各跑一次：第 4 步收到 `--synced` 就跳过，`prepare.sh` 会清空 `tmp/info`，重复一次等于让 kconfig 把整棵包树重新解析一遍（约 30 秒），结果与前一分钟完全相同。单独跑 `--stage build` / `--build` 时它才自己注入+规范化，因为那条路径前面没有 sync。

有写权限的机器可把“发现上游更新”也放进同一条命令：

```sh
sh scripts/update-build.sh --refresh ../openwrt 8
```

多出一步：先跑全部 pin 脚本，有变化就 commit + push，再走 sync + build。

两种模式都**不改包选择**：没有 `.config` 直接报错退出，绝不替你选包；只有中途被 Ctrl-C/信号打断时才回滚成运行前的副本。

### 3.4 在线编译（GitHub Actions）

把 config 放到 `configs/user.config` 并 push → Actions 运行 **Build x86_64 firmware** → 产物在 artifact `buddycompile-x86_64-firmware`（30 天）。`configs/user.config.example` 只是样例，不会被 CI 使用。

只有可能改变产物的 push 才排队构建（`configs/`、`package/`、`pins/`、`vendor/`、`manifest/`、`scripts/`、`Makefile`、`build.yml` 本身）；文档或无关 CI 改动不再占用两小时 runner。进门还要过实质校验：`user.config` 必须是 x86_64 目标且不是示例文件——「文件非空」不等于「能编出 x86_64 镜像」。

三级缓存让冷构建之后的 run 明显变快：

| 缓存 | 内容 | key 绑定 |
| --- | --- | --- |
| `dl` | 下载的源码包（OpenWrt 按 `PKG_HASH` 逐个复核，旧条目不会被盲信） | OpenWrt commit + `user.config` / `pins/*.mk` 的 hash |
| `staging_dir` | 工具链与宿主工具（冷构建最耗时） | OpenWrt commit + `user.config` hash + runner 镜像版本 |
| `ccache` | 编译对象缓存，上限 1G，`run_id` 滚动 | OpenWrt commit + `user.config` hash + runner 镜像版本 |

绑定 commit 而不是 tag 字符串，tag 被重发时不会误用旧工具链；runner 镜像版本进 key 是因为 `staging_dir` 里的宿主工具链接该镜像的 glibc，镜像升级后旧工具链跑不起来。构建失败时缓存仍保存，下一次 run 从断点继续。

产物由 `scripts/collect-artifacts.sh` 收集：校验清单写到目录**外面**再搬进去（旧写法先建空文件，`find` 又把自己计入，清单里出现一条哈希为空的自我引用），命名 `SHA256SUMS.all`——OpenWrt 自己生成小写 `sha256sums`，两者在大小写不敏感的文件系统（macOS）上会互相覆盖。写完还会自校验一遍才上传。

### 3.5 跨库发布 apk

一次编译的产物不只对固件有用：三个自有 LuCI 库需要的 apk 就是这次编译出来的同一批字节。CI 里新增独立的 `publish-packages` job，**每次固件编译成功**都把这批 apk 发到各自仓库：**打版本 tag 时（如 `v1.0.0`）四个仓库统一使用同一版本 tag**，普通 main 构建则滚动更新固定 tag `buddy-latest`——三个库不再需要各自跑编译，且发布物与固件内置版本永远一致。

**权限模型**：`build` job 保持 `contents: read`；跨库发布 job 同样**不持有** `GITHUB_TOKEN` 写权限，唯一的凭证是 `PACKAGE_PUBLISH_TOKEN` —— 一个细粒度 PAT，只在「探测凭证是否配置」和「上传资产」两个 step 的 env 里出现。`verify.sh` 断言该 job 内没有 `contents: write`、PAT 只出现两次、且 job 不依赖 `inputs.publish`（即每次成功编译都跑，不限打 tag 的发版）。

**分组映射**（`scripts/publish-packages.sh`，任何一个 glob 没匹配到就硬失败，不静默发半套）：

| 目标库 | apk glob |
| --- | --- |
| `luci-app-oxidns` | `luci-app-oxidns-*`、`luci-i18n-oxidns-*`、`oxidns-core-*` |
| `luci-app-hevsocks5` | `luci-app-hevsocks5-*`、`luci-i18n-hevsocks5-*` |
| `luci-app-lucky` | `luci-app-lucky-*`、`luci-i18n-lucky-*`、`lucky-*` |

`scripts/release-packages.sh` 负责每个库的发布：`--clobber` 覆盖同名资产、**删除本次未产出的旧资产**（否则包改名后旧文件仍在，而 `SHA256SUMS.buddy` 不再列出它，正确下载反而校验失败），上传前先本地 `sha256sum -c` 一遍，tag 非法或 apk 被篡改都在调用 `gh` 之前拒绝。两个脚本各有一个行为测试（假 `gh` / 假 artifact），`verify.sh` 与 `make test` 都会跑。

**首次配置 PAT**（一次性）：GitHub → Settings → Developer settings → Fine-grained tokens → 新建；Repository access 勾选 `luci-app-oxidns` / `luci-app-hevsocks5` / `luci-app-lucky` 三个库，权限只给 `Contents: read and write`；然后在 **buddycompile** 仓库 → Settings → Secrets and variables → Actions → New repository secret，名字 `PACKAGE_PUBLISH_TOKEN`，值为该 token。secret 缺失时 job 打印中文配置提示并跳过（`rc=0`），不会让每次绿色编译变红。

**打 tag 发版时的 secret 传递**：`release.yml` 用 `workflow_call` 调 `build.yml`，而 reusable workflow **默认不继承调用方的 secret**——只在 `build.yml` 里引用 `secrets.PACKAGE_PUBLISH_TOKEN` 会是空值，跨库 job 按「未配置」跳过，用户看到的就是「固件 Release 有了、三个库什么都没有」。现在 `build.yml` 在 `on.workflow_call.secrets` 声明该 secret（非必填，普通 push/手动跑不受影响），`release.yml` 用 `secrets: PACKAGE_PUBLISH_TOKEN: ${{ secrets.PACKAGE_PUBLISH_TOKEN }}` 显式转交，`verify.sh` 有断言锁这条链。

**发布构建先并行、失败再单线程**：固件编译优先 `make -j$(nproc)`；若并行 pass 失败，再用 `make -j1 V=s` 重试（`timeout-minutes: 360` 容纳冷缓存）。重试是完整的真实构建，日志留在 run 里，串行也失败则发版失败；不同于旧的 `make -jN || make -j1 V=s` 那种把失败压成 warning 的写法，这里至少能看清是哪一次出的产物。`dl/` / `staging_dir/` / ccache 三层缓存让重试成本可控。本地 `04-build.sh` 仍不自动重试：失败时打印真实错误，并提示用 `1` 作为并发数显式重跑。

**oxidns 的联动**：`NetForgeCN/luci-app-oxidns` 的 `release.yml` 已移除 OpenWrt SDK 编译 job。现在版本发布由 buddycompile 直接把 apk 发到三个库的同名版本 tag（例如 `v1.0.0`）；该库自己的 `release.yml` 仍保留「从本仓库 `buddy-latest` 镜像到 `vX.Y.Z` + 打包 quick `.ipk`」的路径，适合单独在该库打 tag 的场景。**若某个版本已由 buddycompile 发出，就不要再在该库重复打同名 tag**，否则其「版本不可变」检查会拒绝。

---

## 四、构建输出怎么看

### 4.1 中文横幅、耗时、固件路径

每条 `build.sh` 命令先打横幅再干活，不用回来翻文档：

```
== buddycompile 编译助手 ==
   本次执行：第 4 步（共 4 步）：写入内核配置片段 → 下载源码 → 并行编译固件
   源码树：../openwrt
   开始时间：2026-12-03 19:41:02
```

慢步骤都带耗时（`耗时（下载源码）：2 分 41 秒`）：env 安装、git clone、feeds update/install、prepare、defconfig、内核片段、下载、tools/install、编译、git pull，末尾再给总计。没用 shell 的 `time`，因为它的输出固定英文、带不了步骤名，长日志里对不上号。

编译结束打印固件目录的**相对路径**、镜像清单和一行可粘贴的 `cd`：

```
== 编译完成。固件目录：../openwrt/bin/targets/x86/64
   openwrt-x86-64-generic-squashfs-combined-efi.img.gz        141M
   openwrt-x86-64-generic-kernel.bin                          7.2M
   进入该目录：cd ../openwrt/bin/targets/x86/64
```

脚本是独立进程，改不了你当前 shell 的目录，所以 `cd` 以命令形式给出；要一步到位就写 `sh scripts/build.sh --stage build ../openwrt 8 && cd ../openwrt/bin/targets/x86/64`。

### 4.2 ccache 统计

读的是 OpenWrt 自己那套 ccache（`staging_dir/host/bin/ccache`，缓存目录由 `CONFIG_CCACHE_DIR` 决定，默认 `<openwrt>/.ccache`），不是宿主 `~/.ccache`：

```
== ccache 统计（缓存目录 /home/wrt/openwrt/.ccache）
   命中 15925 次 / 可缓存调用 45687 次（命中率 34.9%）
   缓存占用 2.3 / 5.0 GiB
   完整统计：CCACHE_DIR=/home/wrt/openwrt/.ccache /home/wrt/openwrt/staging_dir/host/bin/ccache --show-stats
```

`CONFIG_CCACHE` 没开时直接说明“本次没走缓存”，不拿别的构建数字充数。CI 里也有同名步骤（`显示 ccache 统计`，`if: always()`），失败时也能看到命中率。

### 4.3 已知噪音

- `prosody` 依赖警告、`weechat recursive dependency` 是 OpenWrt 官方 feed 自身问题：每次 `make defconfig` 都打印，但**不影响编译**（v25.12.6 实测 `defconfig` 退出码 0、`.config` 字节不变）。本库把两个流一起写进 `<openwrt>/.buddy-defconfig.log`，控制台**一个字都不说**；想看原文就 `cat ../openwrt/.buddy-defconfig.log`。
- 编译期间的中文提示只覆盖**本库脚本**；OpenWrt 自己 `make` 的输出保持英文原样（翻译它会破坏上游报错的可检索性）。
- macOS 建议用 Linux 容器/虚拟机跑（OpenWrt 依赖大小写敏感文件系统和 GNU 工具）。

---

## 五、发版

artifact 只保留 30 天，想长期留存或按 tag 取固件就发 Release。**发版会完整跑一次编译**（有缓存会快很多），发布任务用的是**同一次 run 产出的 artifact**，不会拿旧 artifact 凑数。

触发方式：

```sh
git tag v2026.12.04 && git push origin v2026.12.04   # 打 tag 即发布
```

或在 Actions 里手动跑 **Release firmware**（`tag` 留空则自动生成 `v<UTC 日期>-<短 sha>`）。注意：只有 `v*` 开头的 tag 会触发 `release.yml`；`v-test` 这种临时标记也会触发一次约 2 小时的完整编译，别拿来当普通书签。日更的 `pin.yml` 和普通的 push main **不会发版**，只产生 artifact。

发布内容与 artifact 不同，由 `scripts/release-assets.sh` 裁剪：

| 发布 | 不发布 |
| --- | --- |
| `*combined-efi.img.gz`、`*kernel.bin`、`*rootfs.tar.gz`、`*.manifest`、`*.buildinfo`、`profiles.json`、上游 `sha256sums` | `packages/`（整条 apk feed，几百 MB、上千个文件） |
| `SHA256SUMS.release`（**只覆盖上面这些文件**，重新计算并自校验） | artifact 里的 `SHA256SUMS.all`（列了 `packages/` 下的文件，跟着发布就会让每次正确下载都 `sha256sum -c` 失败） |

下载后核验：

```sh
sha256sum -c SHA256SUMS.release
```

同名 tag 再发一次会**替换**该 release 的资产（`--clobber`）、删掉本次文件集之外的旧资产（镜像文件名随 OpenWrt 版本或 config 变化时不会残留），并更新说明，不会失败退出。仓库里没有 `configs/user.config` 时构建和发布都会跳过，不会拿旧 asset 凑数。Release 说明自动写入 commit、OpenWrt tag、config 的 sha256 与复现方式（`SOURCE_DATE_EPOCH=<该提交时间>`）。

权限模型：`build` job 保持 `contents: read`，只有 `publish` job 拿 `contents: write`，且它只做下载与上传、不跑构建代码。`build` 在每次 push main 时都会跑，若它也持有写权限，每个 step（包括第三方 action）都拿到能改写仓库的 token。`verify.sh` 断言「**build.yml 内部只有 publish job 持有写权限**」。仓库里另有两处写权限是刻意的例外：日更的 `pin.yml` 需要 push pin commit，`release.yml` 作为 `workflow_call` 的调用方要给被调用的 build.yml 设权限上限；两者都不跑固件编译代码。

---

## 六、校验与排错

```sh
sh scripts/verify.sh          # 全量校验（95 项，含下面十五个行为测试），CI 的 Static checks 跑的就是它
make test                     # 只跑行为测试
sh scripts/check-vendor.sh    # 补齐本地 vendor 缓存并校验 hash 与 pins 一致
python3 scripts/pin-sources.py --check   # 检查源码快照是否落后上游（不改文件）
sh scripts/repro-env.sh       # 查看本次构建将使用的 SOURCE_DATE_EPOCH / GZIP
```

`verify.sh` 里既有静态断言，也有**真正执行代码**的测试——grep 只能证明字符串还在，证明不了行为：

| 测试 | 证明什么 |
| --- | --- |
| `test-lib-atomic.py` | 事务发布：中途失败后**旧文件内容被恢复**而不是被删掉；回滚再失败时 staging 与备份被保留；commit 前不落盘 |
| `test-collect.sh` | 产物收集：清单不含自身、上游 `sha256sums` 未被覆盖、`profiles.json` 不会漏掉、篡改的产物会让校验失败、空构建会报错 |
| `test-release-assets.sh` | 发布裁剪：`packages/` 与 `SHA256SUMS.all` 不进 Release、发布清单只包含实际上传的文件且能校验、无镜像时硬失败、拒绝 `OUT == SRC`、`/` 以及 `artifacts/../artifacts` 这类规范化后等于输入的路径（否则 `rm -rf` 会删掉产物本身） |
| `test-openwrt-pin.sh` | 源码 pin：tag 被重发到别的 commit 时**必须失败**，短 sha / 缺失 pin 文件也必须失败 |
| `test-sync-restore.sh` | `sync.sh` 的 `.config`：defconfig 中途失败时**截断的配置被旧内容换回**；成功时保留 defconfig 结果（否则依赖 `select` 会丢）、并把差异打出来 |
| `test-config-restore.sh` | `03-config.sh` 的 `.config`：失败时同样恢复，原本没有配置时不留空文件；绿路径保留 defconfig 结果，kconfig 噪音不进控制台 |
| `test-geodata-sync.py` | geodata 信任根：刷新同时改写 tag 与两个 digest、保留 `core` 和未来新增的键、重复刷新字节幂等；并断言仓内 `pins/rules-dat.mk` 与 OxiDNS `runtime-pins.json` 完全一致 |
| `test-cp-shim.sh` | 宿主 `cp` 垫片：装不上时 **`prepare.sh` 必须失败并指出是宿主工具链**；能装上时替换 `staging_dir/host/bin/cp` 且幂等；非 uutils 主机不能被误判为失败 |
| `test-defconfig-noise.sh` | kconfig 的上游元数据噪音：绿路径下**控制台一个字都不提**、全文仍写进 `.buddy-defconfig.log`；真失败时全文必须打出来且截断的 `.config` 必须还原 |
| `test-sources-guard.sh` | 源码树位置：库内目标在 clone **之前**被拒、不创建任何目录；`../openwrt` 被绝对化后克隆到兄弟目录；banner 打印绝对路径 |
| `test-config-path.sh` | `03-config.sh from`：相对路径按“你敲命令的目录”解析、绝对路径仍可用、缺文件时硬失败并打出解析后的绝对路径 |
| `test-report.sh` | 构建报告：固件目录渲染成 `../openwrt/bin/targets/x86/64`、只列镜像不列目录、耗时格式、ccache 数据取自**源码树自己的**那份 |
| `test-build-reuse.sh` | `--update` 的交接：`--synced` 时不重复注入/defconfig，单独 `--build` 时两者都还在，只有 `update-build.sh` 传该标记，拼错参数必须被拒 |
| `test-publish-packages.sh` | 跨库分组：三个库各拿到自己的 apk（含 oxidns-core、lucky core）、清单自校验、缺任一包硬失败、拒绝别名输出路径 |
| `test-release-packages.sh` | 跨库发布（假 `gh`）：新库创建、已存在时 `--clobber` 并删旧资产、非法 tag 与篡改 apk 在调用 `gh` 前就被拒 |
| `test-workflow-packages.py` | build.yml 的跨库 job：不持有 `contents: write`、每次成功编译都跑、PAT 只出现在两个 env、三个目标库与固定 tag 已接线 |

Python 依赖：pin 脚本与 `lib_atomic.py` 需要 **Python ≥ 3.9**（`Path.is_relative_to`），版本不符时在 import 阶段直接报错说明，而不是抛出难定位的 `AttributeError`。

前端 DOM 级检查（发布前建议跑一次）：`luci-app-lucky` 与 `luci-app-hevsocks5` 的 `check.sh` 在设置 `LUCI_RES=<openwrt>/feeds/luci/modules/luci-base/htdocs/luci-static/resources` 且 `LUCI_REQUIRE=1` 时，会用 jsdom 驱动**真实的 LuCI 客户端**跑视图断言；没有 harness 时本地跳过，CI 也不强制安装。`LUCI_REQUIRE=1` 下缺 harness 会直接判失败，不会把「没跑」当成「通过」。在 v25.12.6 编译机上实测 lucky 47/47、hevsocks5 38/38。

---

## 附录：config 陷阱

`configs/user.config` 是 `scripts/diffconfig.sh` 的导出，**只写与默认值不同的行**。所以不要指望它记录“某个符号保持默认”——那种行每次重新导出都会消失。需要强制的东西放在构建脚本里（`scripts/kernel-config.sh` 的内核片段就是例子），或者在 `<openwrt>/.config` 生成之后校验，而不是要求导出文件里有一行。

下面几项看着像残留，其实有意保留：

| 选项 | 为什么保留 |
| --- | --- |
| `CONFIG_DEVEL=y` | OpenWrt 把 ccache 开关挂在它下面（`config CCACHE ... if DEVEL`）。删掉后 `CONFIG_CCACHE=y` 变成无效符号，缓存静默失效 |
| `CONFIG_KERNEL_DEBUG_INFO_BTF=y` | dae 的 eBPF 程序是 CO-RE，需要内核 BTF（`/sys/kernel/btf/vmlinux`）。关掉后 dae 的 BPF 模式起不来 |
| `CONFIG_OPENSSL_WITH_{IDEA,MDC2,SEED,WHIRLPOOL}=y` | `menuconfig` 在非 small-flash 目标上写出的默认值，只在安装了可选的 `libopenssl-legacy` 后才可用，属纯攻击面；想关就在 menuconfig 里关掉，导出时写得出 `is not set` |
| `CONFIG_OPENSSL_WITH_DEPRECATED=y` | `CONFIG_OPENSSL_ENGINE=y` 会 `select` 它，单独关掉会与 kconfig 冲突 |

镜像默认就是纯 HTTP——没有任何 `libustream` provider，uhttpd 没有 TLS 后端。想开 HTTPS 就在 menuconfig 里选 `luci-ssl-openssl`（或 `luci-ssl`），导出时那一行会自然出现在 `user.config` 里。
