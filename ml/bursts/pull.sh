#!/usr/bin/env bash
# The service identity can read only the Lab downloader credential.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
data=${CARDINDEX_DATA:-"$HOME/data/pokemon-cards-data"}
vault() {
    curl -fsS --max-time 20 -H @<(printf 'X-Vault-Token: %s\n' "$(<"$HOME/.config/vault/foilark-bursts-read")") \
        "https://vault.fabian-duerkop.de/v1/$1" "${@:2}"
}
vault auth/token/renew-self -X POST >/dev/null
BURST_READ_TOKEN=$(vault secret/data/services/foilark-bursts-read | jq -er .data.data.BURST_READ_TOKEN)
export BURST_READ_TOKEN
failed=0
"$data/.venv-lite/bin/python" burst_sync.py pull "$data/finish-inbox" || failed=1
"$data/.venv-lite/bin/python" burst_sync.py pull --grading "$data/grading-inbox" || failed=1
exit "$failed"
