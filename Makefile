SWIFTFORMAT ?= swiftformat
SWIFTLINT ?= swiftlint

SWIFT_SOURCES := Sources Tests Package.swift

.PHONY: format check-format lint check-version doc-coverage check

format:
	"$(SWIFTFORMAT)" $(SWIFT_SOURCES) --config .swiftformat --cache ignore

check-format:
	"$(SWIFTFORMAT)" $(SWIFT_SOURCES) --config .swiftformat --lint --cache ignore

lint:
	"$(SWIFTLINT)" lint --strict --no-cache --config .swiftlint.yml

check-version:
	/bin/sh Scripts/check-version.sh

doc-coverage:
	python3 -I Scripts/doc-coverage.py

check: check-format lint check-version doc-coverage
