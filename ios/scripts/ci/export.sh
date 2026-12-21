#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Export a signed App Store .ipa from an .xcarchive (xcodebuild -exportArchive). macOS only.
#
#   export.sh <archive> <out-dir>            write <out-dir>/Foilark.ipa and <out-dir>/ExportOptions.plist
#   export.sh <archive> <out-dir> upload     same options with destination=upload: xcodebuild sends the build to
#                                            App Store Connect itself (fallback uploader, see upload.sh)
#
#   TEAM_ID        Apple team id
#   PROFILE_NAME   provisioning profile name or UUID ("Foilark App Store")
#   BUNDLE_ID      default de.fabianduerkop.foilark
# For destination=upload also ASC_KEY_ID / ASC_ISSUER_ID and the key file written by `upload.sh key`.
set -euo pipefail

archive=${1:?usage: export.sh <archive> <out-dir> [upload]}
out=${2:?usage: export.sh <archive> <out-dir> [upload]}
destination=${3:-export}
: "${TEAM_ID:?TEAM_ID not set}"
: "${PROFILE_NAME:?PROFILE_NAME not set}"
bundle=${BUNDLE_ID:-de.fabianduerkop.foilark}

mkdir -p "$out"
plist=$out/ExportOptions.plist
cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$destination</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Apple Distribution</string>
  <key>provisioningProfiles</key>
  <dict>
    <key>$bundle</key><string>$PROFILE_NAME</string>
  </dict>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>stripSwiftSymbols</key><true/>
</dict>
</plist>
EOF
plutil -lint "$plist" > /dev/null

auth=()
if [ "$destination" = upload ]; then
  : "${ASC_KEY_ID:?ASC_KEY_ID not set}"
  : "${ASC_ISSUER_ID:?ASC_ISSUER_ID not set}"
  key=$HOME/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8
  [ -f "$key" ] || { echo "export: $key missing, run 'upload.sh key' first" >&2; exit 1; }
  auth=(-authenticationKeyPath "$key" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
fi

set -o pipefail
xcodebuild -exportArchive \
  -archivePath "$archive" \
  -exportPath "$out" \
  -exportOptionsPlist "$plist" \
  ${auth[@]+"${auth[@]}"} 2>&1 | tee "$out/export.log"

if [ "$destination" = export ]; then
  ipa=$(find "$out" -maxdepth 1 -name '*.ipa' | head -n1)
  [ -n "$ipa" ] || { echo "export: no .ipa in $out" >&2; exit 1; }
  echo "export: $ipa ($(du -h "$ipa" | cut -f1))"
  # Show what the .ipa is signed with, as a sanity check (no secrets in there).
  tmp=$(mktemp -d)
  unzip -q "$ipa" -d "$tmp"
  app=$(find "$tmp/Payload" -maxdepth 1 -name '*.app' | head -n1)
  codesign -dvv "$app" 2>&1 | grep -E '^(Identifier|Authority|TeamIdentifier)=' || true
  /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' -c 'Print :CFBundleVersion' "$app/Info.plist" |
    paste -sd' ' - | sed 's/^/export: version /'
  rm -rf "$tmp"
fi
