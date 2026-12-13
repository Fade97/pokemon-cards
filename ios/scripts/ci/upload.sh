#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Upload a signed .ipa to App Store Connect / TestFlight with the team's ASC API key. macOS only.
#
#   upload.sh key                  write ASC_KEY_P8 to ~/.appstoreconnect/private_keys/AuthKey_<ASC_KEY_ID>.p8 (0600)
#   upload.sh altool <ipa>         xcrun altool --upload-package (or --upload-app while the app record is missing)
#   upload.sh xcodebuild <archive> xcodebuild -exportArchive with destination=upload (fallback, see export.sh)
#   upload.sh cleanup              delete the key file (safe to run twice)
#
# Environment: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 (key), APP_ID (Apple ID of the app record, may be empty),
# BUNDLE_ID, BUILD_NUMBER, MARKETING_VERSION (altool --upload-package needs all four), TEAM_ID + PROFILE_NAME
# (xcodebuild path).
#
# altool takes no key path: it looks for AuthKey_<id>.p8 in ~/.appstoreconnect/private_keys (among others).
# altool has exited 0 after failed uploads on some Xcode 26 builds, so success is decided from its output.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
keydir=$HOME/.appstoreconnect/private_keys

key_file() {
  : "${ASC_KEY_ID:?ASC_KEY_ID not set}"
  echo "$keydir/AuthKey_$ASC_KEY_ID.p8"
}

missing_record() {
  echo "::error title=No App Store Connect app record::No app record for ${BUNDLE_ID:-de.fabianduerkop.foilark} yet." \
    "Create it once in the ASC web UI (name Foilark, SKU foilark-ios, see ios/scripts/asc/README.md), then re-run."
}

case "${1:-}" in
  key)
    : "${ASC_KEY_P8:?ASC_KEY_P8 not set}"
    f=$(key_file)
    mkdir -p "$keydir"
    chmod 700 "$keydir"
    (umask 077 && printf '%s\n' "$ASC_KEY_P8" > "$f")
    echo "upload: key file written ($(basename "$f"))"
    ;;

  altool)
    ipa=${2:?usage: upload.sh altool <ipa>}
    : "${ASC_ISSUER_ID:?ASC_ISSUER_ID not set}"
    [ -f "$(key_file)" ] || { echo "upload: run 'upload.sh key' first" >&2; exit 1; }
    help=$(xcrun altool --help 2>&1 || true)
    echo "upload: altool $(xcrun altool --version 2>&1 | grep -Eo '[0-9]+(\.[0-9]+)+' | head -n1)"
    # Xcode 26's altool documents --api-key/--api-issuer; older ones only know --apiKey/--apiIssuer.
    if grep -q -- '--api-key' <<<"$help"; then
      auth=(--api-key "$ASC_KEY_ID" --api-issuer "$ASC_ISSUER_ID")
    else
      auth=(--apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID")
    fi
    if [ -n "${APP_ID:-}" ]; then
      : "${BUNDLE_ID:?}" "${BUILD_NUMBER:?}" "${MARKETING_VERSION:?}"
      cmd=(xcrun altool --upload-package "$ipa" --type ios
        --apple-id "$APP_ID" --bundle-id "$BUNDLE_ID"
        --bundle-version "$BUILD_NUMBER" --bundle-short-version-string "$MARKETING_VERSION"
        "${auth[@]}" --show-progress)
    else
      # --upload-package needs the app's Apple ID. Without a record, try the deprecated --upload-app so the log shows
      # Apple's own answer (auth works or not), then fail with a clear message.
      cmd=(xcrun altool --upload-app --file "$ipa" --type ios "${auth[@]}")
    fi
    echo "upload: ${cmd[*]:0:4} ..."
    log=$(mktemp)
    set +e
    "${cmd[@]}" 2>&1 | tee "$log"
    rc=${PIPESTATUS[0]}
    set -e
    if [ "$rc" -eq 0 ] && grep -Eqi 'UPLOAD SUCCEEDED|No errors uploading' "$log" && ! grep -Eq '^[[:space:]]*(\*\*\* )?Error' "$log"; then
      grep -Ei 'Delivery UUID|UPLOAD SUCCEEDED|No errors' "$log" | sed 's/^/upload: /' || true
      if [ -z "${APP_ID:-}" ]; then missing_record; exit 1; fi
      echo "upload: done, build $BUILD_NUMBER is processing on App Store Connect"
      exit 0
    fi
    if [ -z "${APP_ID:-}" ] || grep -Eqi 'no suitable application records|Cannot determine the Apple ID' "$log"; then
      missing_record
    fi
    echo "upload: altool failed (exit $rc)" >&2
    exit 1
    ;;

  xcodebuild)
    archive=${2:?usage: upload.sh xcodebuild <archive>}
    [ -f "$(key_file)" ] || { echo "upload: run 'upload.sh key' first" >&2; exit 1; }
    out=$(mktemp -d)
    if ! "$here/export.sh" "$archive" "$out" upload; then
      grep -Eqi 'no suitable application records|app record' "$out/export.log" 2>/dev/null && missing_record
      echo "upload: xcodebuild upload failed" >&2
      exit 1
    fi
    if [ -z "${APP_ID:-}" ]; then missing_record; exit 1; fi
    echo "upload: done (xcodebuild), build ${BUILD_NUMBER:-?} is processing on App Store Connect"
    ;;

  cleanup)
    if [ -n "${ASC_KEY_ID:-}" ]; then rm -f "$(key_file)"; fi
    rm -f "$keydir"/AuthKey_*.p8
    echo "upload: key file removed"
    ;;

  *)
    echo "usage: upload.sh key|altool <ipa>|xcodebuild <archive>|cleanup" >&2
    exit 2
    ;;
esac
