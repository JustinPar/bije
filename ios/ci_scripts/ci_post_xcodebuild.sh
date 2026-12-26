#!/bin/sh
# Xcode Cloud: runs after each xcodebuild action. For an archive (iPhone or Mac), checks the App Store
# signed app before the TestFlight post-action sends it (same checks as scripts/testflight.sh).
set -eu
[ "${CI_XCODEBUILD_ACTION:-}" = archive ] || exit 0
die() { echo "ci_post_xcodebuild: $*" >&2; exit 1; }

# Notes for the testers (TestFlight « What to Test »): the newest section of docs/notes-de-version.md, read by
# Xcode Cloud from ios/TestFlight/ (next to the project). Whole lines up to TestFlight's 4000 characters.
TF="$CI_PRIMARY_REPOSITORY_PATH/ios/TestFlight"
mkdir -p "$TF"
"$CI_PRIMARY_REPOSITORY_PATH/deploy/release-notes.sh" | awk '{ n += length($0) + 1; if (n > 3900) exit; print }' > "$TF/WhatToTest.fr-FR.txt"
cp "$TF/WhatToTest.fr-FR.txt" "$TF/WhatToTest.en-US.txt"
echo "notes TestFlight : $(wc -c < "$TF/WhatToTest.fr-FR.txt" | tr -d ' ') octets"

[ -n "${CI_APP_STORE_SIGNED_APP_PATH:-}" ] || die "CI_APP_STORE_SIGNED_APP_PATH absent (préparation TestFlight manquante dans l'action Archive ?)"
CHECK="$(mktemp -d)"
trap 'rm -rf "$CHECK"' EXIT
# iPhone: an .ipa. Mac: an installer .pkg holding the .app.
IPA="$(find "$CI_APP_STORE_SIGNED_APP_PATH" -name '*.ipa' | head -1)"
PKG="$(find "$CI_APP_STORE_SIGNED_APP_PATH" -name '*.pkg' | head -1)"
if [ -n "$IPA" ]; then
  unzip -q "$IPA" -d "$CHECK/ipa"
  APP="$(find "$CHECK/ipa/Payload" -maxdepth 1 -name '*.app' | head -1)"
elif [ -n "$PKG" ]; then
  pkgutil --expand-full "$PKG" "$CHECK/pkg"
  APP="$(find "$CHECK/pkg" -name '*.app' -type d -prune | head -1)"
else
  APP="$(find "$CI_APP_STORE_SIGNED_APP_PATH" -maxdepth 2 -name '*.app' | head -1)"
fi
[ -n "$APP" ] || die "aucune app signée dans $CI_APP_STORE_SIGNED_APP_PATH"

codesign -d --entitlements - --xml "$APP" > "$CHECK/entitlements.plist" 2>/dev/null
if [ -f "$APP/Contents/Info.plist" ]; then
  # Mac: sandboxed (required by TestFlight); the push key has another name than on the iPhone.
  INFO="$APP/Contents/Info.plist"
  # PlistBuddy: plutil would read the keys' dots as a path.
  sandbox="$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.app-sandbox' "$CHECK/entitlements.plist" 2>/dev/null || echo absent)"
  aps="$(/usr/libexec/PlistBuddy -c 'Print :com.apple.developer.aps-environment' "$CHECK/entitlements.plist" 2>/dev/null || echo absent)"
  [ "$sandbox" = true ] || die "com.apple.security.app-sandbox=$sandbox (attendu true)"
  [ "$aps" = production ] || die "com.apple.developer.aps-environment=$aps (attendu production : le serveur tourne avec APNS_SANDBOX=false)"
  signing="app-sandbox=$sandbox aps-environment=$aps"
else
  INFO="$APP/Info.plist"
  aps="$(plutil -extract aps-environment raw -o - "$CHECK/entitlements.plist")"
  [ "$aps" = production ] || die "aps-environment=$aps (attendu production : le serveur tourne avec APNS_SANDBOX=false)"
  signing="aps-environment=$aps"
fi
# No server is built in (#5): the key must be gone, never point at a server.
if plutil -extract BijeServerURL raw -o - "$INFO" >/dev/null 2>&1; then die "BijeServerURL présent (#5 : plus de serveur intégré)"; fi
enc="$(plutil -extract ITSAppUsesNonExemptEncryption raw -o - "$INFO")"
ver="$(plutil -extract CFBundleShortVersionString raw -o - "$INFO")"
build="$(plutil -extract CFBundleVersion raw -o - "$INFO")"
echo "version=$ver build=$build $signing ITSAppUsesNonExemptEncryption=$enc"
[ "$enc" = false ] || die "ITSAppUsesNonExemptEncryption=$enc"
