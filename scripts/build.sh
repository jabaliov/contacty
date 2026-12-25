#!/bin/zsh
# Builds build/Contacty.zip and its checksum. "--install" also copies the app to /Applications.
set -euo pipefail
cd "${0:A:h}/.."
DIR="${CONTACTY_SIGNING_DIR:-$HOME/Library/Application Support/ContactySigning}"
APP="build/dd/Build/Products/Release/Contacty.app"
xcodebuild -quiet -project Contacty.xcodeproj -scheme Contacty -configuration Release -derivedDataPath build/dd \
  -destination 'generic/platform=macOS' ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  OTHER_SWIFT_FLAGS="-file-prefix-map ${(q)PWD}=." build
TOOL="$APP/Contents/Helpers/contacty"; UPDATER="$APP/Contents/XPCServices/ContactyUpdater.xpc"
# Remove debug symbols: they contain the builder's folder names.
strip -S -x "$APP/Contents/MacOS/Contacty" "$TOOL" "$UPDATER/Contents/MacOS/ContactyUpdater" 2>/dev/null
if grep -rqaF "$HOME" "$APP"; then echo "The app contains your home folder path. Stopped."; exit 1; fi

sign() {  # inside out: the tool and the updater first, then the app around them
  codesign --force --options runtime --timestamp=none "$@" -i io.github.jabaliov.contacty.tool "$TOOL"
  codesign --force --options runtime --timestamp=none "$@" "$UPDATER"
  codesign --force --options runtime --timestamp=none "$@" --entitlements Resources/Contacty.entitlements "$APP"
}
if [[ -f "$DIR/signing.keychain-db" ]]; then
  K="$DIR/signing.keychain-db"
  security unlock-keychain -p "$(<"$DIR/password")" "$K"
  ID=$(security find-certificate -c "Contacty Signing" -Z "$K" | awk '/SHA-1/{print $NF}')
  # codesign only looks in the search list, so add the keychain for a moment and then restore the list.
  OLD=("${(@f)$(security list-keychains -d user | sed -E 's/^ *"(.*)"$/\1/')}")
  trap 'security list-keychains -d user -s "${OLD[@]}"' EXIT
  security list-keychains -d user -s "${OLD[@]}" "$K"
  sign --keychain "$K" -s "$ID"
else
  sign -s -
  echo "No signing certificate, so this copy is signed ad hoc and loses its permissions on every rebuild. See scripts/setup-signing.sh."
fi
codesign --verify --strict --deep "$APP"
rm -f build/Contacty.zip
touch "$APP"  # a new date makes macOS refresh the icon after an update
ditto -c -k --norsrc --noextattr --keepParent "$APP" build/Contacty.zip
(cd build && shasum -a 256 Contacty.zip > Contacty.zip.sha256 && cat Contacty.zip.sha256)
if [[ "${1:-}" == --install ]]; then
  osascript -e 'tell application id "io.github.jabaliov.contacty" to quit' 2>/dev/null || true
  for _ in {1..20}; do pgrep -xq "Contacty" || break; sleep 0.5; done
  rm -rf "/Applications/Contacty.app"; ditto "$APP" "/Applications/Contacty.app"
  for _ in 1 2 3 4 5; do open "/Applications/Contacty.app" 2>/dev/null && break; sleep 1; done  # macOS can refuse just after a quit
fi
