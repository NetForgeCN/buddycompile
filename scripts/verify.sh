#!/bin/sh
# Static checks before publishing. Called by CI and by `make verify`.
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
cd "$KIT_DIR"
fail=0
# Run each check in a subshell: an `exit 1` inside a check body (e.g. from a
# shell loop) must mark THAT check failed, not abort verify.sh and hide the
# remaining results. No eval: pass a command string to `sh -c`.
#
# Output is captured and only shown for failures: the behavioural checks run
# test suites, and a failure is useless without their last lines.
check() {
	if _out=$(sh -c "$2" 2>&1); then
		echo "ok   $1"
		# Test suites print a one-line summary; show it so the CI log proves
		# the suite actually executed instead of passing vacuously. Static
		# checks print nothing and stay quiet.
		if [ -n "$_out" ]; then
			printf '%s\n' "$_out" | grep -v '^[[:space:]]*$' | tail -n 1 | sed 's/^/     /'
		fi
	else
		echo "FAIL $1"
		printf '%s\n' "$_out" | tail -n 15 | sed 's/^/     /'
		fail=1
	fi
}

check "geodata pins are 64-hex" \
  "grep -Eq '^GEOIP_SHA256:=[0-9a-f]{64}$' pins/rules-dat.mk && grep -Eq '^GEOSITE_SHA256:=[0-9a-f]{64}$' pins/rules-dat.mk"
check "geodata package points at NetForgeCN" \
  "grep -q 'NetForgeCN/v2ray-rules-dat' package/net/v2ray-geodata/Makefile"
# The data source is GPL-3.0 (geosite) / CC-BY-SA-4.0 (geoip), exactly as
# NetForgeCN/Loyalsoldier's own packaging layer declares it. An earlier
# LICENSE:=MIT understated the obligations on the data we redistribute.
check "geodata license matches the upstream rule set" \
  "grep -Fqx 'PKG_LICENSE:=CC-BY-SA-4.0 AND GPL-3.0' package/net/v2ray-geodata/Makefile && ! grep -q 'LICENSE:=MIT' package/net/v2ray-geodata/Makefile && test -f package/net/v2ray-geodata/NOTICE"
check "virtual provides preserved" \
  "grep -q 'PROVIDES:=@v2ray-geodata @xray-geodata @xray-geoip' package/net/v2ray-geodata/Makefile"
check "no build-time latest URL" \
  "! find package -name Makefile -exec grep -l 'releases/latest' {} + | grep -q ."
check "daeuniverse pins complete" \
  "for k in LUCI I18N HONK DAE; do grep -Eq '^DAEU_HASH_'\$k':=[0-9a-f]{64}$' pins/daeuniverse.mk || exit 1; done"
check "daeuniverse versions are apk-safe (numeric segments, no -rN)" \
  "for k in LUCI I18N HONK DAE; do v=\$(grep '^DAEU_VERSION_'\$k':=' pins/daeuniverse.mk | cut -d= -f2); echo \"\$v\" | grep -Eq '^[0-9]+(\.[0-9]+)*$' || exit 1; done"
check "airplay2 pins complete" \
  "for k in LUCI I18N AIRPLAY2 NQPTP; do grep -Eq '^AIRPLAY2_HASH_'\$k':=[0-9a-f]{64}$' pins/airplay2.mk || exit 1; done"
check "airplay2 versions are apk-safe (numeric segments, no -rN)" \
  "for k in LUCI I18N AIRPLAY2 NQPTP; do v=\$(grep '^AIRPLAY2_VERSION_'\$k':=' pins/airplay2.mk | cut -d= -f2); echo \"\$v\" | grep -Eq '^[0-9]+(\.[0-9]+)*$' || exit 1; done"
check "airplay2 + daeuniverse pinned binaries verified (local cache)" \
  "sh scripts/check-vendor.sh"
check "no build-time upstream release URL" \
  "! grep -Rq 'releases/download' package/daeuniverse --include=Makefile"
check "daeuniverse has no local compile toolchain" \
  "! grep -R -E 'cargo|zig|bpf-linker|go generate' package/daeuniverse --include=Makefile | grep -q ."
