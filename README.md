# buddycompile

OpenWrt 25.12.6 / x86_64 编译库。所有组件都是 `package/` 形态，支持 GitHub Actions 在线编译和本地编译。

> **本地编译不需要上游工具链。** 本库不编译 daeuniverse 的源码：honk 与 dae 直接重打包官方
> `openwrt-25.12.6` 的 x86_64 apk（`Build/Compile` 是空的，只用宿主 `apk extract` 读容器再拷 payload）。
> 上游文档里那些「编译期要什么」在本库**全部作废**，`01-env.sh` 既不安装也不检查：
>
> | 上游组件 | 上游要的依赖 | 本库 |
> | --- | --- | --- |
> | honk-core | Rust、zig、bpf-linker、cargo-zigbuild、clang、llvm、file | 不装 |
> | dae（kdae） | Go 1.26.10+（或 `GOTOOLCHAIN=auto`）、clang、`llvm-strip`、file | 不装 |
>
> 宿主要装的只有一行：`bzip2 g++ gawk gcc git glibc-source libncurses-dev make unzip ccache`
> （`sh scripts/build.sh --stage env` 装这一行并校验）。**已实测**（2026-12-03）：不装 clang/llvm/file、
> 不装 Rust/zig/Go，从 `make[2] checksum` 一路到 `images in bin/targets/` 全部通过，所以这条清单就是
> 最终版，`01-env.sh` 里不再保留「待定」的注释项。同理，nexttrace core、oxidns core、lucky 也是直接
> 取上游已编好的二进制，不触发 Go/C/Rust 交叉编译。
>
> 上游工具链只在**上游自己的 CI**里存在：`pin-daeuniverse.py` 从 QiuSimons 的 release 里取资产，
> 取回来的是成品。要换版本，改 `pins/daeuniverse.mk` 的 tag（或跑一次 pin 脚本）即可，本机不需要
> 为它准备任何编译器。

文档分两块：**第一部分是介绍**（定位、包清单、设计约束），**第二部分是操作**（怎么编、怎么刷上游、
怎么发布），最后是附录（config 陷阱、已知噪音）。

**路径约定**：`<kit-dir>` = 本仓库目录（你 clone 出来的名字，下文示例用 `buddycompile`），也是所有命令的执行目录。OpenWrt 源码树放在**库外**，默认是它的**同级兄弟目录**：

```
<parent>/
├── buddycompile/     # 本库
└── openwrt/          # OpenWrt 源码树（源码约 2G，编完约 19G）
```

所以路径参数一律写 `../openwrt`。`build.sh` 会先 `cd` 到 `<kit-dir>`，相对路径因此**总是相对库目录**，在哪个 shell 里敲都一样。

> **为什么不放在库内**：`openwrt/` 自带 `.git`，一旦被 `git add -f`（或忽略规则哪次被改掉）就会以 gitlink 形式进仓库，二进制/上游源码也会被一起扫进去。`.gitignore` 里的 `/openwrt/` 只是第二道保险——`02-sources.sh` 现在**直接拒绝**在库内创建源码树，误敲 `--stage sources openwrt` 会立刻报错并给出正确命令，不会先 clone 出 2G 再让你清理。

`../openwrt` 与 `~/openwrt` 都可行，本库默认选前者：它不含用户名/家目录假设，clone 到任何路径都成立，也不会因为用别的账号执行就指到别处（`~` 只在交互 shell 展开，写进脚本或加引号就不展开）。想要一个固定的机器级位置时再换成绝对路径（如 `~/openwrt`），但同一条流水线里请始终用同一个写法。全库脚本只接收路径参数，不含机器特定绝对地址。

---

## 第一部分：介绍

### 1.1 本库在做什么

OpenWrt 官方源码树 + 本库的包与固定 pin，构成一个可复现的固件。本库**不是** OpenWrt fork，也不自带
内核补丁大礼包，它只做三件事：

1. **注入包**：把 `package/` 下的 LuCI 应用与核心程序塞进 `<openwrt>/package/`；
2. **固定字节**：每个二进制要么来自入仓的源码快照，要么来自 `vendor/` 里的上游 apk，要么按
   `pins/*.mk` 的 tag + SHA-256 下载，构建期不查 `latest`；
