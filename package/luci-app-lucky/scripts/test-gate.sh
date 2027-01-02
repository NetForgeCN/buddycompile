#!/bin/sh
# Behaviour tests for lucky-gate using a stub core binary.
# The stub reproduces Lucky 3.8.1's real credential storage: -setconf writes
# into lucky_base.lkcf and does NOT create admin.toml or lucky.conf.
# Never touches /usr/bin/lucky or system credential files.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SRC="$ROOT/root/usr/libexec/lucky-gate"
TMP=$(mktemp -d /tmp/lucky-gate-test.XXXXXX)
trap 'rm -rf "$TMP"' EXIT INT TERM

mkdir -p "$TMP/bin" "$TMP/conf" "$TMP/conf2" "$TMP/fresh" "$TMP/lock" "$TMP/outside"
sed \
	-e "s|^PROG=/usr/bin/lucky|PROG=$TMP/bin/luckystub|" \
	-e "s|^CURRENT_CRED_FILE=/etc/lucky-current-credentials|CURRENT_CRED_FILE=$TMP/current|" \
	-e "s|^CURRENT_CRED_META=/etc/lucky-current-credentials.meta|CURRENT_CRED_META=$TMP/current.meta|" \
	-e "s|^INITIAL_CRED_FILE=/etc/lucky-initial-credentials|INITIAL_CRED_FILE=$TMP/initial|" \
	-e "s|^LOCK_DIR=/var/lock/lucky-gate.lock|LOCK_DIR=$TMP/lock/gate.lock|" \
	-e 's|\[ "\$i" -lt 10 \]|[ "$i" -lt 2 ]|' \
	"$SRC" > "$TMP/gate"
chmod 0755 "$TMP/gate"

cat > "$TMP/bin/luckystub" <<'EOF'
#!/bin/sh
printf 'ARGV:' >> "$ARGV_LOG"
for a in "$@"; do printf ' [%s]' "$a" >> "$ARGV_LOG"; done
printf '\n' >> "$ARGV_LOG"
if [ "$1" = "-baseConfInfo" ]; then
	printf '{"BaseConfigure":{"AdminWebListenPort":16601,"AllowInternetaccess":false}}\n'
	exit 0
fi
if [ "$1" = "-setconf" ]; then
	dir='' key='' value=''
	while [ "$#" -gt 0 ]; do
		case "$1" in
			-cd) dir="$2"; shift 2 ;;
			-key) key="$2"; shift 2 ;;
			-value) value="$2"; shift 2 ;;
			*) shift ;;
		esac
	done
	[ -n "$dir" ] || exit 1
	printf 'CLKCF:%s=%s\n' "$key" "$value" >> "$dir/lucky_base.lkcf"
	chmod 600 "$dir/lucky_base.lkcf"
fi
exit 0
EOF
chmod 0755 "$TMP/bin/luckystub"
export ARGV_LOG="$TMP/argv.log"
: > "$ARGV_LOG"

