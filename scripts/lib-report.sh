#!/bin/sh
# Build report helpers: elapsed time, firmware directory, ccache statistics.
#
# Sourced (never executed) by the stage scripts and the two orchestrators.
#
# Why not the shell's `time` builtin: its output is fixed English
# (real/user/sys), it cannot carry a step label, and on a log with twenty
# steps nobody can match a duration to the command that produced it. These
# helpers take the start epoch explicitly and print one Chinese line per step,
# so `--update` output stays readable end to end.

# path_rel <from-dir> <target>
# Lexical relative path from <from-dir> to <target>; prints <target> unchanged
# when they share no prefix. No symlink resolution -- this is for humans to
# paste into a shell, never for a decision.
path_rel() {
	_from=${1%/}
	_to=$2
	_up=
	while :; do
		case "$_to" in
			"$_from"/*)
				printf '%s%s\n' "$_up" "${_to#"$_from"/}"
				return 0
				;;
		esac
		if [ "$_to" = "$_from" ]; then
			printf '%s\n' "${_up:-.}"
			return 0
		fi
		[ "$_from" = "/" ] && break
		_from=$(dirname "$_from")
		_up="$_up../"
	done
	printf '%s\n' "$_to"
}

# now_epoch: single source of "what time is it" for every timer below.
now_epoch() { date +%s; }

# fmt_duration <seconds> -> "3 秒" / "2 分 5 秒" / "1 小时 4 分 12 秒"
fmt_duration() {
	_s=${1:-0}
	case "$_s" in '' | *[!0-9]*) _s=0 ;; esac
	_h=$((_s / 3600))
	_m=$(((_s % 3600) / 60))
	_r=$((_s % 60))
	if [ "$_h" -gt 0 ]; then
		printf '%d 小时 %d 分 %d 秒' "$_h" "$_m" "$_r"
	elif [ "$_m" -gt 0 ]; then
		printf '%d 分 %d 秒' "$_m" "$_r"
	else
		printf '%d 秒' "$_r"
	fi
}

# report_elapsed <label> <start-epoch>
# Prints nothing when the start value is missing or not a number: a timer must
# never be the reason a build dies.
report_elapsed() {
	_l=${1:-总计}
	_s=${2:-}
	case "$_s" in '' | *[!0-9]*) return 0 ;; esac
	_e=$(now_epoch)
	_d=$((_e - _s))
	[ "$_d" -ge 0 ] || _d=0
	echo "   耗时（${_l}）：$(fmt_duration "$_d")"
}

# report_firmware <openwrt-dir> <kit-dir>
# Shows where the images landed, using the path the operator actually walks:
# relative to the kit (where every command in the README is run from).
report_firmware() {
	_fw=$1/bin/targets/x86/64
	_rel=$(path_rel "$2" "$_fw")
	echo
	echo "== 编译完成。固件目录：$_rel"
	if [ -d "$_fw" ]; then
		_found=0
		for _f in "$_fw"/*.img.gz "$_fw"/*.img "$_fw"/*kernel.bin \
			"$_fw"/*rootfs.tar.gz "$_fw"/*.manifest; do
			[ -f "$_f" ] || continue
			_found=1
			printf '   %-58s %s\n' "$(basename "$_f")" "$(du -h "$_f" 2>/dev/null | cut -f1)"
		done
		[ "$_found" = 1 ] || echo "   （目录里还没有镜像文件）"
	else
		echo "   （目录不存在：${_fw}）"
	fi
	echo "   进入该目录：cd $_rel"
	# A child process cannot change its parent shell's cwd, so a `cd` inside
	# this script would be a lie; print the command instead of pretending.
	echo "   （脚本是独立进程，改不了你当前 shell 的目录，上面这行可直接粘贴）"
}

# report_ccache <openwrt-dir>
# OpenWrt compiles through ccache when CONFIG_CCACHE=y (rules.mk wraps
# TARGET_CC/HOSTCC) and keeps the cache in CONFIG_CCACHE_DIR, defaulting to
# $(TOPDIR)/.ccache. Without this report the cache is invisible: a build that
# hit nothing looks exactly like one that hit everything.
report_ccache() {
	_owrt=$1
	_cfg=$_owrt/.config
	if ! grep -q '^CONFIG_CCACHE=y' "$_cfg" 2>/dev/null; then
		echo "== ccache：当前配置没开 CONFIG_CCACHE，本次编译没有走缓存"
		return 0
	fi
	_bin=
	if [ -x "$_owrt/staging_dir/host/bin/ccache" ]; then
		_bin=$_owrt/staging_dir/host/bin/ccache
	elif command -v ccache >/dev/null 2>&1; then
		_bin=$(command -v ccache)
	fi
	if [ -z "$_bin" ]; then
		echo "== ccache：配置里启用了，但找不到 ccache（$_owrt/staging_dir/host/bin/ccache）"
		return 0
	fi
	_dir=$(sed -n 's/^CONFIG_CCACHE_DIR="\(.*\)"$/\1/p' "$_cfg" | tail -n 1)
	[ -n "$_dir" ] || _dir=$_owrt/.ccache
	if [ ! -d "$_dir" ]; then
		echo "== ccache：缓存目录 $_dir 还不存在（首轮编译，无统计）"
		return 0
	fi
	_stats=$(CCACHE_DIR="$_dir" "$_bin" --show-stats 2>/dev/null || true)
	echo "== ccache 统计（缓存目录 ${_dir}）"
	_cacheable=$(printf '%s\n' "$_stats" | awk '/^Cacheable calls:/{print $3; exit}')
	_hits=$(printf '%s\n' "$_stats" | awk '/^[[:space:]]*Hits:/{print $2; exit}')
	_size=$(printf '%s\n' "$_stats" | awk '/Cache size/{print $4" / "$6; exit}')
	case "$_cacheable" in '' | *[!0-9]*) _cacheable=0 ;; esac
	case "$_hits" in '' | *[!0-9]*) _hits=0 ;; esac
	if [ "$_cacheable" -gt 0 ]; then
		_rate=$(awk -v h="$_hits" -v c="$_cacheable" 'BEGIN{printf "%.1f", h*100/c}')
		echo "   命中 $_hits 次 / 可缓存调用 $_cacheable 次（命中率 $_rate%）"
		if [ -n "$_size" ]; then
			echo "   缓存占用 $_size GiB"
		fi
	else
		# ccache 3.x or an unparsable layout: show what it said rather than
		# pretending the cache is empty.
		printf '%s\n' "$_stats" | sed 's/^/   /'
	fi
	echo "   完整统计：CCACHE_DIR=$_dir $_bin --show-stats"
}
