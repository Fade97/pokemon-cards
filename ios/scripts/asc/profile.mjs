#!/usr/bin/env node
// Ensure the IOS_APP_STORE profile "Foilark App Store" for de.fabianduerkop.foilark + our distribution cert. Idempotent.
//
//   node profile.mjs                       ensure (recreates it when invalid or bound to another cert/bundle id)
//   node profile.mjs --download <path>     ensure, then write the .mobileprovision to <path> (CI)
//
// Cert id: env IOS_DIST_CERT_ID, else app.json distributionCertificateId.
import { writeFileSync } from 'node:fs';
import { all, api, arg, findBundleId, q, readAppJson, updateAppJson, PROFILE_NAME, BUNDLE_ID } from './asc.mjs';

const certId = process.env.IOS_DIST_CERT_ID || readAppJson().distributionCertificateId;
if (!certId) throw new Error('no distribution cert id (env IOS_DIST_CERT_ID or app.json) — run cert.mjs first');

const bundle = await findBundleId();
if (!bundle) throw new Error(`bundle id ${BUNDLE_ID} missing — run bundle-id.mjs first`);

const { data } = await all(`/v1/profiles?${q({ 'filter[name]': PROFILE_NAME, include: 'bundleId,certificates', limit: '50' })}`);
let profile = null;
for (const p of data.filter((x) => x.attributes.name === PROFILE_NAME)) {
  const ok =
    p.attributes.profileState === 'ACTIVE' &&
    p.attributes.profileType === 'IOS_APP_STORE' &&
    Date.parse(p.attributes.expirationDate) > Date.now() + 7 * 864e5 &&
    p.relationships?.bundleId?.data?.id === bundle.id &&
    (p.relationships?.certificates?.data ?? []).some((c) => c.id === certId);
  if (ok && !profile) {
    profile = p;
  } else {
    console.log(`deleting stale profile ${p.id} (${p.attributes.profileState}, expires ${p.attributes.expirationDate})`);
    await api('DELETE', `/v1/profiles/${p.id}`);
  }
}

if (profile) {
  console.log(`profile ${profile.id} "${PROFILE_NAME}" ok, expires ${profile.attributes.expirationDate}`);
} else {
  profile = (
    await api('POST', '/v1/profiles', {
      data: {
        type: 'profiles',
        attributes: { name: PROFILE_NAME, profileType: 'IOS_APP_STORE' },
        relationships: {
          bundleId: { data: { type: 'bundleIds', id: bundle.id } },
          certificates: { data: [{ type: 'certificates', id: certId }] },
        },
      },
    })
  ).data;
  console.log(`profile ${profile.id} "${PROFILE_NAME}" created, expires ${profile.attributes.expirationDate}`);
}

if (!process.env.CI) updateAppJson({ profileName: PROFILE_NAME, profileUuid: profile.attributes.uuid });

const out = arg('download');
if (typeof out === 'string') {
  writeFileSync(out, Buffer.from(profile.attributes.profileContent, 'base64'));
  console.log(`wrote ${out} (uuid ${profile.attributes.uuid})`);
}
