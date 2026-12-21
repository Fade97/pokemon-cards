#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Downloads the iOS parity-fixture bundle from a private R2 bucket and unpacks it (ios/FoilarkTests/Fixtures/MANIFEST.md).
# The bundle holds images derived from card art, so it is not in the repository and not public.
#
#   FIXTURES_S3_ENDPOINT   https://<account>.r2.cloudflarestorage.com
#   FIXTURES_S3_KEY_ID     read-only access key for the bucket
#   FIXTURES_S3_SECRET     its secret
#   FIXTURES_S3_OBJECT     <bucket>/<key>, e.g. foilark-ci-fixtures/ios-fixtures/fixtures-<sha12>.zip
#
# Usage: fetch-fixtures.sh [dest-dir]   (default: ios/FoilarkTests/Fixtures/bundle, git-ignored)
# Without the variables (fork PRs get no secrets) it prints "skipped" and exits 0; the parity tests then skip too.
# Wrong checksum or a failed download exits 1. The expected SHA-256 is committed in Fixtures/BUNDLE.sha256.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
fixtures_dir=$here/../../FoilarkTests/Fixtures
dest=${1:-$fixtures_dir/bundle}

for v in FIXTURES_S3_ENDPOINT FIXTURES_S3_KEY_ID FIXTURES_S3_SECRET FIXTURES_S3_OBJECT; do
  if [ -z "${!v:-}" ]; then
    echo "fetch-fixtures: skipped ($v not set; fork PR or no access to the secrets)"
    exit 0
  fi
done

want=$(tr -d '[:space:]' < "$fixtures_dir/BUNDLE.sha256")
if [ -z "$want" ]; then
  echo "fetch-fixtures: $fixtures_dir/BUNDLE.sha256 is empty" >&2
  exit 1
fi

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# SigV4 for R2: region "auto", service "s3". The key pair comes from the environment and is never echoed; GitHub
# masks the secret values in logs.
curl --fail --silent --show-error --location --retry 3 \
  --aws-sigv4 "aws:amz:auto:s3" --user "$FIXTURES_S3_KEY_ID:$FIXTURES_S3_SECRET" \
  --output "$tmp/fixtures.zip" "${FIXTURES_S3_ENDPOINT%/}/${FIXTURES_S3_OBJECT#/}"

got=$(sha256 "$tmp/fixtures.zip")
if [ "$got" != "$want" ]; then
  echo "fetch-fixtures: SHA-256 mismatch (got $got, want $want)" >&2
  exit 1
fi

rm -rf "$dest"
mkdir -p "$dest"
unzip -q "$tmp/fixtures.zip" -d "$dest"
echo "fetch-fixtures: ok, $(find "$dest" -type f | wc -l | tr -d ' ') files in $dest (sha256 $got)"
