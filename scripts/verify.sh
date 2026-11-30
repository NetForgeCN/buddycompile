#!/bin/sh
# Static checks before publishing. Called by CI and by `make verify`.
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
cd "$KIT_DIR"
fail=0
# Run each check in a subshell: an `exit 1` inside a check body (e.g. from a
# shell loop) must mark THAT check failed, not abort verify.sh and hide the
# remaining results. No eval: pass a command string to `sh -c`.
check() { if sh -c "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

check "geodata pins are 64-hex" \
  "grep -Eq '^GEOIP_SHA256:=[0-9a-f]{64}$' pins/rules-dat.mk && grep -Eq '^GEOSITE_SHA256:=[0-9a-f]{64}$' pins/rules-dat.mk"
check "geodata package points at NetForgeCN" \
  "grep -q 'NetForgeCN/v2ray-rules-dat' package/net/v2ray-geodata/Makefile"
check "virtual provides preserved" \
  "grep -q 'PROVIDES:=@v2ray-geodata @xray-geodata @xray-geoip' package/net/v2ray-geodata/Makefile"
check "no build-time latest URL" \
  "! find package -name Makefile -exec grep -l 'releases/latest' {} + | grep -q ."
check "daeuniverse pins complete" \
  "for k in LUCI I18N HONK DAE; do grep -Eq '^DAEU_HASH_'\$k':=[0-9a-f]{64}$' pins/daeuniverse.mk || exit 1; done"
check "daeuniverse versions are apk-safe (numeric segments, no -rN)" \
  "for k in LUCI I18N HONK DAE; do v=\$(grep '^DAEU_VERSION_'\$k':=' pins/daeuniverse.mk | cut -d= -f2); echo \"\$v\" | grep -Eq '^[0-9]+(\.[0-9]+)*$' || exit 1; done"
check "daeuniverse binaries vendored" \
  "sh scripts/check-vendor.sh"
check "no build-time upstream release URL" \
  "! grep -Rq 'releases/download' package/daeuniverse --include=Makefile"
check "daeuniverse has no local compile toolchain" \
  "! grep -R -E 'cargo|zig|bpf-linker|go generate' package/daeuniverse --include=Makefile | grep -q ."
check "four daeuniverse Makefiles present" \
  "test -f package/daeuniverse/luci-app-daeuniverse/Makefile && test -f package/daeuniverse/i18n/Makefile && test -f package/daeuniverse/honk/Makefile && test -f package/daeuniverse/dae/Makefile"
# OpenWrt include/scan.awk deduplicates scanned package dirs by basename. Two
# package Makefiles in dirs sharing a basename means one is silently dropped
# from menuconfig (this happened to luci-app-lucky/lucky). Only Makefiles that
# actually call BuildPackage/KernelPackage are scanned; kmod src/ Makefiles
# are not, so exclude those.
check "no duplicate scanned package basenames" \
  "test -z \"\$(find package -name Makefile -exec grep -lE 'call (BuildPackage|KernelPackage)' {} \; | xargs -n1 dirname | xargs -n1 basename | sort | uniq -d)\""
check "lucky frontend dir is luci-app-lucky, core nested inside" \
  "test -f package/luci-app-lucky/Makefile && test -f package/luci-app-lucky/lucky/Makefile && test ! -e package/lucky"
check "pulse self-hosted snapshot present with correct dir name" \
  "test -f package/luci-app-pulse/Makefile && test ! -e package/pulse && test -x package/luci-app-pulse/generate-version.sh && test -f package/luci-app-pulse/install.sh && grep -q 'include \$(TOPDIR)/feeds/luci/luci.mk' package/luci-app-pulse/Makefile"
check "pulse snapshot is self-hosted (no live upstream sync)" \
  "grep -Fq 'package/luci-app-pulse <- self-hosted' manifest/upstream.lock && ! grep -q '\"pulse\"' scripts/pin-sources.py"
check "daeuniverse i18n follows LuCI language selection" \
  "grep -q 'DEFAULT:=LUCI_LANG_zh_Hans||(ALL&&m)' package/daeuniverse/i18n/Makefile && grep -q 'SUBMENU:=5. Translations' package/daeuniverse/i18n/Makefile"
check "daeuniverse pins mirror package pins" \
  "cmp -s pins/daeuniverse.mk package/daeuniverse/pins.mk"
check "geodata pins mirror package pins" \
  "cmp -s pins/rules-dat.mk package/net/v2ray-geodata/pins.mk"
# Assert every vendored source repo individually: an OR chain (or a bare
# "count >= 5") passes even if one real mapping was deleted and replaced by a
# duplicate. Each repo must appear as an independent literal.
for repo in haohaoget/luci-app-open_nexttrace \
            NetForgeCN/luci-app-oxidns NetForgeCN/luci-app-lucky \
            NetForgeCN/luci-app-hevsocks5; do
  check "pin-sources covers $repo" \
    "grep -Fq '\"$repo\"' scripts/pin-sources.py"
done
check "all four source mappings present in pin-sources" \
  "test \$(grep -cE '^    \"[a-z0-9]+\": \(' scripts/pin-sources.py) -eq 4"
# All four dae Makefiles must reference the variable pins actually defines;
# a stale $(DAEU_BASE) silently disables download when vendor/ is missing.
check "dae Makefiles use the defined upstream base variable" \
  "test \$(grep -lF 'PKG_SOURCE_URL:=\$(DAEU_UPSTREAM_BASE)' package/daeuniverse/*/Makefile | wc -l) -eq 4 && grep -Fq 'DAEU_UPSTREAM_BASE:=' pins/daeuniverse.mk"
check "oxidns source snapshot present and pinned" \
  "test -f package/oxidns/Makefile && grep -Eq '^package/oxidns <- NetForgeCN/luci-app-oxidns@[0-9a-f]{40} ' manifest/upstream.lock"
check "oxidns prewarmer uses dig via bind-dig hard dependency" \
  "grep -q '+bind-dig' package/oxidns/Makefile && grep -q 'dig +time=' package/oxidns/root/usr/libexec/oxidns-prewarm && ! grep -q 'nslookup' package/oxidns/root/usr/libexec/oxidns-prewarm"

# Ordering guard: prepare.sh changes the package set (added/removed packages),
# so every make target that CONSUMES .config must run `make defconfig` first.
# Without it, stale symbols leak into menuconfig and new package dependencies
# are missing from download/build. Check each entry point's producer line is
# before its consumer line.
cfg_order_ok=1
for spec in \
  'scripts/03-config.sh|make defconfig|make menuconfig' \
  'scripts/04-build.sh|make -j1 defconfig|download' \
  '.github/workflows/build.yml|make defconfig|download' \
  'scripts/04-build.sh|scripts/kernel-config.sh|download' \
  '.github/workflows/build.yml|Apply kernel config fragments|Download sources'; do
  file=${spec%%|*}
  rest=${spec#*|}
  producer=${rest%%|*}
  consumer=${rest#*|}
  pline=$(grep -nF "$producer" "$file" | head -1 | cut -d: -f1)
  cline=$(grep -nF "$consumer" "$file" | tail -1 | cut -d: -f1)
  if [ -z "$pline" ] || [ -z "$cline" ] || [ "$pline" -ge "$cline" ]; then
    cfg_order_ok=0
  fi
done
check "config consumers run defconfig first" "test '$cfg_order_ok' -eq 1"
check "kernel config fragment patcher is complete" \
  "test -x scripts/kernel-config.sh && grep -Fq 'CONFIG_NETKIT=y' scripts/kernel-config.sh && grep -Fq '# CONFIG_X86_NATIVE_CPU is not set' scripts/kernel-config.sh && grep -Fq '# CONFIG_X86_SGX is not set' scripts/kernel-config.sh && grep -Fq 'KERNEL_CHANGED' scripts/kernel-config.sh && grep -Fq 'target/linux/clean' scripts/04-build.sh && grep -Fq 'target/linux/clean' .github/workflows/build.yml"

# --- pin scripts publish atomically ---------------------------------------
# Every pin script must stage, then commit: a refresh that dies halfway used to
# leave a new binary next to an old hash, or a package tree from commit B beside
# a manifest claiming commit A.
check "pin scripts publish through the atomic staging helper" \
  "test -f scripts/lib_atomic.py && for s in scripts/pin-sources.py scripts/pin-daeuniverse.py scripts/pin-geodata.py; do grep -q 'from lib_atomic import Stage' \"\$s\" || exit 1; grep -q 'stage.commit()' \"\$s\" || exit 1; done"

# --- reproducible builds ---------------------------------------------------
check "reproducible build env wired into 04-build.sh and CI" \
  "test -f scripts/lib-repro.sh && test -x scripts/repro-env.sh && grep -q 'lib-repro.sh' scripts/04-build.sh && grep -q 'repro_init' scripts/04-build.sh && grep -q 'repro-env.sh' .github/workflows/build.yml && grep -q 'SOURCE_DATE_EPOCH' scripts/lib-repro.sh && grep -q 'GZIP' scripts/lib-repro.sh"

# --- CI caching ------------------------------------------------------------
check "CI caches dl, staging_dir and ccache" \
  "grep -q 'path: openwrt/dl' .github/workflows/build.yml && grep -q 'path: openwrt/staging_dir' .github/workflows/build.yml && grep -q 'path: openwrt/.ccache' .github/workflows/build.yml && test \$(grep -c 'actions/cache' .github/workflows/build.yml) -ge 5"

[ "$fail" -eq 0 ] || { echo "verify: FAILED"; exit 1; }
echo "verify: all checks passed"
