#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 JF Boily
#
# Build an optimized "exowm.app" for daily use, sign it, and zip it to copy to another Mac:
# build/exowm-<version>.zip. It has its own bundle ID and settings (~/.config/exowm), apart from
# exowm Dev, and isn't installed or launched here.
#
# Notarization (see RELEASING.md): with a Developer ID certificate and notary credentials, the app is
# sent to Apple's notary service and the ticket stapled to it, so it opens on any Mac without
# Gatekeeper warnings. Credentials come from either
#   EXOWM_NOTARY_KEY (an App Store Connect API key's .p8 file), EXOWM_NOTARY_KEY_ID and
#   EXOWM_NOTARY_ISSUER, as the GitHub release workflow sets them, or
#   EXOWM_NOTARY_PROFILE, a keychain profile made once with `xcrun notarytool store-credentials`.
# Without them the build is signed but not notarized, unless EXOWM_REQUIRE_NOTARIZATION=1 makes that
# an error.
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

# The notary credentials as notarytool arguments; empty without any.
NOTARY=()
if [[ -n "${EXOWM_NOTARY_KEY:-}" && -n "${EXOWM_NOTARY_KEY_ID:-}" && -n "${EXOWM_NOTARY_ISSUER:-}" ]]; then
  NOTARY=(--key "$EXOWM_NOTARY_KEY" --key-id "$EXOWM_NOTARY_KEY_ID" --issuer "$EXOWM_NOTARY_ISSUER")
elif [[ -n "${EXOWM_NOTARY_PROFILE:-}" ]]; then
  NOTARY=(--keychain-profile "$EXOWM_NOTARY_PROFILE")
fi
if [[ ${#NOTARY[@]} -eq 0 && "${EXOWM_REQUIRE_NOTARIZATION:-0}" == "1" ]]; then
  log "notarization is required, but no notary credentials were given"
  exit 1
fi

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
if [[ ${#NOTARY[@]} -gt 0 && "$IDENTITY" != "Developer ID Application:"* ]]; then
  log "notarization needs a Developer ID Application certificate; found only: $IDENTITY"
  exit 1
fi
# The hardened runtime and a secure timestamp: notarization requires both, and the timestamp keeps the
# signature valid after the certificate expires. It needs the network; only a build that won't be
# notarized may do without it.
sign() { codesign --force --options runtime "$@" --sign "$IDENTITY" --identifier "$BUNDLE_ID" "$APP"; }
if ! sign --timestamp 2>/dev/null; then
  if [[ ${#NOTARY[@]} -gt 0 ]]; then
    log "Apple's timestamp server didn't answer, and notarization needs a timestamp"
    exit 1
  fi
  log "Apple's timestamp server didn't answer; signing without a timestamp"
  sign --timestamp=none
fi
codesign --verify --strict "$APP"
log "signed with: $IDENTITY"

# No resource forks or extended attributes: nothing in the app needs them, and they add __MACOSX clutter.
zip_app() {
  rm -f "$ZIP"
  ditto -c -k --norsrc --noextattr --keepParent "$APP" "$ZIP"
}
zip_app

if [[ ${#NOTARY[@]} -gt 0 ]]; then
  # Apple scans the zip, then issues a ticket for the app inside; stapling the ticket to the app lets
  # Gatekeeper check it offline. The zip is made again with the stapled app.
  log "sending to Apple's notary service; this usually takes a few minutes"
  RESULT="$(xcrun notarytool submit "$ZIP" "${NOTARY[@]}" --wait --output-format json)"
  STATUS="$(plutil -extract status raw - <<< "$RESULT" 2>/dev/null || echo unknown)"
  if [[ "$STATUS" != "Accepted" ]]; then
    log "notarization failed: $STATUS"
    SUBMISSION="$(plutil -extract id raw - <<< "$RESULT" 2>/dev/null || true)"
    [[ -n "$SUBMISSION" ]] && xcrun notarytool log "$SUBMISSION" "${NOTARY[@]}" >&2 || true
    exit 1
  fi
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  spctl --assess --type execute --verbose=2 "$APP"
  zip_app
  log "notarized and stapled"
else
  log "not notarized (no notary credentials): fine on your own Macs; see RELEASING.md for others'"
fi
log "exowm $VERSION (build $BUILD_NUMBER): $ZIP ($(du -h "$ZIP" | cut -f1 | tr -d ' '))"