check "four daeuniverse Makefiles present" \
  "test -f package/daeuniverse/luci-app-daeuniverse/Makefile && test -f package/daeuniverse/i18n/Makefile && test -f package/daeuniverse/honk/Makefile && test -f package/daeuniverse/dae/Makefile"
check "four airplay2 Makefiles present" \
  "test -f package/airplay2/luci-app-airplay2/Makefile && test -f package/airplay2/i18n-airplay2/Makefile && test -f package/airplay2/airplay2/Makefile && test -f package/airplay2/nqptp/Makefile"
check "no build-time airplay2 release URL" \
  "! grep -Rq 'releases/download' package/airplay2 --include=Makefile"
check "airplay2 has no local compile toolchain" \
  "! grep -R -E 'cargo|zig|bpf-linker|go generate|cmake|autoreconf' package/airplay2 --include=Makefile | grep -q ."
# OpenWrt include/scan.awk deduplicates scanned package dirs by basename. Two
# package Makefiles in dirs sharing a basename means one is silently dropped
# from menuconfig (this happened to luci-app-lucky/lucky). LuCI apps do NOT
# call BuildPackage themselves -- luci.mk does it for them -- so the old
# BuildPackage-only pattern missed exactly the class of package that collided.
# Include both forms; kmod src/ Makefiles match neither and stay excluded.
check "no duplicate scanned package basenames (BuildPackage and luci.mk)" \
  "test -z \"\$(find package -name Makefile -exec grep -lE 'call (BuildPackage|KernelPackage)|include .*luci[.]mk' {} \; | xargs -n1 dirname | xargs -n1 basename | sort | uniq -d)\""
check "lucky frontend dir is luci-app-lucky, core nested inside" \
  "test -f package/luci-app-lucky/Makefile && test -f package/luci-app-lucky/lucky/Makefile && test ! -e package/lucky"
check "pulse self-hosted snapshot present with correct dir name" \
  "test -f package/luci-app-pulse/Makefile && test ! -e package/pulse && test -x package/luci-app-pulse/generate-version.sh && test -f package/luci-app-pulse/install.sh && grep -q 'include \$(TOPDIR)/feeds/luci/luci.mk' package/luci-app-pulse/Makefile"
check "pulse snapshot is self-hosted (no live upstream sync)" \
  "grep -Fq 'package/luci-app-pulse <- self-hosted' manifest/upstream.lock && ! grep -q '\"pulse\"' scripts/pin-sources.py"
check "daeuniverse i18n follows LuCI language selection" \
  "grep -q 'DEFAULT:=LUCI_LANG_zh_Hans||(ALL&&m)' package/daeuniverse/i18n/Makefile && grep -q 'HIDDEN:=1' package/daeuniverse/i18n/Makefile && ! grep -q 'SUBMENU:=5. Translations' package/daeuniverse/i18n/Makefile"
check "airplay2 i18n follows LuCI language selection" \
  "grep -q 'DEFAULT:=LUCI_LANG_zh_Hans||(ALL&&m)' package/airplay2/i18n-airplay2/Makefile && grep -q 'HIDDEN:=1' package/airplay2/i18n-airplay2/Makefile && ! grep -q 'SUBMENU:=5. Translations' package/airplay2/i18n-airplay2/Makefile"
check "daeuniverse pins mirror package pins" \
  "cmp -s pins/daeuniverse.mk package/daeuniverse/pins.mk"
check "airplay2 pins mirror package pins" \
  "cmp -s pins/airplay2.mk package/airplay2/pins.mk"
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
check "airplay2 Makefiles use the defined upstream base variable" \
  "test \$(grep -lF 'PKG_SOURCE_URL:=\$(AIRPLAY2_UPSTREAM_BASE)' package/airplay2/*/Makefile | wc -l) -eq 4 && grep -Fq 'AIRPLAY2_UPSTREAM_BASE:=' pins/airplay2.mk"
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
  '.github/workflows/build.yml|应用内核配置片段|下载源码'; do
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
  "test -f scripts/lib_atomic.py && for s in scripts/pin-sources.py scripts/pin-daeuniverse.py scripts/pin-airplay2.py scripts/pin-geodata.py; do grep -q 'from lib_atomic import Stage' \"\$s\" || exit 1; grep -q 'stage.commit()' \"\$s\" || exit 1; done"

