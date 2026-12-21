#!/usr/bin/env node
// Ensure our own Apple Distribution certificate exists and its .p12 is in Vault. Idempotent.
//
//   node cert.mjs            create only if Vault has no IOS_DIST_CERT_ID or that cert is gone/expiring (<30 days)
//   node cert.mjs --rotate   always create a new one (the old one stays valid until --revoke <id>)
//   node cert.mjs --revoke <id>   revoke one of OUR certs (refuses ids other than the one in Vault/app.json history)
//
// The private key is generated locally with openssl, lives only in a 0700 temp dir and is deleted afterwards.
// Vault keys (KV v2 merge, others untouched): IOS_DIST_P12 (base64), IOS_DIST_P12_PASSWORD, IOS_DIST_CERT_ID.
// Needs openssl on PATH and Vault access (CI never runs this; it only reads the GitHub secrets).
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { randomBytes } from 'node:crypto';
import { api, arg, getCertificate, readAppJson, updateAppJson, vaultPatch, vaultRead } from './asc.mjs';

const RENEW_DAYS = 30;
// Apple Distribution (DISTRIBUTION) first; IOS_DISTRIBUTION is the legacy iOS-only type.
const TYPES = ['DISTRIBUTION', 'IOS_DISTRIBUTION'];

const openssl = (args, env = {}) => execFileSync('openssl', args, { env: { ...process.env, ...env }, stdio: ['ignore', 'pipe', 'pipe'] });

const revokeId = arg('revoke');
if (typeof revokeId === 'string') {
  const known = new Set([...(readAppJson().distributionCertificateHistory ?? []), readAppJson().distributionCertificateId]);
  if (!known.has(revokeId)) throw new Error(`refusing to revoke ${revokeId}: not a Foilark cert (see app.json)`);
  await api('DELETE', `/v1/certificates/${revokeId}`);
  console.log(`revoked ${revokeId}`);
  process.exit(0);
}

const vault = await vaultRead();
if (!arg('rotate') && vault.IOS_DIST_CERT_ID && vault.IOS_DIST_P12) {
  const c = await getCertificate(vault.IOS_DIST_CERT_ID);
  const daysLeft = c ? (Date.parse(c.attributes.expirationDate) - Date.now()) / 864e5 : -1;
  if (c && daysLeft > RENEW_DAYS) {
    console.log(`cert ${c.id} (${c.attributes.certificateType}) valid until ${c.attributes.expirationDate}, p12 in Vault — nothing to do`);
    updateAppJson({ distributionCertificateId: c.id, distributionCertificateType: c.attributes.certificateType, distributionCertificateExpires: c.attributes.expirationDate });
    process.exit(0);
  }
  console.log(c ? `cert ${c.id} expires in ${Math.floor(daysLeft)} days — creating a new one` : `cert ${vault.IOS_DIST_CERT_ID} no longer exists — creating a new one`);
}

process.umask(0o077);
const dir = mkdtempSync(join(tmpdir(), 'foilark-cert-'));
let created;
try {
  const keyPem = join(dir, 'key.pem');
  const csr = join(dir, 'req.csr');
  openssl(['genrsa', '-out', keyPem, '2048']);
  openssl(['req', '-new', '-key', keyPem, '-out', csr, '-subj', '/CN=Foilark Distribution/C=DE']);
  const csrContent = readFileSync(csr, 'utf8');

  let lastErr;
  for (const certificateType of TYPES) {
    try {
      created = (await api('POST', '/v1/certificates', { data: { type: 'certificates', attributes: { certificateType, csrContent } } })).data;
      break;
    } catch (e) {
      lastErr = e;
      console.log(`${certificateType} rejected: ${e.message.slice(0, 300)}`);
    }
  }
  if (!created) throw lastErr;
  console.log(`created ${created.attributes.certificateType} cert ${created.id}, expires ${created.attributes.expirationDate}`);

  const der = join(dir, 'cert.der');
  const certPem = join(dir, 'cert.pem');
  writeFileSync(der, Buffer.from(created.attributes.certificateContent, 'base64'));
  openssl(['x509', '-inform', 'DER', '-in', der, '-out', certPem]);

  // Key and certificate must belong together.
  const pubFromKey = openssl(['pkey', '-in', keyPem, '-pubout']).toString();
  const pubFromCert = openssl(['x509', '-in', certPem, '-noout', '-pubkey']).toString();
  if (pubFromKey !== pubFromCert) throw new Error('certificate public key does not match the generated key');

  // SHA1-3DES + SHA1 MAC: the algorithms macOS `security import` accepts (OpenSSL 3 defaults to AES/SHA256, which it rejects).
  const password = randomBytes(24).toString('base64url');
  const p12 = join(dir, 'dist.p12');
  const env = { P12_PASS: password };
  openssl(
    ['pkcs12', '-export', '-inkey', keyPem, '-in', certPem, '-name', 'Foilark Apple Distribution', '-out', p12,
      '-keypbe', 'PBE-SHA1-3DES', '-certpbe', 'PBE-SHA1-3DES', '-macalg', 'sha1', '-passout', 'env:P12_PASS'],
    env,
  );
  openssl(['pkcs12', '-in', p12, '-noout', '-passin', 'env:P12_PASS'], env); // MAC + decrypt check

  const version = await vaultPatch({
    IOS_DIST_P12: readFileSync(p12).toString('base64'),
    IOS_DIST_P12_PASSWORD: password,
    IOS_DIST_CERT_ID: created.id,
  });
  console.log(`p12 stored in Vault (secret/services/apple v${version})`);

  const prev = readAppJson();
  const history = [...new Set([...(prev.distributionCertificateHistory ?? []), created.id])];
  updateAppJson({
    distributionCertificateId: created.id,
    distributionCertificateType: created.attributes.certificateType,
    distributionCertificateExpires: created.attributes.expirationDate,
    distributionCertificateHistory: history,
  });
} catch (e) {
  // Without the private key the new cert is useless and only blocks a slot: revoke it.
  if (created) {
    await api('DELETE', `/v1/certificates/${created.id}`).catch((d) => console.error(`could not revoke ${created.id}: ${d.message}`));
    console.error(`revoked half-made cert ${created.id}`);
  }
  throw e;
} finally {
  rmSync(dir, { recursive: true, force: true });
}
