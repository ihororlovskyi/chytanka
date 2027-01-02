#!/usr/bin/env sh
# Installs, updates, or removes Chytanka in /Applications.
#
#   sh install.sh [install [VERSION]]   latest release, or VERSION
#   sh install.sh update                latest release, if newer than the installed one
#   sh install.sh uninstall             app, settings, and Accessibility grant
set -e

REPO="ihororlovskyi/chytanka"
APP="/Applications/Chytanka.app"
BUNDLE_ID="com.ihororlovskyi.chytanka"
COMMAND=${1:-install}
# The app can run this script from its own bundle, which an update replaces.
cd /

if [ -d /opt/homebrew/Caskroom/chytanka ] || [ -d /usr/local/Caskroom/chytanka ]; then
  echo "Chytanka is managed by Homebrew. Use:" >&2
  echo "  brew upgrade --cask chytanka" >&2
  echo "  brew uninstall --cask chytanka" >&2
  exit 1
fi

installed_version() {
  /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist" 2>/dev/null || true
}

# True when $1 is a newer dotted version than $2.
is_newer() {
  set -- "${1#v}" "${2#v}"
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)" = "$1" ]
}

latest_version() {
  curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" \
    | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p'
}

# The code requirement macOS stores with a permission. Empty when there is no app.
requirement() {
  codesign -dr - "$1" 2>/dev/null | sed -n 's/^.*designated => //p'
}

install_version() {
  # $1 is a tag of GitHub or a number with or without a v. The tag may have the other form.
  NUMBER=${1#v}
  ASSET=v$NUMBER
  case "$NUMBER" in
    0.0.[1-6]|0.0.6-rc.1) TAGS=$NUMBER ASSET=$NUMBER ;;
    0.0.[7-9]|0.0.1[0-2]) TAGS=v$NUMBER ;;
    "$1") TAGS="$1 v$1" ;;
    *) TAGS="$1 $NUMBER" ;;
  esac
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' EXIT

  echo "Downloading Chytanka v$NUMBER"
  FOUND=
  for TAG in $TAGS; do
    if curl -fsSL -o "$TMP/Chytanka.zip" \
      "https://github.com/$REPO/releases/download/$TAG/Chytanka-$ASSET.zip" 2>>"$TMP/errors"; then
      FOUND=1
      break
    fi
  done
  if [ -z "$FOUND" ]; then
    cat "$TMP/errors" >&2
    echo "Could not download Chytanka v$NUMBER" >&2
    exit 1
  fi
  ditto -x -k "$TMP/Chytanka.zip" "$TMP"

  REQUIREMENT=$(requirement "$APP")
  pkill -x chytanka 2>/dev/null || true
  rm -rf "$APP"
  ditto "$TMP/Chytanka.app" "$APP"
  xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

  # The Accessibility grant applies only while the new copy meets the requirement of the old one.
  # An ad-hoc signature is new in every build, so there the old grant is of no use.
  if [ -n "$REQUIREMENT" ] && codesign --verify -R="$REQUIREMENT" "$APP" 2>/dev/null; then
    NEXT="Its Accessibility permission stays."
  else
    tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true
    NEXT="Allow it in System Settings → Privacy & Security → Accessibility."
  fi

  open "$APP"
  echo "Installed Chytanka v$NUMBER. $NEXT"
}

case "$COMMAND" in
  install)
    VERSION=${2:-$(latest_version)}
    if [ -z "$VERSION" ]; then
      echo "Could not find the latest Chytanka release" >&2
      exit 1
    fi
    install_version "$VERSION"
    ;;
  update)
    VERSION=$(latest_version)
    if [ -z "$VERSION" ]; then
      echo "Could not find the latest Chytanka release" >&2
      exit 1
    fi
    CURRENT=$(installed_version)
    # A release candidate has the number of its release, which is still an update for it.
    CANDIDATE=$(/usr/libexec/PlistBuddy -c "Print :AppPrerelease" "$APP/Contents/Info.plist" 2>/dev/null || true)
    if [ -n "$CURRENT" ] && ! is_newer "$VERSION" "$CURRENT" &&
      ! { [ -n "$CANDIDATE" ] && [ "${VERSION#v}" = "$CURRENT" ]; }; then
      echo "Chytanka $CURRENT is up to date (latest release: $VERSION)."
      exit 0
    fi
    install_version "$VERSION"
    ;;
  uninstall)
    pkill -x chytanka 2>/dev/null || true
    rm -rf "$APP"
    defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
    rm -rf "$HOME/Library/Logs/Chytanka"
    tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true
    echo "Removed Chytanka."
    ;;
  *)
    echo "Usage: install.sh [install [VERSION] | update | uninstall]" >&2
    exit 1
    ;;
esac
