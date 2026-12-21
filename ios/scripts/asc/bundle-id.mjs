#!/usr/bin/env node
// Ensure the iOS bundle id de.fabianduerkop.foilark ("Foilark") exists. Idempotent.
import { api, findBundleId, updateAppJson, BUNDLE_ID, BUNDLE_NAME } from './asc.mjs';

let b = await findBundleId();
if (b) {
  console.log(`bundle id ${BUNDLE_ID} exists: ${b.id} (${b.attributes.name})`);
} else {
  b = (
    await api('POST', '/v1/bundleIds', {
      data: { type: 'bundleIds', attributes: { identifier: BUNDLE_ID, name: BUNDLE_NAME, platform: 'IOS' } },
    })
  ).data;
  console.log(`bundle id ${BUNDLE_ID} created: ${b.id}`);
}
updateAppJson({ bundleId: BUNDLE_ID, bundleIdResourceId: b.id, teamId: b.attributes.seedId ?? undefined });
