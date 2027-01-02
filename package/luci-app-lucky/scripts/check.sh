#!/bin/sh
# Fast static checks for luci-app-lucky. Runs on the build host and in CI.
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
VIEW="$ROOT/htdocs/luci-static/resources/view/lucky/config.js"
GATE="$ROOT/root/usr/libexec/lucky-gate"
DEFAULTS="$ROOT/root/etc/uci-defaults/66_luci-lucky"
ACL_DIR="$ROOT/root/usr/share/rpcd/acl.d"
ACL="$ACL_DIR/luci-app-lucky.json"
ACL_CREDS="$ACL_DIR/luci-app-lucky-credentials.json"
INIT="$ROOT/lucky/files/lucky.init"
fail=0
ok=0

pass() { printf 'ok   %s\n' "$1"; ok=$((ok + 1)); }
bad() { printf 'FAIL %s\n' "$1" >&2; fail=1; }
has() {
	if grep -q -- "$2" "$3"; then pass "$1"; else bad "$1"; fi
}
hasnt() {
	if grep -q -- "$2" "$3"; then bad "$1"; else pass "$1"; fi
}
# Literal match: patterns containing regex metacharacters ([, ], *, .) would
# otherwise match something else entirely under BRE.
haslit() {
	if grep -qF -- "$2" "$3"; then pass "$1"; else bad "$1"; fi
}

# 25.12 removed ucitrack completely; the old uci-defaults wrote into a
# non-existent config and logged "Entry not found" on every boot.
if grep -rqiE 'add ucitrack|set ucitrack|delete ucitrack|ucitrack\.@' "$ROOT/root" "$ROOT/lucky/files" 2>/dev/null; then
	bad 'no ucitrack references remain'
else
	pass 'no ucitrack references remain'
fi

has 'init script loads rc.common' '/bin/sh /etc/rc.common' "$INIT"
has 'init script uses procd' 'USE_PROCD=1' "$INIT"
has 'init script refuses weak credentials' 'check-cred' "$INIT"
has 'gate waits for the core to exit' 'cmd_wait_idle()' "$GATE"
has 'gate seeds random credentials' 'cmd_seed()' "$GATE"
has 'gate clears the first-login marker' 'cmd_ack_first_login()' "$GATE"
has 'gate tracks credential strength' 'state_strong()' "$GATE"
has 'gate reports FirstLoginRequired' 'FirstLoginRequired' "$GATE"
# On-demand credential reveal: the gate mirrors the credential it writes into a
# root-only file and serves it only through an explicit, audited `reveal` call.
has 'gate defines a reveal command' 'cmd_reveal()' "$GATE"
has 'gate keeps a root-only credential mirror' 'CURRENT_CRED_FILE=/etc/lucky-current-credentials' "$GATE"
has 'gate mirrors credentials on set' 'current_cred_update' "$GATE"
has 'gate seeds the reveal mirror' 'current_cred_write "$account" "$password"' "$GATE"
has 'gate dispatch includes reveal' 'reveal) cmd_reveal' "$GATE"
haslit 'gate reveal validates configdir' 'valid_confdir "$dir" || fail' "$GATE"
haslit 'gate reveal audit-logs without the password' \
	'credential revealed via LuCI' "$GATE"
has 'gate reveal JSON-escapes values' 'json_escape' "$GATE"
hasnt 'ACL does not expose reveal in the main group' 'lucky-gate reveal' "$ACL"
has 'ACL isolates reveal in its own group' 'lucky-gate reveal *' "$ACL_CREDS"
has 'gate refuses to serve a stale credential mirror' 'mirror_fresh "$dir"' "$GATE"
has 'gate binds the mirror to the core credential database' 'cred_fingerprint' "$GATE"
has 'gate degrades mirror write failure to a warning' 'credential mirror update failed' "$GATE"
haslit 'gate wait-idle stays below the LuCI RPC timeout' '[ "$i" -lt 10 ]' "$GATE"
has 'gate check-cred guards startup' 'cmd_check_cred()' "$GATE"
has 'gate serializes writes with an atomic lock' 'lock_acquire' "$GATE"
has 'gate creates files root-only by default' 'umask 077' "$GATE"
has 'check-cred tolerates a missing state marker' 'credential state marker missing or weak' "$GATE"
haslit 'gate escapes control characters in reveal JSON' 'ENVIRON["JSON_ESC_VAL"]' "$GATE"
has 'gate validates every configdir path component' 'for c in $dir; do' "$GATE"
has 'view exposes a View credential button' 'View credential' "$VIEW"
has 'view has a reveal modal' 'openRevealAuthModal' "$VIEW"
has 'view requires a second-factor login check' 'openRevealConfirmModal' "$VIEW"
has 'view calls session.login before reveal' "object: 'session'" "$VIEW"
has 'view honours the stale mirror flag' 'CredentialMirrorStale' "$VIEW"
haslit 'view reveal calls the gate reveal command' \
	"runGate(['reveal', state.configDir]" "$VIEW"