# --- reproducible builds ---------------------------------------------------
check "reproducible build env wired into 04-build.sh and CI" \
  "test -f scripts/lib-repro.sh && test -x scripts/repro-env.sh && grep -q 'lib-repro.sh' scripts/04-build.sh && grep -q 'repro_init' scripts/04-build.sh && grep -q 'repro-env.sh' .github/workflows/build.yml && grep -q 'SOURCE_DATE_EPOCH' scripts/lib-repro.sh && grep -q 'GZIP' scripts/lib-repro.sh"

# The apk packages were the one place where OpenWrt did not normalise the
# file timestamps, so two builds of the same commit produced byte-different
# packages with identical contents. The patch must stay wired into both the
# local build and CI, and must remain idempotent.
check "apk package mtimes are normalised for reproducible packaging" \
  "test -x scripts/apk-mtime.sh && grep -q 'apk-mtime.sh' scripts/04-build.sh && grep -q 'apk-mtime.sh' .github/workflows/build.yml && grep -q 'SOURCE_DATE_EPOCH' scripts/apk-mtime.sh && grep -q 'package-pack.mk' scripts/apk-mtime.sh && grep -q 'touch -hcd' scripts/apk-mtime.sh"

# --- CI caching ------------------------------------------------------------
check "CI caches dl, staging_dir and ccache" \
  "grep -q 'path: openwrt/dl' .github/workflows/build.yml && grep -q 'path: openwrt/staging_dir' .github/workflows/build.yml && grep -q 'path: openwrt/.ccache' .github/workflows/build.yml && test \$(grep -c 'actions/cache' .github/workflows/build.yml) -ge 5"

# Cache keys used to be scoped by the tag string, so bumping the pin to a new
# commit could still restore the previous toolchain, and ccache fell back to
# "whatever is newest" regardless of source tree or config.
check "every cache key is bound to the pinned commit" \
  "test \$(grep -c 'steps.pin.outputs.commit' .github/workflows/build.yml) -ge 6"
# The old filter split each line on '-' and only looked at lines whose first
# token was staging/ccache -- which are the restore-keys VALUE lines. The
# `key:` lines were skipped entirely, so deleting the commit from a primary
# key passed this check. Assert both the keys and their fallbacks.
check "staging and ccache keys AND fallbacks stay inside the same commit" \
  "python3 - <<'EOF'
import pathlib, re, sys
lines = pathlib.Path('.github/workflows/build.yml').read_text().splitlines()
primary = [l for l in lines if re.match(r'\s*key:\s*(staging|ccache)-', l)]
fallbacks = [l for l in lines if re.match(r'\s+(staging|ccache)-', l)]
bad = [l.rstrip() for l in primary + fallbacks if 'steps.pin.outputs.commit' not in l]
if len(primary) < 2 or bad:
    print('missing/unsafe cache keys:', bad or 'no primary keys', file=sys.stderr)
    raise SystemExit(1)
EOF"

# --- workflows ------------------------------------------------------------
# A tag like v4 can be re-pointed; a commit cannot. Anything not pinned to a
# 40-char sha executes whatever upstream publishes next, with this repo's token.
# `uses: ./...` is a reusable workflow in this repository, not an upstream
# action: there is no tag or commit to pin, the caller commit is the pin.
check "workflow actions are pinned to commit shas" \
  "! grep -hE '^[[:space:]]*(-[[:space:]]+)?uses:' .github/workflows/*.yml | grep -vF 'uses: ./' | grep -vE '@[0-9a-f]{40}([[:space:]]|$)'"
check "a firmware build is only queued for build inputs" \
  "grep -q '^    paths:' .github/workflows/build.yml && grep -qF -e \"- 'package/**'\" .github/workflows/build.yml && grep -qF -e \"- 'configs/**'\" .github/workflows/build.yml"
# The gate is a script, so assert its substance once, where the logic lives,
# and assert on the workflow only that it calls that script (checked below
# with the rest of the gate behaviour).
check "the config gate checks the config, not just its size" \
  "grep -q \"CONFIG_TARGET_x86_64=y\" scripts/check-config.sh && grep -q 'Reference only' scripts/check-config.sh"
check "pin refresh stages only the paths it owns (never vendor binaries)" \
  "grep -q 'git add -A -- pins package manifest/upstream.lock' .github/workflows/pin.yml && ! grep -qx ' *git add -A' .github/workflows/pin.yml"
