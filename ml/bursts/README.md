# Private tilt burst sync

Only a paired Foilark Develop installation sends complete tilt bursts. A burst includes the eight **full camera
frames**, eight crops and the original manifest (labels, predicted ID, time, app version and device model).
Backgrounds can be visible. Keep access private. The owner can pause in the Lab options. Pausing retains
copies on the server and Vulcan. No automatic training, publication or deletion runs here.

## Operation

- The app commits the manifest last. WorkManager waits for connectivity and retries transient failures.
  Startup and resuming the switch rescan complete folders. The phone keeps a receipt only after HTTP 201
  or 204. A lost response is safe to retry. Check the count in **Lab → ⋯**. For persistent failures,
  verify the credential and capture files, then pause and resume.
- Vulcan runs `foilark-bursts.timer` every five minutes. Check `systemctl --user list-timers foilark-bursts.timer`
  and `journalctl --user -u foilark-bursts.service`. Use `systemctl --user start foilark-bursts.service` for an
  immediate import. Run `python ml/finish_set.py summary --root ~/data/pokemon-cards-data/finish-inbox` for coverage.
- Import validates the hash, file layout, frame spacing, bounds and JPEG dimensions before publishing a
  complete directory. Failures are retried independently. The receipt directory next to the inbox avoids
  re-downloading complete records. An ID conflict leaves the earlier data in place. Investigate before moving
  conflicting data. Preserve raw files and keep label overrides in a separate reviewed view.
- For older folders, run `python ml/burst_sync.py check ROOT [ROOT ...]` and then replace `check` with
  `push` using an injected upload credential. Each root directly contains burst directories.
  The same bytes share one object. Keep originals until the imported checksums match.

## Deployment

1. Create private R2 bucket `foilark-lab-bursts` with public access disabled. Deploy the independent Worker
   from `backend` with `pnpm exec wrangler deploy --config wrangler.bursts.jsonc`. Do not deploy the regular API for this.
2. Use separate random 32-byte tokens, unpadded base64url. Store `BURST_UPLOAD_TOKEN` and `BURST_READ_TOKEN`
   in Vault under `secret/services/foilark-bursts-upload` and `secret/services/foilark-bursts-read` respectively.
   Set Worker secrets `UPLOAD_HASH` and `READ_HASH` to the lowercase SHA-256 hex of the corresponding token
   strings without a newline. Use the same Wrangler config for secret operations. Rotate by replacing a
   token and its digest, then re-pair the phone if the upload token changed.
3. Pipe the upload token via stdin to `ml/bursts/pair.sh SERIAL` once for the owner's Develop install.
   This enables transfers of **existing and future** bursts on the next launch. The credential stays in
   Android's no-backup directory. Updates keep it, clearing data or uninstalling requires pairing again.
   Never add it to Gradle, an APK, a URL or WorkManager data.
4. Vulcan uses a renewable Vault identity at `~/.config/vault/foilark-bursts-read` (0600), with default
   self-renewal and read access only to `secret/data/services/foilark-bursts-read`. The timer needs curl, jq,
   and Python with Pillow in `~/data/pokemon-cards-data/.venv-lite`. Run `ml/bursts/deploy.sh` after importer
   changes to install a copy outside the checkout and enable the user timer.

## Wire format

`PUT https://bursts.foilark.app/v1/bursts/<sha256>` uses an upload bearer and a bounded binary body
(up to 16 MiB). Each of the 17 parts has a four-byte unsigned big-endian byte count, then the original
bytes. First comes `burst.json` (up to 64 KiB), then `frame-00.jpg`, `crop-00.jpg` through pair 07.
The hash covers all lengths and bytes. A conditional R2 write at `v1/<sha256>` prevents overwrites.
The read bearer permits paginated GET on `/v1/bursts` and retrieval by hash. No delete route is exposed.

The same private Worker also transports [grading calibration sets](../grading/README.md) on a separate route and storage prefix.
