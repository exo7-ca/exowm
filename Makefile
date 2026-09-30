# `xcrun swift`, not plain `swift`: a stale Homebrew shim can shadow Apple's swift on PATH.
SWIFT := xcrun swift

.PHONY: build test run release logs clean

build:
	$(SWIFT) build --arch arm64

test:
	$(SWIFT) test

# Build, bundle "exowm Dev.app", sign it, install it in ~/Applications and launch it.
run:
	./Scripts/dev.sh

# Build an optimized, signed "exowm.app" and zip it for another Mac: build/exowm-<version>.zip.
release:
	./Scripts/release.sh

logs:
	/usr/bin/log stream --level info --style compact --predicate 'subsystem BEGINSWITH "com.jfboily.exowm"'

clean:
	rm -rf .build build