3. **规范化 config**：保留 `make defconfig` 的结果，让新增的依赖 `select` 能落进 `.config`。

组件只有三种形态，按「谁的代码」划分：

| 形态 | 成员 | 构建期发生什么 |
|---|---|---|
| 源码快照入仓 | nexttrace（前端）、oxidns、lucky、hevsocks5、pulse | 直接编译已入仓的源码，不联网取上游 |
| 官方 apk 重打包 | daeuniverse（`luci-app-daeuniverse` / `honk` / `dae` / i18n） | `apk extract` 解包，payload 原样拷入固件 |
| 官方预编译二进制 | nexttrace core、oxidns core、lucky、geodata 规则 | 按 pin 的 SHA-256 下载，解包/落盘 |

**为什么强调不编译 honk**：honk 上游用 zig 构建（自带交叉编译与 libc 选择），dae 用 Go 生成 CO-RE
eBPF 对象。若在本库从源码构建，就要把 zig 版本、Go 版本、clang/llvm 版本、内核 BTF 全部对齐，任何
一环漂移都会产出跑不起来的二进制。重打包方案把这段风险整体转移给上游 release：上游已经用固定的
工具链编好、并在 25.12.6 上验证过，本库只负责搬运与校验哈希。

### 1.2 包含的包

| 组 | 包 | 构建方式 |
|---|---|---|
| nexttrace | `luci-app-open_nexttrace`, `open-nexttrace-core` | 前端原样打包；核心用上游预编译 ELF，hash 固定 |
| daeuniverse | `luci-app-daeuniverse`, `honk`, `dae`, `luci-i18n-daeuniverse-zh-cn` | 只重打包官方 25.12.6 x86_64 apk，不装 Rust/zig/Go/BPF 工具链；解包后不打任何本地补丁，payload 与上游逐字节一致 |
| oxidns | `luci-app-oxidns`, `oxidns-core`, `oxidns-rules-baseline` | 官方 core + 规则归档，hash 固定 |
| lucky | `luci-app-lucky`, `lucky` | 官网静态二进制，hash 固定 |
| hevsocks5 | `luci-app-hevsocks5` | 纯 LuCI，依赖官方 feed 的 `hev-socks5-server` |
| pulse | `luci-app-pulse`（含 zh_Hans/ko 语言） | 纯 LuCI 自持源码快照，不再跟随 openwrt-suite；安装脚本固定 tag + 写死 hash |
| geodata | `v2ray-geoip`, `v2ray-geosite`, `v2ray-geosite-ir`(空存根) | 替换官方 `v2ray-geodata`，数据来自 `NetForgeCN/v2ray-rules-dat` 固定 tag |

来源与固定 commit 见 `manifest/upstream.lock`。4 组跟随上游的源码快照由 `scripts/pin-sources.py` 同步；
pulse 为**本库自持**（不查上游）；release 二进制由 `pin-daeuniverse.py` / `pin-geodata.py` 同步。
OpenAppFilter 已移除：上游为第三方库且两处 root 命令注入未修，本固件不再集成。

### 1.3 关键设计