check "pin refresh rebases instead of dropping a rejected push" \
  "grep -q 'pull --rebase' .github/workflows/pin.yml"

# --- release publishing ---------------------------------------------------
# Publishing is opt-in and happens in a job that does nothing but upload. If
# the build job ever grew `contents: write`, every step of every push-to-main
# run -- third-party actions included -- would hold a token that can rewrite
# the repository.
check "a v* tag publishes through the build workflow" \
  "test -f .github/workflows/release.yml && grep -Fq \"tags: ['v*']\" .github/workflows/release.yml && grep -Fq 'uses: ./.github/workflows/build.yml' .github/workflows/release.yml && grep -Fq 'publish: true' .github/workflows/release.yml"
check "build workflow takes publish and tag inputs from both entry points" \
  "test \$(grep -cx '      publish:' .github/workflows/build.yml) -eq 2 && test \$(grep -cx '      tag:' .github/workflows/build.yml) -eq 2 && grep -q '^  workflow_call:' .github/workflows/build.yml"
check "only the publish job can write to the repository" \
  "test \$(grep -cx '      contents: write' .github/workflows/build.yml) -eq 1 && awk '/^  publish:/{f=1} f&&/^      contents: write/{found=1} END{exit !found}' .github/workflows/build.yml"
check "publishing needs an explicit opt-in, not every push" \
  "grep -Fq 'if: inputs.publish && needs.check-config.outputs.has_config' .github/workflows/build.yml"
check "release assets are pruned and re-checksummed, not the raw artifact" \
  "test -x scripts/release-assets.sh && grep -Fq 'scripts/release-assets.sh' .github/workflows/build.yml && grep -Fq 'SHA256SUMS.release' scripts/release-assets.sh && grep -Fq '[ -f \"\$f\" ] || continue' scripts/release-assets.sh"
check "the release tag reaches the shell through the environment" \
  "grep -Fq 'REQUESTED_TAG: ' .github/workflows/build.yml && grep -Fq 'tag=\${REQUESTED_TAG' .github/workflows/build.yml"

# --- cross-repository package publication ---------------------------------
# The package job runs on every successful firmware build and publishes the
# exact apks that went into that firmware to their own repositories. It must
# never hold a repository write token: the only credential is a PAT scoped to
# the three package repos, and only the steps that upload see it.
check "cross-repo publishing is a separate job with no GITHUB_TOKEN write" \
  "python3 scripts/test-workflow-packages.py no-write"
check "cross-repo job runs after every successful build" \
  "python3 scripts/test-workflow-packages.py every-build"
check "missing PAT skips cross-repo publishing instead of failing the build" \
  "grep -Fq 'available=false' .github/workflows/build.yml && grep -Fq 'if: steps.token.outputs.available' .github/workflows/build.yml"
check "the PAT is exposed only to the check and upload steps" \
  "python3 scripts/test-workflow-packages.py token-scope"
check "package releases share the version tag, defaulting to buddy-latest" \
  "python3 scripts/test-workflow-packages.py repos"
check "tagged release forwards the PAT into the reusable build workflow" \
  "python3 scripts/test-workflow-packages.py secret-call"
check "firmware build tries parallel first, then a real serial retry" \
  "python3 scripts/test-workflow-packages.py serial-build"
check "package staging is exercised by its behavioural test" \
  "test -x scripts/publish-packages.sh && sh scripts/test-publish-packages.sh"
check "package release upload is exercised by its behavioural test" \
  "test -x scripts/release-packages.sh && sh scripts/test-release-packages.sh"

# --- OpenWrt source pin ---------------------------------------------------
check "OpenWrt is pinned to a tag plus a 40-hex commit" \
  "grep -Eq '^OPENWRT_TAG:=v[0-9]+\.[0-9]+\.[0-9]+$' pins/openwrt.mk && grep -Eq '^OPENWRT_COMMIT:=[0-9a-f]{40}$' pins/openwrt.mk"
check "nothing clones OpenWrt by tag alone" \
  "! grep -rn 'git clone --depth 1 --branch' scripts .github/workflows | grep -v 'scripts/openwrt-source.sh' | grep -q ."
