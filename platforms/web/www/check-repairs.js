// The check flavor's lines of hydration's repairs (docs/RECIPES.md recipe 3, "Hydration"; JF3
// rule M7). A check page loads it before the runtime: serve.mjs puts it in each page it
// serves, and examples/ssr_l3's boot-check.js imports it. runtime.js calls `boinkRepair` in check
// mode only (`check: true`), so a release page has no line and no code of it.
//   boinkRepair(kind, node, root, place): 0 removed, 1 rebuilt, 2 created, at the node's place now
//   (the child indices from the root, comments and texts counted, a template's content as its
//   children); 3 the end of the repairs;
//   4 the end, with the root rebuilt from the templates (one line in place of the others).
//   `place`: the `{@render}` place (`File.boink:line:col`) of the innermost value around the
//   node, or undefined; a line then ends with ` in {@render} at <place>` (not for kind 4).
// At most 20 lines, then `…and N more`, each a console line `boink: hydration repaired ...`.
(() => {
  // The DOM's own getters: a page cannot shadow them with an element's name or id.
  const get = (cls, name) => Object.getOwnPropertyDescriptor(cls.prototype, name).get;
  const [parentOf, childrenOf, kindOf, nodeName] = ['parentNode', 'childNodes', 'nodeType', 'nodeName'].map((n) => get(Node, n));
  const nameOf = get(Element, 'localName');
  const what = (n) => (kindOf.call(n) === 1 ? nameOf.call(n) : nodeName.call(n));
  const contentOf = get(HTMLTemplateElement, 'content');
  // The template under `from` whose content is fragment `f` (HT1: its children count as the
  // template's in a path).
  const hostOf = (f, from) => {
    for (const c of childrenOf.call(from)) {
      const inner = c instanceof HTMLTemplateElement ? contentOf.call(c) : c;
      if (inner === f) return c;
      const h = kindOf.call(c) === 1 && hostOf(f, inner);
      if (h) return h;
    }
    return null;
  };
  let lines = [];
  globalThis.boinkRepair = (kind, n, root, place) => {
    if (kind === 4) lines = [`rebuilt ${what(root)} at #${root.id}`];
    if (kind < 3) {
      let at = '';
      for (let c = n; c !== root; ) {
        const p = parentOf.call(c);
        at = `>${[...childrenOf.call(p)].indexOf(c)}${at}`;
        c = kindOf.call(p) === 11 ? hostOf(p, root) : p;
      }
      lines.push(`${['removed', 'rebuilt', 'created'][kind]} ${what(n)} at #${root.id}${at}${place ? ` in {@render} at ${place}` : ''}`);
      return;
    }
    for (const line of lines.slice(0, 20)) console.log(`boink: hydration repaired ${line}`);
    if (lines.length > 20) console.log(`boink: hydration repaired …and ${lines.length - 20} more`);
    lines = [];
  };
})();
