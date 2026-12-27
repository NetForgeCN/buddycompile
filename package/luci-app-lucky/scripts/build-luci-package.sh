#!/bin/sh
#
# Independent packaging for luci-app-lucky (OpenWrt 25.12.7 x86_64 firmware).
#
# Usage:
#   scripts/build-luci-package.sh [VERSION [OUT_DIR]]
#
# VERSION defaults to <PKG_VERSION>-r<PKG_RELEASE> from the root Makefile.
# It accepts 1.0.0-r12, v1.0.0-r12, or 1.0.0 (PKG_RELEASE is appended).
# OUT_DIR defaults to dist.
#
# This builds ONLY the LuCI integration packages from this repository's source:
#   * luci-app-lucky_<VER>_all.apk  (native ADB / "ADBd" via apk mkpkg, 25.12+)
#   * luci-app-lucky_<VER>_all.ipk  (ar archive for opkg)
#   * luci-i18n-lucky-zh-cn_<VER>_all.apk / .ipk
#   * sha256sums.txt
#
# The Lucky core (/usr/bin/lucky) is intentionally NOT included: it is pinned
# and bundled into the firmware at build time by lucky/Makefile. This package
# never downloads or replaces the core. `+lucky` is therefore dropped from the
# standalone package's dependency list.
#
# Set APK_TOOL to an apk-tools 3.x binary (e.g. Alpine 3.23's /sbin/apk) to
# produce native OpenWrt 25.12 ADB packages. Without it, the script fails
# closed rather than emitting a legacy gzip-tar .apk that 25.12 cannot index.
#
# SOURCE_DATE_EPOCH (or a fixed default) normalises all timestamps for
# reproducible builds.
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

make_value() {
	sed -n "s/^$1:=//p" Makefile | head -n 1
}

PKG_VERSION="$(make_value PKG_VERSION)"
PKG_RELEASE="$(make_value PKG_RELEASE)"
PKG_MAINTAINER="$(make_value PKG_MAINTAINER)"
PKG_LICENSE="$(make_value PKG_LICENSE)"
LUCI_TITLE="$(make_value LUCI_TITLE)"
for required in PKG_VERSION PKG_RELEASE PKG_MAINTAINER PKG_LICENSE; do
	if [ -z "$(eval "printf '%s' \"\$$required\"")" ]; then
		printf 'build-luci-package: cannot read %s from Makefile\n' "$required" >&2
		exit 1
	fi
done

# Single source of truth for runtime dependencies: strip leading '+' from
# LUCI_DEPENDS and drop +lucky (the core is supplied by the firmware image).
PKG_DEPENDS="$(sed -n 's/^LUCI_DEPENDS:=//p' Makefile | head -n 1 |
	tr ' ' '\n' | sed 's/^+//; /^$/d' | grep -vx 'lucky' | tr '\n' ' ' | sed 's/ *$//')"
if [ -z "$PKG_DEPENDS" ]; then
	PKG_DEPENDS='luci-base'
fi
PKG_DEPENDS_IPK="$(printf '%s' "$PKG_DEPENDS" | sed 's/ /, /g')"

VERSION_INPUT="${1:-${PKG_VERSION}-r${PKG_RELEASE}}"
OUT_DIR="${2:-dist}"
VERSION_INPUT="$(printf '%s' "$VERSION_INPUT" | sed 's/^v//')"
case "$VERSION_INPUT" in
	[0-9]*.[0-9]*.[0-9]*-r[0-9]*) VERSION="$VERSION_INPUT" ;;
	[0-9]*.[0-9]*.[0-9]*)          VERSION="${VERSION_INPUT}-r${PKG_RELEASE}" ;;
	*) printf 'build-luci-package: invalid version %s\n' "$VERSION_INPUT" >&2; exit 1 ;;
esac

PKG_NAME='luci-app-lucky'
I18N_PKG_NAME='luci-i18n-lucky-zh-cn'
PKG_FILE_BASE="${PKG_NAME}_${VERSION}_all"
I18N_FILE_BASE="${I18N_PKG_NAME}_${VERSION}_all"
REPO_URL='https://github.com/NetForgeCN/luci-app-lucky'
DESCRIPTION='LuCI support for Lucky (core bundled at build time)'

need_cmd() {
	command -v "$1" >/dev/null 2>&1 || {
		printf 'build-luci-package: required command not found: %s\n' "$1" >&2
		exit 1
	}
}
need_cmd tar
need_cmd gzip
need_cmd ar
need_cmd node
if command -v sha256sum >/dev/null 2>&1; then
	sha256_list() { sha256sum "$@"; }
