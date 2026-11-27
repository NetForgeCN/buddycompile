KIT_DIR := $(CURDIR)

.PHONY: verify pin prepare

verify:
	sh scripts/verify.sh

pin:
	python3 scripts/pin-geodata.py
	python3 scripts/pin-daeuniverse.py

prepare:
	@echo "Usage: ./scripts/prepare.sh /path/to/openwrt"
