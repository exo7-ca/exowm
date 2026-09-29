# `xcrun swift`, not plain `swift`: a stale Homebrew shim can shadow Apple's swift on PATH.
SWIFT := xcrun swift

.PHONY: build test run logs clean

build:
	$(SWIFT) build --arch arm64

test:
	$(SWIFT) test

# Build, bundle "exowm Dev.app", sign it, install it in ~/Applications and launch it.
run:
	./Scripts/dev.sh

logs:
	/usr/bin/log stream --level info --style compact --predicate 'subsystem BEGINSWITH "com.jfboily.exowm"'

clean:
	rm -rf .build build