haslit 'gate info redacts the password and injects server flags' 'WeakCredential' "$GATE"
# 播种出来的明文密码只在用户换成自己的密码之前有意义，之后必须从 flash 上消失。
haslit 'gate drops the seeded plaintext password once a real one is set' \
	'rm -f "$INITIAL_CRED_FILE"' "$GATE"
has 'gate surfaces the core error text' 'configuration directory is already in use' "$GATE"
hasnt 'gate never calls od (absent in 25.12 busybox)' ' od ' "$GATE"
has 'uci-defaults seeds credentials at first boot' 'lucky-gate seed' "$DEFAULTS"
has 'ACL allows wait-idle' 'lucky-gate wait-idle' "$ACL"
has 'ACL allows ack-first-login' 'lucky-gate ack-first-login' "$ACL"
hasnt 'ACL never exposes the seed command' 'lucky-gate seed' "$ACL"
has 'view exposes first-login flag' 'FirstLoginRequired' "$VIEW"
has 'view generates a password client-side' 'randomPassword()' "$VIEW"
# 密码行必须复用 LuCI 自带密码控件的结构：输入框 cbi-input-password 与显示按钮
# 同处 .control-group（主题据此把按钮贴到框右边缘），附加动作 Random 排在后面。
haslit 'password row wraps the input and reveal button in a control-group' \
	"E('div', { 'class': 'control-group' }, [ input, reveal ]" "$VIEW"
haslit 'password inputs use the stock cbi-input-password class' \
	"'type': 'password', 'class': 'cbi-input-password'" "$VIEW"
haslit 'reveal button keeps a fixed label and only flips aria-pressed' \
	"'aria-pressed': 'false'," "$VIEW"
haslit 'Random follows the reveal button in the password row' \
	'passwordControlGroup(pwInput, [genPasswordBtn])' "$VIEW"
hasnt 'view no longer ships its own eye icons' 'EYE_OPEN' "$VIEW"
hasnt 'view no longer swaps the reveal label' "'Hide password'" "$VIEW"
has 'view uses an aligned credential grid' 'lucky-cred-grid' "$VIEW"
has 'view stops the service before writing' "return serviceAction('stop')" "$VIEW"
has 'view waits for the config-dir lock' "\['wait-idle'" "$VIEW"
has 'view acknowledges first login' "'ack-first-login'" "$VIEW"
hasnt 'view never calls restart for configuration writes' "serviceAction('restart')" "$VIEW"
hasnt 'stop is not conditional on the ubus running flag' 'if (wasRunning)' "$VIEW"
has 'status poll tolerates the synchronous first tick' 'unmountedPolls > 3' "$VIEW"
hasnt 'view never guesses strength from hidden core fields' 'isWeakCredential(conf.AdminAccount' "$VIEW"
has 'shell init scripts use the full digit range' '[!A-Za-z0-9/._-]' "$INIT"
has 'gate configdir whitelist uses the full digit range' '[!A-Za-z0-9/._-]' "$GATE"
has 'gate validates SafeURL with the view-compatible rule' 'SafeURL must start with /' "$GATE"

