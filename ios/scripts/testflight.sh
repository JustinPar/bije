#!/usr/bin/env bash
# Archives the Release build, checks the exported app, and uploads it to App Store Connect (TestFlight).
# Needs Xcode signed in (Settings > Accounts) with an Apple ID of team L4P667F5UD.
#   ios/scripts/testflight.sh              archive, check, upload
#   NO_UPLOAD=1 ios/scripts/testflight.sh  archive and check only
# Refuses to run when ios/ has uncommitted changes (the build must match a commit).
set -euo pipefail
IOS="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$IOS/build"
BUILD_NUMBER="${BUILD_NUMBER:-$(date -u +%y%m%d%H%M)}"
ARCHIVE="$BUILD/Bije-$BUILD_NUMBER.xcarchive"
die() { echo "testflight.sh: $*" >&2; exit 1; }

[ -z "$(git -C "$IOS" status --porcelain -- .)" ] || die "ios/ a des modifications non commitées : commite ou annule avant d'archiver"

write_options() { # <export|upload>
  cat > "$BUILD/ExportOptions-$1.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$1</string>
  <key>teamID</key><string>L4P667F5UD</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
EOF
}

mkdir -p "$BUILD"
cd "$IOS"
xcodegen generate
xcodebuild -project Bije.xcodeproj -scheme Bije -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" -allowProvisioningUpdates \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" archive

write_options export
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$BUILD/ExportOptions-export.plist" \
  -exportPath "$BUILD/export-$BUILD_NUMBER" -allowProvisioningUpdates
IPA="$(ls "$BUILD/export-$BUILD_NUMBER"/*.ipa | head -1)"
[ -f "$IPA" ] || die "aucun .ipa exporté"

CHECK="$(mktemp -d)"
trap 'rm -rf "$CHECK"' EXIT
unzip -q "$IPA" -d "$CHECK"
APP="$(ls -d "$CHECK"/Payload/*.app | head -1)"
codesign -d --entitlements - --xml "$APP" > "$CHECK/entitlements.plist" 2>/dev/null
aps="$(plutil -extract aps-environment raw -o - "$CHECK/entitlements.plist")"
# No server is built in (#5): the key must be gone, never point at a server.
if plutil -extract BijeServerURL raw -o - "$APP/Info.plist" >/dev/null 2>&1; then die "BijeServerURL présent (#5 : plus de serveur intégré)"; fi
enc="$(plutil -extract ITSAppUsesNonExemptEncryption raw -o - "$APP/Info.plist")"
ver="$(plutil -extract CFBundleVersion raw -o - "$APP/Info.plist")"
echo "aps-environment=$aps ITSAppUsesNonExemptEncryption=$enc CFBundleVersion=$ver"
[ "$aps" = production ] || die "aps-environment=$aps (attendu production : le serveur tourne avec APNS_SANDBOX=false)"
[ "$enc" = false ] || die "ITSAppUsesNonExemptEncryption=$enc"
[ "$ver" = "$BUILD_NUMBER" ] || die "CFBundleVersion=$ver, attendu $BUILD_NUMBER"

if [ "${NO_UPLOAD:-0}" = 1 ]; then echo "NO_UPLOAD=1 : pas d'envoi ($IPA)"; exit 0; fi
write_options upload
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$BUILD/ExportOptions-upload.plist" \
  -exportPath "$BUILD/upload-$BUILD_NUMBER" -allowProvisioningUpdates
echo "Build $BUILD_NUMBER envoyé à App Store Connect (traitement : 10 à 30 min, onglet TestFlight)."
cat <<'MSG'

RAPPEL : le serveur de production tourne avec APNS_SANDBOX=true. Dès que ce premier build TestFlight
est installé, passe-le en production, sinon les push n'arrivent pas :
  ssh <compte>@<hôte> 'sed -i "s/^APNS_SANDBOX=.*/APNS_SANDBOX=false/" ~/bije/shared/.env && ~/bije/current/release.sh restart'
(racine autre que ~/bije : préfixer release.sh par BIJE_ROOT=<REMOTE_ROOT> et adapter le chemin du .env)
MSG
