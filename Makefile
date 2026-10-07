# `xcrun swift`, not plain `swift`: a stale Homebrew shim can shadow Apple's swift on PATH.
SWIFT := xcrun swift

.PHONY: build test run release icon logs clean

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

# Redraw the app icon from Scripts/icon.swift into Resources/AppIcon.icns.
icon:
	rm -rf build/AppIcon.iconset
	$(SWIFT) Scripts/icon.swift build/AppIcon.iconset
	iconutil --convert icns --output Resources/AppIcon.icns build/AppIcon.iconset

logs:
	/usr/bin/log stream --level info --style compact --predicate 'subsystem BEGINSWITH "com.jfboily.exowm"'

clean:
	rm -rf .build build
