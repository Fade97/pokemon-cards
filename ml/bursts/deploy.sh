#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
app=$HOME/.local/share/foilark-bursts
units=$HOME/.config/systemd/user
install -d -m 700 "$app"
install -m 600 ../{burst_sync,common,finish_set,grading_data}.py "$app/"
install -m 700 pull.sh "$app/"
install -m 644 foilark-bursts.{service,timer} "$units/"
systemctl --user daemon-reload
systemctl --user enable --now foilark-bursts.timer
systemctl --user start foilark-bursts.service