# Independent packaging: native ADB .apk (25.12), no core embedded.
PKG_SCRIPT="$ROOT/scripts/build-luci-package.sh"
RELEASE_CI="$ROOT/.github/workflows/release.yml"
has 'standalone packager builds native ADB apk via apk mkpkg' 'build-apk-mkpkg.sh' "$PKG_SCRIPT"
has 'standalone packager drops +lucky from standalone depends' "grep -vx 'lucky'" "$PKG_SCRIPT"
hasnt 'standalone packager never stages a core binary' 'DATA_DIR/usr/bin/lucky' "$PKG_SCRIPT"
haslit 'standalone packager verifies apk-tools 3.x' '^apk-tools 3\.' "$PKG_SCRIPT"
# buddycompile vendors this package with .github/ stripped by design; only
# assert on the release workflow when it is actually present.
if [ -f "$RELEASE_CI" ]; then
	has 'release CI builds inside Alpine 3.23' 'alpine:3.23' "$RELEASE_CI"
	has 'release CI checks ADBd magic' 'ADBd' "$RELEASE_CI"
	hasnt 'release CI does not compile an OpenWrt SDK' 'openwrt-sdk-' "$RELEASE_CI"
	hasnt 'release CI does not mirror buddy-latest' 'buddy-latest' "$RELEASE_CI"
else
	printf 'SKIP release CI assertions (workflows are not vendored here)\n'
fi

for f in "$GATE" "$DEFAULTS" "$INIT" "$PKG_SCRIPT" "$ROOT/scripts/build-apk-mkpkg.sh" "$ROOT/lucky-openwrt-upgrade.sh"; do
	if sh -n "$f" 2>/dev/null; then pass "shell syntax: $(basename "$f")"; else bad "shell syntax: $(basename "$f")"; fi
done

if command -v node >/dev/null 2>&1; then
	if node --check "$VIEW" >/dev/null 2>&1; then pass 'node --check view'; else bad 'node --check view'; fi
else
	printf 'SKIP node --check: node missing\n' >&2
fi

if command -v python3 >/dev/null 2>&1; then
	for acl in "$ACL" "$ACL_CREDS"; do
		if python3 -m json.tool "$acl" >/dev/null 2>&1; then pass "rpcd ACL is valid JSON: $(basename "$acl")"; else bad "rpcd ACL is valid JSON: $(basename "$acl")"; fi
	done
else
	printf 'SKIP ACL JSON validation: python3 missing\n' >&2
fi

if [ -n "${LUCI_RES:-}" ] && command -v node >/dev/null 2>&1; then
	(cd "$ROOT" && LUCI_RES="$LUCI_RES" node scripts/luci-client-check.mjs)
	rc=$?
	case "$rc" in
		0) pass 'luci-client-check.mjs' ;;
		2)
			# Exit 2 = jsdom or the LuCI tree is missing. Fine on a developer
			# machine, never fine in CI (LUCI_REQUIRE=1), where the workflow
			# installed both and a skip would only hide a broken harness.
			if [ "${LUCI_REQUIRE:-0}" = 1 ]; then
				bad 'luci-client-check.mjs (skipped, but LUCI_REQUIRE=1)'
			else
				printf 'SKIP luci-client-check: jsdom or LUCI_RES missing\n' >&2
			fi
			;;
		*) bad 'luci-client-check.mjs' ;;
	esac
elif [ "${LUCI_REQUIRE:-0}" = 1 ]; then
	bad 'luci-client-check.mjs (LUCI_RES unset or node missing, but LUCI_REQUIRE=1)'
else
	printf 'SKIP luci-client-check: LUCI_RES unset (export it to run the DOM assertions)\n' >&2
fi

if [ -x "$ROOT/scripts/test-gate.sh" ] || [ -f "$ROOT/scripts/test-gate.sh" ]; then
	if sh "$ROOT/scripts/test-gate.sh" >/dev/null 2>&1; then
		pass 'gate behaviour tests'
	else
		bad 'gate behaviour tests'
	fi
fi
if [ -f "$ROOT/scripts/test-upgrade.sh" ]; then
	if sh "$ROOT/scripts/test-upgrade.sh" >/dev/null 2>&1; then
		pass 'upgrade script behaviour tests'
	else
		bad 'upgrade script behaviour tests'
	fi
fi

printf '\n%s\n' "$([ "$fail" -eq 0 ] && echo 'all static checks passed' || echo 'static checks FAILED')"
exit "$fail"
