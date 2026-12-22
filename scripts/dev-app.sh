#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"
APP="$ROOT/build/Chytanka Dev.app"
EXECUTABLE="$APP/Contents/MacOS/chytanka"
ID=com.ihororlovskyi.chytanka.dev

stop_dev() {
  # Match the executable path, never the installed app or other checkouts.
  pids=$(ps -ax -o pid=,comm= | awk -v path="$EXECUTABLE" '
    { pid = $1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, ""); if ($0 == path) print pid }
  ')
  for pid in $pids; do
    kill -TERM "$pid" 2>/dev/null || true
    attempts=0
    while kill -0 "$pid" 2>/dev/null; do
      attempts=$((attempts + 1))
      if [ "$attempts" -ge 30 ]; then
        echo "Chytanka Dev did not exit. Quit it in the menu bar and retry." >&2
        return 1
      fi
      sleep 0.1
    done
  done
}

build_dev() {
  scratch="$ROOT/build/.dev-swiftpm"
  if [ -n "${CHYTANKA_DEV_SCRATCH:-}" ]; then
    scratch="$CHYTANKA_DEV_SCRATCH"
  fi
  swift build --scratch-path "$scratch"
  bin=$(swift build --scratch-path "$scratch" --show-bin-path)
  stage=$(mktemp -d "$ROOT/build/.chytanka-dev.XXXXXX")
  trap 'rm -rf -- "$stage"' EXIT
  next="$stage/Chytanka Dev.app"
  mkdir -p "$next/Contents/MacOS" "$next/Contents/Resources"
  cp "$bin/chytanka" "$next/Contents/MacOS/chytanka"
  cp Resources/Info.plist "$next/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $ID" -c "Set :CFBundleName Chytanka Dev" "$next/Contents/Info.plist"
  plutil -replace ChytankaBuildDate -string "$(date -u +%F)" "$next/Contents/Info.plist"
  cp Resources/Tryzub.svg Resources/agent-stop.py Resources/chytanka-pi.ts Resources/Chytanka.icns "$next/Contents/Resources/"
  cp -R Resources/uk.lproj Resources/cmudict.dict "$next/Contents/Resources/"
  cp Resources/cmudict-LICENSE "$next/Contents/Resources/cmudict-LICENSE.txt"
  codesign --force --sign "${CHYTANKA_DEV_SIGN_IDENTITY:--}" "$next"
  codesign --verify --strict "$next"
  stop_dev
  if [ -e "$APP" ]; then mv "$APP" "$stage/previous.app"; fi
  if ! mv "$next" "$APP"; then
    if [ -e "$stage/previous.app" ]; then
      if ! mv "$stage/previous.app" "$APP"; then
        trap - EXIT
        echo "Previous dev build kept at $stage/previous.app" >&2
      fi
    fi
    return 1
  fi
  printf '%s\n' "$APP"
}

case "${1:-run}" in
  build) mkdir -p "$ROOT/build"; build_dev ;;
  run) mkdir -p "$ROOT/build"; build_dev; open "$APP" ;;
  stop) stop_dev ;;
  *) echo "Usage: $0 [build|run|stop]" >&2; exit 2 ;;
esac