check "CI and 02-sources.sh both go through the pin helper" \
  "grep -q 'scripts/openwrt-source.sh' scripts/02-sources.sh && grep -q 'scripts/openwrt-source.sh' .github/workflows/build.yml"

# --- artifact collection --------------------------------------------------
check "CI collects artifacts through the tested helper" \
  "grep -q 'scripts/collect-artifacts.sh' .github/workflows/build.yml"
check "no step checksums its own output in place" \
  "! grep -q 'sha256sum > SHA256SUMS' .github/workflows/build.yml"

# --- build scripts do not swallow failures --------------------------------
check "tools/install failures are surfaced" \
  "! grep -q 'tools/install >/dev/null 2>&1 || true' scripts/04-build.sh && ! grep -q 'tools/install) || true' .github/workflows/build.yml"
check "the cp shim cannot be skipped silently" \
  "! grep -qE 'install_cp_shim[^|]*\|\|[[:space:]]*echo' scripts/prepare.sh scripts/04-build.sh && grep -q '检测到 uutils cp' scripts/prepare.sh"
check "all three defconfig call sites restore the previous config" \
  "grep -q 'restore_build_cfg' scripts/04-build.sh && grep -q 'restore_config' scripts/sync.sh && grep -q '_restore_config' scripts/03-config.sh"
check "CI runs every package's own static checks (including lucky)" \
  "for p in 'package/oxidns/scripts/check.sh' 'package/hevsocks5/scripts/check.sh' 'package/luci-app-lucky/scripts/check.sh' 'package/luci-app-lucky/scripts/verify-bundle.py'; do grep -Fq \"\$p\" .github/workflows/check.yml || exit 1; done"
# Calling the full prepare.sh here purges tmp/info right before a parallel
# make; 04-build.sh only re-installs the shim. CI and the local build must agree.
check "CI reinstalls only the cp shim after tools/install" \
  "grep -q 'install_cp_shim' .github/workflows/build.yml && ! grep -A20 'tools/install 后重装 cp 垫片' .github/workflows/build.yml | grep -Fq 'sh scripts/prepare.sh'"
check "CI download retries serially like the local build" \
  "grep -Fq 'make -j1 V=s download' .github/workflows/build.yml"
check "auto-generated commit messages are in Chinese" \
  "! grep -qE 'git commit -m \"chore: [A-Za-z]' .github/workflows/pin.yml scripts/update-build.sh"

# --- host dependencies -----------------------------------------------------
# honk and dae are re-packed from upstream apks, so the toolchain upstream needs
# to BUILD them (Rust/zig/bpf-linker/cargo-zigbuild for honk-core; Go 1.26.10+,
# clang, llvm-strip for dae) must never appear here again. The list is the
# owner's: these ten, everything else parked as a comment in 01-env.sh.
check "host dependency list is the agreed minimal set" \
  "[ \"\$(sed -n 's/^DEPS=\"\\(.*\\)\"\$/\\1/p' scripts/01-env.sh)\" = 'bzip2 g++ gawk gcc git glibc-source libncurses-dev make unzip ccache' ]"
check "no upstream toolchain in the host dependency list" \
  "! sed -n 's/^DEPS=\"\\(.*\\)\"\$/\\1/p' scripts/01-env.sh | tr ' ' '\n' | grep -qxE 'clang|llvm|llvm-strip|rust|zig|bpf-linker|cargo-zigbuild|golang|go|file'"
check "CI installs the same host dependencies as 01-env.sh" \
  "deps=\$(sed -n 's/^DEPS=\"\\(.*\\)\"\$/\\1/p' scripts/01-env.sh); [ -n \"\$deps\" ] || exit 1; block=\$(sed -n '/no-install-recommends/,/^\$/p' .github/workflows/build.yml); for d in \$deps; do printf '%s\n' \"\$block\" | grep -qw -- \"\$d\" || exit 1; done"

# --- the config gate -------------------------------------------------------
# configs/user.config is a `scripts/diffconfig.sh` export: it only carries
# values that differ from the default, so it can never hold "this symbol stays
# at its default". Asserting a specific line here therefore fails every time
# the file is re-exported -- an assertion on `# CONFIG_PACKAGE_luci-ssl-openssl
# is not set` (default n) went red on byte-identical edits twice, 2026-12-01
# and 2026-12-03. The gate now judges the file as a whole, and every check
# below runs on fixtures, never on the user's config.
check "the config gate skips a repo with no config" \
  "tmp=\$(mktemp); : > \"\$tmp\"; out=\$(sh scripts/check-config.sh \"\$tmp\" 2>/dev/null); rc=\$?; rm -f \"\$tmp\"; [ \$rc -eq 0 ] && [ \"\$out\" = 'has_config=false' ]"