- **config 由你掌握，但依赖变更会被补齐**：本库不内置包选择。本地用 `menuconfig` 或导入自己的 config；在线用 `configs/user.config`（无此文件则跳过编译）。所有入口（`sync.sh` / `04-build.sh` / `03-config.sh` / `build.yml`）都统一为「保留 `make defconfig` 的结果」：这是唯一能把新依赖（包 Makefile 里 `DEPENDS:=+foo` 生成的 kconfig `select`）写进 `.config` 的机制。差别只在于**是否报告差异**——`sync.sh` / `04-build.sh` 会逐条打印每个被翻转的符号（`scripts/lib-config.sh`），转成 `is not set` 的会额外 WARNING 提示用 `03-config.sh menuconfig` 复核，并把 defconfig 前的副本留在磁盘上；`03-config.sh ... from` 会先把你的文件复制成 `.config` 再 defconfig，因此不会丢符号。历史教训：旧版在这里「逐字节还原」`.config`，把 `luci-app-oxidns` 新增的 `+coreutils-stat` 静默丢掉，产出过没有 `stat` 的固件。
- **下载字节一律固定 hash**：`pins/` 给二进制固定 tag + SHA-256，防供应链重传；源码已入库的包靠 `manifest/upstream.lock` 的固定 commit。注意区分两个阶段：**刷新阶段**（每日 `pin.yml` / 手动 pin 脚本）会访问上游 API 查最新；**构建阶段**从 `dl/` 或已入库快照取字节，不查 `latest`。`user.config` 里勾选的 nexttrace-core / oxidns-core 在构建期按其固定 hash 下载，不是访问 `latest`；但部分 vendored 包**运行时**（在路由器上）仍有自己的更新逻辑，这不受本库 pins 约束。
- **可刷新的上游源与自持源分开**：4 组源码包（nexttrace / oxidns / lucky / hevsocks5）由 `pin-sources.py` 同步上游 branch HEAD；pulse 自持在本库、不跟随任何上游；daeuniverse 官方 apk vendored 在 `vendor/`，geodata 规则固定 tag。三类都接在每日 `pin.yml` workflow 上，本地也可 `make pin` 手动跑。
- **prepare 注入**：`prepare.sh` 删官方 geodata、注入全部包、灌 `vendor/` 进 `dl/`、清包缓存。每次 `feeds update -a` 后都要重跑（sync/build 会自动调）。
- **可复现构建**：`SOURCE_DATE_EPOCH` 取本库当前提交时间、`GZIP=-n` 去掉归档里的时间戳与文件名，因此**同一提交重复构建的镜像字节一致**。`scripts/04-build.sh` 与 CI 共用 `scripts/lib-repro.sh`（CI 经 `scripts/repro-env.sh` 写进 `$GITHUB_ENV`）。要复验旧镜像，显式传 `SOURCE_DATE_EPOCH=<当时的提交时间>` 即可。
- **OpenWrt 源码按 commit 固定**：`pins/openwrt.mk` 记录 `OPENWRT_TAG` 与 `OPENWRT_COMMIT`，CI（`build.yml`）和本地（`02-sources.sh`）都只经 `scripts/openwrt-source.sh` 取源码：它 clone 该 tag，再比对 `HEAD` 与 pin 的 commit，不一致就硬失败并提示去复核。上游出现「同 tag 重发」时，构建会停下来，而不是悄悄编译另一份源码。
- **pin 刷新是事务式的**：三个 `pin-*.py` 都先把产物落到 `.pin-staging-*`（与目标同文件系统），全部下载 + 校验通过后才用 `os.replace` 原子发布（`scripts/lib_atomic.py`）。任一资产失败则整批回滚：**被替换的旧内容会先备份到 staging，回滚时原样搬回**，不会出现「新二进制配旧哈希」、「包树是 commit B、manifest 写 commit A」，也不会出现「回滚把旧 pin 文件直接删掉」。如果连回滚都失败（磁盘满、权限），staging 目录会被**保留**并打印路径——那里面是旧内容的唯一副本，删掉就把可恢复的故障变成数据丢失。删除多余旧 apk 放在提交之后——宁可留个无害的旧文件，也不冒误删的风险。

---

## 第二部分：操作

### 一、新机器首次编译：从装依赖到出固件

前置：Ubuntu 24.04 / x86_64，≥16G 内存、≥60G 磁盘、有网络。以下命令全部在编译机的 `<kit-dir>` 执行；OpenWrt 源码树是它的**兄弟目录** `../openwrt`（不存在时第 2 步会自己 clone 出来）。

```sh
git clone https://github.com/NetForgeCN/buddycompile.git && cd buddycompile \
  && echo "== 本库已就位：$(pwd)，下一步装依赖"

sh scripts/build.sh --stage env                        # 1. 装依赖（幂等，不需要 OpenWrt 目录）
sh scripts/build.sh --stage sources ../openwrt         # 2. clone OpenWrt+feeds、删官方 geodata、注入全部包
sh scripts/build.sh --stage config  ../openwrt menuconfig  # 3. 选 Target=x86/64 与包，Save & Exit
sh scripts/build.sh --stage build   ../openwrt 8 && cd ../openwrt/bin/targets/x86/64
                                                       # 4. 内核片段 → 下载 → make -j8，完工后进固件目录
```

