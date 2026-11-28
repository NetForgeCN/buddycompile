KIT_DIR := $(CURDIR)

.PHONY: verify pin prepare check-vendor pin-sources

verify:
	sh scripts/verify.sh

pin:
	python3 scripts/pin-sources.py
	python3 scripts/pin-geodata.py
	python3 scripts/pin-daeuniverse.py
	sh scripts/check-vendor.sh

pin-sources:
	python3 scripts/pin-sources.py
	python3 scripts/pin-oxidns.py
	python3 scripts/pin-geodata.py
	python3 scripts/pin-daeuniverse.py
	sh scripts/check-vendor.sh

check-vendor:
	sh scripts/check-vendor.sh

prepare:
	@echo "Usage: ./scripts/prepare.sh /path/to/openwrt"
