KIT_DIR := $(CURDIR)

# All refresh entry points use `make pin` (see .github/workflows/pin.yml and
# scripts/update-build.sh).
.PHONY: verify test pin check-vendor prepare

verify:
	sh scripts/verify.sh

# Behavioural tests: execute the helpers instead of grepping them.
test:
	python3 scripts/test-lib-atomic.py
	sh scripts/test-collect.sh
	sh scripts/test-release-assets.sh
	sh scripts/test-openwrt-pin.sh
	sh scripts/test-sync-restore.sh
	sh scripts/test-source-pin-guard.sh
	sh scripts/test-host-cp.sh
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

check-vendor:
	sh scripts/check-vendor.sh

prepare:
	@echo "Usage: sh scripts/prepare.sh /path/to/openwrt"