每条 `build.sh` 命令一启动就打出一段中文说明，不用回来翻文档：

```
== buddycompile 编译助手 ==
   本次执行：第 4 步（共 4 步）：写入内核配置片段 → 下载源码 → 并行编译固件
   源码树：../openwrt
   开始时间：2026-12-03 19:41:02
```

之后的每一步都会带上自己的耗时（`耗时（下载源码）：2 分 41 秒`），末尾打印固件目录、镜像清单、可直接粘贴
的 `cd` 命令，以及 ccache 命中率（见下）。**OpenWrt 自己 `make` 的输出仍是英文**，那是上游的，不改。

- `../openwrt` 是相对**本库目录**解析的（`build.sh` 先 `cd` 到这里），不是相对你敲命令的位置；四面命令必须用同一个写法。想用固定位置就把这四处一起换成绝对路径（如 `~/openwrt`）。
- 源码树**不允许**放在库内：`02-sources.sh` 检测到目标位于 `<kit-dir>` 之下会直接报错，并提示改成 `../openwrt`。原因见上文「为什么不放在库内」（2G 源码 + 自带 `.git`，一次 `git add -f` 就会进仓库）。
- **别在 `<kit-dir>` 跑 `git clean -xdf`**：它只保护库内文件，清不掉兄弟目录，但会删掉 `.config` 备份等本地状态。
- 第 4 步会自动把三项固定内核片段写入 `<openwrt>/target/linux/x86/config-<版本>`：`CONFIG_NETKIT=y`、`# CONFIG_X86_NATIVE_CPU is not set`、`# CONFIG_X86_SGX is not set`。这是内核 `oldconfig` 的非交互补丁：新符号提前写死，构建时不会再停下来问。变更状态写入 `<openwrt>/.buddy-diy-state.env`；`KERNEL_CHANGED=1` 时会先执行 `make target/linux/clean`，确保旧内核缓存不会盖掉新配置。要改清单请改 `scripts/kernel-config.sh` 中的固定 `set --`。
- 第 1+2 步可合并为 `sh scripts/build.sh --all ../openwrt`（跑完停在 menuconfig 前）。
- 第 3 步也可导入现成 config：`sh scripts/build.sh --stage config ../openwrt from configs/user.config`——相对路径同样相对库目录，所以直接写仓库里的文件就行。
- 第 4 步失败会自动串行 `make -j1 V=s` 重试以暴露真实错误。
- 第 4 步跑完会打印固件目录的**相对路径**（默认 `../openwrt/bin/targets/x86/64/`）、里面的镜像清单和一行
  `cd ../openwrt/bin/targets/x86/64`。脚本是独立进程，改不了你当前 shell 的目录，所以 `cd` 以可粘贴的形式
  给出；想一步到位就把命令写成 `sh scripts/build.sh --stage build ../openwrt 8 && cd ../openwrt/bin/targets/x86/64`。

**产出目录**（`../openwrt/bin/targets/x86/64/`）：

```
bin/targets/x86/64/
├── openwrt-x86-64-generic-squashfs-combined-efi.img.gz   # 可写 U 盘/虚拟机启动的主镜像
├── openwrt-x86-64-generic-squashfs-rootfs.img.gz
├── openwrt-x86-64-generic-kernel.bin
├── openwrt-x86-64-generic.rootfs.tar.gz
├── openwrt-x86-64-generic.manifest                       # 实际打进固件的包清单
├── sha256sums                                            # 全部产物校验和
└── profiles.json / *.buildinfo
```

单个 apk 包在 `<openwrt>/bin/packages/x86_64/<feed>/`（如 `base/`、`packages/`）。

