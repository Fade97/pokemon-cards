# App Store Connect helpers

Small Node ESM scripts (Node 22+, no dependencies) that set up and check Foilark's App Store Connect side through
the ASC API. Every script is idempotent: run it again and it only reports what already exists.

| Script | Does |
|---|---|
| `asc.mjs` | API client (ES256 JWT) plus shared lookups. Not run directly. |
| `bundle-id.mjs` | Makes sure the iOS bundle id `de.fabianduerkop.foilark` ("Foilark") exists. |
| `cert.mjs` | Makes sure our own Apple Distribution certificate exists and its `.p12` is in Vault. `--rotate`, `--revoke <id>`. |
| `profile.mjs` | Makes sure the `IOS_APP_STORE` profile "Foilark App Store" exists for the bundle id and the cert. `--download <path>` writes the `.mobileprovision` (CI). |
| `testflight.mjs` | Once the app record exists: internal group "Team" (all builds), account holder as tester. |
| `status.mjs` | Prints what exists. Read-only. |
| `app.json` | Non-secret ids (bundle id resource, team id, cert id and expiry, profile uuid, app id, beta group). Written by the scripts. |

```sh
node ios/scripts/asc/status.mjs
node ios/scripts/asc/profile.mjs --download build/Foilark_AppStore.mobileprovision
```

## Credentials

`asc.mjs` takes the first source that is complete:

1. Environment `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (the `.p8` PEM text). This is how CI runs.
2. Vault KV v2 `secret/services/apple` (`EXPO_ASC_KEY_ID`, `EXPO_ASC_ISSUER_ID`, `EXPO_ASC_API_KEY`) via `VAULT_ADDR` /
   `VAULT_TOKEN`, with the token falling back to `~/infra/services/aistack/secrets/vault-init.json` on Vulcan.

The key is the team's Admin ASC API key. The scripts never print secrets or write them to disk. The only exception is
`cert.mjs`, which keeps the new private key in a `0700` temp dir and deletes it when it is done.

The API can't create the app record (there is no `POST /v1/apps`). It is made once in the ASC web UI: name "Foilark",
SKU `foilark-ios`, primary language English (U.S.), bundle id `de.fabianduerkop.foilark`.

## Signing

What lives where:

| What | Where |
|---|---|
| Apple Distribution certificate (type `DISTRIBUTION`, valid for 1 year) | Apple Developer account; its id and expiry are in `app.json` |
| Private key + certificate as `.p12` (base64), its password, cert id | Vault `secret/services/apple`: `IOS_DIST_P12`, `IOS_DIST_P12_PASSWORD`, `IOS_DIST_CERT_ID` |
| Same `.p12` and password for CI | GitHub environment `app-store`: `IOS_DIST_P12`, `IOS_DIST_P12_PASSWORD` |
| ASC API key for CI | GitHub environment `app-store`: `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`, `APPLE_TEAM_ID` |
| App Store provisioning profile "Foilark App Store" | ASC. Not stored anywhere: CI fetches it fresh with `profile.mjs --download` |

The `app-store` environment only deploys from `main`, `feat/foilark-ios-app` and tags `ios-v*`.

The team also has an older `IOS_DISTRIBUTION` certificate that EAS made for another app. Leave it alone: Foilark
doesn't use it and its private key exists only in EAS.

The `.p12` uses `PBE-SHA1-3DES` for both the key and the certificate, with a SHA1 MAC. OpenSSL 3 defaults to
AES-256/SHA-256, and macOS `security import` rejects that with "MAC verification failed".

### Rotating the certificate

`cert.mjs` makes a new certificate on its own if the one in Vault is gone or has less than 30 days left. To rotate it
on purpose:

```sh
node ios/scripts/asc/cert.mjs --rotate        # new key + cert, p12 to Vault (merge), app.json updated
node ios/scripts/asc/profile.mjs              # deletes the profile bound to the old cert and makes a new one
# push the new p12 to GitHub (stdin only, never as an argument):
T=$(jq -r .root_token ~/infra/services/aistack/secrets/vault-init.json)
J=$(curl -sf -H "X-Vault-Token: $T" https://vault.fabian-duerkop.de/v1/secret/data/services/apple)
for k in IOS_DIST_P12 IOS_DIST_P12_PASSWORD; do
  printf '%s' "$J" | jq -j --arg k "$k" '.data.data[$k]' | gh secret set "$k" --env app-store -R Fade97/pokemon-cards
done
node ios/scripts/asc/cert.mjs --revoke <old id>   # only ids listed in app.json distributionCertificateHistory
```

Apple allows only a few distribution certificates per team, so revoke the old one once a CI release has
gone through with the new one. Revoking a certificate doesn't affect builds that are already on TestFlight or in the
App Store.
