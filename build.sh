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
# The certificate, not each binary's CDHash, identifies updates to macOS.
# Keep this key local, non-extractable, and subject to Keychain approval on use.
bundle_id='com.mamsss121.trackpad-controls'
identity_name='Trackpad Controls Local Code Signing'
keychain="$HOME/Library/Keychains/login.keychain-db"
[[ -f "$keychain" ]] || keychain="$HOME/Library/Keychains/login.keychain"
[[ -f "$keychain" ]] || { printf 'Could not find the macOS login keychain.\n' >&2; exit 1; }

find_signing_identity() {
  # Include matching self-signed identities even if they are not trusted roots.
  /usr/bin/security find-identity -p codesigning "$keychain" | /usr/bin/awk -v name="\"$identity_name\"" '
    $1 ~ /^[0-9]+\)$/ && index($0, name) && length($2) == 40 && $2 ~ /^[A-Fa-f0-9]+$/ { hash = toupper($2); if (!seen[hash]++) print hash }
  '
}
identity=$(find_signing_identity)
if [[ -z "$identity" ]]; then
  if /usr/bin/security find-certificate -c "$identity_name" "$keychain" >/dev/null 2>&1; then
    printf 'The certificate exists but its signing key is unavailable. Check your login keychain; no new key was created.\n' >&2
    exit 1
  fi
  printf '\nCreate a local Trackpad Controls signing key in your login keychain?\n'
  printf 'This lets future builds identify as the same app. It does not grant macOS permissions. [y/N] '
  answer=''
  if [[ -t 0 ]]; then read -r answer || true; fi
  case "$answer" in y|Y|yes|YES) ;; *) printf '\nNo key created; no app installed.\n'; exit 1 ;; esac
  umask 077
  set +x # Do not trace the temporary import passphrase, even under bash -x.
  signing="$tmp/local-signing"
  mkdir "$signing"
  /usr/bin/openssl rand -hex 32 > "$signing/key-pass"
  /usr/bin/openssl rand -hex 32 > "$signing/import-pass"
  cat > "$signing/openssl.cnf" <<'CONFIG'
[req]
prompt = no
distinguished_name = subject
x509_extensions = usage
[subject]
CN = Trackpad Controls Local Code Signing
[usage]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = codeSigning
CONFIG
  /usr/bin/openssl req -new -x509 -newkey rsa:3072 -sha256 -days 3650 \
    -config "$signing/openssl.cnf" -passout "file:$signing/key-pass" \
    -out "$signing/cert.pem" -keyout "$signing/key.pem" 2> "$signing/openssl.log" || { cat "$signing/openssl.log" >&2; exit 1; }
  /usr/bin/openssl pkcs12 -export -inkey "$signing/key.pem" -in "$signing/cert.pem" \
    -name "$identity_name" -passin "file:$signing/key-pass" -passout "file:$signing/import-pass" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 -out "$signing/identity.p12"
  expected=$(/usr/bin/openssl x509 -in "$signing/cert.pem" -noout -fingerprint -sha1 | /usr/bin/sed -e 's/^[^=]*=//' -e 's/://g' | /usr/bin/tr '[:lower:]' '[:upper:]')
  # Empty trusted-app list: ask before using the key. -x makes it non-extractable.
  /usr/bin/security import "$signing/identity.p12" -f pkcs12 -k "$keychain" -x -T '' -P "$(<"$signing/import-pass")"
  rm -rf -- "$signing"
  identity=$(find_signing_identity)
  [[ "$identity" == "$expected" ]] || { printf 'The imported signing identity could not be verified. Check your login keychain.\n' >&2; exit 1; }
fi
if [[ ! "$identity" =~ ^[A-Fa-f0-9]{40}$ ]]; then
  printf 'Expected exactly one Trackpad Controls signing identity in your login keychain. No app was installed.\n' >&2
  exit 1
fi
requirement="identifier \"$bundle_id\" and certificate leaf = H\"$identity\""
printf 'Signing with your local Trackpad Controls key. If macOS asks, use Allow, not Always Allow.\n'
/usr/bin/codesign --force --sign "$identity" --keychain "$keychain" --timestamp=none \
  --options runtime --identifier "$bundle_id" --requirements "=designated => $requirement" "$app"
/usr/bin/codesign --verify --strict --test-requirement "=$requirement" "$app"
/usr/bin/codesign -d -r- "$app" 2>&1 | /usr/bin/grep -F 'designated => '
install_to() {
  local dest="$1" old_requirement
  if [[ -e "$dest" || -L "$dest" ]]; then
    if [[ -L "$dest" || $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$dest/Contents/Info.plist") != "$bundle_id" ]]; then
      printf 'Not replacing an unrelated file at %s.\n' "$dest" >&2
      exit 1
    fi
    old_requirement=$(/usr/bin/codesign -d -r- "$dest" 2>&1) || old_requirement=''
    if [[ "$old_requirement" == *'certificate leaf ='* ]] &&
       ! /usr/bin/codesign --verify --strict --test-requirement "=$requirement" "$dest"; then
      printf 'The installed copy uses a different signing key or failed signature validation. Leaving it in place.\n' >&2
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
  /usr/bin/codesign --verify --strict --test-requirement "=$requirement" "$installed"
  version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$installed/Contents/Info.plist")
  printf 'Installed Trackpad Controls %s. Open its menu in the macOS menu bar.\n' "$version"
  printf 'Basic mode can control the sliders without freezing the pointer. For full mode, see Input permission settings in the app menu.\n'
  /usr/bin/open "$installed"
else
  mkdir -p build
  install_to "$PWD/build/Trackpad Controls.app"
fi