> 只重编（config 和源码都现成）：`sh scripts/build.sh --build ../openwrt 8`。
> 想看详细日志：进 `../openwrt` 先 `make defconfig` 再 `make -j8 V=s`（**别在 `<kit-dir>` 跑 `make`**，那里只有包装目标，不会编译固件）。`defconfig` 不能省：注入包后包菜单会变，先用它把现有 `.config` 按当前包集规范化，否则失效符号会残留、新包的依赖也可能漏解。

**耗时与 ccache**：`sources`（feeds update / feeds install）、`build`（defconfig / 下载 / tools/install / 编译）、
`sync`（git pull / 注入 / defconfig）每一段都会打印 `耗时（…）：X 分 Y 秒`，末尾再给一次总计，慢在哪一步一目了然。
编译结束还会打印 ccache 统计：

```
== ccache 统计（缓存目录 /home/wrt/openwrt/.ccache）
   命中 15925 次 / 可缓存调用 45687 次（命中率 34.9%）
   缓存占用 2.3 / 5.0 GiB
   完整统计：CCACHE_DIR=/home/wrt/openwrt/.ccache /home/wrt/openwrt/staging_dir/host/bin/ccache --show-stats
```

它读的是 OpenWrt 自己那套 ccache（`staging_dir/host/bin/ccache`，缓存目录由 `CONFIG_CCACHE_DIR` 决定，
默认 `<openwrt>/.ccache`），不是宿主 `~/.ccache`；`CONFIG_CCACHE` 没开时直接说明「本次没走缓存」，不会拿别的
构建的数字充数。CI 里也有同样一步（`显示 ccache 统计`，`if: always()`），失败时也能看到命中率。

### 二、上游有提交更新：本地同步到最新

**任何**上游更新都有确定路径，分三类，全部有脚本：

| 上游类型 | 刷新脚本 | 更新内容 |
|---|---|---|
| 源码快照（nexttrace / oxidns / lucky / hevsocks5） | `python3 scripts/pin-sources.py` | 按 `manifest/upstream.lock` 的分支查 HEAD，变了就同步源码 + 改 manifest。`--check` 只看不写；`--only NAME` 只刷一个。pulse 不在此列，改源码直接提交本库 |
| daeuniverse 官方 apk | `python3 scripts/pin-daeuniverse.py` | 下载 release 资产到 `vendor/`，算 hash、写 pins |
| geodata 规则 | `python3 scripts/pin-geodata.py` | 固定 tag 的 `geoip/geosite.dat` + SHA-256 |

手动刷新（有网机器，`<kit-dir>`）：

```sh
python3 scripts/pin-sources.py
python3 scripts/pin-daeuniverse.py
python3 scripts/pin-geodata.py
sh scripts/check-vendor.sh
git add -A && git commit && git push
```

GitHub 上的 **Refresh pins** workflow 每天（北京 10:17）自动做同样的事并 push；手动触发也可。判断更新是否真进本库，以**是否产生新 commit / vendor 文件名是否变化**为准：`pin-sources.py` 输出 `UPDATED`（有更新）或 `SAME`（无更新）；`pin-daeuniverse.py` 对选中的每个资产都会打印 `vendored`（无论新旧，因为每次都重新下载并校验 hash），所以它**不会**打印 `SAME`——要看资产文件名或 `pins/daeuniverse.mk` 是否变了。`pin-geodata.py` 同理固定打印 `pinned ...`。编译机的 `--update` 里 `git pull` 若显示 `Already up to date`，说明 workflow 尚未 push 新 commit。

**同步到编译机**：`sh scripts/sync.sh ../openwrt` —— 它 `git pull` **本 buddycompile 库**、重新注入包、灌 vendor、重建菜单，并对 `.config` 跑一次 `make defconfig` 保留结果（新增/丢失的包选择会逐条打印）。注意：workflow 只 push 到 GitHub，**不会推到编译机**，这一步不能省。源码树本身不做 `git pull`：在 `../openwrt` 里跑 `git pull` 拉的是 OpenWrt 官方源码（与注入的第三方包无关），不是同步本库的命令。

### 三、一键同步 + 编译（不改 config）

**编译机**（只需 pull 权限，无需 push 凭据）：

