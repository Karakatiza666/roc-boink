// The links of the built site: node check.mjs. Each link and each `src` of a page goes to a file of
// dist/, each `#part` to an element of its page, and each `.md` file and each lesson has a page.
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { lessons } from './lessons.mjs';
import { indexFile, indexedFiles, pathOf } from './searchindex.mjs';

const base = readFileSync('Site.roc', 'utf8').match(/^\tbase = "(.*)"$/m)[1];
const files = readdirSync('dist', { recursive: true }).filter((f) => f.endsWith('.html') && !f.startsWith('_boink') && !f.endsWith('/index.html'));
const html = Object.fromEntries(files.map((f) => [f, readFileSync(`dist/${f}`, 'utf8')]));
const ids = Object.fromEntries(files.map((f) => [f, new Set([...html[f].matchAll(/ id="([^"]*)"/g)].map((m) => m[1]))]));
let bad = 0;
let links = 0;
let later = 0;
const fail = (text) => (bad++, console.error(`check: ${text}`));
for (const f of files) {
  later += html[f].split(' data-later').length - 1;
  // Only in tags: a code sample can show `href="..."` as text.
  const tags = [...html[f].matchAll(/<[a-z](?:"[^"]*"|[^">])*>/gi)].map((m) => m[0]).join('');
  for (const [, to] of tags.matchAll(/ (?:href|src)="([^"]*)"/g)) {
    if (/^[a-z]+:/.test(to)) continue;
    if (!to) { fail(`${f}: a link to nowhere`); continue; }
    links++;
    const [url, part] = to.split('#');
    let page = f;
    if (url) {
      if (!url.startsWith(`${base}/`) && url !== base) { fail(`${f}: ${to} is outside ${base}`); continue; }
      const p = decodeURIComponent(url.slice(base.length + 1)) || 'index.html';
      page = existsSync(`dist/${p}.html`) ? `${p}.html` : p;
      if (!existsSync(`dist/${page}`)) { fail(`${f}: nothing is at ${to}`); continue; }
    }
    if (part && !ids[page]?.has(decodeURIComponent(part))) fail(`${f}: ${page} has no element with the id of ${to}`);
  }
}
for (const [, id, file] of readFileSync('Written.roc', 'utf8').matchAll(/id: "(.*?)", file: "(.*?)"/g)) {
  if (id !== 'boink/overview' && !existsSync(`dist/docs/${id}.html`)) fail(`${file} has no page: is its slug in Nav.roc?`);
}
const all = lessons();
for (const { id, dir } of all) if (!existsSync(`dist/tutorial/${id}.html`)) fail(`${dir} has no page: is its line in Nav.roc in the form of the others?`);
const tutorial = files.filter((f) => f.startsWith('tutorial/')).length;
if (tutorial !== all.length) fail(`the site has ${tutorial} lessons, and build.mjs found ${all.length} in Nav.roc`);
// The index of the search (searchindex.mjs) has each page of the docs and each lesson, with its text,
// and no other.
const indexed = new Map(JSON.parse(readFileSync(`dist/${indexFile}`, 'utf8')).map(([path, , , sections]) => [path, sections]));
const wanted = [
  ...[...readFileSync('Written.roc', 'utf8').matchAll(/id: "(.*?)"/g)].map(([, id]) => (id === 'boink/overview' ? '/' : `/docs/${id}`)),
  ...all.map(({ id }) => `/tutorial/${id}`),
];
for (const path of wanted) if (!indexed.get(path)?.some(([, , text]) => text)) fail(`the search index has no text of ${path}`);
if (indexed.size !== wanted.length || indexedFiles().map(pathOf).some((p) => !indexed.has(p))) fail(`the search index has ${indexed.size} pages, and the site has ${wanted.length}`);
for (const [path, sections] of indexed) {
  const file = path === '/' ? 'index.html' : `${path.slice(1)}.html`;
  for (const [id] of sections) if (id && !ids[file]?.has(id)) fail(`the search index links to ${path}#${id}, which is nowhere`);
}
console.log(`check: ${files.length} pages, ${links} links, ${later} links to pages that are not written, ${bad} faults`);
process.exit(bad ? 1 : 0);
