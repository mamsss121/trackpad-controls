#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
usage() { printf 'Usage: bash build.sh [--test | --install]\n'; }
mode=${1-}
[[ $# -le 1 ]] || { usage; exit 2; }
case "$mode" in ''|--install|--test) ;; -h|--help) usage; exit 0 ;; *) usage; exit 2 ;; esac
if [[ "$mode" == --test ]]; then
  tmp=$(mktemp -d)
  trap 'rm -rf -- "$tmp"' EXIT
  if [[ $(uname -s) == Darwin ]]; then swiftc=(xcrun swiftc); else swiftc=(swiftc); fi
  "${swiftc[@]}" -swift-version 5 EdgeEngine.swift EngineTests.swift -o "$tmp/engine-tests"
  "$tmp/engine-tests"
  exit
fi
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || {
  printf 'Build this v1 on an Apple silicon Mac (macOS 14+).\n' >&2
  exit 1
}
if ! xcrun --find swiftc || ! xcrun --find clang; then
  printf 'Install Xcode Command Line Tools with xcode-select --install and retry.\n' >&2
  exit 1
fi
sdk=$(xcrun --sdk macosx --show-sdk-path)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
app="$tmp/Trackpad Controls.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
cp AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
/usr/bin/plutil -lint "$app/Contents/Info.plist"
xcrun --sdk macosx clang -isysroot "$sdk" -target arm64-apple-macos14.0 -std=gnu17 \
  -Wall -Wextra -Werror -O2 -c Hardware.c -o "$tmp/Hardware.o"
compile_swift() {
  # ScreenCaptureKit loads this header-only module; there is no dylib to link.
  xcrun --sdk macosx swiftc -sdk "$sdk" -target arm64-apple-macosx14.0 -swift-version 5 -O \
    -Xfrontend -disable-autolink-framework -Xfrontend CoreAudioTypes \
    "$@" -import-objc-header Hardware.h EdgeEngine.swift TrackpadControls.swift "$tmp/Hardware.o" \
    -framework AppKit -framework ApplicationServices -framework CoreGraphics -framework CoreFoundation \
    -framework CoreAudio -framework AudioToolbox -framework ServiceManagement -framework ScreenCaptureKit -framework ImageIO -o "$app/Contents/MacOS/TrackpadControls"
}
sdk_version=$(xcrun --sdk macosx --show-sdk-version) || sdk_version=unknown
if [[ "$sdk_version" =~ ^([0-9]+)([.]|$) ]] && (( BASH_REMATCH[1] >= 26 )); then
  if compile_swift -D NATIVE_LIQUID_GLASS -framework SwiftUI; then
    printf 'HUD: Apple Liquid Glass on macOS 26 or later (SDK %s).\n' "$sdk_version"
  else
    printf 'This toolchain could not build Liquid Glass; retrying with the translucent HUD.\n' >&2
    compile_swift
    printf 'HUD: Translucent (compatibility mode).\n'
  fi
else
  compile_swift
  printf 'HUD: Translucent (SDK %s; Apple Liquid Glass requires SDK 26 or later).\n' "$sdk_version"
fi
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --strict "$app"
install_to() {
  local dest="$1" name='com.mamsss121.trackpad-controls'
  if [[ -e "$dest" || -L "$dest" ]]; then
    if [[ -L "$dest" || $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$dest/Contents/Info.plist") != "$name" ]]; then
      printf 'Not replacing an unrelated file at %s.\n' "$dest" >&2
      exit 1
    fi
    rm -rf -- "$dest"
  fi
  /usr/bin/ditto "$app" "$dest"
  printf 'Built: %s\n' "$dest"
}
if [[ "$mode" == --install ]]; then
  mkdir -p "$HOME/Applications"
  installed="$HOME/Applications/Trackpad Controls.app"
  install_to "$installed"
  /usr/bin/codesign --verify --strict "$installed"
  version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$installed/Contents/Info.plist")
  printf 'Installed Trackpad Controls %s. Open its menu in the macOS menu bar.\n' "$version"
  printf 'Basic mode can control the sliders without freezing the pointer. For full mode, see Input permission settings in the app menu.\n'
  /usr/bin/open "$installed"
else
  mkdir -p build
  install_to "$PWD/build/Trackpad Controls.app"
fi
