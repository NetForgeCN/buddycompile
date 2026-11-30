#!/bin/sh
# Incremental robustness patch: QiuSimons luci-app-daeuniverse LuCI layer
#
# Design rule (do not violate):
#   Upstream is the source of truth. This script only makes SMALL, targeted
#   edits to the official apk payload, never vendors a rewritten copy of the
#   upstream files. Every hunk detects whether upstream already carries the
#   fix and becomes a no-op in that case, so a future release that fixes the
#   same issue simply retires the hunk. When upstream lands a fix, open a new
#   task to adjust/remove the corresponding hunk.
#
# Scope: security-only. The two log-handling hunks that used to live here were
# retired on purpose, so the LuCI log path now tracks upstream verbatim:
#   - clear_log: upstream's unchecked `writefile(LOG_FILE, "")` is kept as-is
#     (no truncate-result check, no rotated .log-*/.gz cleanup).
#   - common.js callGetLog: upstream's `expect: { }` declaration is kept.
# Re-add them only through a new task with a concrete upstream bug reference.
#
# Hunks applied to the unpacked apk root:
#   1. download_dashboard - reject loopback / private / link-local URL hosts
#      (SSRF + arbitrary write into /etc/daeuniverse/*), without shell-escaping
#      changes. Known dashboard CDNs and any public host remain allowed.
#   2. ACL - narrow the wildcard ubus permissions to the exact method list
#      the module registers (12 methods), so a compromised low-privilege LuCI
#      session cannot invoke methods that the app itself never declares.
#
# Usage: fix-luci-robustness.sh <unpacked-root-dir>
set -e

ROOT=${1:?usage: fix-luci-robustness.sh <unpacked-root-dir>}
UC="$ROOT/usr/share/rpcd/ucode/daeuniverse.uc"
ACL="$ROOT/usr/share/rpcd/acl.d/luci-app-daeuniverse.json"

[ -f "$UC" ] || { echo "fix-luci: ERROR $UC not found in apk payload" >&2; exit 1; }
[ -f "$ACL" ] || { echo "fix-luci: ERROR $ACL not found in apk payload" >&2; exit 1; }

APPLIED=0

# ---------------------------------------------------------------------------
# Hunk 1: download_dashboard SSRF guard
# ---------------------------------------------------------------------------
if grep -q 'wb-patch: dashboard-url-guard-v1' "$UC"; then
	echo "fix-luci: dashboard URL guard already present; no-op" >&2
else
	# Anchor on the existing URL validation return block.
	if ! grep -q 'return { success: false, code: "invalid_url", message: "Invalid URL" };' "$UC"; then
		echo "fix-luci: ERROR download_dashboard URL check layout changed; refusing to guess" >&2
		exit 1
	fi
	# Insert AFTER the whole `if (!match(url, ...)) { ... }` block closes.
	awk '
		BEGIN { inblock = 0; guarded = 0 }
		{
			print
			if (!guarded && $0 ~ /if \(!match\(url, \/\^https\?:\\\/\\\//) {
				inblock = 1
				next
			}
			if (inblock && $0 ~ /^[ \t]*\}[ \t]*$/) {
				print "\t/* wb-patch: dashboard-url-guard-v1 - block private/loopback hosts */"
				print "\tlet url_host_m = match(url, /^https?:\\/\\/([^\\/:?#]+)/);"
				print "\tlet url_host = url_host_m ? url_host_m[1] : \"\";"
				print "\tif (match(url_host, /^(localhost|LOCALHOST|127\\.|10\\.|192\\.168\\.|169\\.254\\.|172\\.(1[6-9]|2[0-9]|3[01])\\.|\\[)/)) {"
				print "\t\treturn { success: false, code: \"invalid_url\", message: \"Private network URLs are not allowed\" };"
				print "\t}"
				inblock = 0
				guarded = 1
			}
		}
	' "$UC" > "$UC.fixed"
	mv "$UC.fixed" "$UC"
	grep -q 'wb-patch: dashboard-url-guard-v1' "$UC" || {
		echo "fix-luci: ERROR failed to apply dashboard URL guard" >&2
		exit 1
	}
	APPLIED=$((APPLIED + 1))
	echo "fix-luci: dashboard URL guard added" >&2
fi

# ---------------------------------------------------------------------------
# Hunk 2: ACL wildcard -> explicit method whitelist
# ---------------------------------------------------------------------------
# The module registers exactly these 12 methods (daeuniverse.uc return block):
#   status get_cores prepare_core_switch validate_config reload restart
#   get_log clear_log get_dashboard_info download_dashboard download_status
#   switch_dashboard_api
if grep -Fq '"switch_dashboard_api"' "$ACL"; then
	echo "fix-luci: ACL already narrowed; no-op" >&2
else
	if ! grep -Fq '"luci.daeuniverse": [ "*" ]' "$ACL"; then
		echo "fix-luci: ERROR ACL wildcard layout changed; refusing to guess" >&2
		exit 1
	fi
	python3 - "$ACL" <<'PY'
import sys, json
p = sys.argv[1]
methods = ["status", "get_cores", "prepare_core_switch", "validate_config",
           "reload", "restart", "get_log", "clear_log", "get_dashboard_info",
           "download_dashboard", "download_status", "switch_dashboard_api"]
with open(p, encoding="utf-8") as f:
    data = json.load(f)
for scope in ("read", "write"):
    ubus = data.get("luci-app-daeuniverse", {}).get(scope, {}).get("ubus", {})
    if ubus.get("luci.daeuniverse") == ["*"]:
        ubus["luci.daeuniverse"] = methods
with open(p, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent="\t")
    f.write("\n")
PY
	grep -Fq '"switch_dashboard_api"' "$ACL" || {
		echo "fix-luci: ERROR failed to narrow ACL" >&2
		exit 1
	}
	APPLIED=$((APPLIED + 1))
	echo "fix-luci: ACL narrowed to 12-method whitelist" >&2
fi

echo "fix-luci: applied $APPLIED hunk(s)" >&2
exit 0
