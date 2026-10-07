#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 JF Boily
#
# Build exowm, bundle it as "exowm Dev.app", sign it, install it in ~/Applications and launch it.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="exowm Dev"
BUNDLE_ID="com.jfboily.exowm.dev"
INSTALL_DIR="${EXOWM_INSTALL_DIR:-$HOME/Applications}"
STAGED_APP="$ROOT/build/$APP_NAME.app"
INSTALLED_APP="$INSTALL_DIR/$APP_NAME.app"
PROCESS_PATTERN="$APP_NAME.app/Contents/MacOS/exowm"

log() { echo "dev.sh: $*" >&2; }

# A stable signing identity keeps the Accessibility permission valid across rebuilds.
# An ad hoc signature changes with every build, and macOS silently stops honouring the permission.
signing_identity() {
  if [[ -n "${EXOWM_SIGNING_IDENTITY:-}" ]]; then
    echo "$EXOWM_SIGNING_IDENTITY"
  else
    security find-identity -v -p codesigning | sed -nE 's/.*"(Apple Development: [^"]+)".*/\1/p' | head -n 1
  fi
}

# `xcrun swift`, not plain `swift`: a stale Homebrew shim can shadow Apple's swift on PATH.
xcrun swift build --package-path "$ROOT" --arch arm64
BIN_DIR="$(xcrun swift build --package-path "$ROOT" --arch arm64 --show-bin-path)"

rm -rf "$STAGED_APP"
mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources"
cp "$BIN_DIR/exowm" "$STAGED_APP/Contents/MacOS/exowm"
cp "$ROOT/Resources/AppIcon.icns" "$STAGED_APP/Contents/Resources/AppIcon.icns"
sed -e "s/__BUNDLE_ID__/$BUNDLE_ID/g" -e "s/__APP_NAME__/$APP_NAME/g" \
  "$ROOT/Resources/Info.plist" > "$STAGED_APP/Contents/Info.plist"

IDENTITY="$(signing_identity)"
if [[ -z "$IDENTITY" ]]; then
  log "no signing identity found; signing ad hoc (re-grant Accessibility after every build)"
  IDENTITY="-"
fi
codesign --force --timestamp=none --sign "$IDENTITY" --identifier "$BUNDLE_ID" "$STAGED_APP"
log "signed with: $IDENTITY"

# Quit the running copy (exowm treats SIGTERM like Quit and unparks its windows), then install and launch.
# A copy that hangs gets killed; the new one takes any still-parked windows back into its layout.
pkill -TERM -f "$PROCESS_PATTERN" || true
for _ in {1..40}; do
  pgrep -f "$PROCESS_PATTERN" >/dev/null || break
  sleep 0.25
done
if pgrep -f "$PROCESS_PATTERN" >/dev/null; then
  log "$APP_NAME didn't quit within 10 s; killing it"
  pkill -KILL -f "$PROCESS_PATTERN" || true
  sleep 1
fi

mkdir -p "$INSTALL_DIR"
rm -rf "$INSTALLED_APP"
ditto "$STAGED_APP" "$INSTALLED_APP"
log "installed $INSTALLED_APP"
open "$INSTALLED_APP"
