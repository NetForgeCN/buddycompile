#!/bin/sh
# Stage 4: download sources and build the firmware. Run ON THE BUILD MACHINE.
# Requires a .config produced by 03-config.sh.
set -eu
OWRT_DIR=${1:?usage: 04-build.sh <openwrt-dir>}
JOBS=${2:-$(nproc)}
OWRT_DIR=$(cd "$OWRT_DIR" && pwd)
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/lib-host.sh
. "$KIT_DIR/scripts/lib-host.sh"
# shellcheck source=scripts/lib-config.sh
. "$KIT_DIR/scripts/lib-config.sh"
cd "$OWRT_DIR"

[ -f .config ] || { echo "no .config — run 03-config.sh first" >&2; exit 1; }

# Fix the build clock before anything writes a timestamp, so rebuilding the
# same commit yields the same bytes. Must happen before `make` reads
# include/version.mk or scripts/get_source_date_epoch.sh.
# shellcheck source=scripts/lib-repro.sh
. "$KIT_DIR/scripts/lib-repro.sh"
repro_init || exit 1

# Re-seed dl/ from the repo's vendored binaries. Idempotent; guarantees the
# daeuniverse apks are present with the pinned hash before any download runs,
# so `make download` never needs to contact their mutable upstream release.
sh "$KIT_DIR/scripts/prepare.sh" "$OWRT_DIR"

# Pre-generate the package-info cache serially. A parallel `make -jN` run
# straight after prepare.sh can race two writers for the same tmp/info/*.tmp
# file ("mv: No such file or directory", observed 2026-11-28). One serial
# defconfig populates the cache; later parallel makes only read it.
#
# The defconfig result is KEPT (not restored): it is what turns the `select`
# lines generated from `DEPENDS:=+foo` into real CONFIG_PACKAGE_foo=y entries.
# Restoring the old .config here dropped every dependency a package had gained
# since the last config write, and shipped images missing them. lib-config.sh
# prints the full delta so the change is never silent.
echo "[4/4] normalizing config against current package set (serial defconfig)"
_cfg_prev=$(config_snapshot) || _cfg_prev=""
# If we are interrupted while defconfig is rewriting .config, put the previous
# copy back: a half-written .config is worse than a stale one.
restore_build_cfg() {
	if [ -n "$_cfg_prev" ] && [ -f "$_cfg_prev" ]; then
		echo "[4/4] interrupted — restoring .config from $_cfg_prev" >&2
		cp "$_cfg_prev" .config 2>/dev/null || true
	fi
}
trap restore_build_cfg HUP INT TERM
# Both streams go to a log: kconfig's package-metadata diagnostics (prosody's
# lua*5.4 deps, the luci-app-weechat recursive dependency) are printed on every
# run even though nothing is selected, and reading "error:" in a green build is
# misleading. config_report_kconfig_noise sums them up in one line.
_cfg_log="$OWRT_DIR/.buddy-defconfig.log"
if ! make -j1 defconfig >"$_cfg_log" 2>&1; then
	echo "[4/4] defconfig failed — full output:" >&2
	sed 's/^/  | /' "$_cfg_log" >&2
	# `|| true`: under `set -e` a failing verbose run would exit here and skip
	# the restore, leaving exactly the half-written .config this guard exists
	# to prevent.
	make -j1 V=s defconfig || true
	restore_build_cfg
	exit 1
fi
config_report_kconfig_noise "$_cfg_log" "4/4"
trap - HUP INT TERM
config_reconcile "$_cfg_prev" "4/4"

# Apply the fixed kernel config fragments before any target/linux oldconfig
# runs. This is the suite-style non-interactive mechanism: NETKIT and the two
# x86 options are written explicitly so kernel configuration never prompts.
echo "[4/4] applying kernel config fragments"
sh "$KIT_DIR/scripts/kernel-config.sh" "$OWRT_DIR"

KERNEL_CHANGED=0
if [ -f .buddy-diy-state.env ]; then
	# Never source build-tree state; read only the whitelisted value.
	_kchanged=$(sed -n 's/^KERNEL_CHANGED=\([01]\)$/\1/p' .buddy-diy-state.env | tail -n 1 || true)
	[ -z "$_kchanged" ] || KERNEL_CHANGED=$_kchanged
fi
if [ "$KERNEL_CHANGED" = 1 ]; then
	echo "[4/4] kernel config changed — cleaning kernel build dir"
	make target/linux/clean || echo "[4/4] WARNING: target/linux/clean failed" >&2
fi

echo "[4/4] downloading sources (jobs=$JOBS)"
if ! make -j"$JOBS" download; then
	echo "[4/4] parallel download failed — retrying serially (V=s) to reveal the real error" >&2
	make -j1 V=s download
fi

# uutils coreutils (Ubuntu 25.10+/Fedora 42+): `make tools/install` recreates
# staging_dir/host/bin/cp as a symlink to the system cp and undoes the shim
# prepare.sh installed. Run the tool install here, re-apply the shim, and only
# then build -- otherwise every `cp -fpR <pkgdir>/. <root>/` in the package
# install steps fails with "No such file or directory (os error 2)" as soon as
# a package ships an absolute symlink.
if [ "$HOST_CP_UUTILS" = 1 ]; then
	echo "[4/4] installing host tools, then re-applying the cp shim"
	# This used to be `|| true`. A failure here is not cosmetic: without host
	# tools the build dies much later, and without the shim the first package
	# shipping an absolute symlink fails with "cp: No such file or directory".
	# Retry serially once to rule out a parallel-make race, then stop.
	if ! make -j"$JOBS" tools/install >/dev/null 2>&1; then
		echo "[4/4] tools/install failed — retrying serially (V=s) to reveal the error" >&2
		make -j1 V=s tools/install
	fi
	install_cp_shim "$OWRT_DIR" || {
		echo "[4/4] ERROR: could not install the cp shim; the build would fail on a symlinked package" >&2
		exit 1
	}
fi

echo "[4/4] building firmware"
make -j"$JOBS" || make -j1 V=s

echo "[4/4] done: images in $OWRT_DIR/bin/targets/"
