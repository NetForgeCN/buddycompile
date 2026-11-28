KIT_DIR := $(CURDIR)

.PHONY: verify pin prepare check-vendor

verify:
	sh scripts/verify.sh

pin:
	python3 scripts/pin-geodata.py
	python3 scripts/pin-daeuniverse.py
	sh scripts/check-vendor.sh

check-vendor:
	sh scripts/check-vendor.sh

prepare:
	@echo "Usage: ./scripts/prepare.sh /path/to/openwrt"
