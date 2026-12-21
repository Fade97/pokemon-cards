#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
app="$HOME/.local/share/foilark-grading"
install -d -m 700 "$app" "$app/grading"
owner=$(tailscale status --json | jq -er --arg host "${OWNER_DEVICE:-Fabian-PC}" \
  '. as $s | [.Peer[] | select(.HostName == $host and (.Tags == null)) | .UserID | tostring | $s.User[.].LoginName] | select(length == 1) | .[0] | strings | select(length > 0)')
printf '%s\n' "$owner" > "$app/owner"
install -m 600 ../grading_{data,server,metrics,edges}.py "$app/"
install -m 600 index.html guides.js app.js style.css "$app/grading/"
install -m 644 foilark-grading.service "$HOME/.config/systemd/user/"
systemctl --user daemon-reload
systemctl --user enable foilark-grading.service
systemctl --user restart foilark-grading.service
