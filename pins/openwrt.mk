# Pinned OpenWrt source tree.
#
# The tag is a label, not the contract: what gets built is the commit below.
# scripts/openwrt-source.sh clones that tag and then verifies HEAD against
# OPENWRT_COMMIT, and it is the only way build.yml and 02-sources.sh fetch
# OpenWrt. Upstream has re-cut releases before; without the commit check a
# "rebuild the same tag" would silently compile different sources.
#
# To bump: pick the release, then
#   git ls-remote https://github.com/openwrt/openwrt 'refs/tags/vX.Y.Z^{}'
# and put the peeled commit (the one ending in ^{}) here.
OPENWRT_TAG:=v25.12.6
OPENWRT_COMMIT:=64900e756efa667774214f9c6b17c113222e01f7