```sh
cd buddycompile
sh scripts/build.sh --update ../openwrt 8
# 等价：sh scripts/update-build.sh ../openwrt 8
```

它做两件事：`sync.sh`（git pull 本库 → 注入包/灌 vendor → 重建菜单 → `make defconfig` 规范化 `.config` 并打印差异）→ `make download` + `make -j8` 出固件。上游更新由每日 workflow push 到 GitHub，编译机这条命令只负责拉取+编译，**不需要写仓库的权限**。

注入包与 `defconfig` 只在 `sync.sh` 里各跑一次：第 4 步收到 `--synced` 就不再重复（`prepare.sh` 会清空 `tmp/info`，重复一次等于让 kconfig 把整棵包树重新解析一遍，而结果与前一分钟完全相同）。只有单独跑 `--stage build` / `--build` 时它才自己注入+规范化，因为那条路径前面没有 sync。

**有写权限的机器**（可选，想让"发现上游更新"也在同一条命令里）：

```sh
sh scripts/update-build.sh --refresh ../openwrt 8
```

多出一步：先跑全部 pin 脚本刷新上游，有变化就 commit + push，再走上面的 sync + build。

两种模式全程**不改包选择**：没有 `.config` 直接报错退出，绝不替你选包。`.config` 会按当前包集重新 `defconfig`（唯一能补上新依赖的机制），被翻转的符号全部打印；只有中途被 Ctrl-C/信号打断时才回滚成运行前的副本。日常最省事：等 workflow 日更跑完后，在编译机执行第一条命令即可。

### 四、在线编译（GitHub Actions）

把 config 放到 `configs/user.config` 并 push → Actions 运行 **Build x86_64 firmware** → 产物在 artifact `buddycompile-x86_64-firmware`。`configs/user.config.example` 只是样例，不会被 CI 使用。

只有可能改变产物的 push 才会排队构建（`configs/`、`package/`、`pins/`、`vendor/`、`manifest/`、`scripts/`、`Makefile`、`build.yml` 本身）；文档或无关 CI 改动不再白白占用两小时的 runner。进门还要过一道实质校验：`user.config` 必须含 `CONFIG_TARGET_x86_64=y`、且不是示例文件——「文件非空」不等于「能编出 x86_64 镜像」。

CI 带三级缓存，冷构建之后的 run 会显著变快：

| 缓存 | 内容 | key 绑定 |
|---|---|---|
| `dl` | 下载的源码包（OpenWrt 会按 `PKG_HASH` 逐个复核，旧条目不会被盲信） | OpenWrt commit + `user.config`/`pins/*.mk` 的 hash |
| `staging_dir` | 工具链与宿主工具（冷构建最耗时的部分） | OpenWrt commit + `user.config` hash + runner 镜像版本 |
| `ccache` | 编译对象缓存，上限 1G，`run_id` 滚动 | OpenWrt commit + `user.config` hash + runner 镜像版本 |

绑定的是 **commit 而不是 tag 字符串**：tag 被重发时不会误用上一份源码的工具链。runner 镜像版本进 key 也是必须的：`staging_dir` 里的宿主工具链接的是该镜像的 glibc，镜像一升级，旧工具链就跑不起来。`ccache` 的回退键同样落在同一 commit / 同一 config 内，不会因为「别的缓存更新」就捡错。构建失败时缓存仍会保存，下一次 run 从断点继续。

产物由 `scripts/collect-artifacts.sh` 收集：它把校验清单写到目录**外面**再搬进去（旧写法先创建空文件，`find` 又把该文件计入，于是清单里出现一条自我引用且哈希为空文件的值），并命名为 `SHA256SUMS.all`——OpenWrt 自己已经生成小写 `sha256sums`，在大小写不敏感的文件系统（macOS）上两者本来是同一个路径，会互相覆盖。写完还会自校验一遍才上传。

### 五、发布固件（Release）

artifact 只保留 30 天，想长期留存或按 tag 取固件就发 Release。**不重新编译**：发布任务直接取当次 build 上传的 artifact。

两种触发方式：

```sh
git tag v2026.11.30 && git push origin v2026.11.30   # 打 tag 即发布
```

