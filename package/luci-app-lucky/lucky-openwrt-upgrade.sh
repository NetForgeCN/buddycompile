#!/bin/sh
# Lucky LuCI app updater for OpenWrt 25.12.7 x86_64 firmware.
#
# Run on the router as root:
#   sh lucky-openwrt-upgrade.sh                       # auto-detect latest release
#   VERSION=1.0.0-r12 sh lucky-openwrt-upgrade.sh      # pin a specific release
#
# What it does:
#   1. Detects apk (OpenWrt 24.10+/25.12) or opkg (22.03/23.05).
#   2. Resolves the latest release tag from GitHub (unless VERSION is set),
#      downloads sha256sums.txt, and picks the matching luci-app-lucky package
#      (and zh-cn translation if published) for this package manager. The
#      revision is read from sha256sums.txt, so bumping PKG_RELEASE does not
#      require changing this script.
#   3. Verifies SHA-256 before installing anything.
#   4. Backs up /etc/config/lucky and the Lucky config directory to /tmp.
#   5. Installs/upgrades the LuCI package only, applies any .apk-new init
#      script, restarts rpcd and lucky, and clears LuCI caches.
#
# It does NOT touch /usr/bin/lucky, the Lucky core version, or any files inside
# the Lucky config directory. The core is bundled into the firmware at build
# time; changing it requires rebuilding and reflashing the image.

set -eu

REPO="${REPO:-NetForgeCN/luci-app-lucky}"
API="https://api.github.com/repos/${REPO}/releases/latest"
BASE="https://github.com/${REPO}/releases/download"

log() { printf '[lucky-upgrade] %s\n' "$*"; }
die() { printf '[lucky-upgrade] ERROR: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" = "0" ] || die "must run as root"

if command -v apk >/dev/null 2>&1; then
	PM=apk
	EXT=apk
elif command -v opkg >/dev/null 2>&1; then
	PM=opkg
	EXT=ipk
else
	die "neither apk nor opkg found"
fi
log "package manager: $PM ($EXT)"

if command -v wget >/dev/null 2>&1; then
	download() { wget -q -O "$2" "$1" || return 1; }
elif command -v curl >/dev/null 2>&1; then
	download() { curl -fsSL -o "$2" "$1" || return 1; }
else
	die "need wget or curl to download release assets"
fi
command -v sha256sum >/dev/null 2>&1 || die "sha256sum not found"

WORK=$(mktemp -d /tmp/lucky-upgrade.XXXXXX)
if [ -z "${VERSION:-}" ]; then
	log "resolving latest release from GitHub API"
	download "$API" "$WORK/latest.json" || \
		die "cannot reach GitHub API; retry with VERSION=<version> sh $0"
	TAG="$(sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$WORK/latest.json" | head -1)"
	case "$TAG" in
		v[0-9]*.[0-9]*.[0-9]*) ;;
		*) die "unexpected tag_name '${TAG}'; pass VERSION=<version> explicitly" ;;
	esac
	VERSION="${TAG#v}"
else
	VERSION="$(printf '%s' "$VERSION" | sed 's/^v//')"
fi

if ! printf '%s\n' "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(-r[0-9]+)?$'; then
	die "unexpected VERSION '$VERSION' (expected X.Y.Z or X.Y.Z-rN)"
fi
cd "$WORK"

# Fetch the release checksum manifest first and derive the exact package name
# from it, so the script never has to hardcode PKG_RELEASE.
log "target release: v${VERSION}"
download "${BASE}/v${VERSION}/sha256sums.txt" "$WORK/sha256sums.txt" || \
	die "cannot download sha256sums.txt for v${VERSION}"

VREG="$(printf '%s' "$VERSION" | sed 's/\./\\./g')"
PKG="$(grep -E "^[0-9a-fA-F]+[[:space:]]+\*?luci-app-lucky_${VREG}(-r[0-9]+)?_all\.${EXT}\$" \
	"$WORK/sha256sums.txt" | head -1 | awk '{print $NF}' | sed 's/^\*//')"
