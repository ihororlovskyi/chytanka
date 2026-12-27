#!/usr/bin/env sh
# build-app.sh            build build/Chytanka.app
# build-app.sh --archive  package a signed ZIP
# build-app.sh --rc N     release candidate N of a clean commit in build/rc, nothing else
#
# No form resets permissions: the installed copy has the same bundle id and would lose them.
#
# --rc signs with one certificate, so that macOS keeps the permissions between candidates.
# CHYTANKA_SIGN_IDENTITY takes another one, or - for an ad-hoc signature.
#
# --rc also builds the private HolosTTS listening test when CHYTANKA_HOLOS_MODEL and
# CHYTANKA_HOLOS_RUNTIME are set. The published paths never do.
set -e

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PROJECT_ROOT=$(dirname "$SCRIPT_DIR")
cd "$PROJECT_ROOT"

MODE=${1:-}
RC=
HOLOS=
IDENTITY=-
case "$MODE" in
  ""|--archive) ;;
  --rc)
    RC=${2:-}
    case "$RC" in ""|0*|*[!0-9]*) echo "Usage: $0 --rc N" >&2; exit 2 ;; esac
    if [ -n "$(git status --porcelain)" ]; then
      echo "Commit or remove the changes first: a release candidate is built from a clean tree." >&2
      exit 1
    fi
    HOLOS=${CHYTANKA_HOLOS_MODEL:-}
    # Ihor Orlovskyi Apps, self-signed: only its owner has the key.
    IDENTITY=${CHYTANKA_SIGN_IDENTITY:-6F1E8FF369386FA1119416700E2D41F0DDA487DF}
    if [ "$IDENTITY" != - ]; then
      case "$(security find-identity -p codesigning)" in
        *"$IDENTITY"*) ;;
        *)
          echo "No certificate $IDENTITY in the keychain. Set CHYTANKA_SIGN_IDENTITY to yours, or to - for an ad-hoc signature." >&2
          exit 1
          ;;
      esac
    fi
    ;;
  *) echo "Usage: $0 [--archive | --rc N]" >&2; exit 2 ;;
esac

set -- -c release --arch arm64
if [ -n "$HOLOS" ]; then
  : "${CHYTANKA_HOLOS_RUNTIME:?Set CHYTANKA_HOLOS_RUNTIME too}"
  # A separate scratch folder, so that no object file reaches a public build.
  set -- "$@" --scratch-path "$PROJECT_ROOT/build/.rc-holos" -Xswiftc -DCHYTANKA_HOLOS
fi
swift build "$@"
BIN_DIR=$(swift build "$@" --show-bin-path)

APP="$PROJECT_ROOT/build/Chytanka.app"
if [ "$MODE" = --archive ]; then
  mkdir -p "$PROJECT_ROOT/build"
  STAGE=$(mktemp -d "$PROJECT_ROOT/build/candidate.XXXXXX")
  APP="$STAGE/Chytanka.app"
elif [ "$MODE" = --rc ]; then
  APP="$PROJECT_ROOT/build/rc/Chytanka.app"
  # Nothing is deleted: an earlier candidate moves aside.
  if [ -e "$APP" ] || [ -L "$APP" ]; then
    PREVIOUS=$(mktemp -d "$PROJECT_ROOT/build/rc/previous.XXXXXX")
    # Not named .app, so that macOS does not list it as a second Chytanka.
    mv "$APP" "$PREVIOUS/Chytanka.app.previous"
  fi
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/chytanka" "$APP/Contents/MacOS/chytanka"
# The debug table names every object file with its full path on this Mac.
strip -S "$APP/Contents/MacOS/chytanka"
PLIST="$APP/Contents/Info.plist"
cp "$PROJECT_ROOT/Resources/Info.plist" "$PLIST"
plutil -replace AppBuildDate -string "$(date -u +%F)" "$PLIST"
if COMMIT=$(git rev-parse --short=7 HEAD 2>/dev/null); then
  plutil -replace AppCommit -string "$COMMIT" "$PLIST"
  # The build time grows with every build, also across squash merges.
  plutil -replace CFBundleVersion -string "$(date -u +%s)" "$PLIST"
fi
cp "$PROJECT_ROOT/Resources/cmudict.dict" "$APP/Contents/Resources/"
cp "$PROJECT_ROOT/Resources/cmudict-LICENSE" "$APP/Contents/Resources/cmudict-LICENSE.txt"
cp install.sh Resources/Status-*.svg Resources/agent-stop.py Resources/chytanka-pi.ts Resources/Chytanka.icns Resources/ChytankaSymbols.ttf "$APP/Contents/Resources/"
cp -R "$PROJECT_ROOT/Resources/uk.lproj" "$APP/Contents/Resources/"
if [ -n "$RC" ]; then
  plutil -replace AppPrerelease -string "rc$RC" "$PLIST"
fi
if [ -n "$HOLOS" ]; then
  # Only the paths and the worker: models and presets stay where they are on this Mac.
  plutil -replace HolosModel -string "$HOLOS" "$PLIST"
  plutil -replace HolosRuntime -string "$CHYTANKA_HOLOS_RUNTIME" "$PLIST"
  PRESETS=$("$CHYTANKA_HOLOS_RUNTIME/.venv/bin/python" -IBc 'import json, numpy, sys
print(json.dumps([str(name) for name in numpy.load(sys.argv[1])["names"]]))' "$HOLOS/voices.npz")
  plutil -replace HolosPresets -json "$PRESETS" "$PLIST"
  cp scripts/holos-worker.py "$APP/Contents/Resources/"
fi
codesign --force --sign "$IDENTITY" "$APP"

if [ "$MODE" = --rc ]; then
  codesign --verify --deep --strict "$APP"
  plutil -lint "$PLIST" >/dev/null
  echo "$APP"
  exit 0
fi
if [ "$MODE" = --archive ]; then
  codesign --verify --deep --strict "$APP"
  VERSION=$(plutil -extract CFBundleShortVersionString raw "$PLIST")
  test "$VERSION" = "$(plutil -extract version raw package.json)"
  ARCHIVE="$STAGE/Chytanka-v$VERSION.zip"
  ditto --norsrc -c -k --keepParent "$APP" "$ARCHIVE"
  echo "$ARCHIVE"
  exit 0
fi

echo "$APP"
