// js.js: the components of `.js` files (docs/TEMPLATES_DESIGN.md "JavaScript components"). boink puts it into a
// site whose app has one, and the boot calls `start` after the mount: hydration has then read the page.
//
// boink writes `data-js="boink:js/Chart.js"` on the element of each use. `files` has a loader by that text.
//
// | Default export                  | The element     | What this file does                                  |
// |---------------------------------|-----------------|------------------------------------------------------|
// | `'sl-switch'`                   | `<sl-switch>`   | loads the file when the first one is in the page     |
// | `(node, props, send) => ({..})` | `<boink-js>`    | loads the file, calls it, `update` and `destroy`     |
//
// The 4th argument of the function is `fx`: `own(object, free)` gives a handle for Roc (core `Js`), which
// `send` can carry to an effect endpoint. `free(object)` runs after `destroy`. The handle table is on the
// root, where effects.js reads it.

const nameOf = (id) => id.slice(id.indexOf('/') + 1);
const report = (id, ...what) => console.error(`boink: ${nameOf(id)}:`, ...what);

export function start(root, files) {
  const handles = (root[Symbol.for('boink.handles')] ??= Object.assign(new Map(), { next: 1 }));
  const loads = new Map();
  const load = (id) => {
    if (!loads.has(id)) loads.set(id, files[id]());
    return loads.get(id);
  };
  const loaded = new Promise((done) => (document.readyState === 'complete' ? done() : addEventListener('load', done)));

  // A web component: the file defines the element, or a script of the page does.
  const seen = new Set();
  const element = async (el) => {
    const id = el.dataset.js;
    if (seen.has(id) || !files[id] || el.localName === 'boink-js') return;
    seen.add(id);
    try {
      await load(id);
      await loaded;
      // A lazy loader defines its elements some time after the load.
      await new Promise((done) => setTimeout(done, 5e3));
      if (!customElements.get(el.localName)) report(id, `JS TAG: nothing defines the element <${el.localName}>. Is the name in \`export default\` right?`);
    } catch (e) {
      report(id, e);
    }
  };
  const find = (n) => {
    if (n.nodeType !== 1) return;
    if (n.dataset.js) element(n);
    n.querySelectorAll('[data-js]').forEach(element);
  };

  const sheet = new CSSStyleSheet();
  sheet.replaceSync(':host { display: block }');

  // A function component. The element shows the content between its tags until the glue has started,
  // and again after an error. `node` is beside that content, and the slot of the shadow root says which
  // of the two the page shows.
  class Host extends HTMLElement {
    #slot = document.createElement('slot');
    #props;
    #wire = '';
    #queued = false;
    // The running instance: `node`, `shown` (the props that the glue has) and `glue`.
    #run = null;
    #failed = false;

    constructor() {
      super();
      const shadow = this.attachShadow({ mode: 'open' });
      shadow.adoptedStyleSheets = [sheet];
      shadow.append(this.#slot);
    }

    // The data of the event `js` (runtime.js reads `value`): a line `name JSON` for each bind.
    get value() {
      return this.#wire;
    }

    set props(props) {
      this.#props = props;
      this.#settle();
    }

    connectedCallback() {
      this.#settle();
    }

    disconnectedCallback() {
      this.#settle();
    }

    // Once after the code that runs now: a keyed move takes the element out and puts it back, and
    // `update` comes after `send` has returned.
    #settle() {
      if (this.#queued) return;
      this.#queued = true;
      queueMicrotask(() => {
        this.#queued = false;
        const run = this.#run;
        if (!this.isConnected) this.#end();
        else if (!run && this.#props && !this.#failed) this.#start();
        else if (run?.glue && run.shown !== this.#props) {
          run.shown = this.#props;
          this.#try(() => run.glue.update?.(run.shown));
        }
      });
    }

    async #start() {
      const run = (this.#run = { node: document.createElement('div'), handles: [] });
      let make;
      try {
        make = (await load(this.dataset.js)).default;
      } catch (e) {
        if (this.#run === run) this.#fail(e);
        return;
      }
      // The element left the page while the file loaded.
      if (this.#run !== run) return;
      this.#try(() => {
        if (typeof make !== 'function')
          throw new TypeError(`JS DEFAULT: the default export is ${typeof make === 'string' ? `the text '${make}': for a web component write the text itself, on a line of its own: export default '${make}';` : 'no function'}`);
        run.node.slot = this.#slot.name = 'js';
        this.append(run.node);
        run.shown = this.#props;
        const fx = { own: (object, free) => this.#own(run, object, free) };
        const glue = make(run.node, run.shown, (values) => this.#send(run, values), fx) ?? {};
        if (typeof glue.then === 'function') throw new TypeError('the function gives a promise: give { update, destroy }, and wait inside');
        run.glue = glue;
      });
    }

    // A handle of this component: the JSON form of core `Js.Handle`. One made after `destroy` is freed at
    // once, so its handle is `Gone`.
    #own(run, object, free) {
      const id = handles.next++;
      handles.set(id, { object, free });
      run.handles.push(id);
      if (this.#run !== run) this.#free(run);
      return { boink_handle: id };
    }

    #free(run) {
      for (const id of run.handles.splice(0)) {
        const h = handles.get(id);
        // `Js.free!` can have freed it.
        if (!handles.delete(id)) continue;
        try {
          h.free?.(h.object);
        } catch (e) {
          report(this.dataset.js, e);
        }
      }
    }

    // The binds take their values in one event, `js`. Then each name is an event `js-name` with its value
    // alone, for a handler `on<name>`; a name with a bind has no handler.
    #send(run, values) {
      if (this.#run !== run) return;
      this.#wire = Object.entries(values)
        .map(([name, v]) => `${name} ${JSON.stringify(v)}`)
        .join('\n');
      this.dispatchEvent(new Event('js'));
      for (const [name, v] of Object.entries(values)) {
        // A handler can remove the element.
        if (this.#run !== run || !this.isConnected) break;
        this.#wire = JSON.stringify(v);
        this.dispatchEvent(new Event(`js-${name.replaceAll('_', '-')}`));
      }
    }

    #try(f) {
      try {
        f();
      } catch (e) {
        this.#fail(e);
      }
    }

    #fail(e) {
      report(this.dataset.js, e);
      this.#failed = true;
      this.#end();
    }

    #end() {
      const run = this.#run;
      this.#run = null;
      this.#slot.name = '';
      if (!run) return;
      try {
        run.glue?.destroy?.();
      } catch (e) {
        report(this.dataset.js, e);
      }
      this.#free(run);
      run.node.remove();
    }
  }
  customElements.define('boink-js', Host);

  new MutationObserver((changes) => changes.forEach((c) => c.addedNodes.forEach(find))).observe(root, { childList: true, subtree: true });
  find(root);
}