或在 Actions 里手动跑 **Release firmware**（`tag` 留空则自动生成 `v<UTC 日期>-<短 sha>`）。发布当前 `main` 的 HEAD 时用这个入口，tag 会建在该 commit 上。

发布内容与 artifact 不同，由 `scripts/release-assets.sh` 裁剪：

| 发布 | 不发布 |
|---|---|
| `*combined-efi.img.gz`、`*kernel.bin`、`*rootfs.tar.gz`、`*.manifest`、`*.buildinfo`、`profiles.json`、上游 `sha256sums` | `packages/`（整条 apk feed，几百 MB、上千个文件） |
| `SHA256SUMS.release`（**只覆盖上面这些文件**，重新计算并自校验） | artifact 里的 `SHA256SUMS.all`（它列了 `packages/` 下的文件，跟着发布就会让每次正确下载都 `sha256sum -c` 失败） |

下载后核验：

```sh
sha256sum -c SHA256SUMS.release
```

权限模型：`build` job 保持 `contents: read`，只有 `publish` job 拿 `contents: write`，且它只做下载与上传、不跑构建代码。这不是洁癖——`build` 在每次 push `main` 时都会跑，若它也持有写权限，每个 step（包括第三方 action）都拿到了能改写仓库的 token。`verify.sh` 会断言「全仓库只有一处 `contents: write`」。

同名 tag 再发一次会**替换**该 release 的资产（`--clobber`）并更新说明，不会失败退出。

打 tag 但仓库里没有 `configs/user.config` 时，构建本身会被跳过，Release 也不会产生——发布任务依赖构建产物，不会拿旧 asset 凑数。

Release 说明里自动写入 commit、OpenWrt tag、config 的 sha256，以及复现方式：用 `SOURCE_DATE_EPOCH=<该提交时间>` 重编同一 commit 得到相同字节。

### 六、校验与排错

```sh
sh scripts/verify.sh          # 全量校验（含下面九个行为测试），CI 的 Static checks 跑的就是它
make test                     # 只跑行为测试
sh scripts/check-vendor.sh    # 校验 vendor 二进制 hash 与 pins 一致（只读，不产生改动）
python3 scripts/pin-sources.py --check   # 检查源码快照是否落后上游（不改文件）
sh scripts/repro-env.sh       # 查看本次构建将使用的 SOURCE_DATE_EPOCH / GZIP
```

`verify.sh` 里既有静态断言，也有**真正执行代码**的测试——grep 只能证明字符串还在，证明不了行为：

| 测试 | 证明什么 |
|---|---|
| `scripts/test-lib-atomic.py` | 事务发布：中途失败后**旧文件内容被恢复**（而不是被删掉）；回滚再失败时 staging 与备份被保留；commit 前不落盘 |
| `scripts/test-collect.sh` | 产物收集：清单不含自身、上游 `sha256sums` 未被覆盖、`profiles.json` 不会被漏掉、篡改的产物会让校验失败、空构建会报错 |
| `scripts/test-release-assets.sh` | 发布裁剪：`packages/` 与 artifact 的 `SHA256SUMS.all` 不进 Release、发布清单只包含实际上传的文件且能校验、无镜像时硬失败、拒绝 `OUT == SRC` 与 `/` 这类会删错目录的入参 |
| `scripts/test-openwrt-pin.sh` | 源码 pin：tag 被重发到别的 commit 时**必须失败**，短 sha / 缺失 pin 文件也必须失败 |
| `scripts/test-sync-restore.sh` | `sync.sh` 的 `.config`：defconfig 中途失败时**截断的配置被旧内容换回**；成功时**保留 defconfig 结果**（否则依赖 `select` 会丢）、并把差异打出来 |
| `scripts/test-cp-shim.sh` | 宿主 `cp` 垫片：装不上时 **`prepare.sh` 必须失败并指出是宿主工具链**；能装上时替换掉 `staging_dir/host/bin/cp` 且重复执行幂等；**非 uutils 主机（不需要垫片）不能被误判为失败** |
| `scripts/test-defconfig-noise.sh` | kconfig 的上游元数据噪音：绿路径下**控制台一个字都不提**、全文仍写进 `.buddy-defconfig.log`；真失败时**全文必须打出来**且截断的 `.config` 必须还原 |
| `scripts/test-sources-guard.sh` | 源码树位置：库内目标在 clone **之前**被拒、不创建任何目录；`../openwrt` 被绝对化后克隆到兄弟目录；banner 必须打印解析后的绝对路径 |
| `scripts/test-config-path.sh` | `03-config.sh from`：相对路径按「你敲命令的目录」解析、绝对路径仍可用、缺文件时硬失败并打出解析后的绝对路径 |
| `scripts/test-report.sh` | 构建报告：固件目录渲染成 `../openwrt/bin/targets/x86/64`（而不是机器相关的绝对路径）、只列镜像不列目录、耗时格式、ccache 命中率/占用/缓存目录都取自**源码树自己的**那份 |

