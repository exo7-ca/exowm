#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 JF Boily
#
# Build an optimized "exowm.app" for daily use, sign it, and zip it to copy to another Mac:
# build/exowm-<version>.zip. It has its own bundle ID and settings (~/.config/exowm), apart from
# exowm Dev, and isn't installed or launched here.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="exowm"
BUNDLE_ID="com.jfboily.exowm"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
# The commit count goes up with every commit, so a build number names the commit it came from.
BUILD_NUMBER="$(git -C "$ROOT" rev-list --count HEAD)"
APP="$ROOT/build/release/$APP_NAME.app"
ZIP="$ROOT/build/exowm-$VERSION.zip"

log() { echo "release.sh: $*" >&2; }

if [[ -n "$(git -C "$ROOT" status --porcelain)" ]]; then
  log "warning: uncommitted changes; build $BUILD_NUMBER won't match a commit exactly"
fi

# A Developer ID certificate if there is one (it could be notarized later), else Apple Development.
# Either way the Accessibility permission carries over to new builds signed with the same one.
signing_identity() {
  if [[ -n "${EXOWM_SIGNING_IDENTITY:-}" ]]; then
    echo "$EXOWM_SIGNING_IDENTITY"
    return
  fi
  local identities
  identities="$(security find-identity -v -p codesigning)"
  sed -nE 's/.*"(Developer ID Application: [^"]+)".*/\1/p' <<< "$identities" | head -n 1 | grep . ||
    sed -nE 's/.*"(Apple Development: [^"]+)".*/\1/p' <<< "$identities" | head -n 1
}

# `xcrun swift`, not plain `swift`: a stale Homebrew shim can shadow Apple's swift on PATH.
xcrun swift build --package-path "$ROOT" --configuration release --arch arm64
BIN_DIR="$(xcrun swift build --package-path "$ROOT" --configuration release --arch arm64 --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/exowm" "$APP/Contents/MacOS/exowm"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
mkdir -p "$APP/Contents/Library/LaunchAgents"
sed -e "s/__BUNDLE_ID__/$BUNDLE_ID/g" "$ROOT/Resources/LaunchAgent.plist" > "$APP/Contents/Library/LaunchAgents/$BUNDLE_ID.plist"
sed -e "s/__BUNDLE_ID__/$BUNDLE_ID/g" -e "s/__APP_NAME__/$APP_NAME/g" \
  "$ROOT/Resources/Info.plist" > "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy \
  -c "Set :CFBundleShortVersionString $VERSION" \
  -c "Set :CFBundleVersion $BUILD_NUMBER" \
  "$APP/Contents/Info.plist"

IDENTITY="$(signing_identity || true)"
if [[ -z "$IDENTITY" ]]; then
  log "no signing identity found: a release build needs one, or macOS forgets the Accessibility permission"
  exit 1
fi
# A secure timestamp keeps the signature valid after the certificate expires; it needs the network.
sign() { codesign --force --options runtime "$@" --sign "$IDENTITY" --identifier "$BUNDLE_ID" "$APP"; }
if ! sign --timestamp 2>/dev/null; then
  log "Apple's timestamp server didn't answer; signing without a timestamp"
  sign --timestamp=none
fi
codesign --verify --strict "$APP"
log "signed with: $IDENTITY"

rm -f "$ZIP"
# No resource forks or extended attributes: nothing in the app needs them, and they add __MACOSX clutter.
ditto -c -k --norsrc --noextattr --keepParent "$APP" "$ZIP"
log "exowm $VERSION (build $BUILD_NUMBER): $ZIP ($(du -h "$ZIP" | cut -f1 | tr -d ' '))"
