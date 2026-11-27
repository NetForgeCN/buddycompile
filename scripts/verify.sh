#!/bin/sh
# Static checks before publishing. Called by CI and by `make verify`.
set -eu
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
cd "$KIT_DIR"
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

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
check "daeuniverse has no local compile toolchain" \
  "! grep -R -E 'cargo|zig|bpf-linker|go generate' package/daeuniverse --include=Makefile | grep -q ."
check "four daeuniverse Makefiles present" \
  "test -f package/daeuniverse/luci-app-daeuniverse/Makefile && test -f package/daeuniverse/i18n/Makefile && test -f package/daeuniverse/honk/Makefile && test -f package/daeuniverse/dae/Makefile"

[ "$fail" -eq 0 ] || { echo "verify: FAILED"; exit 1; }
echo "verify: all checks passed"
