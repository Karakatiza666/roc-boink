// The list of the docs, for the scripts: the platforms and the pages of Nav.roc, in its order.
import { readFileSync } from 'node:fs';

/** The name of each platform by its slug. */
export function platformNames() {
  const list = readFileSync('Nav.roc', 'utf8').match(/^\tplatforms = \[\n([^]*?)^\t\]$/m)[1];
  return new Map([...list.matchAll(/slug: "([^"]+)", name: "([^"]+)"/g)].map((m) => [m[1], m[2]]));
}

/** The shared pages that a platform does not have, by its slug: `without` of Nav.roc. */
function exclusions() {
  const list = readFileSync('Nav.roc', 'utf8').match(/^\tplatforms = \[\n([^]*?)^\t\]$/m)[1];
  const found = new Map([...list.matchAll(/slug: "([^"]+)".*without: \[(.*?)\]/g)].map((m) => [m[1], [...m[2].matchAll(/"([^"]+)"/g)].map((id) => id[1])]));
  const shared = docsPages().filter((p) => p.group === 'boink').map((p) => p.id);
  for (const [slug, ids] of found) {
    for (const id of ids) if (!shared.includes(id)) throw new Error(`Nav.roc: ${slug} is without "${id}", which is no shared page`);
  }
  return found;
}

/** The pages in the list of a platform, in order. */
export function pagesOn(slug) {
  const without = exclusions().get(slug);
  return docsPages().filter((p) => p.group === slug || (p.group === 'boink' && !without.includes(p.id)));
}

/** The slugs of the platforms that have a page. */
export function platformsOf(id) {
  return [...platformNames().keys()].filter((slug) => pagesOn(slug).some((p) => p.id === id));
}

/** The pages: `{ id, group, section, title }`. */
export function docsPages() {
  const list = readFileSync('Nav.roc', 'utf8').match(/^\tsections = \[\n([^]*?)^\t\]$/m)[1];
  const pages = [];
  let section;
  for (const [, name, id, title] of list.matchAll(/^\t{3}name: "([^"]+)"|^\t{4}\("([^"]+)", "([^"]+)"\),$/gm)) {
    if (name) section = name;
    else pages.push({ id, group: id.split('/')[0], section, title });
  }
  return pages;
}
