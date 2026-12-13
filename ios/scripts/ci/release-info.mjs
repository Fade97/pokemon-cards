#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later
// Release facts for .github/workflows/ios-release.yml, read from App Store Connect. Read-only.
//
//   node release-info.mjs [--min <n>]
//
// Prints and (with GITHUB_OUTPUT) writes:
//   app_id=<Apple ID of the app record, empty when the record does not exist yet>
//   build_number=<max(--min, highest uploaded CFBundleVersion + 1)>
//
// The build number has to grow with every upload of the same marketing version. CI passes GITHUB_RUN_NUMBER as
// --min; looking at what is already on ASC keeps that true even if the workflow is renamed or re-created (which
// resets run_number) or a build was uploaded from somewhere else.
import { appendFileSync } from 'node:fs';
import { all, arg, findApp, q } from '../asc/asc.mjs';

const min = Number.parseInt(String(arg('min') ?? '1'), 10) || 1;

const app = await findApp();
let highest = 0;
if (app) {
  const { data } = await all(`/v1/builds?${q({ 'filter[app]': app.id, 'fields[builds]': 'version', limit: '200' })}`);
  for (const b of data) {
    const n = Number.parseInt(b.attributes.version, 10);
    if (Number.isFinite(n) && n > highest) highest = n;
  }
}

const out = { app_id: app?.id ?? '', build_number: String(Math.max(min, highest + 1)) };
console.log(
  app
    ? `app record ${app.attributes.name} (Apple ID ${app.id}), highest uploaded build ${highest || 'none'}`
    : 'app record missing (create it in the ASC web UI, see ios/scripts/asc/README.md)',
);
console.log(`build number ${out.build_number} (min ${min})`);
if (process.env.GITHUB_OUTPUT) {
  appendFileSync(process.env.GITHUB_OUTPUT, Object.entries(out).map(([k, v]) => `${k}=${v}\n`).join(''));
}
