#!/usr/bin/env node
// Ensure the internal TestFlight group "Team" (all builds) and the account holder as its tester. Idempotent.
// Needs the app record (created once in the ASC web UI; there is no POST /v1/apps).
import { all, api, findApp, q, updateAppJson, BETA_GROUP, BUNDLE_ID } from './asc.mjs';

const app = await findApp();
if (!app) {
  console.log(`no app record for ${BUNDLE_ID} yet — create "Foilark" in the App Store Connect web UI first`);
  process.exit(2);
}
updateAppJson({ appId: app.id, appName: app.attributes.name, sku: app.attributes.sku });

const groups = await all(`/v1/apps/${app.id}/betaGroups?limit=200`);
let group = groups.data.find((g) => g.attributes.name === BETA_GROUP && g.attributes.isInternalGroup);
if (group) {
  console.log(`beta group "${BETA_GROUP}" exists: ${group.id}`);
} else {
  group = (
    await api('POST', '/v1/betaGroups', {
      data: {
        type: 'betaGroups',
        attributes: { name: BETA_GROUP, isInternalGroup: true, hasAccessToAllBuilds: true },
        relationships: { app: { data: { type: 'apps', id: app.id } } },
      },
    })
  ).data;
  console.log(`beta group "${BETA_GROUP}" created: ${group.id}`);
}
updateAppJson({ betaGroupId: group.id });

const holder = (await all(`/v1/users?${q({ 'filter[roles]': 'ACCOUNT_HOLDER' })}`)).data[0];
if (!holder) throw new Error('no ACCOUNT_HOLDER user visible to this key');
const { username: email, firstName, lastName } = holder.attributes;

const members = await all(`/v1/betaGroups/${group.id}/betaTesters?limit=200`);
if (members.data.some((t) => t.attributes.email?.toLowerCase() === email.toLowerCase())) {
  console.log('account holder is already a tester in the group');
} else {
  const existing = (await all(`/v1/betaTesters?${q({ 'filter[email]': email })}`)).data[0];
  if (existing) {
    await api('POST', `/v1/betaGroups/${group.id}/relationships/betaTesters`, { data: [{ type: 'betaTesters', id: existing.id }] });
    console.log(`account holder (tester ${existing.id}) added to the group`);
  } else {
    const t = (
      await api('POST', '/v1/betaTesters', {
        data: {
          type: 'betaTesters',
          attributes: { email, firstName, lastName },
          relationships: { betaGroups: { data: [{ type: 'betaGroups', id: group.id }] } },
        },
      })
    ).data;
    console.log(`account holder added as tester ${t.id}`);
  }
}
