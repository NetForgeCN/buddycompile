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

来源与固定 commit 见 `manifest/upstream.lock`。所有源码快照由 `scripts/pin-sources.py` 统一同步，release 二进制由 `pin-daeuniverse.py` / `pin-geodata.py` 同步。

## 关键设计

- **config 由你掌握**：本库不内置包选择。本地用 `menuconfig` 或导入自己的 config；在线用 `configs/user.config`（无此文件则跳过编译）。**日常同步/编译脚本**（`sync.sh` / `04-build.sh` / `update-build.sh`）逐字节保护现有 `.config`；例外是 config 类命令本身：`03-config.sh ... menuconfig|from|defconfig` 会按设计重写它，在线 `build.yml` 会把 `configs/user.config` 复制成 `.config` 再 `make defconfig`（会规范化，非逐字节照搬）。
- **下载字节一律固定 hash**：`pins/` 给二进制固定 tag + SHA-256，防供应链重传；源码已入库的包靠 `manifest/upstream.lock` 的固定 commit。注意区分两个阶段：**刷新阶段**（每日 `pin.yml` / 手动 pin 脚本）会访问上游 API 查最新；**构建阶段**从 `dl/` 或已入库快照取字节，不查 `latest`。`user.config` 里勾选的 nexttrace-core / oxidns-core 在构建期按其固定 hash 下载，不是访问 `latest`；但部分 vendored 包**运行时**（在路由器上）仍有自己的更新逻辑，这不受本库 pins 约束。
- **上游源全部可刷新**：6 组源码 vendored 包（nexttrace / openappfilter / oxidns / lucky / hevsocks5 / pulse）由 `pin-sources.py` 同步上游 branch HEAD——分支名写在脚本的 `SOURCES` 表中，`manifest/upstream.lock` 记录同步到的 commit；daeuniverse 官方 apk vendored 在 `vendor/`，geodata 规则固定 tag。三者都接在每日 `pin.yml` workflow 上，本地也可 `make pin` 手动跑。
- **prepare 注入**：`prepare.sh` 删官方 geodata、注入全部包、灌 `vendor/` 进 `dl/`、清包缓存。每次 `feeds update -a` 后都要重跑（sync/build 会自动调）。

## 一、新机器首次编译：从装依赖到出固件

前置：Ubuntu 24.04 / x86_64，≥16G 内存、≥60G 磁盘、有网络。以下命令全部在编译机的 `<kit-dir>` 执行，脚本内部自动切到 `<openwrt-dir>`。

```sh
cd <kit-dir>
git clone https://github.com/NetForgeCN/buddycompile.git && cd buddycompile   # 若还没有本库

sh scripts/build.sh --stage env                            # 1. 装依赖（幂等，不需要 OpenWrt 目录）
sh scripts/build.sh --stage sources <openwrt-dir>          # 2. clone OpenWrt+feeds、删官方 geodata、注入全部包
sh scripts/build.sh --stage config  <openwrt-dir> menuconfig  # 3. 选 Target=x86/64 与包，Save & Exit
sh scripts/build.sh --stage build   <openwrt-dir> 8        # 4. prepare → make download → make -j8
```

- 第 1+2 步可合并为 `sh scripts/build.sh --all <openwrt-dir>`（跑完停在 menuconfig 前）。
- 第 3 步也可导入现成 config：`sh scripts/build.sh --stage config <openwrt-dir> from /path/to/config`。
- 第 4 步失败会自动串行 `make -j1 V=s` 重试以暴露真实错误。

**产出目录**（`<openwrt-dir>/bin/targets/x86/64/`）：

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

单个 apk 包在 `bin/packages/x86_64/<feed>/`（如 `base/`、`packages/`）。

> 只重编（config 和源码都现成）：`sh scripts/build.sh --build <openwrt-dir> 8`。
> 想看详细日志：进 `<openwrt-dir>` 先 `make defconfig` 再 `make -j8 V=s`（**别在 `<kit-dir>` 跑 `make`**，那里只有包装目标，不会编译固件）。`defconfig` 不能省：注入包后包菜单会变，先用它把现有 `.config` 按当前包集规范化，否则失效符号会残留、新包的依赖也可能漏解。

## 二、上游有提交更新：本地同步到最新

**任何**上游更新都有确定路径，分三类，全部有脚本：

| 上游类型 | 刷新脚本 | 更新内容 |
|---|---|---|
| 源码快照（nexttrace / openappfilter / oxidns / lucky / hevsocks5 / pulse） | `python3 scripts/pin-sources.py` | 按 `manifest/upstream.lock` 的分支查 HEAD，变了就同步源码 + 改 manifest。`--check` 只看不写；`--only NAME` 只刷一个 |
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

**同步到编译机**：`sh scripts/sync.sh <openwrt-dir>` —— 它 `git pull` **本 buddycompile 库**、重新注入包、灌 vendor、重建菜单，且逐字节还原 `.config`。注意：workflow 只 push 到 GitHub，**不会推到编译机**，这一步不能省。`<openwrt-dir>` 本身不做 `git pull`：在 `<openwrt-dir>` 里跑 `git pull` 拉的是 OpenWrt 官方源码（与注入的第三方包无关），不是同步本库的命令。

## 三、一键同步 + 编译（不改 config）

**编译机**（只需 pull 权限，无需 push 凭据）：

```sh
cd <kit-dir>
sh scripts/build.sh --update <openwrt-dir> 8
# 等价：sh scripts/update-build.sh <openwrt-dir> 8
```

它做两件事：`sync.sh`（git pull 本库 → 注入包/灌 vendor → 重建菜单，`.config` 不变）→ `make download` + `make -j8` 出固件。上游更新由每日 workflow push 到 GitHub，编译机这条命令只负责拉取+编译，**不需要写仓库的权限**。

**有写权限的机器**（可选，想让"发现上游更新"也在同一条命令里）：

```sh
sh scripts/update-build.sh --refresh <openwrt-dir> 8
```

多出一步：先跑全部 pin 脚本刷新上游，有变化就 commit + push，再走上面的 sync + build。

两种模式全程**不改包选择**：没有 `.config` 直接报错退出，绝不替你选包；运行前后 `.config` 逐字节比对，被改动就自动还原。日常最省事：等 workflow 日更跑完后，在编译机执行第一条命令即可。

## 在线编译

把 config 放到 `configs/user.config` 并 push → Actions 运行 **Build x86_64 firmware** → 产物在 artifact `buddycompile-x86_64-firmware`。`configs/user.config.example` 只是样例，不会被 CI 使用。

## 校验与排错

```sh
sh scripts/verify.sh          # 静态校验：pin 格式、无重复包 basename、lucky/pulse 目录名、dae i18n、上游覆盖等
sh scripts/check-vendor.sh    # 校验 vendor 二进制 hash 与 pins 一致（只读，不产生改动）
python3 scripts/pin-sources.py --check   # 检查源码快照是否落后上游（不改文件）
```

- `prosody` 依赖警告、`weechat recursive dependency` 是 OpenWrt 官方 feed 自身问题，与本库无关，不影响编译。
- macOS 建议用 Linux 容器/虚拟机跑（OpenWrt 依赖大小写敏感文件系统和 GNU 工具）。
