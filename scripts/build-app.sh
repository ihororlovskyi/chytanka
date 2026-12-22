#!/usr/bin/env sh
set -e

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PROJECT_ROOT=$(dirname "$SCRIPT_DIR")
cd "$PROJECT_ROOT"

swift build -c release --arch arm64
BIN_DIR=$(swift build -c release --arch arm64 --show-bin-path)

APP="$PROJECT_ROOT/build/Chytanka.app"
if [ "${1:-}" = --archive ]; then
  mkdir -p "$PROJECT_ROOT/build"
  STAGE=$(mktemp -d "$PROJECT_ROOT/build/candidate.XXXXXX")
  APP="$STAGE/Chytanka.app"
fi
mkdir -p "$APP/Contents/MacOS"
cp "$BIN_DIR/chytanka" "$APP/Contents/MacOS/chytanka"
cp "$PROJECT_ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
plutil -replace ChytankaBuildDate -string "$(date -u +%F)" "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
cp "$PROJECT_ROOT/Resources/cmudict.dict" "$APP/Contents/Resources/"
cp "$PROJECT_ROOT/Resources/cmudict-LICENSE" "$APP/Contents/Resources/cmudict-LICENSE.txt"
cp Resources/Tryzub.svg Resources/agent-stop.py Resources/chytanka-pi.ts Resources/Chytanka.icns "$APP/Contents/Resources/"
cp -R "$PROJECT_ROOT/Resources/uk.lproj" "$APP/Contents/Resources/"
codesign --force --sign - "$APP"

# Packaging must not reset permissions for the installed copy.
if [ "${1:-}" = --archive ]; then
  codesign --verify --deep --strict "$APP"
  VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
  test "$VERSION" = "$(plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist")"
  test "$VERSION" = "$(plutil -extract version raw package.json)"
  ARCHIVE="$STAGE/Chytanka-v$VERSION.zip"
  ditto --norsrc -c -k --keepParent "$APP" "$ARCHIVE"
  echo "$ARCHIVE"
  exit 0
fi

# An ad-hoc signature changes with every build, so an old Accessibility grant
# stays visible in System Settings but no longer applies. Reset it to get a fresh prompt.
tccutil reset Accessibility com.ihororlovskyi.chytanka >/dev/null 2>&1 || true

echo "$APP"
