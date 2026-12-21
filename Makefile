KIT_DIR := $(CURDIR)

# The daily workflow, update-build.sh and this Makefile all call `make pin`
# as the single refresh entry point. `pin-sources` is kept as a compatibility
# alias so old notes still work; both run the exact same script set.
.PHONY: verify test pin pin-sources prepare check-vendor

verify:
	sh scripts/verify.sh

# Behaviour tests only: these execute the helpers instead of grepping them.
test:
	python3 scripts/test-lib-atomic.py
	sh scripts/test-collect.sh
	sh scripts/test-release-assets.sh
	sh scripts/test-openwrt-pin.sh
	sh scripts/test-sync-restore.sh
	sh scripts/test-source-pin-guard.sh
	sh scripts/test-cp-shim.sh
	sh scripts/test-defconfig-noise.sh
	sh scripts/test-config-restore.sh
	python3 scripts/test-geodata-sync.py
	sh scripts/test-sources-guard.sh
	sh scripts/test-config-path.sh
	sh scripts/test-report.sh
	sh scripts/test-build-reuse.sh
	sh scripts/test-publish-packages.sh
	sh scripts/test-release-packages.sh

pin:
	python3 scripts/pin-sources.py
	python3 scripts/pin-geodata.py
	python3 scripts/pin-daeuniverse.py
	python3 scripts/pin-airplay2.py
	sh scripts/check-vendor.sh

pin-sources: pin

check-vendor:
	sh scripts/check-vendor.sh

prepare:
	@echo "Usage: ./scripts/prepare.sh /path/to/openwrt"
