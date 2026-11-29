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
# Scope: dae-core scenarios only. honk-only bugs (RotatingLogFile's in-memory
# size counter going stale after an in-place O_TRUNC -> "dropping log lines
# until restart") are deliberately left to upstream.
#
# Hunks applied to the unpacked apk root:
#   1. clear_log - truncate result checked, and rotated backups removed too.
#      Daemon side (dae/lumberjack) opens with O_APPEND, so in-place truncate
#      is safe for dae; the bug here is that a failed truncate still reported
#      success and that .gz / .log-* backups survived a "clear".
#   2. download_dashboard - reject loopback / private / link-local URL hosts
#      (SSRF + arbitrary write into /etc/daeuniverse/*), without shell-escaping
#      changes. Known dashboard CDNs and any public host remain allowed.
#   3. ACL - narrow the wildcard ubus permissions to the exact method list
#      the module registers (12 methods), so a compromised low-privilege LuCI
#      session cannot invoke methods that the app itself never declares.
#   4. common.js - callGetLog expect declaration aligned with the { log }
#      shape actually returned by get_log.
#
# Usage: fix-luci-robustness.sh <unpacked-root-dir>
set -e

ROOT=${1:?usage: fix-luci-robustness.sh <unpacked-root-dir>}
UC="$ROOT/usr/share/rpcd/ucode/daeuniverse.uc"
JS="$ROOT/www/luci-static/resources/daeuniverse/common.js"
ACL="$ROOT/usr/share/rpcd/acl.d/luci-app-daeuniverse.json"

[ -f "$UC" ] || { echo "fix-luci: ERROR $UC not found in apk payload" >&2; exit 1; }
[ -f "$JS" ] || { echo "fix-luci: ERROR $JS not found in apk payload" >&2; exit 1; }
[ -f "$ACL" ] || { echo "fix-luci: ERROR $ACL not found in apk payload" >&2; exit 1; }

APPLIED=0

# ---------------------------------------------------------------------------
# Hunk 1: clear_log robustness
# ---------------------------------------------------------------------------
# Marker that this hunk (or an equivalent upstream fix) is present.
if grep -q 'wb-patch: clear-log-v1' "$UC"; then
	echo "fix-luci: clear_log already hardened; no-op" >&2
else
	# Locate the exact upstream call body. Abort loudly if the layout changed:
	# silently skipping would ship a firmware with the bug still present.
	if ! grep -q 'writefile(LOG_FILE, "");' "$UC" || \
	   ! grep -q 'return { success: true };' "$UC"; then
		echo "fix-luci: ERROR clear_log body layout changed; refusing to guess" >&2
		exit 1
	fi
	# The clear_log call is the only place using writefile(LOG_FILE, "");
	# replace that single line with a checked write plus backup cleanup.
	awk '
		/^[ \t]*writefile\(LOG_FILE, ""\);[ \t]*$/ {
			print "\t\t\t\t/* wb-patch: clear-log-v1 - checked write + rotate backups */"
			print "\t\t\t\tif (writefile(LOG_FILE, \"\") === null) {"
			print "\t\t\t\t\treturn { success: false, code: \"clear_failed\", message: \"failed to truncate log file\" };"
			print "\t\t\t\t}"
			print "\t\t\t\tsystem(\"rm -f /var/log/daeuniverse/daeuniverse.log-* /var/log/daeuniverse/daeuniverse.log-*.gz 2>/dev/null\");"
			next
		}
		{ print }
	' "$UC" > "$UC.fixed"
	mv "$UC.fixed" "$UC"
	grep -q 'wb-patch: clear-log-v1' "$UC" || {
		echo "fix-luci: ERROR failed to apply clear_log hunk" >&2
		exit 1
	}
	APPLIED=$((APPLIED + 1))
	echo "fix-luci: clear_log hardened" >&2
fi

# ---------------------------------------------------------------------------
# Hunk 2: download_dashboard SSRF guard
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
# Hunk 3: ACL wildcard -> explicit method whitelist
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

# ---------------------------------------------------------------------------
# Hunk 4: common.js callGetLog expect alignment
# ---------------------------------------------------------------------------
if grep -q 'wb-patch: expect-log-v1' "$JS"; then
	echo "fix-luci: get_log expect already aligned; no-op" >&2
else
	# Upstream declares expect: { } for a method that returns { log: <string> }.
	if ! grep -q 'method: '"'"'get_log'"'"'' "$JS"; then
		echo "fix-luci: ERROR callGetLog declaration not found; refusing to guess" >&2
		exit 1
	fi
	# Replace only the expect line immediately following the get_log method.
	awk '
		BEGIN { pend = 0 }
		{
			if ($0 ~ /method: '\''get_log'\''/) { pend = 1; print; next }
			if (pend && $0 ~ /[ \t]*expect: \{ \}/) {
				print "\texpect: { log: '\'''\'' }, /* wb-patch: expect-log-v1 */"
				pend = 0
				next
			}
			print
		}
	' "$JS" > "$JS.fixed"
	mv "$JS.fixed" "$JS"
	grep -q 'wb-patch: expect-log-v1' "$JS" || {
		echo "fix-luci: ERROR failed to align get_log expect; leaving JS unchanged" >&2
		exit 1
	}
	APPLIED=$((APPLIED + 1))
	echo "fix-luci: get_log expect aligned" >&2
fi

echo "fix-luci: applied $APPLIED hunk(s)" >&2
exit 0
