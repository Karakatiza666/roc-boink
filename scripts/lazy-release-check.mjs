// The test code of the lazy `{#each}` adds no byte to a release (WN3, .tmp/design/v005/wn.md 13): the dev
// warning (`boink: the {#each} of template ... Add lazy to mount only the rows in view`) is in the dev host
// only, and the dev client's anchor keep (`boink-dev-lazy`) is in dev-client.js only, so none of them is
// in the release hosts or in the release runtime.js. Mutant M10 of the
// design: the release check run on the dev host, which has the warning, must fail.
//   node scripts/lazy-release-check.mjs     run from the repo root after `zig build host`
import { readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';

const dev = ['Add lazy to mount only the rows in view'];
const hosts = ['release', 'nosets-release'].map((d) => `platforms/web/targets/${d}/wasm32/host.wasm`);
const devHost = 'platforms/web/targets/dev/wasm32/host.wasm';

const has = (file, needle) => readFileSync(file).includes(needle);
// Names of what the files of a release hold that a dev build only may hold.
function problems(files, scripts) {
  const out = [];
  for (const f of files) for (const n of dev) if (has(f, n)) out.push(`${f} has "${n}"`);
  for (const f of scripts) if (has(f, 'boink-dev-lazy')) out.push(`${f} has the dev anchor keep`);
  return out;
}

const bad = problems(hosts, ['platforms/web/www/runtime.js']);
for (const b of bad) console.log(`FAIL ${b}`);
// The dev host has the warning: the check sees it (so a pass of the release hosts is not a miss).
if (!dev.every((n) => has(devHost, n))) {
  console.log(`FAIL the dev host ${devHost} has no dev warning: the check would miss one`);
  bad.push('dev host');
}
// M10: a release that holds the warning fails the check.
if (problems([devHost], []).length === 0) {
  console.log('FAIL M10: the check passes a release with the dev warning');
  bad.push('M10');
}
if (bad.length === 0) console.log(`ok: ${hosts.length} release hosts and runtime.js have no dev lazy code; M10 killed`);
process.exit(bad.length ? 1 : 0);
