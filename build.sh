#!/bin/bash
# For the first time, use install.sh. It explains each step and gets an AI model.
# bash build.sh          builds Cue, installs it in Applications, opens it
# bash build.sh check    builds build/Cue.app and installs nothing
# bash build.sh dmg      also makes build/Cue.dmg, an installer
# bash build.sh helper   builds the step 1 helper that agent.py uses
set -euo pipefail
cd "$(dirname "$0")"
what="${1:-app}"

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Swift isn't installed. Run: xcode-select --install"
  exit 1
fi

if [ "$what" = "helper" ]; then
  name="ScreenAgentHelper"
  plist="helper/Info.plist"
  sources=(shared/*.swift helper/main.swift)
else
  name="Cue"
  plist="app/Info.plist"
  sources=(-parse-as-library shared/*.swift app/*.swift)
fi

# Build in a new folder, so a failed build leaves the last good app alone.
mkdir -p build
work="$(mktemp -d build/new.XXXXXX)"
trap 'rm -rf "$work"' EXIT
app="$work/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$plist" "$app/Contents/Info.plist"
if [ "$name" = "Cue" ]; then
  cp app/AppIcon.icns "$app/Contents/Resources/"
  cp -R skills "$app/Contents/Resources/"
fi
xcrun swiftc -O -swift-version 5 -suppress-warnings -module-name "${name}Main" \
  -target "$(uname -m)-apple-macos13.0" "${sources[@]}" -o "$app/Contents/MacOS/$name"

# macOS ties permissions to the signature. A certificate keeps them across
# builds, also one you made yourself. SIGN_ID overrides the choice.
identity="${SIGN_ID:-$(security find-identity -p codesigning \
  | awk '/"Screen Agent"|Apple Development/ {print $2; exit}')}"
if [ -n "$identity" ]; then
  codesign --force --sign "$identity" "$app"
  echo "Signed with your certificate."
else
  codesign --force --sign - "$app"
  echo "No certificate found, so this build has a temporary signature."
  echo "macOS will want its permission again. install.sh can make a certificate."
fi

if [ "$name" = "ScreenAgentHelper" ]; then
  rm -rf "build/$name.app"
  mv "$app" build/
  echo "Built build/$name.app"
  exit 0
fi

if [ "$what" = "check" ]; then
  rm -rf build/Cue.app
  mv "$app" build/
  echo "Built build/Cue.app"
  exit 0
fi

if [ "$what" = "dmg" ]; then
  mkdir "$work/dmg"
  cp -R "$app" "$work/dmg/"
  ln -s /Applications "$work/dmg/Applications"
  hdiutil create -quiet -ov -volname Cue -srcfolder "$work/dmg" \
    -format UDZO build/Cue.dmg
  echo "Made build/Cue.dmg"
fi

# Admins can write to /Applications. Everybody has a folder of their own.
folder="/Applications"
if [ ! -w "$folder" ]; then
  folder="$HOME/Applications"
  mkdir -p "$folder"
fi
pkill -x Cue || true
rm -rf "$folder/Cue.app" build/Cue.app
# The app used to be called ScreenAgent. It's the same app, so don't keep both.
old="$folder/ScreenAgent.app"
if [ "$(defaults read "$old/Contents/Info" CFBundleIdentifier 2>/dev/null)" = "local.screenagent.app" ]; then
  pkill -x ScreenAgent || true
  rm -rf "$old"
  link="$HOME/Desktop/ScreenAgent"
  if [ -L "$link" ] && [ "$(readlink "$link")" = "$old" ]; then
    rm "$link"
    [ -e "$HOME/Desktop/Cue" ] || [ -L "$HOME/Desktop/Cue" ] || ln -s "$folder/Cue.app" "$HOME/Desktop/Cue"
  fi
fi
mv "$app" "$folder/"
echo "Installed $folder/Cue.app"
[ -n "${NO_OPEN:-}" ] || open "$folder/Cue.app"
