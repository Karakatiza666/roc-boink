// The index of the search: build.mjs calls it after `boink build`. It reads the exported pages of
// dist/, so the text and the ids of the headings are those that a reader gets, and writes one file
// that www/search.js loads:
//
//   [[path, group, title, [[id, heading, text], ...]], ...]
//
// `path` is from the base of the site, `group` is "Web", "All platforms" for a shared page,
// "Web, Blitz" for a shared page that only these platforms have, or "Tutorial: Web". The first
// section of a page is what stands before its first heading: its `id` and `heading` are "".
import { readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { platformNames, platformsOf } from './nav.mjs';
import { redirectFiles } from './redirects.mjs';

export const indexFile = 'search-index.json';

/** The files of dist/ with a page of the docs or a lesson. */
export const indexedFiles = () =>
  readdirSync('dist', { recursive: true })
    .filter((f) => f === 'index.html' || (/^(docs|tutorial)\/.*\.html$/.test(f) && !f.endsWith('/index.html') && !redirectFiles.includes(f)))
    .sort();

/** The path of the page in such a file, as a link of the site writes it. */
export const pathOf = (file) => (file === 'index.html' ? '/' : `/${file.slice(0, -'.html'.length)}`);

const entities = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ' };
const decode = (text) => text.replace(/&(#x?[0-9a-fA-F]+|[a-z]+);/g, (all, name) => {
  if (name[0] !== '#') return entities[name] ?? all;
  return String.fromCodePoint(name[1] === 'x' ? parseInt(name.slice(2), 16) : Number(name.slice(1)));
});

// Elements that stand in a line of text: any other tag parts two words.
const inline = new Set(['a', 'b', 'code', 'em', 'i', 'kbd', 'span', 'strong', 'sub', 'sup', 's', 'del', 'small', 'mark']);

// The sections of the one `<article>` of a page: `[id, heading, text]`, parted at its `h2` and `h3`.
function sectionsOf(html, file) {
  // A link with one copy for each platform (PlatformLink.boink) is there once in the text.
  const article = html.match(/<article[^>]*>([^]*)<\/article>/)?.[1].replace(/<a data-for="(?!web")[^"]+"[^]*?<\/a>/g, '');
  if (article === undefined) throw new Error(`searchindex.mjs: ${file} has no <article>`);
  const sections = [['', '', '']];
  let into = 2; // of the last section: 1 in a heading, 2 in its text
  for (const [, comment, close, tag, attributes, text] of article.matchAll(/(<!--[^]*?-->)|<(\/?)([a-zA-Z][\w-]*)((?:"[^"]*"|[^">])*)>|([^<]+)/g)) {
    if (comment) continue;
    if (text) {
      sections.at(-1)[into] += text;
      continue;
    }
    if (tag === 'h2' || tag === 'h3') {
      const id = attributes.match(/ id="([^"]*)"/)?.[1];
      if (!close && id) {
        sections.push([decode(id), '', '']);
        into = 1;
        continue;
      }
      if (close && into === 1) {
        into = 2;
        continue;
      }
    }
    if (!inline.has(tag)) sections.at(-1)[into] += ' ';
  }
  return sections.map((section) => section.map((part, i) => (i ? decode(part).replace(/\s+/g, ' ').trim() : part)));
}

// The names of the groups of the docs and of the tracks of the tutorial, from Nav.roc.
function groupNames() {
  const tutorial = readFileSync('Nav.roc', 'utf8').split(/^\ttutorial : /m)[1];
  return {
    docs: new Map([['boink', 'All platforms'], ...platformNames()]),
    tutorial: new Map([...tutorial.matchAll(/slug: "([^"]+)",\s*name: "([^"]+)"/g)].map((m) => [m[1], m[2]])),
  };
}

// The label of a page of the docs.
function groupOf(file, slug, name) {
  if (slug !== 'boink' || file === 'index.html') return name;
  const names = platformNames();
  const on = platformsOf(file.slice('docs/'.length, -'.html'.length));
  return on.length === names.size ? name : on.map((p) => names.get(p)).join(', ');
}

export function buildIndex() {
  const names = groupNames();
  return indexedFiles().map((file) => {
    const html = readFileSync(`dist/${file}`, 'utf8');
    // The start page is the overview, a shared page.
    const [kind, slug] = file === 'index.html' ? ['docs', 'boink'] : file.split('/');
    const name = names[kind].get(slug);
    if (!name) throw new Error(`searchindex.mjs: Nav.roc has no name for the group of ${file}`);
    const title = decode(html.match(/<title>([^]*?)<\/title>/)[1]).replace(/ - Boink( tutorial)?$/, '');
    return [pathOf(file), kind === 'docs' ? groupOf(file, slug, name) : `Tutorial: ${name}`, title, sectionsOf(html, file)];
  });
}

/** Writes the index into the built site, and into www/ for `boink dev`, which serves that directory. */
export function writeIndex() {
  const text = JSON.stringify(buildIndex());
  writeFileSync(`dist/${indexFile}`, text);
  writeFileSync(`www/${indexFile}`, text);
}
