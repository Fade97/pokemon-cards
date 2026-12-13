// Minimal App Store Connect API client (no dependencies).
//
// Credentials, first match wins:
//   1. env ASC_KEY_ID + ASC_ISSUER_ID + ASC_KEY_P8 (PEM text) — CI
//   2. Vault KV v2 secret/services/apple (EXPO_ASC_*) — local; VAULT_ADDR / VAULT_TOKEN,
//      token falls back to ~/infra/services/aistack/secrets/vault-init.json
// Nothing secret is written to disk or printed.
import { createSign, createPrivateKey } from 'node:crypto';
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

export const BUNDLE_ID = 'de.fabianduerkop.foilark';
export const BUNDLE_NAME = 'Foilark';
export const PROFILE_NAME = 'Foilark App Store';
export const BETA_GROUP = 'Team';
export const VAULT_PATH = 'secret/services/apple';

const HERE = dirname(fileURLToPath(import.meta.url));
const APP_JSON = join(HERE, 'app.json');

// ---- Vault -----------------------------------------------------------------

const VAULT_ADDR = process.env.VAULT_ADDR || 'https://vault.fabian-duerkop.de';

function vaultToken() {
  if (process.env.VAULT_TOKEN) return process.env.VAULT_TOKEN;
  const f = `${process.env.HOME}/infra/services/aistack/secrets/vault-init.json`;
  if (!existsSync(f)) throw new Error('no ASC_* env and no Vault token (VAULT_TOKEN or vault-init.json)');
  return JSON.parse(readFileSync(f, 'utf8')).root_token;
}

function kvUrl(path, kind) {
  const [mount, ...rest] = path.split('/');
  return `${VAULT_ADDR}/v1/${mount}/${kind}/${rest.join('/')}`;
}

export async function vaultRead(path = VAULT_PATH) {
  const r = await fetch(kvUrl(path, 'data'), { headers: { 'X-Vault-Token': vaultToken() } });
  if (!r.ok) throw new Error(`Vault read ${path} → ${r.status}`);
  return (await r.json()).data.data;
}

/** KV v2 merge: only the given keys change, all others stay. */
export async function vaultPatch(values, path = VAULT_PATH) {
  const r = await fetch(kvUrl(path, 'data'), {
    method: 'PATCH',
    headers: { 'X-Vault-Token': vaultToken(), 'Content-Type': 'application/merge-patch+json' },
    body: JSON.stringify({ data: values }),
  });
  if (!r.ok) throw new Error(`Vault patch ${path} → ${r.status} ${(await r.text()).slice(0, 300)}`);
  return (await r.json()).data.version;
}

// ---- Credentials + JWT -----------------------------------------------------

let creds;
async function getCreds() {
  if (creds) return creds;
  const { ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 } = process.env;
  if (ASC_KEY_ID && ASC_ISSUER_ID && ASC_KEY_P8) {
    creds = { kid: ASC_KEY_ID, iss: ASC_ISSUER_ID, key: createPrivateKey(ASC_KEY_P8) };
  } else {
    const s = await vaultRead();
    creds = { kid: s.EXPO_ASC_KEY_ID, iss: s.EXPO_ASC_ISSUER_ID, key: createPrivateKey(s.EXPO_ASC_API_KEY) };
  }
  return creds;
}

const b64 = (o) => Buffer.from(typeof o === 'string' ? o : JSON.stringify(o)).toString('base64url');
let tok;
let tokExp = 0;
async function token() {
  const now = Math.floor(Date.now() / 1000);
  if (tok && now < tokExp - 60) return tok;
  const { kid, iss, key } = await getCreds();
  tokExp = now + 15 * 60;
  const head = b64({ alg: 'ES256', kid, typ: 'JWT' });
  const body = b64({ iss, iat: now, exp: tokExp, aud: 'appstoreconnect-v1' });
  const sig = createSign('SHA256').update(`${head}.${body}`).sign({ key, dsaEncoding: 'ieee-p1363' }).toString('base64url');
  return (tok = `${head}.${body}.${sig}`);
}

// ---- API -------------------------------------------------------------------

export class AscError extends Error {
  constructor(method, path, status, text) {
    super(`${method} ${path} → ${status} ${text.slice(0, 800)}`);
    this.status = status;
  }
}

export async function api(method, path, body) {
  const url = path.startsWith('http') ? path : `https://api.appstoreconnect.apple.com${path}`;
  const r = await fetch(url, {
    method,
    headers: { Authorization: `Bearer ${await token()}`, 'Content-Type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await r.text();
  if (!r.ok) throw new AscError(method, path, r.status, text);
  return text ? JSON.parse(text) : null;
}

/** GET a list endpoint and follow `links.next`. Returns { data, included }. */
export async function all(path) {
  const out = { data: [], included: [] };
  for (let next = path; next; ) {
    const page = await api('GET', next);
    out.data.push(...page.data);
    out.included.push(...(page.included ?? []));
    next = page.links?.next;
  }
  return out;
}

export const q = (params) => new URLSearchParams(params).toString();

// ---- Lookups shared by the scripts -----------------------------------------

export async function findBundleId() {
  const { data } = await all(`/v1/bundleIds?${q({ 'filter[identifier]': BUNDLE_ID, 'filter[platform]': 'IOS' })}`);
  return data.find((b) => b.attributes.identifier === BUNDLE_ID) ?? null;
}

export async function findApp() {
  const { data } = await all(`/v1/apps?${q({ 'filter[bundleId]': BUNDLE_ID })}`);
  return data.find((a) => a.attributes.bundleId === BUNDLE_ID) ?? null;
}

export async function getCertificate(id) {
  try {
    return (await api('GET', `/v1/certificates/${id}`)).data;
  } catch (e) {
    if (e.status === 404) return null;
    throw e;
  }
}

// ---- app.json (non-secret ids, committed) ----------------------------------

export function readAppJson() {
  return existsSync(APP_JSON) ? JSON.parse(readFileSync(APP_JSON, 'utf8')) : {};
}

export function updateAppJson(patch) {
  const next = { ...readAppJson(), ...patch };
  writeFileSync(APP_JSON, `${JSON.stringify(next, null, 2)}\n`);
  return next;
}

export function arg(name) {
  const i = process.argv.indexOf(`--${name}`);
  if (i < 0) return undefined;
  const v = process.argv[i + 1];
  return v && !v.startsWith('--') ? v : true;
}
