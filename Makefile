KIT_DIR := $(CURDIR)

# The daily workflow, update-build.sh and this Makefile all call `make pin`
# as the single refresh entry point. `pin-sources` is kept as a compatibility
# alias so old notes still work; both run the exact same script set.
.PHONY: verify pin pin-sources prepare check-vendor

verify:
	sh scripts/verify.sh

pin:
	python3 scripts/pin-sources.py
	python3 scripts/pin-geodata.py
	python3 scripts/pin-daeuniverse.py
	sh scripts/check-vendor.sh

pin-sources: pin

check-vendor:
	sh scripts/check-vendor.sh

prepare:
	@echo "Usage: ./scripts/prepare.sh /path/to/openwrt"