elif command -v shasum >/dev/null 2>&1; then
	sha256_list() { shasum -a 256 "$@"; }
else
	printf 'build-luci-package: sha256sum or shasum is required\n' >&2
	exit 1
fi

APK_TOOL="${APK_TOOL:-$(command -v apk || true)}"
if [ -z "$APK_TOOL" ] || [ ! -x "$APK_TOOL" ]; then
	printf 'build-luci-package: apk-tools 3.x required (set APK_TOOL, or run in Alpine 3.23)\n' >&2
	exit 1
fi
if ! "$APK_TOOL" --version 2>/dev/null | grep -q '^apk-tools 3\.'; then
	printf 'build-luci-package: expected apk-tools 3.x for native ADB packages, got: ' >&2
	"$APK_TOOL" --version >&2 || true
	exit 1
fi

export COPYFILE_DISABLE=1
export LC_ALL=C

BUILD_EPOCH="${SOURCE_DATE_EPOCH:-315532800}"
case "$BUILD_EPOCH" in
	''|*[!0-9]*) printf 'build-luci-package: invalid SOURCE_DATE_EPOCH: %s\n' "$BUILD_EPOCH" >&2; exit 1 ;;
esac
export SOURCE_DATE_EPOCH="$BUILD_EPOCH"
TOUCH_STAMP="$(date -u -r "$BUILD_EPOCH" +%Y%m%d%H%M.%S 2>/dev/null || \
	date -u -d "@$BUILD_EPOCH" +%Y%m%d%H%M.%S 2>/dev/null || true)"
[ -n "$TOUCH_STAMP" ] || {
	printf 'build-luci-package: cannot format epoch %s for touch\n' "$BUILD_EPOCH" >&2
	exit 1
}

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/lucky-package-build.XXXXXX")"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT HUP INT TERM

mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

normalize_tree() {
	find "$1" -exec touch -h -t "$TOUCH_STAMP" {} + 2>/dev/null || true
}

write_file_list() {
	(cd "$1" && find . ! -name . | sed 's#^\./##' | LC_ALL=C sort) > "$2"
}

tar_create_gz_from_dir() {
	out="$1"
	dir="$2"
	list="$TMP_DIR/$(basename "$out").list"
	normalize_tree "$dir"
	write_file_list "$dir" "$list"
	tar --format=ustar --owner=0 --group=0 --numeric-owner --no-recursion \
		--mtime="@$BUILD_EPOCH" -cf - -C "$dir" -T "$list" | gzip -9n > "$out"
	rm -f "$list"
}

installed_size() {
	find "$1" -type f -exec wc -c {} + | awk 'END { print $1 + 0 }'
}

create_ipk() {
	out="$1"
	control_tar="$2"
	data_tar="$3"
	dir="$TMP_DIR/ipk-$(basename "$out" .ipk)"
	rm -rf "$dir"
	mkdir -p "$dir"
	printf '2.0\n' > "$dir/debian-binary"
	cp "$control_tar" "$dir/control.tar.gz"
	cp "$data_tar" "$dir/data.tar.gz"
	normalize_tree "$dir"
	(cd "$dir" && ar rcsD "$out" debian-binary control.tar.gz data.tar.gz)
}

