# Paths to preserve across sysupgrade, in the format expected by
# /lib/upgrade/keep.d: one path per line, `#` starts a comment.
#
# Lucky stores every real setting (reverse proxy rules, DDNS, certificates,
# WOL, STUN, cron) in its own directory, NOT in UCI. /etc/config/lucky is only
# a shell (enabled / log / configdir). A conffile declaration for the directory
# would work too, but the directory does not exist at build time -- it is
# created by the daemon on first start -- and conffiles are checksum-based.
# keep.d is exactly the static-path mechanism for this case.
/etc/config/lucky.daji
