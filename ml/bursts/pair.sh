#!/usr/bin/env bash
# One-time provisioning. Pass only the upload token on stdin. Never put it in an APK or adb arguments.
set -euo pipefail
serial=${1:?Provide an explicit adb serial}
app=de.fabianduerkop.foilark.develop
token=$(cat)
[[ $token =~ ^[A-Za-z0-9_-]{43}$ ]] || { echo 'Expected a Lab upload credential on stdin' >&2; exit 1; }
printf '%s' "$token" | adb -s "$serial" shell -T "run-as $app sh -c 'umask 077; mkdir -p no_backup && cat >no_backup/burst-upload.tmp && test \$(wc -c <no_backup/burst-upload.tmp) -eq 43 && mv no_backup/burst-upload.tmp no_backup/burst-upload.token'"
