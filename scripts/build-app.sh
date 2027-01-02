#!/usr/bin/env sh
# build-app.sh            build build/Chytanka.app
# build-app.sh --archive  package a signed ZIP
# build-app.sh --rc N     release candidate N of a clean commit in build/rc, then its tests in a VM
#
# No form resets permissions: the installed copy has the same bundle id and would lose them.
#
# --rc signs with one certificate, so that macOS keeps the permissions between candidates.
# CHYTANKA_SIGN_IDENTITY takes another one, or - for an ad-hoc signature.
# Exit code 1: it did not pass. Exit code 3: built, but not tested: the VM of scripts/test-vm.py is not there or not free.
set -e

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PROJECT_ROOT=$(dirname "$SCRIPT_DIR")
cd "$PROJECT_ROOT"

MODE=${1:-}
RC=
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
cp install.sh Resources/Status-*.svg Resources/agent-stop.py Resources/chytanka-pi.ts Resources/Chytanka.icns Resources/ChytankaSymbols.ttf scripts/holos-worker.py "$APP/Contents/Resources/"
cp -R "$PROJECT_ROOT/Resources/uk.lproj" "$APP/Contents/Resources/"
if [ -n "$RC" ]; then
  plutil -replace AppPrerelease -string "rc$RC" "$PLIST"
fi
codesign --force --sign "$IDENTITY" "$APP"

if [ "$MODE" = --rc ]; then
  codesign --verify --deep --strict "$APP"
  plutil -lint "$PLIST" >/dev/null
  # The last line stays the path of the app.
  if [ -d "${TART_HOME:-$HOME/.tart}/vms/apps-shared" ]; then
    STATUS=0
    "$SCRIPT_DIR/test-vm.py" --candidate "$APP" >&2 || STATUS=$?
    if [ "$STATUS" = 2 ]; then
      echo "$APP"
      echo "Built, but NOT TESTED: the VM was not free or not ready. Run scripts/test-vm.py --candidate '$APP' --wait 60" >&2
      exit 3
    fi
    if [ "$STATUS" != 0 ]; then
      echo "Built $APP, but its tests in a VM did not all pass (exit $STATUS). Do not install or release it." >&2
      exit 1
    fi
  else
    echo "$APP"
    echo "Built, but NOT TESTED in a VM, see scripts/vm/README.md" >&2
    exit 3
  fi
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