check "the config gate accepts a diffconfig-shaped export" \
  "tmp=\$(mktemp); printf 'CONFIG_TARGET_x86=y\nCONFIG_TARGET_x86_64=y\nCONFIG_TARGET_x86_64_DEVICE_generic=y\n' > \"\$tmp\"; out=\$(sh scripts/check-config.sh \"\$tmp\" 2>/dev/null); rc=\$?; rm -f \"\$tmp\"; [ \$rc -eq 0 ] && [ \"\$out\" = 'has_config=true' ]"
check "the config gate refuses the reference example" \
  "rc=0; sh scripts/check-config.sh configs/user.config.example >/dev/null 2>&1 || rc=\$?; [ \$rc -eq 1 ]"
check "the config gate refuses a config for another target" \
  "tmp=\$(mktemp); printf 'CONFIG_TARGET_armsr_armv8=y\n' > \"\$tmp\"; rc=0; sh scripts/check-config.sh \"\$tmp\" >/dev/null 2>&1 || rc=\$?; rm -f \"\$tmp\"; [ \$rc -eq 1 ]"
check "CI runs the same gate, not a copy of its logic" \
  "grep -q 'sh scripts/check-config.sh' .github/workflows/build.yml"
# Only lines a re-export can actually reproduce are asserted: each of these
# three symbols defaults to n, so diffconfig writes them whenever they are set.
# BTF is a runtime dependency of dae (CO-RE), DEVEL gates the CCACHE symbol
# that 04-build.sh relies on.
check "config keeps the options the build depends on (DEVEL gates ccache, BTF is for dae)" \
  "grep -qx 'CONFIG_DEVEL=y' configs/user.config && grep -qx 'CONFIG_CCACHE=y' configs/user.config && grep -qx 'CONFIG_KERNEL_DEBUG_INFO_BTF=y' configs/user.config"
# The build copies the repo config into the tree and lets defconfig fill in
# the rest. Nothing may write back: a pipeline that rewrites the export is
# what turned "re-export" into "conflict" in the first place.
check "the build reads user.config, never writes it back" \
  "grep -q 'cp configs/user.config openwrt/.config' .github/workflows/build.yml && ! grep -q 'cp openwrt/.config configs/user.config' .github/workflows/build.yml"
check "no script redirects into configs/user.config" \
  "! grep -rnE '>>?[[:space:]]*[^ ]*configs/user\\.config' scripts .github"

# --- behaviour, not string matching ---------------------------------------
# Everything above reads files. These run the code: a rollback that deletes the
# old pin file, a checksum list that hashes itself, or a commit check that
# never fires all pass a grep and fail these.
check "pin transactions restore previous contents (test-lib-atomic.py)" \
  "python3 scripts/test-lib-atomic.py"
check "artifact collection hashes itself out (test-collect.sh)" \
  "sh scripts/test-collect.sh"
check "release file set is pruned and re-checksummed (test-release-assets.sh)" \
  "sh scripts/test-release-assets.sh"
check "OpenWrt pin verification rejects a re-tagged release (test-openwrt-pin.sh)" \
  "sh scripts/test-openwrt-pin.sh"
check "apk package mtimes are normalised and the patch stays idempotent (test-apk-mtime.sh)" \
  "sh scripts/test-apk-mtime.sh"
check "sync.sh restores .config when defconfig dies (test-sync-restore.sh)" \
  "sh scripts/test-sync-restore.sh"
check "sync.sh refuses a stale OpenWrt tree across version bumps (test-source-pin-guard.sh)" \
  "sh scripts/test-source-pin-guard.sh"
check "03-config.sh restores .config when defconfig dies (test-config-restore.sh)" \
  "sh scripts/test-config-restore.sh"
