#!/bin/bash
# Installs the latest Contacty release in /Applications.
# Nothing is installed unless the checksum and the signing certificate both match.
set -euo pipefail

main() {
  local base="https://github.com/jabaliov/contacty/releases/latest/download"
  local cert="8d3b6bfa126ea0b784106ac7d050adac037b46bf"
  local app="/Applications/Contacty.app"

  [[ "$(uname)" == Darwin ]] || { echo "Contacty is a Mac app."; exit 1; }
  local major; major=$(sw_vers -productVersion | cut -d. -f1)
  (( major >= 26 )) || { echo "Contacty needs macOS 26 or later. This Mac has $(sw_vers -productVersion)."; exit 1; }

  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
  echo "Downloading Contacty..."
  curl -fsSL --proto '=https' "$base/Contacty.zip" -o "$tmp/Contacty.zip"
  curl -fsSL --proto '=https' "$base/Contacty.zip.sha256" -o "$tmp/Contacty.zip.sha256"

  echo "Checking the download..."
  (cd "$tmp" && shasum -a 256 -c Contacty.zip.sha256 >/dev/null) || { echo "The checksum doesn't match. Nothing was installed."; exit 1; }
  ditto -x -k "$tmp/Contacty.zip" "$tmp/app"
  codesign --verify --strict --deep -R="identifier \"io.github.jabaliov.contacty\" and certificate leaf = H\"$cert\"" "$tmp/app/Contacty.app" \
    || { echo "The signature doesn't match. Nothing was installed."; exit 1; }

  if pgrep -xq "Contacty"; then osascript -e 'tell application id "io.github.jabaliov.contacty" to quit' >/dev/null 2>&1 || true; for _ in $(seq 20); do pgrep -xq "Contacty" || break; sleep 0.5; done; sleep 1; fi
  rm -rf "$app"
  ditto "$tmp/app/Contacty.app" "$app"
  touch "$app"  # makes macOS refresh the icon
  echo "Installed. Opening Contacty..."
  for _ in 1 2 3 4 5; do open "$app" 2>/dev/null && break; sleep 1; done  # macOS can refuse just after a quit
}
main
