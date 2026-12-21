#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Temporary signing keychain for the release job (.github/workflows/ios-release.yml). macOS only.
#
#   keychain.sh create            new keychain with a random password, unlocked, default + first in the search list
#   keychain.sh import            import the distribution .p12 from IOS_DIST_P12 (base64) / IOS_DIST_P12_PASSWORD
#   keychain.sh delete            delete the keychain, restore the login keychain as default (safe to run twice)
#
# The keychain lives at $RUNNER_TEMP/foilark-signing.keychain-db (or $TMPDIR). Its password is random, masked in the
# GitHub log and kept in a 0600 file next to it so `import` can set the partition list; `delete` removes both.
# Nothing secret is echoed. The .p12 is decoded into a 0700 temp dir and removed right after the import.
set -euo pipefail

base=${RUNNER_TEMP:-${TMPDIR:-/tmp}}
kc=$base/foilark-signing.keychain-db
pwfile=$base/foilark-signing.keychain-pw

case "${1:-}" in
  create)
    pw=$(openssl rand -hex 32)
    [ -n "${GITHUB_ACTIONS:-}" ] && echo "::add-mask::$pw"
    (umask 077 && printf '%s' "$pw" > "$pwfile")
    security delete-keychain "$kc" 2>/dev/null || true
    security create-keychain -p "$pw" "$kc"
    # No auto-lock during the build (default is 5 minutes of inactivity).
    security set-keychain-settings -lut 21600 "$kc"
    security unlock-keychain -p "$pw" "$kc"
    # Our keychain first, then whatever was there (login + System), so codesign finds the identity.
    existing=$(security list-keychains -d user | sed -e 's/^ *"//' -e 's/" *$//')
    # shellcheck disable=SC2086
    security list-keychains -d user -s "$kc" $existing
    security default-keychain -d user -s "$kc"
    echo "keychain: created $kc"
    ;;

  import)
    : "${IOS_DIST_P12:?IOS_DIST_P12 (base64 .p12) not set}"
    : "${IOS_DIST_P12_PASSWORD:?IOS_DIST_P12_PASSWORD not set}"
    [ -f "$pwfile" ] || { echo "keychain: run 'keychain.sh create' first" >&2; exit 1; }
    pw=$(cat "$pwfile")
    tmp=$(mktemp -d)
    chmod 700 "$tmp"
    trap 'rm -rf "$tmp"' EXIT
    printf '%s' "$IOS_DIST_P12" | base64 --decode > "$tmp/dist.p12"
    security import "$tmp/dist.p12" -k "$kc" -f pkcs12 -P "$IOS_DIST_P12_PASSWORD" \
      -T /usr/bin/codesign -T /usr/bin/security -T /usr/bin/productbuild
    # Lets codesign use the key without a UI prompt.
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pw" "$kc" > /dev/null
    echo "keychain: identities"
    security find-identity -v -p codesigning "$kc"
    security find-identity -v -p codesigning "$kc" | grep -q '"Apple Distribution' ||
      { echo "keychain: no 'Apple Distribution' identity in the .p12" >&2; exit 1; }
    ;;

  delete)
    if [ -f "$kc" ]; then
      security delete-keychain "$kc" || true
      echo "keychain: deleted $kc"
    fi
    rm -f "$pwfile"
    login=$HOME/Library/Keychains/login.keychain-db
    if [ -f "$login" ]; then
      security list-keychains -d user -s "$login" || true
      security default-keychain -d user -s "$login" || true
    fi
    ;;

  *)
    echo "usage: keychain.sh create|import|delete" >&2
    exit 2
    ;;
esac