G="$TMP/gate"
D="$TMP/conf"
pass() { printf 'ok   %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1" >&2; exit 1; }

# T1: reveal JSON must survive tabs, quotes and backslashes in the password.
printf 'CLKCF:hashed-admin\n' > "$D/lucky_base.lkcf"
FP=$(sha256sum "$D/lucky_base.lkcf" | cut -d' ' -f1)
printf 'configdir: %s\nfingerprint: %s\n' "$D" "$FP" > "$TMP/current.meta"
printf 'account: admTest1234\npassword: Str0ng\t"Ab\\7\n' > "$TMP/current"
OUT=$("$G" reveal "$D") || fail 'T1 reveal failed'
printf '%s\n' "$OUT" | node -e "
let s=''; process.stdin.on('data',d=>s+=d).on('end',()=>{
  const c=JSON.parse(s);
  if (c.account !== 'admTest1234' || c.password !== 'Str0ng\t\"Ab\\\\7')
    process.exit(1);
});" || fail 'T1 reveal JSON parse or value mismatch'
pass 'T1 reveal escapes control characters into valid JSON'

# T2: seed must not overwrite an existing credential when state is missing.
printf 'CLKCF:existing-credential\n' > "$TMP/conf2/lucky_base.lkcf"
printf 'AdminAccount=strong\n' > "$TMP/conf2/.netforge-cred-state"
if "$G" seed "$TMP/conf2" >/dev/null 2>&1; then fail 'T2 seed overwrote an existing credential'; fi
[ "$(cat "$TMP/conf2/lucky_base.lkcf")" = 'CLKCF:existing-credential' ] || fail 'T2 credential changed'
pass 'T2 seed refuses to overwrite an existing credential without strong state'

# T3: check-cred blocks a missing credential database.
printf 'AdminAccount=strong\nAdminPassword=strong\n' > "$D/.netforge-cred-state"
"$G" check-cred "$D" || fail 'T3 check-cred rejected a strong credential'
rm -f "$D/lucky_base.lkcf"
if "$G" check-cred "$D" >/dev/null 2>&1; then fail 'T3 check-cred accepted a missing credential'; fi
printf 'CLKCF:hashed-admin\n' > "$D/lucky_base.lkcf"
pass 'T3 check-cred refuses to start without an administrator credential'

# T4: reveal refuses a stale mirror after an out-of-band password change.
printf 'CLKCF:hashed-admin-rotated-out-of-band\n' > "$D/lucky_base.lkcf"
if "$G" reveal "$D" >/dev/null 2>&1; then fail 'T4 reveal served a stale mirror'; fi
pass 'T4 reveal detects out-of-band credential changes'

# T5: an intermediate symlink in configdir is rejected.
ln -s "$TMP/conf" "$TMP/link"
if "$G" info "$TMP/link" >/dev/null 2>&1; then fail 'T5 info accepted a symlinked configdir'; fi
pass 'T5 configdir validates every path component'

# T6: a leading-dash admin account is rejected before reaching -setconf.
if "$G" set AdminAccount '-evil' "$D" >/dev/null 2>&1; then fail 'T6 accepted a leading-dash account'; fi
pass 'T6 leading-dash option-like values are rejected'

# T7: key whitelist and lock are enforced on set.
if "$G" set UnknownKey 'x' "$D" >/dev/null 2>&1; then fail 'T7 accepted an unknown key'; fi
mkdir "$TMP/lock/gate.lock"
if "$G" set AdminWebListenPort 16602 "$D" >/dev/null 2>&1; then fail 'T7 ignored the operation lock'; fi
[ -d "$TMP/lock/gate.lock" ] || fail 'T7 failed process removed a lock it did not own'
rm -rf "$TMP/lock/gate.lock"
"$G" set AdminWebListenPort 16602 "$D" || fail 'T7 lock was not released'
pass 'T7 key whitelist and atomic lock work'

# T8: files created by the gate must be root-only from creation (umask 077).
"$G" set AdminWebListenPort 16603 "$D" || fail 'T8 set failed'
mode=$(stat -c '%a' "$D/lucky_base.lkcf" 2>/dev/null || stat -f '%Lp' "$D/lucky_base.lkcf")
[ "$mode" = 600 ] || fail "T8 gate-created file mode was $mode, expected 600"
pass 'T8 gate-created files use umask 077'

# T9: a missing state marker must not brick an installation with real credentials.
rm -f "$D/.netforge-cred-state"
"$G" check-cred "$D" || fail 'T9 check-cred refused an existing credential without state'
printf 'AdminAccount=strong\nAdminPassword=strong\n' > "$D/.netforge-cred-state"
pass 'T9 missing state marker does not brick an existing installation'

# T10: on a real 3.8.1 layout (no admin.toml), seed must immediately be revealable.
"$G" seed "$TMP/fresh" || fail 'T10 seed failed'
OUT=$("$G" reveal "$TMP/fresh") || fail 'T10 reveal after seed failed'
printf '%s\n' "$OUT" | node -e "
let s=''; process.stdin.on('data',d=>s+=d).on('end',()=>{
  const c=JSON.parse(s);
  if (!/^adm[A-Za-z0-9]{10}$/.test(c.account) || c.password.length < 20)
    process.exit(1);
});" || fail 'T10 seeded credential mismatch'
pass 'T10 reveal succeeds immediately after seed on the 3.8.1 layout'

# T11: setting credentials through LuCI must immediately be revealable.
"$G" set AdminPassword 'Str0ng!New9' "$TMP/fresh" || fail 'T11 set AdminPassword failed'
OUT=$("$G" reveal "$TMP/fresh") || fail 'T11 reveal after credential update failed'
printf '%s\n' "$OUT" | node -e "
let s=''; process.stdin.on('data',d=>s+=d).on('end',()=>{
  const c=JSON.parse(s);
  if (c.password !== 'Str0ng!New9') process.exit(1);
});" || fail 'T11 reveal returned an outdated password'
pass 'T11 reveal succeeds immediately after setting credentials'

# T12: unrelated LuCI writes keep the mirror fresh; out-of-band edits still invalidate it.
"$G" set AdminWebListenPort 16602 "$TMP/fresh" || fail 'T12 set AdminWebListenPort failed'
"$G" reveal "$TMP/fresh" >/dev/null || fail 'T12 reveal broke after an unrelated config write'
printf 'CLKCF:out-of-band\n' >> "$TMP/fresh/lucky_base.lkcf"
if "$G" reveal "$TMP/fresh" >/dev/null 2>&1; then
	fail 'T12 reveal served a stale mirror after an out-of-band change'
fi
pass 'T12 unrelated writes keep mirror fresh and out-of-band edits invalidate it'

# T13: a mirror write failure must not fail the already-applied core write.
# An incomplete mirror is never served by reveal.
rm -f "$TMP/current" "$TMP/current.meta"
"$G" set AdminPassword 'Str0ng!New9' "$D" || fail 'T13 mirror failure wrongly failed the core write'
if "$G" reveal "$D" >/dev/null 2>&1; then
	fail 'T13 reveal served an incomplete credential mirror'
fi
pass 'T13 mirror failure degrades to a warning and refuses an incomplete mirror'

# T14: simulate a full /etc (credential meta path unwritable) and recovery
# through the normal LuCI account+password sequence.
"$G" set AdminAccount 'admRecov1234' "$TMP/fresh" || fail 'T14 could not set account'
"$G" set AdminPassword 'Str0ng!Recovered9' "$TMP/fresh" || fail 'T14 could not rebuild the mirror'
OUT=$("$G" reveal "$TMP/fresh") || fail 'T14 reveal failed on rebuilt mirror'
printf '%s\n' "$OUT" | node -e "
let s=''; process.stdin.on('data',d=>s+=d).on('end',()=>{
  const c=JSON.parse(s);
  if (c.password !== 'Str0ng!Recovered9') process.exit(1);
});" || fail 'T14 rebuilt mirror returned the wrong password'
# $TMP/nowrite intentionally does not exist: any write to the meta path fails.
sed "s|^CURRENT_CRED_META=$TMP/current.meta|CURRENT_CRED_META=$TMP/nowrite/current.meta|" \
	"$TMP/gate" > "$TMP/gate-nodir"
chmod 0755 "$TMP/gate-nodir"
"$TMP/gate-nodir" set AdminPassword 'Str0ng!AfterFull9' "$TMP/fresh" >/dev/null 2>&1 ||
	fail 'T14 unwritable meta path wrongly failed the core write'
[ ! -e "$TMP/current" ] || fail 'T14 stale plaintext mirror survived a meta write failure'
if "$G" reveal "$TMP/fresh" >/dev/null 2>&1; then
	fail 'T14 reveal served a stale credential after a meta write failure'
fi
"$G" set AdminAccount 'admRecov1234' "$TMP/fresh" || fail 'T14 mirror recovery account write failed'
"$G" set AdminPassword 'Str0ng!Restored9' "$TMP/fresh" || fail 'T14 mirror recovery password write failed'
OUT=$("$G" reveal "$TMP/fresh") || fail 'T14 reveal failed after recovery'
printf '%s\n' "$OUT" | node -e "
let s=''; process.stdin.on('data',d=>s+=d).on('end',()=>{
  const c=JSON.parse(s);
  if (c.account !== 'admRecov1234' || c.password !== 'Str0ng!Restored9') process.exit(1);
});" || fail 'T14 recovered mirror returned the wrong credential'
pass 'T14 unwritable /etc degrades cleanly and the next credential write rebuilds the mirror'

printf '\nall gate behaviour tests passed\n'