# The image installs geoip/geosite from the pinned rule release; OxiDNS's
# runtime-pins.json records that same tag/hashes as the firmware's geo
# provenance (used to show/restore the default and to state what the image
# carries). The update channel follows the newest release on its own, so this
# check only guards the provenance entry from drifting out of sync.
check "geodata pin and OxiDNS geo provenance stay in sync (test-geodata-sync.py)" \
  "python3 scripts/test-geodata-sync.py"
# kconfig's package-metadata diagnostics (prosody's missing lua*5.4 deps, the
# luci-app-weechat recursive dependency) are upstream, inert, and printed on
# every run. Each defconfig call site sends both streams to a log; the console
# says nothing about them, not even a summary -- there is nothing for the
# operator to act on.
check "kconfig metadata noise is logged, never echoed (test-defconfig-noise.sh)" \
  "sh scripts/test-defconfig-noise.sh"
check "every defconfig call site sends kconfig's noise to the log" \
  "[ \$(grep -l 'buddy-defconfig.log' scripts/03-config.sh scripts/04-build.sh scripts/sync.sh .github/workflows/build.yml | wc -l) -eq 4 ] && ! grep -q 'config_report_kconfig_noise' scripts/lib-config.sh scripts/03-config.sh scripts/04-build.sh scripts/sync.sh .github/workflows/build.yml"
check "the build report covers time, firmware path and ccache (test-report.sh)" \
  "sh scripts/test-report.sh"
# `--update` used to run prepare+defconfig twice: sync.sh did it, then 04-build
# did it again after prepare.sh had purged the package cache the first run
# populated. The log showed the same "按当前包集规范化 .config" line twice.
check "sync's work is not repeated by stage 4 (test-build-reuse.sh)" \
  "sh scripts/test-build-reuse.sh"
check "the host cp shim fails loudly, and only where it is needed (test-cp-shim.sh)" \
  "sh scripts/test-cp-shim.sh"
# The build report is the only place the operator learns where the image is,
# how long the slow steps took, and whether ccache did anything. Every stage
# that runs a slow step prints its own timing line, and 04-build.sh ends with
# the firmware path and the ccache statistics.
check "slow steps are timed and the build ends with firmware path + ccache" \
  "grep -q 'report_elapsed' scripts/02-sources.sh && grep -q 'report_elapsed' scripts/04-build.sh && grep -q 'report_elapsed' scripts/sync.sh && grep -q 'report_firmware' scripts/04-build.sh && grep -q 'report_ccache' scripts/04-build.sh && grep -q 'scripts/lib-report.sh' scripts/build.sh"
# Every stage prints a Chinese one-line description of what it is about to do
# (owner's request, 2026-12-03). OpenWrt's own output stays English -- that is
# not ours to translate -- but the kit's framing must not be.
check "the local build path announces itself in Chinese" \
  "for p in '本次执行:scripts/build.sh' '准备编译环境:scripts/01-env.sh' '源码树（绝对路径）:scripts/02-sources.sh' '导入配置:scripts/03-config.sh' '开始编译固件:scripts/04-build.sh'; do grep -qF \"\${p%%:*}\" \"\${p#*:}\" || exit 1; done"
check "python helper declares its interpreter requirement" \
  "grep -q 'sys.version_info < (3, 9)' scripts/lib_atomic.py"

# --- where the OpenWrt tree lives -----------------------------------------
# The tree is 2GB of source / 19GB built and carries its own .git. It belongs
# beside the kit (`../openwrt`); .gitignore is only a backstop, so 02-sources.sh
# refuses to create one under the kit at all. 03-config.sh resolves a relative
# config path against the kit for the same reason (it cd's into the tree).
check "the sources stage refuses a tree inside the kit (test-sources-guard.sh)" \
  "sh scripts/test-sources-guard.sh"
check "a relative config path resolves against the kit (test-config-path.sh)" \
  "sh scripts/test-config-path.sh"
check "the docs point at ../openwrt, never at an in-kit tree" \
  "grep -q -- '--stage sources \.\./openwrt' README.md && ! grep -qE -- '--stage (sources|config|build) +openwrt( |\$)' README.md"
check "build.sh resolves relative paths against the kit" \
  "grep -q 'cd \"\$KIT_DIR\"' scripts/build.sh && grep -q '/openwrt/' .gitignore"

[ "$fail" -eq 0 ] || { echo "verify: FAILED"; exit 1; }
echo "verify: all checks passed"
