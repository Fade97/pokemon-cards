#!/usr/bin/env node
// Print what exists in App Store Connect for Foilark. Read-only.
import { all, api, findApp, findBundleId, getCertificate, q, readAppJson, PROFILE_NAME, BETA_GROUP } from './asc.mjs';

const ids = readAppJson();
const line = (label, value) => console.log(`${label.padEnd(14)} ${value}`);

const bundle = await findBundleId();
line('bundle id', bundle ? `${bundle.attributes.identifier} (${bundle.id})` : 'missing');

const certId = process.env.IOS_DIST_CERT_ID || ids.distributionCertificateId;
const cert = certId ? await getCertificate(certId) : null;
line('dist cert', cert ? `${cert.id} ${cert.attributes.certificateType}, expires ${cert.attributes.expirationDate}` : certId ? `${certId} missing on ASC` : 'not created');

const profiles = (await all(`/v1/profiles?${q({ 'filter[name]': PROFILE_NAME })}`)).data;
line('profile', profiles.length ? profiles.map((p) => `${p.id} ${p.attributes.profileState}, expires ${p.attributes.expirationDate}`).join('; ') : 'missing');

const app = await findApp();
line('app record', app ? `${app.attributes.name} (Apple ID ${app.id}, SKU ${app.attributes.sku})` : 'missing (create in ASC web UI)');

if (app) {
  const groups = (await all(`/v1/apps/${app.id}/betaGroups?limit=200`)).data;
  const g = groups.find((x) => x.attributes.name === BETA_GROUP);
  if (g) {
    const testers = (await all(`/v1/betaGroups/${g.id}/betaTesters?limit=200`)).data;
    line('beta group', `${BETA_GROUP} (${g.id}, internal ${g.attributes.isInternalGroup}), ${testers.length} tester(s)`);
  } else {
    line('beta group', 'missing (run testflight.mjs)');
  }
  const builds = (await api('GET', `/v1/builds?${q({ 'filter[app]': app.id, sort: '-uploadedDate', limit: '3' })}`)).data;
  line('builds', builds.length ? builds.map((b) => `${b.attributes.version} ${b.attributes.processingState}`).join(', ') : 'none');
}