Python 依赖：pin 脚本与 `lib_atomic.py` 需要 **Python ≥ 3.9**（`Path.is_relative_to`），版本不符时会在 import 阶段直接报错说明，而不是抛出难以定位的 `AttributeError`。

---

## 附录

### config 里几个「看着像残留、其实不能删」的选项

`configs/user.config` 里这几项是有意为之，动手前先看理由：

| 选项 | 为什么保留 |
|---|---|
| `CONFIG_DEVEL=y` | OpenWrt 把 ccache 开关挂在它下面（`config CCACHE ... if DEVEL`）。删掉 `DEVEL` 后 `CONFIG_CCACHE=y` 会变成无效符号，缓存静默失效 |
| `CONFIG_KERNEL_DEBUG_INFO_BTF=y` | dae 的 eBPF 程序是 CO-RE，需要内核 BTF（`/sys/kernel/btf/vmlinux`）。关掉后 dae 的 BPF 模式起不来 |
| `CONFIG_OPENSSL_WITH_{IDEA,MDC2,SEED,WHIRLPOOL}=y` | 当前开着（`menuconfig` 在非 small-flash 目标上写出的默认值）。它们只在安装了可选的 `libopenssl-legacy` 后才可用，属纯攻击面；想关就在 menuconfig 里关掉，导出时这行会变成 `# ... is not set`（默认是 y，所以差异集写得出） |

`configs/user.config` 是 `scripts/diffconfig.sh` 的导出，**只写与默认值不同的行**。所以不要指望它记录“某个符号保持默认”这种决策——那种行每次重新导出都会消失。需要强制的东西放在构建脚本里（`scripts/kernel-config.sh` 的内核片段就是例子），或者放在 `<openwrt>/.config` 生成之后校验，而不是要求导出文件里有一行。

顺带说明：镜像默认就是纯 HTTP——没有任何 `libustream` provider，uhttpd 没有 TLS 后端。想开 HTTPS 就在 menuconfig 里选 `luci-ssl-openssl`（或 `luci-ssl`），导出时那一行会自然出现在 `user.config` 里。

`CONFIG_OPENSSL_WITH_DEPRECATED=y` 与 `CONFIG_OPENSSL_ENGINE=y` 一起保留：`OPENSSL_ENGINE` 会 `select` 前者，关掉会与 kconfig 冲突。

### 已知噪音与环境提示

- `prosody` 依赖警告、`weechat recursive dependency` 是 OpenWrt 官方 feed 自身问题：每次 `make defconfig` 都会
  打印，但**不影响编译**（v25.12.6 实测 `defconfig` 退出码 0、`.config` 字节不变）。本库的做法是把这两个流一起
  写进 `<openwrt>/.buddy-defconfig.log`，控制台**一个字都不说**——既不是错误，也就没有需要你处理的东西；
  想看原文就 `cat ../openwrt/.buddy-defconfig.log`。
- 编译期间的中文提示只覆盖**本库脚本**；OpenWrt 自己 `make` 的输出保持英文原样（翻译它会破坏上游报错的可检索性）。
- macOS 建议用 Linux 容器/虚拟机跑（OpenWrt 依赖大小写敏感文件系统和 GNU 工具）。
