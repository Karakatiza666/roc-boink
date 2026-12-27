// TODO: a stand-in for the icon plugin, which will make a webfont with the same classes.
//
// It makes `icons.css` with the icons that the components use, as in `<button class="sp sp-sun">`.
// An icon is a mask in the text colour, and its size is the font size. To remove the stand-in,
// delete this file, its use in build.mjs and the import in app.css.
import { existsSync, readFileSync, readdirSync } from 'node:fs';

const iconPackage = 'node_modules/@swisspost/design-system-icons';

/** The notice for the built site. */
export const iconLicence = () => `The icons in app.css are from @swisspost/design-system-icons, converted to CSS masks.\n\n${readFileSync(`${iconPackage}/LICENSE`, 'utf8')}`;

/** The styles of each `sp sp-<name>` in the components and in `routes/`. */
export function iconStyles() {
  const components = [...readdirSync('.'), ...readdirSync('routes', { recursive: true }).map((f) => `routes/${f}`)].filter((f) => /\w\.boink$/.test(f));
  const names = new Set(components.flatMap((f) => [...readFileSync(f, 'utf8').matchAll(/\bsp sp-([a-z0-9-]+)/g)].map((m) => m[1])));
  return [
    '.sp::before { content: ""; display: inline-block; width: 1em; height: 1em; vertical-align: -.125em; background: currentColor; mask: var(--sp) center / contain no-repeat; }',
    '@media (forced-colors: active) { .sp::before { forced-color-adjust: none; background: CanvasText; } }',
    ...[...names].sort().map((name) => `.sp-${name} { --sp: url("data:image/svg+xml,${encodeURIComponent(drawing(name))}"); }`),
    '',
  ].join('\n');
}

/** The 24px drawing as a plain SVG. The package's file has a drawing for each size and selects one
    with `<use>` and media queries, which do not work in the masks of every browser. */
function drawing(name) {
  const file = `${iconPackage}/public/post-icons/${name}.svg`;
  if (!existsSync(file)) throw new Error(`sp-${name}: ${file} does not exist`);
  const paths = readFileSync(file, 'utf8').match(/<symbol id="s24" viewBox="0 0 24 24">(.*?)<\/symbol>/)?.[1];
  if (!paths) throw new Error(`sp-${name}: ${file} has no drawing for 24px`);
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">${paths}</svg>`;
}
