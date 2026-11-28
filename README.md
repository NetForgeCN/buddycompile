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
| geodata | `v2ray-geoip`, `v2ray-geosite`, `v2ray-geosite-ir`(空存根) | 替换官方 `v2ray-geodata`，数据来自 `NetForgeCN/v2ray-rules-dat` 固定 tag |

来源与固定 commit 见 `manifest/upstream.lock`。

## 关键设计

- `pins/` 里只有固定 tag + SHA-256，构建期不访问 `latest`。`scripts/pin-*.py` 每天在 CI 里刷新 pin。
- `scripts/prepare.sh` 删除官方 `feeds/packages/net/v2ray-geodata`，注入本库同名替换包，并清理 OpenWrt 缓存。**每次 `feeds update -a` 之后都要重跑**。
- 替换包保留 `PROVIDES:=@v2ray-geodata @xray-geodata @xray-geoip`，所以 honk/dae 的依赖不会断。
- daeuniverse 的 apk 是 ADB 格式，由 OpenWrt 自带的 apk-tools 3.0.5 host build 解包，只是读容器，不是上游编译工具链。

## 编译配置：以你的 config 为准

本库**不内置任何包选择**。编译用的 OpenWrt `.config` 由你提供：

- 放到仓库固定路径 `configs/user.config`，或
- 本地编译时通过 `scripts/build-local.sh <openwrt目录> <你的config路径>` 传入。

`configs/user.config.example` 只是一份参考样例（**不会被 CI 使用**），可按你的需要改。`make defconfig` 只补齐依赖项，不会替换你勾选的包。

**没有 `configs/user.config` 时，在线编译会自动跳过**（只跑组件静态检查），不会拿任何预设清单编译。

## 在线编译

1. 把你处理好的 `.config` 放到 `configs/user.config` 并 push（或手动触发 workflow 前确保该文件已提交）。
2. Actions 检测到该文件后运行 **Build x86_64 firmware**；`check-config` 步骤确认存在才进入编译。
3. 产物在 workflow 的 `buddycompile-x86_64-firmware` artifact 中，含固件镜像、所有 ipk/apk 包和 `SHA256SUMS`。

## 本地编译

```sh
git clone --depth 1 --branch v25.12.6 https://github.com/openwrt/openwrt.git
# 把你的 config 放到 configs/user.config，然后：
./buddycompile/scripts/build-local.sh "$PWD/openwrt"
# 或显式指定 config：
./buddycompile/scripts/build-local.sh "$PWD/openwrt" /path/to/your.config
```

脚本会自动完成 `feeds update` → `prepare.sh`（删官方 geodata 并注入本库包）→ `feeds install` → 再次 `prepare.sh` → 应用你的 config → `make defconfig` → 编译。没有 config 时脚本直接报错退出，不会编译。

macOS 上建议在 Linux 容器里跑同一套命令，避免 OpenWrt 对大小写敏感文件系统和 GNU 工具的依赖问题。

## lucky：以 package 方式安装

`luci-app-lucky` 与核心包 `lucky` 都是普通 OpenWrt 包：

```sh
# menuconfig: LuCI -> Applications -> luci-app-lucky
make package/lucky/compile V=s
make package/lucky/luci-app-lucky/compile V=s
```

编译产物在 `bin/packages/x86_64/`，安装：

```sh
opkg install lucky_*.ipk luci-app-lucky_*.ipk luci-i18n-lucky-zh-cn_*.ipk
# 25.12 的 apk 系统：
apk add --allow-untrusted lucky-*.apk luci-app-lucky-*.apk luci-i18n-lucky-zh-cn-*.apk
```

`+lucky` 是硬依赖，勾选界面必然带上核心。核心二进制在编译期写入固件，开机没有任何下载动作。版本和 13 个架构的 SHA-256 固定在 `package/lucky/lucky/Makefile`，由每日 CI 刷新；要固定版本就停掉上游仓库的 `bump.yml`。

## 校验

```sh
sh scripts/verify.sh
```

检查项包括：官方 geodata 已移除、虚拟依赖保留、pin 格式正确、没有构建期 `latest`、daeuniverse 包内没有编译工具链痕迹。
