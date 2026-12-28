// The list of the docs, for the scripts: the platforms and the pages of Nav.roc, in its order.
import { readFileSync } from 'node:fs';

/** The name of each platform by its slug. */
export function platformNames() {
  const list = readFileSync('Nav.roc', 'utf8').match(/^\tplatforms = \[\n([^]*?)^\t\]$/m)[1];
  return new Map([...list.matchAll(/slug: "([^"]+)", name: "([^"]+)"/g)].map((m) => [m[1], m[2]]));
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