write_postinst() {
	out="$1"
	cat > "$out" <<'EOF'
#!/bin/sh
[ -n "${IPKG_INSTROOT:-}" ] && exit 0
# OpenWrt 25.12 apk does not export IPKG_INSTROOT; it chroots into the target
# root instead. /proc/1 only exists on a live system.
[ -d /proc/1 ] || exit 0
# apk treats /etc/init.d/* as protected: on upgrade the new script lands as
# .apk-new while the old one keeps running. This package owns the file.
if [ -f /etc/init.d/lucky.apk-new ]; then
	mv -f /etc/init.d/lucky.apk-new /etc/init.d/lucky
	chmod 0755 /etc/init.d/lucky
	/etc/init.d/lucky enable >/dev/null 2>&1 || true
fi
rm -f /tmp/luci-indexcache* 2>/dev/null || true
rm -rf /tmp/luci-modulecache/* 2>/dev/null || true
if [ -x /etc/init.d/rpcd ]; then
	/etc/init.d/rpcd restart >/dev/null 2>&1 || true
fi
exit 0
EOF
	chmod 0755 "$out"
}

write_postrm() {
	out="$1"
	cat > "$out" <<'EOF'
#!/bin/sh
[ -n "${IPKG_INSTROOT:-}" ] && exit 0
[ -d /proc/1 ] || exit 0
rm -f /tmp/luci-indexcache* 2>/dev/null || true
rm -rf /tmp/luci-modulecache/* 2>/dev/null || true
if [ -x /etc/init.d/rpcd ]; then
	/etc/init.d/rpcd restart >/dev/null 2>&1 || true
fi
exit 0
EOF
	chmod 0755 "$out"
}

write_i18n_postinst() {
	out="$1"
	cat > "$out" <<'EOF'
#!/bin/sh
[ -n "${IPKG_INSTROOT:-}" ] && exit 0
[ -d /proc/1 ] || exit 0
if [ -x /etc/uci-defaults/luci-i18n-lucky-zh-cn ]; then
	/etc/uci-defaults/luci-i18n-lucky-zh-cn >/dev/null 2>&1 || true
fi
rm -f /tmp/luci-indexcache* 2>/dev/null || true
rm -rf /tmp/luci-modulecache/* 2>/dev/null || true
if [ -x /etc/init.d/rpcd ]; then
	/etc/init.d/rpcd restart >/dev/null 2>&1 || true
fi
exit 0
EOF
	chmod 0755 "$out"
}

CONTROL_DIR="$TMP_DIR/control"
DATA_DIR="$TMP_DIR/data"
APK_CONTROL_DIR="$TMP_DIR/apk-control"
mkdir -p "$CONTROL_DIR" "$DATA_DIR" "$APK_CONTROL_DIR"

# Stage the payload: htdocs/ -> www/, root/ -> /
mkdir -p "$DATA_DIR/www"
if [ -d htdocs ]; then
	cp -R htdocs/. "$DATA_DIR/www/"
fi
if [ -d root ]; then
	cp -R root/. "$DATA_DIR/"
fi
for script in \
	usr/libexec/lucky-gate \
	usr/bin/luckyarch \
	etc/init.d/lucky \
	etc/uci-defaults/66_luci-lucky; do
	[ -f "$DATA_DIR/$script" ] && chmod 0755 "$DATA_DIR/$script"
done

cat > "$CONTROL_DIR/control" <<EOF
Package: $PKG_NAME
Version: $VERSION
Architecture: all
Maintainer: $PKG_MAINTAINER
Depends: $PKG_DEPENDS_IPK
Source: $REPO_URL
Section: luci
Priority: optional
Description: $DESCRIPTION
License: $PKG_LICENSE
EOF
write_postinst "$CONTROL_DIR/postinst"
write_postrm "$CONTROL_DIR/postrm"

tar_create_gz_from_dir "$TMP_DIR/control.tar.gz" "$CONTROL_DIR"
tar_create_gz_from_dir "$TMP_DIR/data.tar.gz" "$DATA_DIR"
create_ipk "$OUT_DIR/${PKG_FILE_BASE}.ipk" "$TMP_DIR/control.tar.gz" "$TMP_DIR/data.tar.gz"

cat > "$APK_CONTROL_DIR/.PKGINFO" <<EOF
pkgname = $PKG_NAME
pkgver = $VERSION
pkgdesc = $DESCRIPTION
url = $REPO_URL
builddate = $BUILD_EPOCH
packager = $PKG_MAINTAINER
size = $(installed_size "$DATA_DIR")
arch = noarch
origin = $PKG_NAME
license = $PKG_LICENSE
EOF
for dep in $PKG_DEPENDS; do
	printf 'depend = %s\n' "$dep" >> "$APK_CONTROL_DIR/.PKGINFO"
done
write_postinst "$APK_CONTROL_DIR/.post-install"
cp "$APK_CONTROL_DIR/.post-install" "$APK_CONTROL_DIR/.post-upgrade"
cp "$CONTROL_DIR/postrm" "$APK_CONTROL_DIR/.post-deinstall"

sh scripts/build-apk-mkpkg.sh \
	"$APK_TOOL" "$OUT_DIR/${PKG_FILE_BASE}.apk" \
	"$PKG_NAME" "$VERSION" "all" "$DESCRIPTION" \
	"$REPO_URL" "$PKG_LICENSE" "$PKG_NAME" "$PKG_MAINTAINER" \
	"$PKG_DEPENDS" "$DATA_DIR" "$APK_CONTROL_DIR"

printf 'Wrote %s.ipk and %s.apk\n' "$OUT_DIR/$PKG_FILE_BASE" "$OUT_DIR/$PKG_FILE_BASE"

# Translation package (zh_Hans), matching the buildroot luci-i18n-* layout.
if [ -f po/zh_Hans/lucky.po ]; then
	I18N_CONTROL_DIR="$TMP_DIR/i18n-control"
	I18N_DATA_DIR="$TMP_DIR/i18n-data"
	I18N_APK_CONTROL_DIR="$TMP_DIR/i18n-apk-control"
	mkdir -p "$I18N_CONTROL_DIR" "$I18N_APK_CONTROL_DIR" \
		"$I18N_DATA_DIR/usr/lib/lua/luci/i18n" "$I18N_DATA_DIR/etc/uci-defaults"

	cat > "$I18N_CONTROL_DIR/control" <<EOF
Package: $I18N_PKG_NAME
Version: $VERSION
Architecture: all
Maintainer: $PKG_MAINTAINER
Depends: $PKG_NAME
Source: $REPO_URL
Section: luci
Priority: optional
License: $PKG_LICENSE
Description: Simplified Chinese translation for luci-app-lucky
EOF
	cat > "$I18N_DATA_DIR/etc/uci-defaults/$I18N_PKG_NAME" <<'EOF'
uci set luci.languages.zh_cn='简体中文 (Simplified Chinese)'
uci commit luci
EOF
	chmod 0755 "$I18N_DATA_DIR/etc/uci-defaults/$I18N_PKG_NAME"
	write_i18n_postinst "$I18N_CONTROL_DIR/postinst"
	node scripts/po2lmo.mjs po/zh_Hans/lucky.po \
		"$I18N_DATA_DIR/usr/lib/lua/luci/i18n/lucky.zh-cn.lmo"

	tar_create_gz_from_dir "$TMP_DIR/i18n-control.tar.gz" "$I18N_CONTROL_DIR"
	tar_create_gz_from_dir "$TMP_DIR/i18n-data.tar.gz" "$I18N_DATA_DIR"
	create_ipk "$OUT_DIR/${I18N_FILE_BASE}.ipk" \
		"$TMP_DIR/i18n-control.tar.gz" "$TMP_DIR/i18n-data.tar.gz"

	cat > "$I18N_APK_CONTROL_DIR/.PKGINFO" <<EOF
pkgname = $I18N_PKG_NAME
pkgver = $VERSION
pkgdesc = Simplified Chinese translation for luci-app-lucky
url = $REPO_URL
builddate = $BUILD_EPOCH
packager = $PKG_MAINTAINER
size = $(installed_size "$I18N_DATA_DIR")
arch = noarch
origin = $I18N_PKG_NAME
license = $PKG_LICENSE
depend = $PKG_NAME
EOF
	write_i18n_postinst "$I18N_APK_CONTROL_DIR/.post-install"
	cp "$I18N_APK_CONTROL_DIR/.post-install" "$I18N_APK_CONTROL_DIR/.post-upgrade"

	sh scripts/build-apk-mkpkg.sh \
		"$APK_TOOL" "$OUT_DIR/${I18N_FILE_BASE}.apk" \
		"$I18N_PKG_NAME" "$VERSION" "all" \
		"Simplified Chinese translation for luci-app-lucky" \
		"$REPO_URL" "$PKG_LICENSE" "$I18N_PKG_NAME" "$PKG_MAINTAINER" \
		"$PKG_NAME" "$I18N_DATA_DIR" "$I18N_APK_CONTROL_DIR"

	(cd "$OUT_DIR" && sha256_list \
		"${PKG_FILE_BASE}.apk" "${PKG_FILE_BASE}.ipk" \
		"${I18N_FILE_BASE}.apk" "${I18N_FILE_BASE}.ipk") > "$OUT_DIR/sha256sums.txt"
	printf 'Wrote %s.ipk and %s.apk\n' "$OUT_DIR/$I18N_FILE_BASE" "$OUT_DIR/$I18N_FILE_BASE"
else
	(cd "$OUT_DIR" && sha256_list \
		"${PKG_FILE_BASE}.apk" "${PKG_FILE_BASE}.ipk") > "$OUT_DIR/sha256sums.txt"
fi

(cd "$OUT_DIR" && sha256sum -c sha256sums.txt)
