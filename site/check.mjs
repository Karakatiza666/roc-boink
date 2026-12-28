// The links of the built site: node check.mjs. Each link and each `src` of a page goes to a file of
// dist/, each `#part` to an element of its page, and each `.md` file and each lesson has a page. The list
// of each platform has no title twice, and previous, next and the numbers of the Docs menu follow it.
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { lessons } from './lessons.mjs';
import { docsPages, pagesOn, platformNames, platformsOf } from './nav.mjs';
import { redirectFiles } from './redirects.mjs';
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
      if (redirectFiles.includes(page)) fail(`${f}: ${to} is an old address (redirects.mjs)`);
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
// ---- the lists of the platforms ----
const docs = docsPages();
const pathOfPage = (id) => (id === 'boink/overview' ? '/' : `/docs/${id}`);
const isWritten = (id) => existsSync(id === 'boink/overview' ? 'dist/index.html' : `dist/docs/${id}.html`);
// Whether an element with the attributes `tag` is there for a reader of `platform` (`data-for`, app.css).
const isFor = (tag, platform) => {
  const of = tag.match(/data-for="([^"]*)"/)?.[1] ?? '';
  return of === '' || of.split(' ').includes(platform);
};
// The one link of `side` (Turn.boink) that a reader of `platform` sees: its path, or "".
const beside = (text, side, platform) => {
  const turn = text.match(/<nav [^>]*aria-label="Previous and next page"[^]*?<\/nav>/)?.[0] ?? '';
  const seen = [...turn.matchAll(/<a ([^>]*)><span[^>]*>(Previous|Next)</g)].filter(([, tag, word]) => word === side && isFor(tag, platform));
  if (seen.length > 1) return `${seen.length} links`;
  return seen[0]?.[1].match(/href="([^"]*)"/)[1].slice(base.length) ?? '';
};
const menu = html['index.html'].match(/id="docs-menu"[^]*?<\/ul>/)[0];
for (const [slug, name] of platformNames()) {
  const list = pagesOn(slug);
  for (const [i, p] of list.entries()) if (list.findIndex((q) => q.title === p.title) !== i) fail(`${name} has two pages "${p.title}"`);
  const written = list.filter((p) => isWritten(p.id));
  for (const [i, p] of written.entries()) {
    const text = html[p.id === 'boink/overview' ? 'index.html' : `docs/${p.id}.html`];
    const got = ['Previous', 'Next'].map((side) => beside(text, side, slug));
    const wanted = [written[i - 1], written[i + 1]].map((q) => (q ? pathOfPage(q.id) : ''));
    if (got.join() !== wanted.join()) fail(`${p.id}, for ${name}: previous and next are ${got.join(' and ')}, not ${wanted.join(' and ')}`);
  }
  // A shared page that is not in the list.
  for (const p of docs.filter((p) => p.group === 'boink' && isWritten(p.id) && !list.some((q) => q.id === p.id))) {
    const text = html[`docs/${p.id}.html`];
    if (beside(text, 'Previous', slug) || beside(text, 'Next', slug)) fail(`${p.id} has a page beside it for ${name}, which does not have it`);
    if (!text.includes(`<p data-for="${slug}"`) || !text.includes(`Not available on ${name}.`)) fail(`${p.id} does not say that it is not for ${name}`);
  }
  const row = menu.split('<li').find((li) => li.includes(`data-row="${slug}"`)) ?? '';
  const count = Number(row.match(/tabular-nums[^>]*>(\d+)</)?.[1]);
  const own = docs.filter((p) => p.group === slug).length;
  if (count !== own) fail(`the Docs menu says ${count} pages for ${name}, which has ${own} of its own`);
}
for (const p of docs.filter((p) => p.group === 'boink' && p.id !== 'boink/overview' && isWritten(p.id))) {
  const said = [...html[`docs/${p.id}.html`].matchAll(/Not available on (?:<!--[^]*?-->)*(\w+)/g)].length;
  if (said !== platformNames().size - platformsOf(p.id).length) fail(`${p.id} says ${said} times that it is not available`);
}
// The search names the platforms that have a page.
const labels = new Map(JSON.parse(readFileSync(`dist/${indexFile}`, 'utf8')).map(([path, group]) => [path, group]));
for (const p of docs.filter((p) => isWritten(p.id) && p.id !== 'boink/overview')) {
  const on = [...platformNames()].filter(([slug]) => platformsOf(p.id).includes(slug)).map(([, name]) => name);
  const label = on.length === platformNames().size ? 'All platforms' : on.join(', ');
  if (labels.get(pathOfPage(p.id)) !== label) fail(`the search says ${labels.get(pathOfPage(p.id))} for ${p.id}, not ${label}`);
}
// ---- the old addresses ----
const sitemap = readFileSync('dist/sitemap.xml', 'utf8');
for (const f of redirectFiles) {
  if (!html[f]?.includes('location.replace(')) fail(`${f} is no redirect`);
  if (sitemap.includes(`/${f.slice(0, -'.html'.length)}<`)) fail(`the sitemap has the old address ${f}`);
}
console.log(`check: ${files.length} pages, ${links} links, ${later} links to pages that are not written, ${bad} faults`);
process.exit(bad ? 1 : 0);