[ -n "$PKG" ] || die "no luci-app-lucky_${VERSION}[-rN]_all.${EXT} entry in sha256sums.txt"
case "$PKG" in
	*[!A-Za-z0-9._-]*|*..*|*/*) die "unexpected package name '$PKG'" ;;
esac

log "downloading $PKG"
download "${BASE}/v${VERSION}/${PKG}" "$WORK/$PKG" || die "download failed: $PKG"

grep -F " $PKG" "$WORK/sha256sums.txt" > "$WORK/.verify" || \
	die "no SHA-256 entry for $PKG"

# Install the zh-cn translation too when the release publishes it.
I18N_PKG="luci-i18n-lucky-zh-cn_${VERSION}_all.${EXT}"
INSTALL_FILES="$WORK/$PKG"
if grep -E "^[0-9a-fA-F]+[[:space:]]+\*?${I18N_PKG}\$" "$WORK/sha256sums.txt" >/dev/null 2>&1; then
	log "downloading $I18N_PKG"
	download "${BASE}/v${VERSION}/${I18N_PKG}" "$WORK/$I18N_PKG" || \
		die "download failed: $I18N_PKG"
	grep -F " $I18N_PKG" "$WORK/sha256sums.txt" >> "$WORK/.verify" || \
		die "no SHA-256 entry for $I18N_PKG"
	INSTALL_FILES="$INSTALL_FILES $WORK/$I18N_PKG"
fi

sha256sum -c "$WORK/.verify" || die "checksum verification failed"
log "SHA-256 verified"

# Back up UCI and the Lucky config directory before touching packages.
BACKUP="/tmp/lucky-backup-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BACKUP"
CONFDIR='/etc/config/lucky.daji'
if [ -f /etc/config/lucky ]; then
	configured="$(uci -q get lucky.@lucky[0].configdir 2>/dev/null || true)"
	case "$configured" in
		/*)
			case "$configured" in
				/|/etc|/etc/config|*..*|*[!A-Za-z0-9/._-]*)
					die "refusing unsafe configdir '$configured'" ;;
				*) CONFDIR="$configured" ;;
			esac
			;;
	esac
fi
if [ -e /etc/config/lucky ]; then
	cp -a /etc/config/lucky "$BACKUP/config-lucky" || die "backup failed: /etc/config/lucky"
fi
if [ -e "$CONFDIR" ]; then
	cp -a "$CONFDIR" "$BACKUP/$(basename "$CONFDIR")" || die "backup failed: $CONFDIR"
fi
log "config backed up to $BACKUP"

case "$PM" in
	apk)  log "currently installed: $(apk info -v luci-app-lucky 2>/dev/null || echo none)" ;;
	opkg) log "currently installed: $(opkg list-installed luci-app-lucky 2>/dev/null || echo none)" ;;
esac

# shellcheck disable=SC2086
if [ "$PM" = "apk" ]; then
	apk add --allow-untrusted $INSTALL_FILES || die "apk install failed"
else
	# shellcheck disable=SC2086
	opkg install $INSTALL_FILES || die "opkg install failed"
fi

# Safety net: apk keeps protected init scripts as .apk-new; postinst normally
# handles this, but make sure no stale copy is left behind.
if [ -f /etc/init.d/lucky.apk-new ]; then
	mv -f /etc/init.d/lucky.apk-new /etc/init.d/lucky
	chmod 0755 /etc/init.d/lucky
	/etc/init.d/lucky enable >/dev/null 2>&1 || true
	log "applied /etc/init.d/lucky.apk-new"
fi

if [ -x /etc/init.d/rpcd ]; then
	/etc/init.d/rpcd restart >/dev/null 2>&1 || log "warning: rpcd restart failed"
fi
if [ -x /etc/init.d/lucky ]; then
	/etc/init.d/lucky restart >/dev/null 2>&1 || log "warning: lucky restart failed"
fi
rm -f /tmp/luci-indexcache* 2>/dev/null || true
rm -rf /tmp/luci-modulecache/* 2>/dev/null || true

log "upgrade to v${VERSION} done (Lucky core /usr/bin/lucky untouched)"
log "verify:"
log "  /usr/libexec/lucky-gate info /etc/config/lucky.daji | head -c 300"
log "  /etc/init.d/lucky status"
log "browser: hard-refresh LuCI (Ctrl+F5) to clear cached JS/CSS"
