#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Fetch the App Store profile "Foilark App Store" through the ASC API and install it for xcodebuild. macOS only.
#
#   profile.sh install     ios/scripts/asc/profile.mjs --download, then copy to
#                          ~/Library/MobileDevice/Provisioning Profiles/<UUID>.mobileprovision
#   profile.sh delete      remove the installed profile again (safe to run twice)
#
# Needs ASC_KEY_ID / ASC_ISSUER_ID / ASC_KEY_P8 in the environment (see ios/scripts/asc/README.md).
# Writes uuid=, name=, team= to $GITHUB_OUTPUT when it is set.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
dir="$HOME/Library/MobileDevice/Provisioning Profiles"
base=${RUNNER_TEMP:-${TMPDIR:-/tmp}}
marker=$base/foilark-profile-uuid

case "${1:-}" in
  install)
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    node "$here/../asc/profile.mjs" --download "$tmp/profile.mobileprovision"
    security cms -D -i "$tmp/profile.mobileprovision" > "$tmp/profile.plist"
    uuid=$(plutil -extract UUID raw -o - "$tmp/profile.plist")
    name=$(plutil -extract Name raw -o - "$tmp/profile.plist")
    team=$(plutil -extract TeamIdentifier.0 raw -o - "$tmp/profile.plist")
    expires=$(plutil -extract ExpirationDate raw -o - "$tmp/profile.plist")
    mkdir -p "$dir"
    cp "$tmp/profile.mobileprovision" "$dir/$uuid.mobileprovision"
    printf '%s' "$uuid" > "$marker"
    echo "profile: installed \"$name\" ($uuid), team $team, expires $expires"
    if [ -n "${GITHUB_OUTPUT:-}" ]; then
      { echo "uuid=$uuid"; echo "name=$name"; echo "team=$team"; } >> "$GITHUB_OUTPUT"
    fi
    ;;

  delete)
    if [ -f "$marker" ]; then
      rm -f "$dir/$(cat "$marker").mobileprovision" "$marker"
      echo "profile: removed"
    fi
    ;;

  *)
    echo "usage: profile.sh install|delete" >&2
    exit 2
    ;;
esac
