// The addresses of pages that moved: build.mjs writes a small page at each old one, after `boink build`,
// so they are in no list, not in the sitemap and not in the search.
//
// `*` in the new address is the platform that the reader chose last, when it has such a page, else the web.
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { platformNames } from './nav.mjs';

const moved = {
  'boink/getting-started': '*/getting-started',
  'boink/dev-mode': '*/dev-mode',
  'boink/css': '*/css',
  'boink/tailwind': 'web/tailwind',
  'boink/custom-elements': 'web/custom-elements',
  'boink/boink-head': 'web/boink-head',
  'boink/boink-port': 'web/boink-port',
  'boink/boink-key': 'dvui/keys',
  'dvui/tasks': 'dvui/system',
};

/** The files of dist/ that redirect. */
export const redirectFiles = Object.keys(moved).map((id) => `docs/${id}.html`);

export function writeRedirects() {
  const site = readFileSync('Site.roc', 'utf8');
  const [base, origin] = ['base', 'origin'].map((name) => site.match(new RegExp(`^\\t${name} = "(.*)"$`, 'm'))[1]);
  for (const [from, to] of Object.entries(moved)) {
    const names = to.startsWith('*/') ? [...platformNames().keys()].filter((p) => existsSync(`dist/docs/${to.replace('*', p)}.html`)) : [];
    const file = `dist/docs/${from}.html`;
    if (existsSync(file) && !readFileSync(file, 'utf8').includes('data-moved')) throw new Error(`redirects.mjs: ${from} is a page of the site`);
    mkdirSync(path.dirname(file), { recursive: true });
    const url = `${base}/docs/${to.replace('*', 'web')}`;
    // `boink-platform` is what www/site.js stores.
    writeFileSync(file, `<!doctype html>
<html lang="en" data-moved>
<meta charset="utf-8">
<title>This page has moved - Boink</title>
<meta name="robots" content="noindex">
<link rel="canonical" href="${origin}${url}">
<script>
let chosen;
try { chosen = localStorage.getItem('boink-platform'); } catch {}
location.replace((${JSON.stringify(names)}.includes(chosen) ? '${base}/docs/' + chosen + '${to.slice(1)}' : '${url}') + location.search + location.hash);
</script>
<noscript><meta http-equiv="refresh" content="0; url=${url}"></noscript>
<p>This page has moved to <a href="${url}">${url}</a>.</p>
</html>
`);
  }
}
