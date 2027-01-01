// Boink runtime: run the block host (platforms/web/host/host.zig) and apply
// its ops to the DOM. Nodes are addressed by integer handles into `nodes`.
// Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy), changed.
//
// Ops (u32 words, see platforms/web/host/ops.zig):
//   TEMPLATE(1) id html_ptr html_len n_refs (path_len path...)*
//   CLONE(2) tmpl base before | TEXT(3) h value | ATTR(4) h name value
//   PROP(5) h name value | BOOL(6) h name flag | ON(7) h event block block handler
//   (handler: the index, then bit 27 `|lock`, 28 a samples reader, 29 `|capture`, 30
//   `|prevent` and 31 `|stop`; JF4, EV2)
//   MOVE(8) first last before | REMOVE(9) first last
//   SUB(10) block block index kind arg | UNSUB(11) block block index
//   INTRO(12) first last | LEAVE(13) block block first last | REVIVE(14) first last | FLIP(15) anchor
//   LAZY(16) n block block slot anchor len start end pin shift range initial overscan stripe (first node)*(n-13)
// A block handle is two words, low then high (the high word is below 2^21): JS keeps it as one
// exact Number, `lo + hi * 2^32`, and gives it to the host as two words again (`two`).
// A name is an sref (interned, as in the Joy runtime). A value is inline:
// its byte length, then the bytes in little-endian words.
//
// Events: one listener for each event type on the root, in the capture
// phase, so events that do not bubble (blur) also arrive. A handler runs on
// the nearest element first, then on its ancestors. An event that does not
// bubble runs only the handlers of its target. A `|stop` handler is the last on
// the path, and a `|prevent` one calls preventDefault (JF4; the flags of all the
// handlers the event runs are ORed). A `|outside` handler is not on that path:
// it has a capture listener on `document` (`runOutside`). Events that the ops fire while
// they are applied (blur of a moved element) are dropped. The event data is the
// key name (key events), "true"/"false" (checkbox, radio), or the value.
//
// Check mode (`check: true`): after each update, compare the live DOM with
// the static render of the model (`Html.render`). This is the render law
// (docs/BOINK_SIGNALS.md, 6.1). Results are in `app.law`.
// The check host also checks the conventions the types do not enforce (6.7):
// a broken promise (read set, item label, an `on_select` that wrote a list,
// duplicate `each` key) is one line in `app.promises`. The release host has no such check.
//
// Templates are built from their HTML with DOM calls (`build`), not with the
// HTML parser, so the DOM is the view also where the parser changes markup
// (a `div` in a `p`, text holes in a `textarea`). The render law parses the
// static render the same way. In check mode, a static render that the HTML
// parser changes is one line in `app.promises` (docs 11.9). A template gets
// the namespace of the element it is cloned in (`childNs`): a part in an
// `svg` element is SVG, a part in a `foreignObject` is HTML. There is one
// fragment for each namespace (`fragOf`).
//
// Hydration (`hydrate: true`): the root already holds the page render of
// the model (`Html.render`, made on the server). The first update adopts
// those nodes by template path instead of cloning: `adoptBlock` walks each
// template next to the server DOM, splits merged text by the known lengths,
// reads the bounds of each region from its markers (M9) and adds the anchor
// comments of the other slots. Only what differs is repaired (RD1b), the
// adopted elements get the view's attributes (HY1), and the form controls the
// user changed before the boot keep their state and are delivered (JF3;
// `hydrateFrom`). When nothing matches, the root is cleared and mounted as
// usual. `app.hydration` tells which one ran, and why not (docs 11.7).
//
// Static export (docs/design/static-export-design.md 7.5): an element with `data-boink-static` has
// its content in the page's HTML file only; the view has it empty. Hydration keeps that content, and
// the add-on pages.js fills the elements that the app makes later. The mount options of an exported site:
// `pages`, a RegExp with no flags that matches the path of each URL that has a file (with the base,
// percent-encoded as in `location.pathname`, without a trailing slash), or a string, the
// path of the one file of an app with no routes, which is only for `refill`; and `title`, the title of
// the site's shell, for a page that has none.
//
// Direct-style tasks (experimental, docs 5.3): effect TASK runs a task through
// `WebAssembly.promising(run_task)`. A wait in the task calls the import
// `js_wait`, a `WebAssembly.Suspending` function (JSPI), so the task stops in
// place. Then `finish_task` applies its write. Many tasks can wait at the same
// time: the host keeps the shadow stack of each waiting task (host.zig, "Tasks").
// Without JSPI an app that imports `js_wait` does not start (RD1a).
//
// `Io` tasks (`Html.on_click_run`, `ctx.latest!`, task nodes; docs/gpu/DESIGN.md
// 4.1, 5.1-5.3, phase 18) run the same way. Their `Io.call!` kind k is wait kind
// 100 + k (`ioCall`): a kind that does not wait (now, print, keys, the task error,
// `WebSocket.send!`, opening a scope) comes through the plain import `js_io` and
// does not suspend the task (R1), also outside a task; HTTP, sleep, yield (with an
// 8 ms turn budget, R13), `when!`, digest, joins, scope ends and WebSocket connects
// and receives come through `js_wait` and wait (`ioWait`). Their reads and writes of
// the model are host calls (`Host.access!`), which do not suspend. Writes apply at
// once; the ops are applied after the task's next wait or its end (`flush`).
// Cancellation: the host cancels a task whose owner block goes (a hidden `show`, a
// removed item, a new `task_of` key; a spawned child has its parent's owner, so the
// whole tree goes); JS cancels by key (`latest!`, `cancel!`; the key tables are
// here, one per anchor block) and down the tree (R6), and aborts the wait of a
// canceled task (the fetch, the timer, the receive): it gives status 2,
// `Err(Canceled)` in Roc. `pf.Task` (structured concurrency): each task has scopes
// (its body, then each `Task.scope!`) that hold its spawned children, its WebSocket
// connections and its defers; a scope ends by canceling the children that still
// run, waiting for them, closing the connections and applying the defers last
// first (R8). A trap in a task cancels its tree from the root (R14). Errors carry
// the task path (R12). R15: at most 10,000 live tasks; a canceled task that waits
// 100 more times is abandoned. A task node (a "task" subscription) starts after the
// update that mounted it.
//
// Animation (docs/ANIMATION_DESIGN.md 4.2, 4.3, 5.1, 5.2; the `css` kind of `Html.transition`,
// `intro`, `outro`): INTRO and LEAVE name the range of a block that the engine mounted or
// removed in a refresh. The elements that play are its marked ones (`data-boink-t`,
// `data-boink-in`, `data-boink-out`) of its own template (the clone that made the
// range's last node: `stamp`), and those whose spec says `global`. Enter: Headless UI v2's
// `data-closed data-enter data-transition`, a style flush after the ops, then no
// `data-closed`; when their animations end, no `data-enter data-transition`. Leave:
// `data-leave data-transition` (no `data-enter`), a flush, `data-closed`; the range is
// inert (its events are dropped) and, when no animation runs under it, the host frees it
// (`boink_left`). The render law skips leaving nodes and the four phase attributes. A node has one mark per
// leave (an item that leaves in a part that leaves), and the elements of a leave in the range
// do not play again. REVIVE (4.4): a leaving range came back; its leave wait ends without
// `boink_left`, its marks go (a node stays inert while another leave marks it),
// and its leaving elements go to the enter phase (no `data-leave data-closed`,
// `data-enter`), so their transitions reverse from the current value.
// Frames (docs/ANIMATION_ENGINES.md 3.1; `html.Anim` built-ins and user specs): a spec with a
// `frames=` value (a `@keyframes` body, percent-encoded as each value, 8.5.7) has no phase
// attributes; the element plays the frames as a web animation (`fill: both`): an intro in order,
// an outro mirrored. The host knows no kind name: a spec with no `frames=` plays as `css`. A spec
// is parsed once (`specs`, at its TEMPLATE op). An element whose motion of the other side runs
// (a REVIVE, a LEAVE during an intro) starts the new one at the current progress. Under reduced
// motion frames do not play unless the spec says `always`. The host binds `var(--boink-m-PROP)`
// to the element's computed PROP before the play, and on `data-boink-animate`
// `var(--boink-dx|dy)` (px) and `var(--boink-sx|sy)` (old size / new size).
// FLIP (A8, 4.5, 8.6): before an each with `animate` inserts, removes or moves items, the engine
// sends FLIP with the each's anchor. Before the first op of the batch, a pre-pass finds the
// FLIP ops and keeps the rects of the marked elements (`data-boink-animate`) before each
// anchor (one per element), so an op earlier in the batch (an item of another list that
// goes above) does not change them. After the ops, a leaving
// one leaves the flow at its place (`position: absolute`, Svelte's `fix_position`; a REVIVE
// puts it back), then each other one that moved or changed its size plays its spec's frames with
// the delta bound (`composite: add`, so it adds to the element's own transform and motions). Under
// reduced motion there is no move unless the spec says `always`.
//
// Subscriptions (SUB, UNSUB) start and stop with their block. A source fires
// with `fire(block, index, data)`. Effects come from the host's effect queue
// (platforms/web/host/host.zig, "Effects"); a result goes back through the
// `reply_*` export of its payload type.
//
// Restarts after a trap outside a task: `restartable` (KT6). A trap in a task ends that task only (R14).
const TEMPLATE = 1;
const CLONE = 2;
const TEXT = 3;
const ATTR = 4;
const PROP = 5;
const BOOL = 6;
const ON = 7;
const MOVE = 8;
const REMOVE = 9;
const SUB = 10;
const UNSUB = 11;
const INTRO = 12;
const LEAVE = 13;
const REVIVE = 14;
const FLIP = 15;
const LAZY = 16;
const MEDIA = 17;
const NONE = 0xffffffff;

const HTML_NS = 'http://www.w3.org/1999/xhtml';
const SVG_NS = 'http://www.w3.org/2000/svg';
const MATH_NS = 'http://www.w3.org/1998/Math/MathML';
const XLINK_NS = 'http://www.w3.org/1999/xlink';
// Raw text elements (the HTML parser reads their text with no character references) and void
// elements: by `localName`, in HTML only.
const RAW_TEXT = new Set(['style', 'script']);
const VOID = new Set(['area', 'br', 'col', 'embed', 'hr', 'img', 'input', 'link', 'meta', 'source', 'track', 'wbr']);
const ENTITY = { amp: '&', lt: '<', gt: '>', quot: '"' };
const unescape = (t) => (t.includes('&') ? t.replace(/&(amp|lt|gt|quot);/g, (_, e) => ENTITY[e]) : t);
// A name ends where the printer ends it: other whitespace (U+00A0) can be in a name.
const TAG = /<([^ >]+)/y;
const ATTRIBUTE = / ([^ =>]+)(?:="([^"]*)"?)?/y;
// The text of an event handler, or a `javascript:` URL in an attribute that runs it, also one that
// an SVG animation writes in a link, is never written: the rule of `View.refuses`.
const ANIMATION = /(^|:)(animate|set)$/i;
// The URL attributes that can hold a `javascript:` URL (JF2), and those of an SVG animation.
const URL_ATTR = /^((xlink:)?href|src|(form)?action|data)$/i;
const ANIM_ATTR = /^(to|from|by|values)$/i;
const joined = (v) => v.replace(/[\t\n\r]/g, '');
const refuses = (name, v, tag) =>
  /^on[a-z]/i.test(name) || URL_ATTR.test(name) && /^[\0- ]*javascript:/i.test(joined(v))
  || ANIM_ATTR.test(name) && ANIMATION.test(tag) && /(^|;)[\0- ]*javascript:/i.test(joined(v));
// Hydration (HY1, A2): the attributes of an adopted element that the view does not give and that
// change its behavior, validation or identity go, as handler texts (`on*`), the URL attributes
// above and `aria-*` do. `type` is not here: it is a key of the match (M1).
const SWEPT = new Set('disabled readonly checked selected value hidden inert open id name for form tabindex autofocus contenteditable role target required pattern min max step maxlength multiple accept'.split(' '));
const swept = (name, tag) => /^on/i.test(name) || URL_ATTR.test(name) || ANIM_ATTR.test(name) && ANIMATION.test(tag) || SWEPT.has(name) || name.startsWith('aria-');
// Elements whose content the HTML parser reads as text (RCDATA, RAWTEXT; HTML 13.1.2): the page
// render writes no region markers in them (`View.text_only`).
const TEXT_ONLY = new Set('textarea title style script xmp iframe noembed noframes noscript plaintext'.split(' '));
// The region a slot of each kind marks in the page render (`View.region`, M9), by the engine's
// slot kind (hostlib/engine/compile.zig: SLOT_EACH 0, SLOT_SHOW 1, SLOT_SWITCH 2, SLOT_EACH_SEL 4,
// SLOT_EACH_DEPS 5, SLOT_LAZY 7, AWAIT 17). A derive and a gate have none: they are adopted by place.
const MARKED = { 0: 'each', 1: 'show', 2: 'switch', 4: 'each', 5: 'each', 7: 'each', 17: 'await' };
// The properties that `prop_of` and `bool_of` write: the state of a control, which its attribute
// does not show once it changed. Every other name is an attribute only (no `innerHTML`).
const PROPS = new Set(['value', 'checked', 'selected', 'selectedIndex', 'indeterminate', 'muted', 'scrollTop', 'scrollLeft']);
// The attributes the runtime writes, which the render law ignores: the phases of an animation, and
// the pointer add-on's mark (`|capture`, `oncontextmenu|prevent`; EV2).
const STATIC = 'data-boink-static';
const PHASE = new Set(['data-closed', 'data-enter', 'data-leave', 'data-transition', 'data-boink-pointer', 'data-boink-lazy']);

// What the runtime keeps on a node is behind symbols, and it reads and writes a node that can be a
// form by the functions of the prototypes: a form field with the name of a property (`parentNode`,
// `setAttribute`) takes its place on the form, in front of the form's own.
const [HANDLERS, LEAVING, CLONE_OF, MOTION, PHASE_OF, FIXED, FLIPPED] = Array.from({ length: 7 }, Symbol);
// The model's value of each value and boolean hole of a form field, by name (JF1).
const MODEL = Symbol();
// The values of a custom element by name (`take`), and the mark of the nodes that the view made
// under one (check mode: the law skips the others).
const [GIVEN, OURS] = [Symbol(), Symbol()];
const own = (type, names) =>
  names.split(' ').map((k) => {
    const d = Object.getOwnPropertyDescriptor(type.prototype, k);
    return Function.prototype.call.bind(d.get ?? d.value);
  });
const [parentOf, childrenOf, firstOf, nextOf, prevOf, kindOf, isIn, insertIn, appendTo, removeFrom, hasIn, cloneOf, positionOf] = own(Node, 'parentNode childNodes firstChild nextSibling previousSibling nodeType isConnected insertBefore appendChild removeChild contains cloneNode compareDocumentPosition');
const [nameOf, nsOf, attrsOf, getAttr, setAttr, dropAttr, flipAttr, hasAttr, findAll, rectOf, play, playsOf, scrolled, heightOf, closestOf, clientTopOf, scrollToOf] = own(Element, 'localName namespaceURI attributes getAttribute setAttribute removeAttribute toggleAttribute hasAttribute querySelectorAll getBoundingClientRect animate getAnimations scrollTop clientHeight closest clientTop scrollTo');
const [styleOf, focusHtml] = own(HTMLElement, 'style focus');
const [fieldsOf] = own(HTMLFormElement, 'elements');
const [listenOn, unlisten] = own(EventTarget, 'addEventListener removeEventListener');
// Not `remove`: a comment and a text have one of their own.
const removeNode = (n) => parentOf(n) && removeFrom(parentOf(n), n);
const focusOn = (el) => (el instanceof HTMLElement ? focusHtml(el) : el.focus());
// Custom elements (docs/BOINK_SCHEMA.md 11.2): any name with a hyphen.
const isCustom = (n) => kindOf(n) === 1 && nameOf(n).includes('-');
const json = (v) => {
  try {
    return JSON.stringify(v);
  } catch {}
};
const plain = (name) => name.replaceAll('-', '').toLowerCase();
// The property of `n` that `name` is, without `-` and case: one that its class adds to HTMLElement
// (no `innerHTML`), with a setter or a field, and no function.
function propertyOf(n, name) {
  for (let o = n; o && o !== HTMLElement.prototype; o = Object.getPrototypeOf(o))
    for (const k of Object.getOwnPropertyNames(o)) {
      if (plain(k) !== plain(name) || k in HTMLElement.prototype) continue;
      const d = Object.getOwnPropertyDescriptor(o, k);
      return (d.set || d.writable) && typeof n[k] !== 'function' ? k : undefined;
    }
}
// The events after which a bind of `name` reads its property, also with the prefix of the tag
// (`sl-input`). `after-hide`: `wa-hide` comes before `open` changes.
const bindEvents = (n, name) => ['input', 'change', 'show', 'after-show', 'hide', 'after-hide', 'open', 'close', 'toggle'].flatMap((e) => [e, `${nameOf(n).split('-')[0]}-${e}`]).concat(name + '-changed');
// The children of a `template` are in its `.content` (as the HTML parser has them): the node
// whose child nodes the reader, a ref path and the law read.
// The `flags` bit of a `|outside` handler (bit 26 of the handler word).
const OUTSIDE = 32;
// The events of `<boink:window>` that `document` gets.
const DOCUMENT_EVENTS = /^(visibilitychange|selectionchange|readystatechange|pointerlockchange|fullscreenchange)$/;
const contentOf = (n) => (n instanceof HTMLTemplateElement ? n.content : n);

// Elements whose children are HTML again, as the HTML parser has it:
// HTML integration points of SVG, text integration points of MathML.
const HTML_IN = { [SVG_NS]: new Set(['foreignObject', 'desc', 'title']), [MATH_NS]: new Set(['mi', 'mo', 'mn', 'ms', 'mtext']) };

// The namespace of a child element of `parent` (an element or a fragment). By name: a form's
// field can take its place, but a form is HTML either way.
function childNs(parent) {
  const ns = parent.namespaceURI;
  return (ns === SVG_NS || ns === MATH_NS) && !HTML_IN[ns].has(parent.localName) ? ns : HTML_NS;
}

// A fragment from the HTML of a template or of the static render, built with
// DOM calls: no parser rules, so nesting stays as the view has it. Only the
// forms the host and `Html.render` write: tags, quoted attributes, the four
// escapes, empty comments (anchors), and raw text in `style` and `script`. `ns`: the namespace of the top
// elements, from the element the fragment goes in (an `svg` part of a parent
// template is SVG). `inert`: an inert document (`checkLaw`) makes the nodes, and the law reads the
// render as it is: also what `refuses` names, no `img` loads and no handler runs there.
// Other markup (TR1): the end of the input ends a value, a comment or a tag that it is in; an
// end tag with no open element is nothing; a `<` with no tag name is an error.
function build(html, ns = HTML_NS, inert) {
  const doc = inert ?? document;
  const frag = doc.createDocumentFragment();
  const stack = [frag];
  // Where `s` starts at `from` or after, else the end.
  const at = (s, from) => {
    const j = html.indexOf(s, from);
    return j < 0 ? html.length : j;
  };
  let i = 0;
  while (i < html.length) {
    const top = stack[stack.length - 1];
    const into = contentOf(top);
    if (top !== frag && nsOf(top) === HTML_NS && RAW_TEXT.has(nameOf(top))) {
      // Raw text (`style`, `script`): as it is up to the end tag in any case, no escapes (the host
      // and `View.render` write it so, as the HTML parser reads it).
      const j = html.slice(i).search(RegExp(`</${nameOf(top)}`, 'i'));
      const end = j < 0 ? html.length : i + j;
      if (end > i) appendTo(into, doc.createTextNode(html.slice(i, end)));
      stack.pop();
      i = j < 0 ? end : at('>', end) + 1;
    } else if (html[i] !== '<') {
      const j = html.indexOf('<', i);
      const end = j < 0 ? html.length : j;
      const t = unescape(html.slice(i, end));
      // The HTML parser reads a CR (and CR LF) as a line feed (13.2.3.5); a textarea's value shows it.
      appendTo(into, doc.createTextNode(top !== frag && nameOf(top) === 'textarea' ? t.replace(/\r\n?/g, '\n') : t));
      i = end;
    } else if (html.startsWith('<!--', i)) {
      const end = at('-->', i + 4);
      appendTo(into, doc.createComment(html.slice(i + 4, end)));
      i = end + 3;
    } else if (html[i + 1] === '/') {
      if (top !== frag) stack.pop();
      i = at('>', i) + 1;
    } else {
      TAG.lastIndex = i;
      const tag = TAG.exec(html)?.[1];
      if (tag === undefined) throw new Error(`boink: template markup: no tag name at byte ${i}`);
      i = TAG.lastIndex;
      const tns = tag === 'svg' ? SVG_NS : tag === 'math' ? MATH_NS : top === frag ? ns : childNs(top);
      const el = tns === HTML_NS ? doc.createElement(tag) : doc.createElementNS(tns, tag);
      for (;;) {
        ATTRIBUTE.lastIndex = i;
        const a = ATTRIBUTE.exec(html);
        if (a === null) break;
        i = ATTRIBUTE.lastIndex;
        const v = unescape(a[2] ?? '');
        if (!inert && refuses(a[1], v, tag)) continue;
        if (a[1].startsWith('xlink:')) el.setAttributeNS(XLINK_NS, a[1], v);
        else el.setAttribute(a[1], v);
      }
      i = at('>', i) + 1;
      // The HTML parser drops a line break right after a textarea's start tag (13.2.6.4.7).
      if (tns === HTML_NS && tag.toLowerCase() === 'textarea') i += html.startsWith('\r\n', i) ? 2 : /[\r\n]/.test(html[i]) ? 1 : 0;
      appendTo(into, el);
      if (!(tns === HTML_NS && VOID.has(nameOf(el)))) stack.push(el);
    }
  }
  return frag;
}

// JSPI: a wasm call can wait for a promise (direct-style tasks, docs 5.3).
// The function on a root that starts its idle frame loop again (game.js).
const WAKE = Symbol.for('boink.wake');
const JSPI = typeof WebAssembly.Suspending === 'function' && typeof WebAssembly.promising === 'function';
// Imports of an app: the wait of a direct-style task (`js_wait`; without JSPI a wait does
// not wait, status 0), and the `Io` calls that do not wait (`js_io`, a plain import).
// A Suspending import still suspends when it gives a value (Chromium 156).
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
function imports(module, wait, io) {
  const env = {};
  for (const i of WebAssembly.Module.imports(module)) {
    if (i.module !== 'env' || i.kind !== 'function') continue;
    if (i.name === 'js_wait') {
      // Without JSPI an app with this import does not start (`restartable`, RD1a): no call reaches the `() => 0`.
      env[i.name] = JSPI ? new WebAssembly.Suspending(wait) : () => 0;
    } else if (i.name === 'js_io') env[i.name] = io;
    else env[i.name] = () => {
      throw new Error(`boink: no import ${i.name}`);
    };
  }
  return { env };
}

// A promise that never settles: the wait of a task of an instance that ended, so its stack
// never resumes in the broken instance (a "dead" value would run Roc code in it). A new one
// each time, held by nothing but that stack: the stack, the instance and its memory are
// garbage once the runtime drops the instance. At worst (a late collection) the dead
// instances of a page load are `restarts` + 1, 4 by default.
const never = () => new Promise(() => {});

export async function mount(options) {
  const { wasm } = options;
  const bytes = typeof wasm === 'string' ? await (await fetch(wasm)).arrayBuffer() : wasm;
  return restartable(await WebAssembly.compile(bytes), options);
}

// The app of a page (KT6): one instance (`boot`) at a time. A trap outside a task (a throw out
// of a call into the instance through `guarded`: an update, a handler, the view, a subscription,
// a timer, a reply, the mount) ends it, as its host state and DOM can be half updated: what it
// owned goes (`life.drop`; a later call into it does nothing, `guarded`; its tasks never resume,
// `never`), and a fresh instance mounts from `init!` in the cleared root, up to `restarts`
// (default 3) times a page load; a trap in the mount of a restart counts too. The trap after
// the last one ends the app: `onFatal(error)` once, the page stays as it is, no instance is
// kept. `app` stays the same object: the fields of the live instance, `restarts`, `fatal` (the
// error that ended the app, else null), and the page's records, kept over restarts (the render
// law, the broken promises, the task failures).
function restartable(module, options) {
  const { restarts: limit = 3, onFatal = (e) => console.error('boink: the app stopped: a trap after the last restart', e) } = options;
  const RECORDS = { law: { checks: 0, fails: 0, first: null }, promises: [], taskErrors: [], taskFailures: [] };
  const app = { restarts: 0, fatal: null, ...RECORDS };
  // RD1a: an app with tasks (it imports `js_wait`) needs JSPI. Without it the app does
  // not start (the root stays as the page has it), `onFatal` (if the page gave one) gets the
  // error once, and `mount` rejects with it; not a trap, so no restart and no `app`.
  if (!JSPI && WebAssembly.Module.imports(module).some((i) => i.name === 'js_wait')) {
    const e = new Error('boink: this app uses tasks, which need JSPI (WebAssembly.Suspending); this browser does not have it');
    options.onFatal?.(e);
    return Promise.reject(e);
  }
  // The page's JS handlers of ports, given again to each instance.
  const ports = new Map();
  const calls = new Map();
  let live = null;
  // `export default` of ports.js (mount option `ports`): it runs once, for the first instance that is up.
  let start = options.ports?.default;
  let up, fail;
  const ready = new Promise((ok, no) => ((up = ok), (fail = no)));
  const run = async (opts) => {
    const life = { n: app.restarts, limit, dead: false, up: false, drop: null, trap, records: RECORDS, ports, calls };
    function trap(e) {
      if (life.dead) return;
      life.dead = true;
      life.drop?.();
      // The fields of an instance that was up go; the page's records stay. A trap in a mount
      // (`up` false) counts as any other.
      if (life.up) for (const k of Object.keys(live)) if (!(k in RECORDS)) delete app[k];
      live = null;
      if (app.restarts >= limit) {
        app.fatal = e;
        onFatal(e);
        up(app);
        return;
      }
      app.restarts++;
      run({ ...options, hydrate: false });
    }
    let inst;
    try {
      inst = await boot(module, opts, life);
    } catch (e) {
      // A throw out of the first mount that is not a trap rejects `mount`, as before KT6.
      if (life.n === 0 && !(e instanceof WebAssembly.RuntimeError)) return fail(e);
      return trap(e);
    }
    if (life.dead) return;
    life.up = true;
    live = inst;
    Object.assign(app, inst, {
      onPort: (name, f) => (ports.set(name, f), live?.onPort(name, f)),
      onPortCall: (name, f) => (calls.set(name, f), live?.onPortCall(name, f)),
    });
    up(app);
    const first = start;
    start = null;
    first?.(app);
  };
  run(options);
  return ready;
}

// One instance of the app's module. `life`: its restart number `n` and the `limit`, `dead`
// once it trapped, `trap` (called on a trap), `drop` (set here: what it owns goes), the
// page's `records` and port handlers (`ports`, `calls`).
async function boot(module, { wasm, root, addons, pages, title, flags = '', check = false, hydrate = false, storagePrefix = (typeof wasm === 'string' ? new URL(wasm, location).pathname : '') + ':', ports: handlers = {}, warn = false, fx }, life) {
  // The wait imports need the instance, so they call `wait` and `ioCall` (below) late.
  const instance = await WebAssembly.instantiate(module, imports(module, (...a) => wait(...a), (...a) => ioCall(...a)));
  const x = instance.exports;
  // A U+FEFF at the start of a string is a character of it.
  const decoder = new TextDecoder('utf-8', { ignoreBOM: true });
  const encoder = new TextEncoder();
  const u8 = () => new Uint8Array(x.memory.buffer);
  const str = (ptr, len) => decoder.decode(u8().subarray(ptr, ptr + len));

  const nodes = [root];
  const templates = [];
  const strings = [];
  const listening = new Set();
  // The listeners of this instance on the root go with it (KT6).
  const owned = new AbortController();
  // The page's records (`restartable`): the render law, and the broken promises the check host
  // found, one string each.
  const { law, promises } = life.records;
  // Running subscriptions: "block:index" -> stop function.
  const subs = new Map();
  // The titles of the mounted `<boink:title>` nodes (the page's own title first): the last shows. A
  // stopped title keeps its place until the update ends, and the title that starts next takes it, so
  // a title whose text changed does not move (`gone`).
  const own = title ?? document.title;
  let titles = [[own]];
  let gone;
  const showTitle = () => {
    document.title = (titles = titles.filter((t) => t.length)).at(-1)[0];
    gone = 0;
  };
  // Port listeners: name -> Set of "block:index". JS handlers of outgoing ports: name -> function.
  const ports = new Map();
  const outPorts = new Map();
  // `warn` (dev and check builds): says once that a call or a port found nothing.
  const told = new Set();
  const tell = (text) => {
    if (!warn || told.has(text)) return;
    told.add(text);
    console.warn(`boink: ${text}`);
  };
  // `Ctx.focus!` and `focus_last!` ("first SELECTOR" or "last SELECTOR"): after the
  // update that asked, in a task of its own, so the rest of the key press that asked
  // (keypress, which a browser sends to the element focused by then) does not reach it:
  // Enter on a menu item that gives the focus back to its menu button must not click it.
  outPorts.set('boink.focus', (v) => {
    const i = v.indexOf(' ');
    let all = [];
    try {
      all = root.querySelectorAll(v.slice(i + 1));
    } catch {}
    const last = v.startsWith('last');
    const el = last ? all[all.length - 1] : all[0];
    if (el) setTimeout(focusOn, 0, el);
    else tell(`focus${last ? '_last' : ''}!: no element matches "${v.slice(i + 1)}"`);
  });
  // Add-ons (RT4, EV2): the first use of a port that has one (a subscription, a command) loads it
  // with the page's importer, `await addons[name]()`, and calls `name(sendPort, root)`, which gives
  // the port's handler (`addon(name)`, the import). Each command goes through the load, so they run in order. A
  // `<boink:leave>` (RT11) loads the router add-on too: its guards are counted there.
  const addon = (name) => addons?.[name]?.() ?? Promise.reject(new Error(`boink: the page gave no add-on "${name}" (mount option addons)`));
  // `site`: what pages.js needs to show the exported pages in place (mount option `pages`). It comes
  // together with router.js, so it adds no wait before the first click.
  const site = pages && { root, pages, inLeave, title: (t = own) => ((titles[0][0] = t), showTitle()) };
  const nav = (v) => (nav.f ??= Promise.all([addon('router'), site && typeof pages !== 'string' && addon('pages')]).then(([m, p]) => m.router(sendPort, root, p?.pages(site)))).then((f) => f(v));
  outPorts.set('boink.nav', nav);
  // The handlers of ports.js, before `init!` runs; then what the page registered on an instance before this one.
  const given = Object.entries(handlers).filter(([name, f]) => name !== 'default' && typeof f === 'function');
  for (const [name, f] of [...given, ...life.ports]) outPorts.set(name, f);
  // Files picked in file inputs, by id (`files.next` the next one; effects.js adds files too). The bytes stay in JS.
  const files = new Map();
  files.next = 1;
  // The add-on of an `Io` kind. The names are in the order of their kinds. The numbers are the first
  // kind of each name after `locks`. locks.js has `Io.exclusive!` (ST10: 78 and 79), stream.js core Http's
  // transfers (F10: 105 to 109), gpu.js core GpuDevice and Gpu, jobs.js core Worker, assets.js core
  // Asset, text.js core TextRaster, audio.js core Audio, devices.js core Facts and
  // `Controls.labels!`, saves.js core Saves, media.js core Media (and the calls 'set' and 'src' of the media holes and `src`),
  // region.js core Region, effects.js core Js (with the mount option `fx`). The kinds 180 to 199 and
  // 201 to 229 never come here: `ioWait` answers 3.
  const addonOf = (k) => 'locks stream gpu jobs assets text jobs audio devices saves media region effects'.split(' ')[[105, 120, 140, 143, 149, 150, 153, 157, 159, 160, 200, 230].filter((n) => k >= n).length];
  // `m[name](files, storagePrefix, root, module, signal, addon, streams, fx, warn, handle)` gives the handler of an
  // add-on, `(k, num, text, body, task, ac)` to [status, text, body, num] or a promise of it. A
  // hold goes to the task's current scope, which ends it with the task; `ac.signal` is the task's
  // cancel. `streams(name, ...a)` loads add-on `name` and calls its handler with `a`, also for an
  // add-on that uses the kinds of another one. `streams['=' + name]`: the loaded handler, for a
  // GPU free (127). A missing add-on answers 3 (not on this page), or 0 for a transfer, a network error.
  const streams = (name, ...a) => (streams[name] ??= addon(name).then((m) => (streams['=' + name] = m[name](files, storagePrefix, root, module, owned.signal, addon, streams, fx, warn, handle)))).then((f) => f(...a), (e) => [name == 'stream' ? 0 : 3, e.message]);
  // The id of the last job of `core.Worker` this instance asked for.
  let jobsMade = 0;
  // The pointer add-on (EV2, pointer.js): capture, lock, long press, the moves of a finger, the
  // samples of a move, and the effects `release_pointer!` and `unlock_pointer!` (port
  // `boink.pointer`). `withPointer(f)` loads it and calls `f(hooks)`; `hooks` once it is there.
  let hooks;
  const withPointer = (f) => (withPointer.p ??= addon('pointer').then((m) => (hooks = m.pointer({ root, signal: owned.signal, scan, handle, c, rectOf })), (e) => console.error(e.message))).then((h) => h && f(h));
  outPorts.set('boink.pointer', (v) => withPointer((p) => p.say(v)));
  // The observer add-on (web-apis 3.6, observe.js): `onsize` and `onvisible`, which are no DOM
  // events. `withObserver(f)` loads it and calls `f(observer)`; `observer` once it is there.
  let observer;
  const withObserver = (f) => (withObserver.p ??= addon('observe').then((m) => (observer = m.observe({ signal: owned.signal, handle })), (e) => console.error(e.message))).then((o) => o && f(o));
  outPorts.set('boink.scroll', (v) => lazyScroll(v));
  // `Frame.tell!`, for the frame loop of game.js.
  outPorts.set('boink.tell', (v) => root[Symbol.for('boink.services')]?.tell?.(v));
  // The lazy `{#each}` (WN3, docs/GUIDE.md "Lazy lists"). The engine mounts the rows at
  // places [start, end) of the list and keeps the row that holds the focus; the host owns the window,
  // and this is the web host of it. `lazyOp(record)` runs for each
  // LAZY op (platforms/web/host/ops.zig) and `lazyScroll` for each `Ctx.scroll_to!` (the port `boink.scroll`).
//
  // For each lazy each (a "slot": block handle and slot number) it keeps:
  // - the scroll box: the nearest ancestor of the each's parent (the parent too) whose `overflow-y` is
  //   `auto`, `scroll` or `overlay`, else the document;
  // - the measured heights of the rows, by place. A row's height is its distance to the next row (so
  //   margins and gaps count), or its own box for the pinned row. An unmeasured row has the mean of the
  //   measured ones;
  // - the spacers (class `boink-spacer`, `aria-hidden`): a top one before the first row, a gap one beside
  //   the pinned row when it is out of the places, a bottom one after the each's anchor, and zero-height
  //   fillers after a spacer so that `:nth-child(An+B)` holds for each `A` that divides `stripe`;
  // - the focus pin (`focusin`, `focusout`), the range event (`onrange`, once for each frame) and the
  //   anchor: the first row in view keeps its place on the screen when rows come in or go above it.
  // A pass is: measure the rows, size the spacers, find the places in view, and when they are not the
  // mounted ones ask the engine for them (`lazy_range`; at most three passes, in one task, so the first
  // paint has the right rows). The render law of the check host ignores the elements of class
  // `boink-spacer`.
  const { lazyOp, lazyScroll, lazyAt } = (() => {
    const SPACER = 'boink-spacer';
    const isSpacer = (n) => kindOf(n) === 1 && getAttr(n, 'class') === SPACER;
    const isEl = (n) => kindOf(n) === 1;
    const slots = new Map();
    let sheet;

    // ---- heights ----

    // Heights by place: the map, their count and sum, and the sorted places with the running sums.
    const setH = (s, p, v) => {
      const o = s.map.get(p);
      if (o === v) return;
      if (o === undefined) s.n++;
      s.sum += v - (o ?? 0);
      s.map.set(p, v);
      s.dirty = true;
    };
    const mean = (s) => (s.n ? s.sum / s.n : 24);
    // The offset of place `p` from the first place: measured rows by their height, the others by the mean.
    function off(s, p) {
      if (s.dirty) {
        s.keys = [...s.map.keys()].sort((a, b) => a - b);
        s.pre = new Float64Array(s.keys.length + 1);
        s.keys.forEach((k, i) => (s.pre[i + 1] = s.pre[i] + s.map.get(k)));
        s.dirty = false;
      }
      let lo = 0;
      let hi = s.keys.length;
      while (lo < hi) {
        const m = (lo + hi) >> 1;
        if (s.keys[m] < p) lo = m + 1;
        else hi = m;
      }
      return s.pre[lo] + (p - lo) * mean(s);
    }
    // The place that holds the offset `y`.
    function placeAt(s, y) {
      let lo = 0;
      let hi = s.len - 1;
      while (lo < hi) {
        const m = (lo + hi + 1) >> 1;
        if (off(s, m) <= y) lo = m;
        else hi = m - 1;
      }
      return lo;
    }
    // The rows moved by `by` places (a list write that moved the first row in view).
    function rekey(s, by) {
      const old = [...s.map];
      s.map = new Map();
      s.n = 0;
      s.sum = 0;
      for (const [p, v] of old) if (p + by >= 0) setH(s, p + by, v);
    }

    // ---- geometry ----

    // The box's top (below its border) and scroll offset in the viewport, and the height of its view.
    function geo(s) {
      const b = s.box;
      s.bt = s.doc ? 0 : rectOf(b).top + clientTopOf(b);
      s.st = s.doc ? scrolled(document.scrollingElement) : scrolled(b);
      s.vh = Math.min(s.doc ? innerHeight : heightOf(b), innerHeight);
    }
    // The position of `el` in the box's scrolled content.
    const ypos = (s, el) => rectOf(el).top - s.bt + s.st;
    const firstEl = (n, stop) => {
      for (; n && n !== stop; n = nextOf(n)) if (isEl(n) && !isSpacer(n)) return n;
      return null;
    };
    const above = (s) => s.pin !== NONE && s.pin < s.at;
    const below = (s) => s.pin !== NONE && s.pin >= s.to;
    // The place of kid `k`: the pinned row first when it is above the places, last when below.
    const placeOfKid = (s, k) => (above(s) ? (k === 0 ? s.pin : s.at + k - 1) : below(s) && k === s.kn.length - 1 ? s.pin : s.at + k);

    function measure(s) {
      geo(s);
      const { kn } = s;
      const last = kn.length - 1;
      for (let k = 0; k <= last; k++) {
        const el = firstEl(kn[k]);
        if (!el) continue;
        const pinned = (above(s) && k === 0) || (below(s) && k === last);
        let h;
        if (pinned) {
          let end = el;
          for (let n = nextOf(el); n && n !== kn[k + 1] && n !== s.anchor && !isSpacer(n); n = nextOf(n)) if (isEl(n)) end = n;
          h = rectOf(end).bottom - rectOf(el).top;
        } else {
          const next = k < last && !(below(s) && k + 1 === last) ? firstEl(kn[k + 1]) : below(s) ? s.gap.el : s.bot;
          h = next ? ypos(s, next) - ypos(s, el) : 0;
          // The rows that are leaving (an outro) between this row and the next are not its height.
          if (next) for (let n = nextOf(el); n && n !== next; n = nextOf(n)) if (isEl(n) && n[LEAVING] && !isSpacer(n)) h -= rectOf(n).height;
        }
        if (h > 0) setH(s, placeOfKid(s, k), h);
        if (!s.seen.has(el)) {
          s.seen.add(el);
          s.ro.observe(el);
        }
      }
    }

    // ---- spacers and fillers ----

    function spacer(s, filler) {
      const pn = nameOf(s.parent);
      const tag = /^(table|tbody|thead|tfoot)$/.test(pn) ? 'tr' : /^(ul|ol)$/.test(pn) ? 'li' : 'div';
      const el = document.createElement(tag);
      setAttr(el, 'class', SPACER);
      setAttr(el, 'aria-hidden', 'true');
      // The render law (`canon`) skips the nodes that it marks as leaving.
      el[LEAVING] = true;
      el.style.cssText = filler ? 'display: none' : 'flex: none; margin: 0; padding: 0; border: 0; overflow-anchor: none; list-style: none';
      if (tag === 'tr' && !filler) el.append(Object.assign(document.createElement('td'), { style: 'padding: 0; border: 0' }));
      return el;
    }
    function high(el, h) {
      const v = `${Math.max(0, Math.round(h * 100) / 100)}px`;
      const t = nameOf(el) === 'tr' ? el.firstChild : el;
      if (t.style.height !== v) t.style.height = v;
    }
    // `group`: a spacer and its fillers, right before `ref`; the fillers make the row at `place` the
    // child that the same row has in the list with no spacer, modulo `stripe`.
    function put(s, g, ref, place) {
      const els = [g.el, ...g.fill];
      let c = 0;
      for (let n = s.parent.firstChild; n && n !== ref; n = nextOf(n)) if (isEl(n) && !els.includes(n)) c++;
      // The elements before the top spacer: the same in the list with no spacer.
      if (g === s.top) s.c0 = c;
      const want = s.stripe > 1 ? (((s.c0 + place - 1 - c) % s.stripe) + s.stripe) % s.stripe : 0;
      while (g.fill.length > want) removeFrom(s.parent, g.fill.pop());
      while (g.fill.length < want) g.fill.push(spacer(s, true));
      const seq = [g.el, ...g.fill];
      let r = ref;
      for (let i = seq.length - 1; i >= 0; i--) {
        if (nextOf(seq[i]) !== r || parentOf(seq[i]) !== s.parent) insertIn(s.parent, seq[i], r);
        r = seq[i];
      }
    }

    function layout(s) {
      const { at, to, pin, len, kn } = s;
      const o = (p) => off(s, p);
      let top;
      let gap = 0;
      let bot;
      if (above(s)) {
        top = o(pin);
        gap = o(at) - o(pin + 1);
        bot = o(len) - o(to);
      } else if (below(s)) {
        top = o(at);
        gap = o(pin) - o(to);
        bot = o(len) - o(pin + 1);
      } else {
        top = o(at);
        bot = o(len) - o(to);
      }
      high(s.top.el, top);
      high(s.gap.el, gap);
      high(s.bot, bot);
      put(s, s.top, kn[0] ?? s.anchor, above(s) ? pin : at);
      if (above(s)) put(s, s.gap, kn[1] ?? s.anchor, at);
      else if (below(s)) put(s, s.gap, kn[kn.length - 1], pin);
      else {
        for (const n of [s.gap.el, ...s.gap.fill]) if (parentOf(n)) removeFrom(s.parent, n);
        s.gap.fill = [];
      }
      if (prevOf(s.bot) !== s.anchor || parentOf(s.bot) !== s.parent) insertIn(s.parent, s.bot, nextOf(s.anchor));
    }

    // ---- the places in view ----

    function view(s) {
      geo(s);
      const y = s.st - ypos(s, s.top.el);
      // A row is in view when more than half a pixel of it is.
      const a = s.len ? placeAt(s, Math.max(0, y) + 0.5) : 0;
      const b = s.len ? placeAt(s, Math.max(0, y + s.vh - 0.5)) : -1;
      return [a, b];
    }

    // Keep the first row in view at its place on the screen (CSS scroll anchoring, in this host: a
    // browser without it, and the places that the spacers estimate). Only when nothing scrolled.
    function restore(s) {
      if (!s.ael || !isIn(s.ael)) return;
      geo(s);
      if (s.st !== s.st0) return;
      const d = rectOf(s.ael).top - s.bt - s.atop;
      if (Math.abs(d) >= 1) scrollBy(s, d);
    }
    function keep(s) {
      geo(s);
      s.st0 = s.st;
      s.ael = null;
      // At the top of the box nothing is anchored (as CSS scroll anchoring): a row inserted above shows.
      for (const n of s.st > 0 ? s.kn : []) {
        const el = firstEl(n);
        if (el && rectOf(el).bottom > s.bt + 0.5) {
          s.ael = el;
          s.atop = rectOf(el).top - s.bt;
          break;
        }
      }
    }
    function scrollBy(s, d) {
      scrollAt(s, s.st + d);
    }
    function scrollAt(s, v) {
      scrollToOf(s.doc ? document.scrollingElement : s.box, { top: v, behavior: 'instant' });
      s.st = scrolled(s.doc ? document.scrollingElement : s.box);
      s.st0 = s.st;
      s.ael = null;
    }

    // ---- a pass ----

    function ask(s, start, end, a) {
      if (guarded(() => x.lazy_range(...two(s.bh), s.si, start, end, a))) apply();
    }

    function settle(s, scrolled) {
      if (s.busy) return;
      if (!isIn(s.anchor)) return drop(s);
      s.busy = true;
      try {
        if (s.shift) {
          rekey(s, s.shift);
          s.shift = 0;
        }
        if (!scrolled) restore(s);
        for (let pass = 0; pass < 3; pass++) {
          measure(s);
          layout(s);
          const [a, b] = view(s);
          s.va = a;
          s.vb = b;
          const start = s.len ? Math.max(0, a - s.overscan) : 0;
          const end = s.len ? Math.min(s.len, b + 1 + s.overscan) : 0;
          if (start === s.at && end === s.to) break;
          ask(s, start, end, a);
        }
        keep(s);
        s.seen.forEach((el) => isIn(el) || (s.seen.delete(el), s.sizes.delete(el), s.ro.unobserve(el)));
        if (s.range !== NONE && !s.raf) s.raf = requestAnimationFrame(() => emit(s));
      } finally {
        s.busy = false;
      }
    }
    const later = (s) => {
      if (!s.queued) {
        s.queued = true;
        queueMicrotask(() => ((s.queued = false), settle(s, false)));
      }
    };

    // The range event: the rows in view, when they changed since the last one.
    function emit(s) {
      cancelAnimationFrame(s.raf);
      s.raf = 0;
      if (s.range === NONE) return;
      const data = s.len ? `${s.va} ${s.vb + 1} ${s.len} ${s.pin === NONE ? '-' : s.pin}` : `0 0 0 -`;
      if (data === s.sent) return;
      s.sent = data;
      fire(s.bh, s.range, data);
    }

    // ---- the focus pin ----

    // The kid that holds the focus (its number), or NONE.
    function kidOf(s) {
      let n = document.activeElement;
      while (n && parentOf(n) !== s.parent) n = parentOf(n);
      if (!n || isSpacer(n) || n === s.anchor || (positionOf(s.anchor, n) & Node.DOCUMENT_POSITION_PRECEDING) === 0) return NONE;
      for (let k = s.kn.length - 1; k >= 0; k--) if (s.kn[k] === n || positionOf(s.kn[k], n) & Node.DOCUMENT_POSITION_FOLLOWING) return k;
      return NONE;
    }
    function pin(s) {
      const k = kidOf(s);
      const place = k === NONE ? NONE : placeOfKid(s, k);
      if (place === s.pin) return;
      if (guarded(() => x.lazy_pin(...two(s.bh), s.si, k))) apply();
    }

    // ---- slots ----

    function boxOf(el) {
      for (let n = el; n && isEl(n) && n !== document.body && n !== document.documentElement; n = parentOf(n)) if (/auto|scroll|overlay/.test(getComputedStyle(n).overflowY)) return n;
      return null;
    }

    function create(key, bh, si, anchor) {
      const parent = parentOf(anchor);
      const box = boxOf(parent);
      const s = { bh, si, anchor, parent, box: box ?? document.scrollingElement, doc: !box, map: new Map(), n: 0, sum: 0, dirty: true, keys: [], pre: null, seen: new Set(), kn: [], shift: 0, sent: '', ac: new AbortController() };
      s.top = { el: spacer(s, false), fill: [] };
      s.gap = { el: spacer(s, false), fill: [] };
      s.bot = spacer(s, false);
      s.ro = new ResizeObserver((es) => {
        let dirty = s.doc;
        for (const e of es) {
          if (e.target === s.box) dirty = true;
          else {
            const h = e.borderBoxSize?.[0]?.blockSize ?? e.contentRect.height;
            if (s.sizes.get(e.target) !== undefined && s.sizes.get(e.target) !== h) dirty = true;
            s.sizes.set(e.target, h);
          }
        }
        if (dirty) later(s);
      });
      s.sizes = new Map();
      // The host keeps the first row in view in place (`keep`, `restore`): the browser's anchoring would move it too.
      setAttr(s.box, 'data-boink-lazy', '');
      if (!sheet) (sheet = new CSSStyleSheet()).replaceSync('[data-boink-lazy] { overflow-anchor: none }'), (document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet]);
      const sg = { signal: s.ac.signal };
      (s.doc ? document : s.box).addEventListener('scroll', () => settle(s, true), { ...sg, passive: true });
      if (s.doc) addEventListener('resize', () => later(s), sg);
      else s.ro.observe(s.box);
      parent.addEventListener('focusin', () => pin(s), sg);
      parent.addEventListener('focusout', () => setTimeout(() => isIn(s.anchor) && pin(s), 0), sg);
      slots.set(key, s);
      return s;
    }

    function drop(s) {
      s.ac.abort();
      s.ro.disconnect();
      cancelAnimationFrame(s.raf);
      for (const n of [s.top.el, ...s.top.fill, s.gap.el, ...s.gap.fill, s.bot]) if (parentOf(n)) removeFrom(parentOf(n), n);
      slots.delete(`${s.bh}:${s.si}`);
    }

    // A LAZY op (after its length): block handle (two words), slot, anchor, len, start, end, pin,
    // shift, range sub, initial, overscan, stripe, the first node of each kid.
    function op(r) {
      for (const s of slots.values()) if (!isIn(s.anchor)) drop(s);
      const bh = r[0] + r[1] * 4294967296;
      const key = `${bh}:${r[2]}`;
      const anchor = nodes[r[3]];
      let s = slots.get(key);
      if (s && s.anchor !== anchor) {
        drop(s);
        s = null;
      }
      s ??= create(key, bh, r[2], anchor);
      s.len = r[4];
      s.at = r[5];
      s.to = r[6];
      s.pin = r[7];
      s.shift += r[8] | 0;
      s.range = r[9];
      s.overscan = r[11];
      s.stripe = r[12];
      s.kn = Array.from(r.subarray(13), (h) => nodes[h]);
      if (!s.busy) later(s);
    }

    // ---- scrolling from code ----

    function goto(s, p, align) {
      if (!s.len) return;
      p = Math.min(p, s.len - 1);
      for (let i = 0; i < 3; i++) {
        geo(s);
        const R = ypos(s, s.top.el);
        const v0 = s.st - R;
        const a = off(s, p);
        const z = off(s, p + 1);
        let y;
        if (align === 'start') y = a;
        else if (align === 'center') y = (a + z) / 2 - s.vh / 2;
        else if (align === 'end') y = z - s.vh;
        else if (a < v0) y = a;
        else if (z > v0 + s.vh) y = z - s.vh;
        else return;
        const target = Math.max(0, R + y);
        if (i > 0 && Math.abs(target - s.st) < 1) return;
        scrollAt(s, target);
        settle(s, true);
      }
    }

    // The first lazy each at or in `el`.
    function find(el) {
      const all = [...slots.values()].filter((s) => el && hasIn(el, s.anchor));
      return all.sort((a, b) => (positionOf(a.anchor, b.anchor) & Node.DOCUMENT_POSITION_FOLLOWING ? -1 : 1))[0];
    }

    // `Ctx.scroll_to!`: "SELECTOR\nk KEY ALIGN" or "SELECTOR\ni INDEX ALIGN".
    function scroll(v) {
      const nl = v.indexOf('\n');
      let el;
      try {
        el = nodes[0].querySelector(v.slice(0, nl));
      } catch {}
      const s = find(el);
      const b = v.slice(nl + 1);
      const sp = b.lastIndexOf(' ');
      if (!s) return tell(`scroll_to!: ${el ? 'no lazy list in' : 'no element matches'} "${v.slice(0, nl)}"`);
      const arg = b.slice(2, sp);
      let p = b[0] === 'i' ? Number(arg) : x.lazy_find(...two(s.bh), s.si, ...writeStr(arg)) >>> 0;
      if (p !== NONE) goto(s, p, b.slice(sp + 1));
    }

    // `Ctx.scroll_to!` and the spec runner: `first` set moves the box so that place `first` is at its top.
    return { lazyOp: op, lazyScroll: scroll, lazyAt: (el, first) => { const s = find(el); if (s) { first == null ? settle(s, true) : goto(s, first, 'start'); emit(s); } return s; } };
  })();

  // Timers with a key (debounce): key -> { handle, id }.
  const keyed = new Map();
  // write: bytes Roc allocated in the handler or reply of the last update (copies show here).
  // keys: keys the keys holes gave (a full keys call: the list; a drop self: 1). Check hosts only.
  const stats = { calls: 0, keys: 0, ops: 0, ms: 0, write: 0 };
  // Adopt the server DOM on the first update. `hydrated`: true when it matched.
  let hydrating = hydrate && firstOf(root) !== null;
  // True after a level-2 markup change of `boink dev` (`devApply`): no render law check then.
  let devMarkup = false;
  const hydration = { hydrated: false, error: null };
  // The dirty controls hydration keeps through the first update and then delivers (J1, J2).
  let held = null;
  // Form fields (JF1). `answering`: the field whose edit the event being dispatched answers (its
  // value is written after the batch, `showModel`). `composing`: fields in a composition (I1).
  // `committed`: fields whose commit was delivered in this task (I2). `canceled`: fields whose
  // composition was canceled in this task (I5). `edits`: a field's selection and text before an
  // edit. `picks`: selects to choose the model's option after the ops (L1).
  let answering = null;
  const composing = new Set();
  const committed = new Set();
  const canceled = new Set();
  const edits = new WeakMap();
  const picks = new Set();

  function sref(w, i) {
    const head = w[i++];
    const tag = head & 3;
    if (tag === 1) return [strings[head >> 2], i];
    const s = str(w[i++], w[i++]);
    if (tag === 3) strings[head >> 2] = s;
    return [s, i];
  }

  function inline(w, i) {
    const len = w[i++];
    const start = (w.byteOffset >> 2) + i;
    const s = decoder.decode(new Uint8Array(x.memory.buffer, start * 4, len));
    return [s, i + ((len + 3) >> 2)];
  }

  // The nodes from `first` to `last`, in order. They are siblings.
  function range(first, last) {
    const out = [];
    const end = nodes[last];
    for (let n = nodes[first]; ; n = nextOf(n)) {
      out.push(n);
      if (n === end) break;
    }
    return out;
  }

  function insert(node, before) {
    if (before === NONE) appendTo(root, node);
    else insertIn(parentOf(nodes[before]), node, nodes[before]);
    if (before !== NONE) optionsIn(parentOf(nodes[before]));
  }

  // Options added, moved or removed in `p`: its select chooses the model's option again (L1).
  function optionsIn(p) {
    const s = p && kindOf(p) === 1 && closestOf(p, 'select');
    if (s) picks.add(s);
  }

  // `t0`: when the update started, for `stats.ms` (host and DOM work, without the law check).
  function apply(t0 = performance.now()) {
    // The pointer and length are read before the view: a call can grow the memory and detach the buffer.
    const ops = () => { const p = x.cmd_ptr(), n = x.cmd_len(); return new Uint32Array(x.memory.buffer, p, n); };
    let w = ops();
    let mode = APPLY;
    if (hydrating) {
      hydrating = false;
      mode = hydrateFrom(w) ? ADOPTED : APPLY;
      // Its calls of the host can grow the memory, which detaches `w`: take the view again.
      w = ops();
    }
    run(w, mode);
    if (mode === ADOPTED) restoreHeld();
    stats.calls = x.stat_calls();
    stats.keys = x.stat_keys ? x.stat_keys() : 0;
    // It also empties the op list (host.zig, `stat_ops`).
    stats.ops = x.stat_ops();
    stats.write = x.stat_write();
    stats.ms = performance.now() - t0;
    drainLog();
    if (check) {
      checkPromises();
      if (!devMarkup) checkLaw();
    }
    runEffects();
    // The model changed: tasks in `when!` look again; a task whose owner went stops waiting.
    if (parked.length > 0) for (const done of parked.splice(0)) done();
    for (const [id, t] of ioTasks) if (t.abort && x.task_ctl(id, 0) !== 1) t.abort();
    // Task nodes mounted by this update start now, as their handler (`View.task`).
    while (starts.length > 0) {
      const [block, index, label] = starts.shift();
      naming = label;
      fire(block, index, '');
      naming = '';
    }
    // Subscriptions to a value mounted by this update send their first value now. An entry
    // whose subscription went, or was replaced under the same id, in that update does not.
    while (mounted.length > 0) {
      const [id, stop, send] = mounted.shift();
      if (subs.get(id) === stop) send();
    }
    if (gone) showTitle();
  }

  // Modes of `run`. SCAN: make the templates, collect the clones and text values, write no DOM.
  // ADOPTED: as APPLY, but the clones are already adopted from the server DOM.
  const APPLY = 0;
  const SCAN = 1;
  const ADOPTED = 2;
  let scanned = null;

  // True while `run` applies ops. A DOM change can fire an event at once (a
  // moved or removed focused element fires blur). Such an event is an echo of
  // the update, so it is dropped: a call into the host now would overwrite
  // the ops that `run` still reads (as `domListener` in the Joy runtime).
  let painting = false;

  function run(w, mode) {
    painting = true;
    try {
      if (flipping && mode === APPLY) flipFirst(w);
      runOps(w, mode);
      if (mode !== SCAN) syncSelects();
      if (flips.size > 0) flipPlay();
      if (entering.length + leaving.length + motions.length > 0) phases();
    } finally {
      painting = false;
    }
  }

  // ---- animation (INTRO, LEAVE, REVIVE) ----

  // Elements of this update's INTRO and LEAVE ops; `phases` starts them after the ops.
  const entering = [];
  const leaving = [];
  // [element, spec, side] of the frames specs.
  const motions = [];
  let clones = 0;

  // A `@keyframes` body (`0%{opacity:0}60%{...}`) as WAAPI keyframes, in the intro's order.
  const keyframes = (body) =>
    [...body.matchAll(/([\d.]+)%\{([^}]*)\}/g)].map(([, at, decls]) => {
      const k = { offset: at / 100 };
      for (const d of decls.split(';')) {
        const c = d.indexOf(':');
        const n = d.slice(0, c).trim();
        if (c > 0) k[n.startsWith('--') ? n : n.replace(/-([a-z])/g, (_, x) => x.toUpperCase())] = d.slice(c + 1).trim();
      }
      return k;
    });
  // A value of a spec, percent-encoded (8.5.7: a space is %20, a % is %25).
  const decode = (v) => {
    try {
      return decodeURIComponent(v);
    } catch {
      return v;
    }
  };
  // Spec text -> parsed spec; `registered` counts the parses (one per spec, `app.keyframes()`).
  const specs = new Map();
  let registered = 0;
  // A spec text is `kind name=value ... [always] [global]`. The host reads no kind name: a spec
  // with `frames=` (`keyframes`, `custom`) plays its frames, any other (`css`) has phases.
  function spec(text) {
    let k = specs.get(text);
    if (k) return k;
    const f = {};
    for (const t of text.split(' ').slice(1)) {
      const e = t.indexOf('=');
      if (e > 0) f[t.slice(0, e)] = decode(t.slice(e + 1));
      else f[t] = true;
    }
    if (f.frames === undefined) k = { css: true };
    else {
      registered++;
      k = { frames: keyframes(f.frames), always: !!f.always, duration: +f.duration, delay: +f.delay, easing: f.easing, vars: /var\(--boink-/.test(f.frames) };
    }
    specs.set(text, k);
    return k;
  }

  // Frames with each `var(--boink-NAME)` replaced by `get(NAME)` (no `var()` in WAAPI); undefined keeps it.
  const bind = (frames, get) => frames.map((f) => Object.fromEntries(Object.entries(f).map(([n, v]) => [n, typeof v === 'string' ? v.replace(/var\(--boink-([\w-]+)\)/g, (s, m) => get(m) ?? s) : v])));

  // The spec of `el` on side `side`; a REVIVE plays the outro's spec back when there is no intro.
  function specOf(el, side) {
    return spec(getAttr(el, `data-boink-${side}`) ?? getAttr(el, 'data-boink-t') ?? getAttr(el, 'data-boink-out') ?? 'css');
  }

  // A `css` phase takes over from a frames motion.
  function stop(el) {
    el[MOTION]?.a.cancel();
    el[MOTION] = null;
    return el;
  }

  // Play the frames of `k` on `el`: an intro in order, an outro mirrored (`P%` at `100-P%`). A
  // motion of the other side stops; the new one starts at the eased progress it had reached,
  // so the element does not jump.
  function motion(el, k, side) {
    el[PHASE_OF] = null;
    for (const p of ['data-closed', 'data-enter', 'data-leave', 'data-transition']) dropAttr(el, p);
    const old = el[MOTION];
    const turn = old && old.side !== side;
    const from = turn && 1 - (old.a.effect?.getComputedTiming().progress ?? 1);
    old?.a.cancel();
    el[MOTION] = null;
    if (!k.always && matchMedia('(prefers-reduced-motion: reduce)').matches) return;
    // `--boink-m-PROP`: the computed PROP of the element before the play.
    const cs = k.vars && getComputedStyle(el);
    const frames = k.vars ? bind(k.frames, (n) => (n.startsWith('m-') ? cs.getPropertyValue(n.slice(2)) : undefined)) : k.frames;
    const seq = side === 'in' ? frames : frames.map((f) => ({ ...f, offset: 1 - f.offset })).reverse();
    const a = play(el, seq.filter((f) => Object.keys(f).length > 1), { duration: k.duration, delay: turn ? 0 : k.delay, easing: k.easing, fill: 'both' });
    // It starts as if begun before by the time at which the easing gives `from`: found by halves,
    // the last one to 1/1000 ms, so that a linear one ends on time.
    for (let by = k.duration / 2, at = 0; from > 0 && by > 1e-4; by /= 2) {
      at += a.effect.getComputedTiming().progress < from ? -by : by;
      a.effect.updateTiming({ delay: by > 2e-4 ? at : +at.toFixed(3) });
    }
    const m = (el[MOTION] = { a, side });
    // An intro that ended leaves no fill behind.
    if (side === 'in')
      a.finished.then(
        () => {
          if (el[MOTION] === m) {
            el[MOTION] = null;
            a.cancel();
          }
        },
        () => {},
      );
  }

  // ---- FLIP (A8) ----

  // Element -> its rect before this update's ops (FLIP).
  const flips = new Map();
  // A template with `data-boink-animate` arrived: an update can have FLIP ops.
  let flipping = false;

  // Before the ops of batch `w`: the rects of the marked elements before the anchor of each
  // FLIP op, while the DOM is as before the batch. The anchor is a node of an each that was
  // there before the batch.
  function flipFirst(w) {
    for (let i = 0; i < w.length; ) {
      const op = w[i++];
      if (op === FLIP)
        for (let n = nodes[w[i]] && prevOf(nodes[w[i]]); n; n = prevOf(n))
          if (kindOf(n) === 1 && !flips.has(n) && hasAttr(n, 'data-boink-animate')) flips.set(n, rectOf(n));
      i = skipOp(w, i, op);
    }
  }
  // A leaving element leaves the flow where it is (rect `a`), so its siblings move at once. Its
  // style attribute before is kept for `unfix`.
  function fix(el, a) {
    el[FLIPPED]?.cancel();
    el[FLIPPED] = null;
    const cs = getComputedStyle(el);
    if (cs.position === 'absolute' || cs.position === 'fixed') return;
    const keep = getAttr(el, 'style');
    const { width, height } = cs;
    const style = el instanceof HTMLElement ? styleOf(el) : el.style;
    style.position = 'absolute';
    style.width = width;
    style.height = height;
    const b = rectOf(el);
    const c = getComputedStyle(el);
    style.left = `${parseFloat(c.left) + a.left - b.left}px`;
    style.top = `${parseFloat(c.top) + a.top - b.top}px`;
    el[FIXED] = { keep, now: getAttr(el, 'style') };
  }

  // A REVIVE: the element goes back into the flow. A style write since `fix` stays.
  function unfix(el) {
    const x = el[FIXED];
    if (!x) return;
    el[FIXED] = null;
    if (getAttr(el, 'style') !== x.now) return;
    if (x.keep === null) dropAttr(el, 'style');
    else setAttr(el, 'style', x.keep);
  }

  // After the ops: fix the leaving elements, then play each moved one from its old place.
  function flipPlay() {
    const recs = [...flips];
    flips.clear();
    for (const [el, r] of recs) if (isIn(el) && !el[FIXED] && inLeave(el)) fix(el, r);
    const moving = [];
    for (const [el, first] of recs) {
      if (!isIn(el) || inLeave(el)) continue;
      el[FLIPPED]?.cancel();
      el[FLIPPED] = null;
      moving.push([el, first]);
    }
    // All the new places first (one layout), then the animations.
    for (const m of moving) m.push(rectOf(m[0]));
    const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
    for (const [el, first, last] of moving) {
      const k = spec(getAttr(el, 'data-boink-animate') ?? '');
      const dx = first.left - last.left;
      const dy = first.top - last.top;
      const sx = last.width ? first.width / last.width : 1;
      const sy = last.height ? first.height / last.height : 1;
      // A spec with no frames (`css`) does not move; no move or size change, or reduced motion without `always`, neither.
      if (k.css || (dx === 0 && dy === 0 && sx === 1 && sy === 1) || (reduce && !k.always)) continue;
      // The frames with the delta bound: `dx`, `dy` in px, `sx`, `sy` the old size over the new.
      const d = { dx: `${dx}px`, dy: `${dy}px`, sx: `${sx}`, sy: `${sy}` };
      const a = play(el, bind(k.frames, (n) => d[n]).filter((f) => Object.keys(f).length > 1), { duration: k.duration, delay: k.delay, easing: k.easing, fill: 'backwards', composite: 'add' });
      el[FLIPPED] = a;
    }
  }

  // The nodes of a clone of a template with marks know their clone: the elements of a
  // range that play are those of its own clone.
  function stamp(t, base) {
    const id = ++clones;
    for (let r = 0; r < t.refs.length; r++) if (nodes[base + r]) nodes[base + r][CLONE_OF] = id;
  }

  // The marked elements of the range that play on side `side` ('in' or 'out').
  function playing(first, last, side) {
    const own = nodes[last][CLONE_OF];
    const sel = `[data-boink-t],[data-boink-${side}]`;
    const out = [];
    for (const n of range(first, last)) {
      if (kindOf(n) !== 1) continue;
      for (const el of [n, ...findAll(n, sel)]) {
        const spec = getAttr(el, `data-boink-${side}`) ?? getAttr(el, 'data-boink-t');
        if (spec !== null && (el[CLONE_OF] === own || /(^| )global( |$)/.test(spec))) out.push(el);
      }
    }
    return out;
  }

  // `n` or a node above it has the mark of a leave.
  function inLeave(n) {
    for (; n; n = parentOf(n)) if (n[LEAVING]) return true;
    return false;
  }

  // After the ops: one style flush gives the before-change style, then the second step of each phase.
  function phases() {
    const ins = entering.splice(0);
    const outs = leaving.splice(0);
    for (const [el, k, side] of motions.splice(0)) if (isIn(el)) motion(el, k, side);
    for (const el of ins) getComputedStyle(el).opacity;
    for (const [, els] of outs) for (const el of els) getComputedStyle(el).opacity;
    for (const el of ins) dropAttr(el, 'data-closed');
    for (const [, els, , leave] of outs) if (!leave.off) for (const el of els) setAttr(el, 'data-closed', '');
    for (const el of ins)
      settle([el], () => {
        if (el[PHASE_OF] !== 'in') return;
        el[PHASE_OF] = null;
        dropAttr(el, 'data-enter');
        dropAttr(el, 'data-transition');
      });
    for (const [block, , list, leave] of outs)
      settle(list, () => {
        if (!leave.off && guarded(() => x.boink_left(...two(block)))) apply();
      });
  }

  // Call `done` once no animation runs under `els` (5.2): neither running nor pending, an
  // infinite one aside. A guard timer ends a stuck one after 10 s. Never during the ops.
  function settle(els, done) {
    let over = false;
    const end = () => {
      if (over) return;
      over = true;
      clearTimeout(guard);
      done();
    };
    const guard = setTimeout(end, 10000);
    const step = () => {
      if (over) return;
      const as = [];
      for (const e of els) if (kindOf(e) === 1 && isIn(e)) for (const a of playsOf(e, { subtree: true })) if (a.playState !== 'finished' && a.effect?.getComputedTiming().endTime !== Infinity) as.push(a);
      if (as.length === 0) end();
      else Promise.allSettled(as.map((a) => a.finished)).then(step);
    };
    queueMicrotask(step);
  }

  function runOps(w, mode) {
    let i = 0;
    let s;
    while (i < w.length) {
      const op = w[i++];
      if (mode === SCAN && op !== TEMPLATE && op !== CLONE && op !== TEXT) {
        // A2: the attribute holes of each node (the view gives them).
        if (op === ATTR || op === PROP || op === BOOL) (scanned.holes[w[i]] ??= new Set()).add(sref(w, i + 1)[0]);
        i = skipOp(w, i, op);
        continue;
      }
      switch (op) {
        case TEMPLATE: {
          const id = w[i++];
          const html = str(w[i++], w[i++]);
          const refs = [];
          for (let n = w[i++]; n > 0; n--) {
            const path = [];
            for (let d = w[i++]; d > 0; d--) path.push(w[i++]);
            refs.push(path);
          }
          if (mode === ADOPTED) break;
          // `frags`: one fragment for each namespace the template is cloned in.
          templates[id] = { html, refs, frags: new Map(), anim: html.includes(' data-boink-') };
          // The specs of its marks are parsed once, when the template arrives (8.5).
          if (templates[id].anim) for (const m of html.matchAll(/ data-boink-(?:t|in|out|animate)="([^"]*)"/g)) spec(m[1]);
          if (html.includes(' data-boink-animate=')) flipping = true;
          break;
        }
        case CLONE: {
          const id = w[i++];
          const t = templates[id];
          const base = w[i++];
          const before = w[i++];
          if (mode === SCAN) scanned.clones.push({ t, base, before });
          if (mode !== APPLY) break;
          const frag = fragOf(t, childNs(before === NONE ? root : parentOf(nodes[before]))).cloneNode(true);
          for (let r = 0; r < t.refs.length; r++) {
            let n = frag;
            for (const ix of t.refs[r]) n = n && childrenOf(contentOf(n))[ix];
            if (!n) throw new Error(`boink: template ${id}: ref ${r} (path ${t.refs[r].join('.')}) names no node: the template's HTML makes ${childrenOf(frag).length} top nodes`);
            nodes[base + r] = n;
          }
          if (t.anim) stamp(t, base);
          if (check) ours(frag);
          insert(frag, before);
          break;
        }
        case TEXT: {
          const h = w[i++];
          [s, i] = inline(w, i);
          if (mode === SCAN) {
            scanned.texts.set(h, s);
            break;
          }
          const n = nodes[h];
          // A text hole starts as a comment in the template.
          if (n.nodeType === 8) {
            const t = document.createTextNode(s);
            t[CLONE_OF] = n[CLONE_OF];
            t[OURS] = true;
            n.replaceWith(t);
            nodes[h] = t;
          } else n.data = s;
          break;
        }
        case ATTR:
        case PROP:
        case MEDIA: {
          const n = nodes[w[i++]];
          let name;
          [name, i] = sref(w, i);
          [s, i] = inline(w, i);
          if (op === MEDIA) {
            streams('media', 'set', n, name, s);
            break;
          }
          // A capture's `boink-media:` URL shows as the element's `srcObject` (media.js, once it is there).
          if (name === 'src') streams['=media']?.('src', n, s);
          if (name[0] === '.') {
            take(n, name.slice(1), s);
            break;
          }
          if (refuses(name, s, nameOf(n))) {
            // A server page can hold the URL: an animation keeps the value it wrote until it starts anew.
            const restart = hasAttr(n, name) && ANIMATION.test(nameOf(n));
            dropAttr(n, name);
            if (restart) n.replaceWith(n);
            break;
          }
          // The property shows the value. The attribute keeps the DOM equal to the static render.
          // Only HTML elements: SVG properties (className, width) are read-only objects.
          if (op === PROP && PROPS.has(name) && nsOf(n) === HTML_NS) {
            const tag = nameOf(n);
            // A textarea's value has line feeds for its line breaks (HTML 4.10.11, its API value).
            if (name === 'value' && tag === 'textarea') s = s.replace(/\r\n?/g, '\n');
            (n[MODEL] ??= {})[name] = s;
            // A select chooses the model's option after the ops (`syncSelects`, L1); the
            // static render has it as the option's `selected` (SSR3), not as an attribute.
            if (name === 'value' && tag === 'select') {
              picks.add(n);
              break;
            }
            // A field that composes, or whose edit this event answers, gets it later (I1, `showModel`).
            if (!(name === 'value' && (n === answering || composing.has(n))) && n[name] !== s) Reflect.set(n, name, s);
            // A textarea's static render has its value as its text (SSR1): its default value.
            if (name === 'value' && tag === 'textarea') {
              if (n.defaultValue !== s) n.defaultValue = s;
              break;
            }
          }
          setAttr(n, name, s);
          break;
        }
        case BOOL: {
          const n = nodes[w[i++]];
          let name;
          [name, i] = sref(w, i);
          const on = w[i++] === 1;
          if (refuses(name, '')) break;
          (n[MODEL] ??= {})[name] = on;
          if (PROPS.has(name)) Reflect.set(n, name, on);
          flipAttr(n, name, on);
          break;
        }
        case ON: {
          const n = nodes[w[i++]];
          let ev;
          [ev, i] = sref(w, i);
          // [block, handler index, flags]: flags (bits 27 to 31) 1 `|lock`, 2 a samples reader, 4
          // `|capture`, 8 `|prevent`, 16 `|stop`, and from bit 26 32 `|outside`. A pointer event, a
          // menu or a pointer flag loads the pointer add-on, which marks the node.
          const block = w[i++] + w[i++] * 4294967296;
          const h = w[i++];
          const f = (h >>> 27) | ((h >>> 21) & OUTSIDE);
          (n[HANDLERS] ??= {})[ev] = [block, h & 0x3ffffff, f];
          if (ev === 'size' || ev === 'visible') withObserver((o) => o.watch(n, ev));
          else if (f & OUTSIDE) watchOutside(n, ev);
          else if (/^[.']/.test(ev)) for (const e of bindEvents(n, ev.slice(1))) listen(e, f);
          else listen(ev.split('|')[0], f);
          if (f & 7 || ev.startsWith('pointer') || ev === 'contextmenu') withPointer((p) => p.mark(n, ev, f));
          break;
        }
        case MOVE: {
          const list = range(w[i++], w[i++]);
          const before = w[i++];
          // A move takes the focus away. Give it back, with the text selection.
          const a = document.activeElement;
          const keep = a && a !== document.body && list.some((n) => hasIn(n, a)) ? a : null;
          const sel = keep ? selectionOf(keep) : null;
          for (const n of list) insert(n, before);
          if (keep && document.activeElement !== keep) {
            focusOn(keep);
            if (sel) keep.setSelectionRange(...sel);
          }
          break;
        }
        case REMOVE: {
          optionsIn(parentOf(nodes[w[i]]));
          for (const n of range(w[i++], w[i++])) removeNode(n);
          observer?.sweep();
          break;
        }
        case SUB: {
          const block = w[i++] + w[i++] * 4294967296;
          const index = w[i++];
          let kind, arg;
          [kind, i] = sref(w, i);
          [arg, i] = inline(w, i);
          subs.set(`${block}:${index}`, startSub(block, index, kind, arg));
          break;
        }
        case UNSUB: {
          const id = `${w[i++] + w[i++] * 4294967296}:${w[i++]}`;
          subs.get(id)?.();
          subs.delete(id);
          break;
        }
        case INTRO: {
          const els = [];
          for (const el of playing(w[i++], w[i++], 'in')) {
            const k = specOf(el, 'in');
            if (k.css) els.push(stop(el));
            else motions.push([el, k, 'in']);
          }
          for (const el of els) {
            el[PHASE_OF] = 'in';
            for (const a of ['data-closed', 'data-enter', 'data-transition']) setAttr(el, a, '');
          }
          entering.push(...els);
          break;
        }
        case LEAVE: {
          const block = w[i++] + w[i++] * 4294967296;
          const first = w[i++];
          const last = w[i++];
          // Not the elements of a block that already leaves in the range (an item that left
          // first): they stay in their own leave, also when this block comes back.
          const els = playing(first, last, 'out').filter((el) => !inLeave(el));
          const css = [];
          for (const el of els) {
            const k = specOf(el, 'out');
            if (k.css) css.push(stop(el));
            else motions.push([el, k, 'out']);
          }
          for (const el of css) {
            el[PHASE_OF] = 'out';
            dropAttr(el, 'data-enter');
            setAttr(el, 'data-leave', '');
            setAttr(el, 'data-transition', '');
          }
          // Inert: the browser sends it no input, and `onEvent` drops its events. Each node
          // keeps one mark per leave (a top node can be in the ranges of two leaves), and a
          // REVIVE ends its own (`off`).
          const list = range(first, last);
          const leave = { els, off: false };
          for (const n of list) {
            (n[LEAVING] ??= []).push(leave);
            if (kindOf(n) === 1) flipAttr(n, 'inert', true);
          }
          leaving.push([block, css, list, leave]);
          break;
        }
        case REVIVE: {
          const list = range(w[i++], w[i++]);
          // The newest leave of the range: a leave in it (an item) came before it.
          const leave = list[list.length - 1][LEAVING]?.at(-1);
          if (!leave) break;
          leave.off = true;
          // Only the marks of this leave: a node stays inert while another leave marks it.
          for (const n of list) {
            const marks = n[LEAVING]?.filter((l) => l !== leave);
            if (!marks || marks.length) n[LEAVING] = marks;
            else {
              n[LEAVING] = null;
              if (kindOf(n) === 1) {
                dropAttr(n, 'inert');
                unfix(n);
              }
            }
          }
          const els = [];
          for (const el of leave.els) {
            const k = specOf(el, 'in');
            if (k.css) els.push(stop(el));
            else motions.push([el, k, 'in']);
          }
          for (const el of els) {
            el[PHASE_OF] = 'in';
            dropAttr(el, 'data-leave');
            setAttr(el, 'data-enter', '');
            setAttr(el, 'data-transition', '');
          }
          // `phases` takes `data-closed` away after the flush: the transitions reverse.
          entering.push(...els);
          break;
        }
        case FLIP:
          // The places are already kept (`flipFirst`, before the batch).
          i++;
          break;
        case LAZY: {
          lazyOp(w.slice(i + 1, (i += 1 + w[i])));
          break;
        }
        default:
          throw new Error(`boink: unknown op ${op} at word ${i - 1}`);
      }
    }
  }

  // The fragment of template `t` for a parent whose children are in namespace `ns`.
  function fragOf(t, ns) {
    let f = t.frags.get(ns);
    if (f === undefined) t.frags.set(ns, (f = build(t.html, ns)));
    return f;
  }

  // The text selection of a focused field, or null when it has none.
  function selectionOf(n) {
    try {
      return typeof n.selectionStart === 'number' ? [n.selectionStart, n.selectionEnd, n.selectionDirection] : null;
    } catch {
      return null;
    }
  }

  // The word after op `op`, whose fields start at `i`.
  function skipOp(w, i, op) {
    const skipName = () => (i += (w[i] & 3) === 1 ? 1 : 3);
    const skipInline = () => (i += 1 + ((w[i] + 3) >> 2));
    switch (op) {
      case TEMPLATE:
        i += 3;
        for (let n = w[i++]; n > 0; n--) i += 1 + w[i];
        return i;
      case CLONE:
        return i + 3;
      case TEXT:
        i++;
        skipInline();
        return i;
      case ATTR:
      case PROP:
      case MEDIA:
        i++;
        skipName();
        skipInline();
        return i;
      case BOOL:
        i++;
        skipName();
        return i + 1;
      case ON:
        i++;
        skipName();
        return i + 3;
      case MOVE:
        return i + 3;
      case FLIP:
        return i + 1;
      case LAZY:
        return i + 1 + w[i];
      case REMOVE:
      case INTRO:
      case REVIVE:
        return i + 2;
      case UNSUB:
        return i + 3;
      case LEAVE:
        return i + 4;
      case SUB:
        i += 3;
        skipName();
        skipInline();
        return i;
    }
  }

  // ---- hydration ----

  // Adopt the server DOM in `root` for the first update `w` (RD1b, HY1, JF3; docs/RECIPES.md
  // recipe 3). The view's nodes are matched with the server's by place (M1): what matches is
  // adopted, a server node the view does not have goes (M2), a mismatched element is rebuilt
  // with what is under it (M3), a missing view node is created (M4). The page render marks the
  // nodes of each list, `show` and `switch` (`<!--boink:each-->` ... `<!--/boink:each-->`,
  // `View.region`, M9), so a region's server nodes are known; a missing, broken or unpaired
  // marker makes that region a full repair. The adopted elements then get the view's
  // attributes (A1), and lose those of the sweep that the view does not give (A2, `swept`).
  // True when a server element was adopted; else the root is cleared and mounted from the
  // templates (M5). The form controls the user changed before the boot (dirty: their state is
  // not what the server's HTML gave them, HTML 4.10.5.4 "dirty value flag" and "dirty
  // checkedness flag", 4.10.10.4 an option's selectedness) keep it through the first update and
  // are delivered after it (`held`, `deliverHeld`), unless a part around them was repaired (J6).
  function hydrateFrom(w) {
    scanned = { clones: [], texts: new Map(), holes: [] };
    run(w, SCAN);
    const { clones, texts, holes } = scanned;
    scanned = null;
    // The children of each slot anchor, in order (CLONE "before" is the anchor).
    const kids = new Map();
    for (const c of clones.slice(1)) {
      if (!kids.has(c.before)) kids.set(c.before, []);
      kids.get(c.before).push(c);
    }
    // The region each anchor marks, by its slot's kind (M9).
    const kinds = new Map();
    const p = x.anchor_kinds(1);
    const k = new Uint32Array(x.memory.buffer, p, 1 + 2 * new Uint32Array(x.memory.buffer, p, 1)[0]);
    for (let j = 1; j < k.length; j += 2) if (MARKED[k[j + 1]]) kinds.set(k[j], MARKED[k[j + 1]]);
    x.anchor_kinds(0);
    // D14: in check mode, the `{@render}` place of each value slot, by its anchor.
    const places = new Map();
    if (check && x.anchor_places) {
      const q = x.anchor_places(1);
      const w3 = new Uint32Array(x.memory.buffer, q, 1 + 3 * new Uint32Array(x.memory.buffer, q, 1)[0]);
      for (let j = 1; j < w3.length; j += 3) places.set(w3[j], new TextDecoder().decode(new Uint8Array(x.memory.buffer, w3[j + 1], w3[j + 2])));
      x.anchor_places(0);
    }
    // J0: the dirty controls, from the server's HTML as the browser parsed it, before the sweep.
    const dirty = new Set([...findAll(root, 'input, textarea, select')].filter(isDirty));
    const hy = { kids, texts, kinds, places, at: [], dirty, adopted: [], controls: [], stack: [], raw: 0, elements: 0 };
    let ok = clones.length > 0 && clones[0].before === NONE;
    if (ok) {
      // The server's nodes after the view's go (M2).
      for (let n = adoptBlock(clones[0], root, firstOf(root), null, hy, false); n; ) n = drop(hy, n);
      ok = hy.elements > 0;
    }
    if (!ok) {
      // M5: nothing to adopt.
      hydration.error = 'no server element matches the view';
      while (firstOf(root)) removeNode(firstOf(root));
    } else {
      hydration.hydrated = true;
      // A1, A2: the view's attributes; the swept ones it does not give (static or a hole) go.
      for (const [el, tn, h] of hy.adopted) {
        // A custom element that started before the app can have changed its own.
        if (isCustom(el) && el.matches(':defined')) continue;
        const given = holes[h] ?? new Set();
        for (const a of attrsOf(tn)) {
          given.add(a.name);
          if (getAttr(el, a.name) !== a.value) a.name.startsWith('xlink:') ? el.setAttributeNS(XLINK_NS, a.name, a.value) : setAttr(el, a.name, a.value);
        }
        for (const a of [...attrsOf(el)]) if (!given.has(a.name) && swept(a.name, nameOf(el))) dropAttr(el, a.name);
      }
      // J1, J6: a dirty control in a repaired region gets the view's state; the others keep theirs.
      held = [];
      for (const [f, regions] of hy.controls) {
        if (regions.some((g) => g.repaired)) reset(f);
        else held.push({ f, v: f.value, c: f.checked, o: nameOf(f) === 'select' ? [...f.options].map((o) => o.selected) : null, s: selectionOf(f), focused: f === document.activeElement });
      }
    }
    // M7: the end of the repairs; the root rebuilt when nothing was adopted.
    repair(hy, ok ? 3 : 4, root);
    return ok;
  }

  // J0: the control's state is not the one the server's HTML gave it. A select's default is
  // its options' `selected`, or the option the selectedness setting algorithm picks (HTML
  // 4.10.7). A file input is never dirty (J10: its files cannot be written or delivered).
  function isDirty(f) {
    if (nameOf(f) === 'select') return multi(f) ? [...f.options].some((o) => o.selected !== o.defaultSelected) : f.selectedIndex !== firstPick(f);
    return checkable(f) ? f.checked !== f.defaultChecked : f.type !== 'file' && f.value !== f.defaultValue;
  }
  const multi = (f) => f.multiple || f.size > 1;
  const checkable = (f) => f.type === 'checkbox' || f.type === 'radio';

  // The option a select of display size 1 has by default: the last with `selected`, else the
  // first that is not disabled (HTML 4.10.7, the selectedness setting algorithm).
  function firstPick(s) {
    const os = [...s.options];
    const k = os.findLastIndex((o) => o.defaultSelected);
    return k >= 0 ? k : os.findIndex((o) => !o.disabled);
  }

  // J6: the control's default state, the view's (after the sweep), as a form reset gives it.
  function reset(f) {
    if (nameOf(f) === 'select') {
      if (multi(f)) for (const o of f.options) o.selected = o.defaultSelected;
      else f.selectedIndex = firstPick(f);
    } else if (checkable(f)) f.checked = f.defaultChecked;
    else if (f.type !== 'file') f.value = f.defaultValue;
  }

  // J1: after the first update the kept controls have the state the user gave them again, the
  // unchecked radios first (a checked one unchecks its group), and the focus and selection.
  function restoreHeld() {
    for (const on of [false, true])
      for (const { f, v, c, o, s, focused } of held) {
        if (o) [...f.options].forEach((p, j) => p.selected !== o[j] && (p.selected = o[j]));
        else if (checkable(f)) {
          if (c === on && f.checked !== c) f.checked = c;
        } else if (f.value !== v) f.value = v;
        if (on && focused && document.activeElement !== f) focusOn(f);
        if (on && s && f.selectionStart !== s[0] | f.selectionEnd !== s[1]) f.setSelectionRange(...s);
      }
  }

  // J2, J5, J7: each kept control in document order, once, as the user's change: `input`, then
  // `change`, each if the control has a handler of its own for it (J4); a text field that had
  // the focus gets `input` only (its `change` comes when the user commits). Only a radio the user
  // checked. Its own handler answers (rule B), so JF1's write-back follows (J3).
  function deliverHeld() {
    const kept = held;
    held = null;
    for (const { f, focused } of kept) {
      if (f.type === 'radio' && !f.checked) continue;
      const text = nameOf(f) !== 'select' && !checkable(f);
      for (const type of ['input', 'change']) if (isIn(f) && f[HANDLERS]?.[type] && !(type === 'change' && text && focused)) deliver(f, type);
    }
  }

  // A repair of node `n` in every region around it (J6). A check page tells each (M7,
  // `boinkRepair` of check-repairs.js; kind 0 removed, 1 rebuilt, 2 created, 3 the end, 4 the
  // root rebuilt); a release page has no such hook.
  function repair(hy, kind, n) {
    for (const g of hy.stack) g.repaired = true;
    if (check) globalThis.boinkRepair?.(kind, n, root, hy.at.at(-1));
  }

  // Remove server node `n` (M2), but not one that a custom element can have added to itself
  // (`row`: it is in a region, so the server made it); gives the node after it.
  function drop(hy, n, row) {
    const next = nextOf(n);
    if (!row && parentOf(n) !== root && isCustom(parentOf(n))) return next;
    repair(hy, 0, n);
    removeNode(n);
    return next;
  }

  // The kind of region marker `n` is ("boink:each", "/boink:each"), or null.
  const markerOf = (n) => (kindOf(n) === 8 && /^\/?boink:(each|show|switch|await)$/.test(n.data) ? n.data : null);

  // The first node from `cur` that is not foreign where the view has an element (`el`) or a
  // text: a comment that is not a marker, or for an element a text, goes (M2).
  function skip(hy, cur, end, el) {
    while (cur !== end && ((kindOf(cur) === 8 && !markerOf(cur)) || (el && kindOf(cur) === 3))) cur = drop(hy, cur);
    return cur;
  }

  // M1: server element `n` is the view's element `tn`: the tag, an input's type, a static id.
  const same = (n, tn) =>
    kindOf(n) === 1 && nameOf(n) === nameOf(tn) && nsOf(n) === nsOf(tn) && (nameOf(n) !== 'input' || n.type === tn.type) && (!hasAttr(tn, 'id') || getAttr(n, 'id') === getAttr(tn, 'id'));

  // RD1c: server element `n` is a view sibling's after `tn` (M1).
  function later(tn, n) {
    while ((tn = nextOf(tn))) if (kindOf(tn) === 1 && same(n, tn)) return true;
    return false;
  }

  // Adopt the nodes of block `c` from `cur` on, in `parent`, up to `end` (null: the last);
  // `make`: create them before `cur`. Returns the node after the block.
  function adoptBlock(c, parent, cur, end, hy, make) {
    const t = c.t;
    t.byPath ??= new Map(t.refs.map((p, r) => [p.join(','), r]));
    const top = fragOf(t, childNs(parent)).childNodes;
    for (let k = 0; k < top.length; k++) cur = adoptNode(top[k], [k], c.base, t, parent, cur, end, hy, make);
    if (t.anim) stamp(t, c.base);
    return cur;
  }

  // Template node `tn` at `cur` (adopted, rebuilt or created), or created before `cur` (`make`).
  function adoptNode(tn, path, base, t, parent, cur, end, hy, make) {
    const r = t.byPath.get(path.join(','));
    const kind = kindOf(tn);
    const at = (n) => {
      if (check) n[OURS] = true;
      if (r !== undefined) nodes[base + r] = n;
      return n;
    };
    // A new node before `cur`, created as the view has it; `line`: a repair of its own (M3, M4).
    const create = (n, line) => {
      insertIn(parent, n, cur);
      if (line) repair(hy, line, n);
      return at(n);
    };
    if (kind === 1) {
      if (!make) {
        cur = skip(hy, cur, end, true);
        // An element the view does not have, before the view's (M2).
        for (let n = cur; cur !== end && !markerOf(cur) && !same(cur, tn); cur = skip(hy, drop(hy, cur), end, true)) {
          do n = nextOf(n);
          while (n !== end && (kindOf(n) === 3 || (kindOf(n) === 8 && !markerOf(n))));
          if (n === end || markerOf(n) || !same(n, tn)) break;
        }
      }
      if (make || cur === end || markerOf(cur) || !same(cur, tn)) {
        // M3: a mismatched element is rebuilt, M4: a missing one created (RD1c: `cur` is a later sibling's).
        const old = make || cur === end || markerOf(cur) || later(tn, cur) ? null : cur;
        const el = create(cloneOf(tn, false), make ? 0 : old ? 1 : 2);
        // HT1: a template's children are in its content.
        const cs = childrenOf(contentOf(tn));
        for (let k = 0; k < cs.length; k++) adoptNode(cs[k], [...path, k], base, t, contentOf(el), null, null, hy, true);
        if (old) {
          cur = nextOf(old);
          removeNode(old);
        }
        return cur;
      }
      hy.elements++;
      hy.adopted.push([at(cur), tn, r === undefined ? -1 : base + r]);
      if (hy.dirty.has(cur)) hy.controls.push([cur, [...hy.stack]]);
      const raw = nsOf(cur) === HTML_NS && TEXT_ONLY.has(nameOf(cur));
      hy.raw += raw;
      const into = contentOf(cur);
      let c = firstOf(into);
      const cs = childrenOf(contentOf(tn));
      for (let k = 0; k < cs.length; k++) c = adoptNode(cs[k], [...path, k], base, t, into, c, null, hy, false);
      hy.raw -= raw;
      // The rest goes (M2); a textarea's server text is its default value (SSR4). The content of a
      // static part is in the page only.
      if (nameOf(cur) !== 'textarea' && !hasAttr(cur, STATIC)) while (c) c = drop(hy, c);
      return nextOf(cur);
    }
    const h = base + r;
    // Static text, or a text hole (its value is the start of the server text; the first update
    // writes it). M1: a text that differs is the view's then. An empty value has no node.
    const v = kind === 3 ? tn.data : hy.texts.get(h);
    if (v !== undefined) {
      const node = () => (kind === 3 ? document.createTextNode(v) : document.createComment(''));
      if (make || v === '') return create(node(), 0), cur;
      cur = skip(hy, cur, end, false);
      if (cur === end || kindOf(cur) !== 3) return create(node(), 2), cur;
      if (!cur.data.startsWith(v)) {
        if (kind === 3) cur.data = v;
      } else if (cur.data.length > v.length) cur.splitText(v.length);
      at(cur);
      return nextOf(cur);
    }
    // A slot anchor: its children (`kids`), then the anchor after them. A region the page render
    // marks (M9) has its server nodes between its markers; its close marker is then its anchor.
    const list = hy.kids.get(h) ?? [];
    const kk = hy.raw ? undefined : hy.kinds.get(h);
    if (make || !kk) {
      // D14: a value slot's place is on `hy.at` (not `hy.stack`: J6 is for the regions) while its blocks are adopted.
      const place = hy.places.get(h);
      if (place) hy.at.push(place);
      for (const c of list) cur = adoptBlock(c, parent, cur, end, hy, make);
      if (place) hy.at.pop();
      nodes[h] = insertIn(parent, document.createComment(''), cur);
      return cur;
    }
    const g = { repaired: false };
    hy.stack.push(g);
    // The first marker from `cur`, and when it opens this region, its pair (the markers of the
    // regions in it on a stack).
    let m = cur;
    while (m !== end && !markerOf(m)) m = nextOf(m);
    let close = null;
    if (m !== end && m.data === 'boink:' + kk)
      for (let n = nextOf(m), depth = 0; n !== end; n = nextOf(n)) {
        const d = markerOf(n);
        if (!d) continue;
        if (d[0] !== '/') depth++;
        else if (depth > 0) depth--;
        else {
          if (d === '/boink:' + kk) close = n;
          break;
        }
      }
    if (close) {
      // Foreign nodes before it go (M2); the open marker goes, the close one is the anchor.
      while (cur !== m) cur = drop(hy, cur);
      cur = nextOf(m);
      removeNode(m);
      for (const c of list) cur = adoptBlock(c, parent, cur, close, hy, false);
      // The server's rows after the view's go (M2, M8).
      while (cur !== close) cur = drop(hy, cur, true);
      close.data = '';
      nodes[h] = close;
      hy.stack.pop();
      return nextOf(close);
    }
    // A missing, broken or unpaired marker: the region is made again (M9), and J6 holds in it.
    for (const o of hy.stack) o.repaired = true;
    // Its close marker only: its server nodes end there. Its open marker only: they are the rest.
    // No marker of its own: the server nodes stay for the view's nodes after it.
    if (m !== end && m.data === '/boink:' + kk) {
      while (cur !== m) cur = drop(hy, cur);
      cur = drop(hy, m);
    } else if (m !== end && m.data === 'boink:' + kk) while (cur !== end) cur = drop(hy, cur);
    for (const c of list) {
      const all = childrenOf(parent);
      const before = cur ? prevOf(cur) : all[all.length - 1] ?? null;
      adoptBlock(c, parent, cur, end, hy, true);
      for (let n = before ? nextOf(before) : firstOf(parent); n !== cur; n = nextOf(n)) if (kindOf(n) !== 8) repair(hy, 2, n);
    }
    nodes[h] = insertIn(parent, document.createComment(''), cur);
    hy.stack.pop();
    return cur;
  }

  // ---- subscriptions ----

  function fire(block, index, data) {
    if (painting) return;
    if (guarded(() => x.fire(...two(block), index, ...writeStr(data)))) apply();
  }

  // Block handle `b` as the two words of an export's arguments: low, high.
  function two(b) {
    return [b >>> 0, (b / 4294967296) | 0];
  }

  // ---- key events (KE1) ----

  // The platform of the shortcut modifier: Command on Apple, Control elsewhere. iPadOS reports
  // a Mac platform, and its shortcuts use Command too. `userAgentData` is Chromium only.
  const apple = /^(Mac|iPhone|iPad|iPod)/i.test(navigator.userAgentData?.platform || navigator.platform || '');
  // The Latin blocks at or above U+0370 (Unicode Blocks.txt); below it every letter is Latin or IPA.
  const latin = (c) => (c >= 0x1e00 && c <= 0x1eff) || (c >= 0x2c60 && c <= 0x2c7f) || (c >= 0xa720 && c <= 0xa7ff) || (c >= 0xab30 && c <= 0xab6f) || (c >= 0xff00 && c <= 0xffef) || (c >= 0x10780 && c <= 0x107bf) || (c >= 0x1df00 && c <= 0x1dfff);
  // A key event of an IME composition: no handler and no key subscription sees it (MDN keydown).
  const composingKey = (e) => e.isComposing || e.keyCode === 229;
  // The event data of a key event, the wire KE1: key, a tab, code, a tab, one flag byte '@' plus
  // the bits 1 primary, 2 shift, 4 alt, 8 secondary, 16 repeat (Html.key_data). The key rule:
  // the platform map; AltGraph (off Apple) clears primary and alt; while primary or secondary is
  // down, a non-Latin letter on a letter key gives the US letter of `code`, the digit row with
  // Shift up gives its digit, and a Latin letter is lower case. Otherwise `key` is the W3C value.
  function keyData(e) {
    const altgraph = !apple && e.getModifierState?.('AltGraph');
    const primary = !altgraph && (apple ? e.metaKey : e.ctrlKey);
    const secondary = apple ? e.ctrlKey : e.metaKey;
    const alt = !altgraph && e.altKey;
    let k = e.key;
    if (primary || secondary) {
      const c = k.codePointAt(0) ?? 0;
      const one = k.length === (c > 0xffff ? 2 : 1);
      if (one && c >= 0x370 && !latin(c) && /^Key[A-Z]$/.test(e.code)) k = e.code[3].toLowerCase();
      else if (!e.shiftKey && /^Digit[0-9]$/.test(e.code)) k = e.code[5];
      else if (one && c < 0x370) {
        const l = k.toLowerCase();
        if (l.length === 1) k = l;
      }
    }
    const f = (primary ? 1 : 0) | (e.shiftKey ? 2 : 0) | (alt ? 4 : 0) | (secondary ? 8 : 0) | (e.repeat ? 16 : 0);
    return `${k}\t${e.code}\t${String.fromCharCode(64 + f)}`;
  }

  // ---- shortcuts (`<boink:key event="shortcut">`) ----

  // The bits of `keyData`'s flag byte that a modifier of shortcut.zig needs. `mod` is primary;
  // `ctrl` is the Control key (primary off Apple, secondary on Apple), `cmd` the other one.
  const MOD_BITS = { mod: 1, ctrl: apple ? 8 : 1, cmd: apple ? 1 : 8, alt: 4, shift: 2 };
  // The keys of shortcut.zig that match the physical key (`code`), so on every keyboard layout.
  const CODE_WORDS = { Space: 'space', Minus: 'minus', Equal: 'equal', Comma: 'comma', Period: 'period', Slash: 'slash', Semicolon: 'semicolon', Quote: 'quote', Backquote: 'backquote', Backslash: 'backslash', BracketLeft: 'bracket_left', BracketRight: 'bracket_right' };
  // The key of a key event as shortcut.zig names it: a Latin letter by the key it types, a
  // digit and punctuation by `code`.
  function keyWord(e, key) {
    if (/^[a-z]$/i.test(key)) return key.toLowerCase();
    if (/^Digit[0-9]$/.test(e.code)) return e.code[5];
    if (Object.hasOwn(CODE_WORDS, e.code)) return CODE_WORDS[e.code];
    // Option on a Mac types another character: the letter is that of `code`.
    if (e.altKey && /^Key[A-Z]$/.test(e.code)) return e.code[3].toLowerCase();
    return key.replace(/^Arrow/, '').replace(/^Page(?=.)/, 'page_').toLowerCase();
  }
  // An element that takes text: a shortcut with no `mod`, `ctrl`, `cmd` or `alt` is typing there.
  const takesText = (n) => n.isContentEditable || n.localName === 'textarea' || (n.localName === 'input' && !/^(button|checkbox|radio|range|color|file|image|reset|submit)$/.test(n.type));

  // The keydown listener of `shortcuts` (canonical: `mod+shift+k`): `go` gets the one that
  // matches, whose default action is prevented. `repeat`: '1' to also give the repeats.
  function shortcutListener([repeat, ...shortcuts], go) {
    const wanted = shortcuts.map((text) => {
      const mods = text.split('+');
      const word = mods.pop();
      return { text, word, bits: mods.reduce((bits, m) => bits | MOD_BITS[m], 0) };
    });
    return (e) => {
      if (composingKey(e)) return;
      const data = keyData(e);
      const bits = data.charCodeAt(data.length - 1) & 15;
      const word = keyWord(e, data.slice(0, data.indexOf('\t')));
      const hit = wanted.find((w) => w.bits === bits && w.word === word);
      if (!hit || (!(bits & ~MOD_BITS.shift) && takesText(e.composedPath()[0]))) return;
      e.preventDefault();
      if (!e.repeat || repeat === '1') go(hit.text);
    };
  }

  const currentUrl = () => location.pathname + location.search + location.hash;

  // Start a source. Returns its stop function.
  function startSub(block, index, kind, arg) {
    const go = (data) => fire(block, index, data);
    // A value with a change event on each of `sources` ([target, type]): sent after the update
    // that mounts the node, then on each change, only when it differs from the last one sent.
    const follow = (read, sources) => {
      let sent;
      const send = () => {
        const value = String(read());
        if (value !== sent) go((sent = value));
      };
      for (const [target, type] of sources) target.addEventListener(type, send);
      const stop = () => {
        for (const [target, type] of sources) target.removeEventListener(type, send);
      };
      mounted.push([`${block}:${index}`, stop, send]);
      return stop;
    };
    switch (kind) {
      case 'every': {
        const h = setInterval(() => go(String(Date.now())), Number(arg));
        return () => clearInterval(h);
      }
      case 'window': {
        // `EVENT|PATH`: the handler reads that part of the event, as JSON.
        const [type, path] = arg.split('|');
        const target = DOCUMENT_EVENTS.test(type) ? document : window;
        // KE1: a key of a composition reaches no window subscription.
        const f = (e) => {
          if (e.type.startsWith('key') && composingKey(e)) return;
          if (path) go(json(path.split('.').reduce((o, k) => o?.[k], e) ?? null) ?? 'null');
          else go(e.type.startsWith('key') ? e.key : '');
        };
        target.addEventListener(type, f);
        return () => target.removeEventListener(type, f);
      }
      case 'key': {
        // arg: `shortcut`, repeat flag and shortcuts; or event, prevent flag and keys (an empty
        // list matches all keys), split by newlines.
        let [event, ...rest] = arg.split('\n');
        let f;
        if (event === 'shortcut') {
          event = 'keydown';
          f = shortcutListener(rest, go);
        } else {
          const [prevent, ...keys] = rest;
          f = (e) => {
            if (composingKey(e)) return;
            const data = keyData(e);
            if (keys.length > 0 && !keys.includes(data.slice(0, data.indexOf('\t')))) return;
            if (prevent === '1') e.preventDefault();
            go(data);
          };
        }
        document.addEventListener(event, f);
        return () => document.removeEventListener(event, f);
      }
      case 'port': {
        const id = `${block}:${index}`;
        if (arg === 'boink.nav') nav();
        if (!ports.has(arg)) ports.set(arg, new Map());
        ports.get(arg).set(id, go);
        return () => ports.get(arg).delete(id);
      }
      // Another tab changed the key (`View.persist`, arg `AREA\tKEY`): an empty event.
      case 'storage': {
        // Only the subscribed area is read, and a blocked area (the read throws) gets no events.
        const area = () => {
          try {
            return +arg[0] ? sessionStorage : localStorage;
          } catch {}
        };
        const f = (e) => e.storageArea === area() && (!e.key || e.key === storagePrefix + arg.slice(2)) && go('');
        addEventListener('storage', f);
        return () => removeEventListener('storage', f);
      }
      // A task node (`View.task`): its handler starts the task after this update. The
      // host cancels the task when the node's block goes, so there is nothing to stop.
      case 'task':
        starts.push([block, index, arg.trim()]);
        return () => {};
      // A media preference (`Html.on_scheme`): arg is the feature, then its keywords, split by
      // newlines; the last is the default. The matching keyword is sent.
      case 'media': {
        const [feature, ...values] = arg.split('\n');
        const lists = values.map((v) => matchMedia(`(${feature}: ${v})`));
        return follow(() => values[lists.findIndex((l) => l.matches)] ?? values.at(-1), lists.map((l) => [l, 'change']));
      }
      // `<boink:match query>`: any media query, true while it holds.
      case 'match': {
        const list = matchMedia(arg);
        return follow(() => list.matches, [[list, 'change']]);
      }
      // `<boink:status of>`: a fact of the page.
      case 'status':
        if (arg === 'online') return follow(() => navigator.onLine, [[window, 'online'], [window, 'offline']]);
        if (arg === 'visible') return follow(() => document.visibilityState === 'visible', [[document, 'visibilitychange']]);
        return follow(() => document.hasFocus(), [[window, 'focus'], [window, 'blur']]);
      // `<boink:listen>`: effects.js runs the stream of `arg` and gives its stop function.
      case 'js': {
        const stop = streams('effects', 0, 0, arg, go);
        return () => stop.then((f) => f.call?.());
      }
      // `<boink:region>` and `<boink:paste>`: the add-on calls `go` and gives its stop function.
      case 'boink:core.Region':
      case 'paste': {
        const stop = streams(kind === 'paste' ? 'paste' : 'region', 0, go);
        return () => stop.then((f) => f.call?.());
      }
      // The frame clock (`Html.on_frame`, docs/ANIMATION_DESIGN.md 5.4, 8.7): on each animation
      // frame while the node is mounted, the frame time in ms (the rAF time stamp). After its
      // UNSUB (also one in the update that this frame's handler makes) no frame is asked for.
      case 'frame': {
        let on = true;
        let h;
        const tick = (t) => {
          go(String(t));
          if (on) h = requestAnimationFrame(tick);
        };
        h = requestAnimationFrame(tick);
        return () => {
          on = false;
          cancelAnimationFrame(h);
        };
      }
      case 'title': {
        const t = gone || [];
        t[0] = arg;
        gone || titles.push(t);
        showTitle();
        return () => {
          t.length = 0;
          gone = t;
        };
      }
      // `<boink:leave>` (RT11): router.js counts the guard by its level (the arg) while it is mounted.
      case 'leave': {
        const o = addons.router().then((m) => m.leave(arg));
        return () => o.then((f) => f());
      }
      // `range` (the rows in view of a lazy each): the lazy each fires its handler; no other kind is unknown.
      default:
        return () => {};
    }
  }

  // Send `value` to the listeners of port `name`. An unknown name does nothing.
  function sendPort(name, value) {
    for (const go of [...(ports.get(name)?.values() ?? [])]) go(String(value));
  }

  // ---- effects ----

  function inlineBytes(w, i) {
    const len = w[i++];
    const start = ((w.byteOffset >> 2) + i) * 4;
    return [new Uint8Array(x.memory.buffer, start, len).slice(), i + ((len + 3) >> 2)];
  }

  // Read the effect queue (layout in host.zig, "Effects").
  function readEffects() {
    const n = x.effects_len();
    if (n === 0) return [];
    const p = x.effects_ptr();
    const w = new Uint32Array(x.memory.buffer, p, n);
    const out = [];
    let i = 0;
    const text = () => {
      let v;
      [v, i] = inline(w, i);
      return v;
    };
    const u64 = () => w[i++] + w[i++] * 4294967296;
    while (i < n) {
      const code = w[i++];
      const e = { code };
      if (code === 3 || code === 5 || (code >= 15 && code <= 17)) e.id = w[i++];
      if (code === 3) Object.assign(e, { key: text(), ms: u64() });
      else if (code === 5) {
        Object.assign(e, { kind: w[i++], num: u64(), text: text() });
        [e.data, i] = inlineBytes(w, i);
      } else if (code === 12) Object.assign(e, { name: text(), value: text() });
      else if (code === 4) Object.assign(e, { text: text(), scope: u64() });
      else if (code >= 15 && code <= 17) e.task = w[i++];
      else if (code !== 18) e.text = text();
      out.push(e);
    }
    x.effects_clear();
    return out;
  }

  function writeBytes(b) {
    const p = x.js_alloc(b.length);
    u8().set(b, p);
    return [p, b.length];
  }

  // Replies. The host drops a reply when its block is gone.
  function replyTime(id) {
    if (guarded(() => x.reply_time(id, Date.now()))) apply();
  }
  function replyCall(id, status, text = '', body = new Uint8Array(), num = 0) {
    if (guarded(() => x.reply_call(id, status, num >>> 0, Math.floor(num / 4294967296), ...writeStr(text), ...writeBytes(body)))) apply();
  }

  // Storage (70 get, 71 set, 72 remove, 73 keys, 74 get and 75 set bytes (base64 text), 76 clear
  // the app's keys, 77 ask for durable storage (a promise); `num` 1 the session area; keys under
  // the mount option `storagePrefix`). An answer [status, text, body, num]: 7 missing, 8 over
  // the quota.
  function store(k, num, text, data) {
    const key = storagePrefix + text;
    try {
      // Read inside `try`: the property throws when the browser blocks site data.
      const s = num ? sessionStorage : localStorage;
      if (k === 77) return navigator.storage.persist().then((g) => [200, '', , +g], (err) => [6, String(err)]);
      if (k === 70 || k === 74) {
        const v = s[key];
        return v == null ? [7] : k < 71 ? [200, v] : [200, '', Uint8Array.from(atob(v), (c) => c.charCodeAt(0))];
      }
      if (k === 71) s[key] = decoder.decode(data);
      else if (k === 75) s[key] = btoa(Array.from(data, (c) => String.fromCharCode(c)).join(''));
      else if (k === 72) delete s[key];
      else {
        const keys = Object.keys(s).filter((n) => n.startsWith(storagePrefix));
        if (k === 76) keys.forEach((n) => delete s[n]);
        else return [200, '', encoder.encode(keys.map((n) => n.slice(storagePrefix.length)).sort().join('\n'))];
      }
      return [200];
    } catch (err) {
      console.error(`boink: storage: ${err}`);
      return [err.name === 'QuotaExceededError' ? 8 : 6, err.name === 'InvalidCharacterError' ? 'not base64' : String(err)];
    }
  }

  // `n` random bytes (kind 4): 6 over the 65536 that one call of the browser takes.
  const random = (n) => (n > 65536 ? [6] : [200, '', crypto.getRandomValues(new Uint8Array(n))]);

  // The clipboard (40 read, 41 write `text`): 7 no text, 5 refused, 3 no clipboard here. It
  // starts in the caller's turn, so a write from a handler is inside the user's gesture.
  async function clipboard(k, text) {
    try {
      if (k === 41) return await navigator.clipboard.writeText(text), [200];
      const got = await navigator.clipboard.readText();
      return got ? [200, got] : [7];
    } catch (err) {
      if (err.name === 'NotAllowedError') return [5];
      return [3, navigator.clipboard ? String(err) : 'the clipboard needs https or localhost'];
    }
  }

  // `Os.announce!` (188), `MODE\0TEXT`: one hidden live region per mode, made on first use. The
  // text comes later: a screen reader says a change of a region that it knows already.
  const regions = {};
  function announce(v) {
    const [mode, text] = v.split('\0');
    const el = (regions[mode] ||= document.body.appendChild(document.createElement('div')));
    el.setAttribute('aria-live', mode);
    el.style.cssText = 'position:fixed;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)';
    el.textContent = '';
    setTimeout(() => (el.textContent = text), 100);
  }

  // The body of the directive `boink-file`: the picked file `ID`, or its part `ID\tSTART\tLEN`.
  function fileBody(v) {
    const [id, at, len] = v.split('\t');
    const f = files.get(+id);
    return len === undefined ? f : f?.slice(+at, +at + +len);
  }

  // A picked file `num` (80 read, `text` "START\tLEN" a range or ""; 81 digest, `text` "ALG" or
  // "ALG\tSTART\tLEN"; 82 save, `num` 0 the body; 83 release; 84 a `blob:` URL). An answer,
  // or a promise of one for 80 and 81.
  function pickedFile(k, num, text, data) {
    const f = files.get(num);
    if (k === 82) {
      if (num && !f) return [4];
      const a = document.createElement('a');
      a.href = URL.createObjectURL(f || new Blob([data]));
      a.download = text;
      a.click();
      setTimeout(() => URL.revokeObjectURL(a.href));
      return [200, text];
    }
    if (!f) return [4];
    if (k === 83) {
      URL.revokeObjectURL(f.url);
      files.delete(num);
      return [200];
    }
    if (k === 84) return [200, (f.url ||= URL.createObjectURL(f))];
    const range = text.split('\t');
    const alg = k === 81 && range.shift();
    const [at, len] = range.length === 2 ? range.map(Number) : [0, f.size];
    if (!text && f.size > 268435456) return [8, '', undefined, f.size];
    return f
      .slice(at, at + len)
      .arrayBuffer()
      .then((b) => (alg ? crypto.subtle.digest(alg, b) : b))
      .then((b) => [200, '', new Uint8Array(b)], (err) => [6, String(err)]);
  }

  // A `Ctx.Effect` `Call` (kinds in docs/gpu/DESIGN.md 5.3): 4 random bytes, 6 the URL, 16 a
  // digest, 40 and 41 the clipboard, 70 to 77 storage, 80 to 84 picked files.
  function call(e) {
    const k = e.kind;
    const done = ([s, t, b, n]) => replyCall(e.id, s, t, b, n);
    if (k === 4) done(random(e.num));
    else if (k === 6) done([200, currentUrl()]);
    else if (k === 40 || k === 41)
      clipboard(k, e.text).then((a) => {
        // `Clipboard.copy!` reads no answer: a failed write shows in the console only.
        if (k === 41 && a[0] !== 200) console.error(`boink: clipboard: ${a[1] || 'the write was refused'}`);
        done(a);
      });
    else if (k === 16) crypto.subtle.digest(e.text, e.data).then((h) => done([200, '', new Uint8Array(h)]), () => done([6]));
    else if ((k >= 70 && k <= 77) || (k >= 80 && k <= 84)) Promise.resolve((k < 80 ? store : pickedFile)(k, e.num, e.text, e.data)).then(done);
    else done([3, `not on the web: kind ${k}`]);
  }

  function dropKeyed(key) {
    const t = keyed.get(key);
    if (!t) return;
    clearTimeout(t.handle);
    keyed.delete(key);
    x.drop_reply(t.id);
  }

  // `call`: `show_modal!` or `close_modal!`, for the warning.
  function dialog(selector, call) {
    const el = document.querySelector(selector);
    if (typeof el?.showModal === 'function') return el;
    tell(`${call}: ${el ? 'not a <dialog>:' : 'no element matches'} "${selector}"`);
    return null;
  }

  // Effects read from the host and not run yet. Reading them also files task effects at
  // once (`fileEffect`): a spawned child and a defer belong to the scope that is
  // current when they are made, so `Task.scope!` reads the queue before it opens or
  // closes a scope.
  const queued = [];
  function drainEffects() {
    for (const e of readEffects()) if (fileEffect(e)) queued.push(e);
  }

  // Spawn 17: a child of the task in its current scope. Defer 16: a defer of the task's
  // current scope (of a task that ended: it applies now, in `runEffects`). False when done.
  function fileEffect(e) {
    const t = ioTasks.get(e.task);
    if (e.code === 17) {
      if (t) {
        const c = (e.child = newTask(e.id, t));
        t.scopes.at(-1).children.push(c);
        spawned.set(e.id, c);
      }
      else x.drop_reply(e.id);
      return !!t;
    }
    if (e.code === 16 && t) {
      t.scopes.at(-1).defers.push(e.id);
      return false;
    }
    return true;
  }

  function runEffects() {
    drainEffects();
    for (const e of queued.splice(0)) {
      switch (e.code) {
        case 3:
          if (e.key === '') setTimeout(() => replyTime(e.id), e.ms);
          else {
            dropKeyed(e.key);
            const handle = setTimeout(() => (keyed.delete(e.key), replyTime(e.id)), e.ms);
            keyed.set(e.key, { handle, id: e.id });
          }
          break;
        case 4:
          dropKeyed(e.text);
          cancelKey(e.scope, e.text);
          break;
        case 5:
          call(e);
          break;
        case 8:
          console.log(e.text);
          break;
        case 12: {
          const f = outPorts.get(e.name);
          if (f) f(e.value);
          else tell(`port "${e.name}" has no handler: add export function ${e.name} to ports.js`);
          break;
        }
        case 13: {
          // The view can set `open` first. close() here would send a close event.
          const d = dialog(e.text, 'show_modal!');
          if (d && !d.matches(':modal')) {
            d.open = false;
            d.showModal();
          }
          break;
        }
        case 14: {
          const d = dialog(e.text, 'close_modal!');
          // The view can remove `open` first.
          if (d && (d.open ||= d.matches(':modal'))) d.close();
          break;
        }
        case 15:
          startTask(newTask(e.id, null, ioTasks.get(e.task)));
          break;
        case 16:
          // A defer of a task that ended: it applies now.
          if (guarded(() => x.finish_task(e.id))) apply();
          break;
        case 17:
          startTask(e.child);
          break;
        case 18:
          // A task wrote: this update wakes the tasks in `when!`.
          break;
        default:
          console.error(`boink: unknown effect ${e.code}`);
      }
    }
  }

  // ---- direct-style tasks ----

  // Without JSPI an app that imports `js_wait` does not start (`restartable`, RD1a), so a task
  // here cannot wait: it runs in place. No app reaches this today: every task links `js_wait`
  // through `roc_wait`.
  const runTaskAsync = JSPI ? WebAssembly.promising(x.run_task) : async (id) => x.run_task(id);
  // Tasks not finished yet, and the errors of failed tasks, for tests: `taskErrors` the
  // inspected errors, `taskFailures` "path: error" (R12).
  let pendingTasks = 0;
  const { taskErrors, taskFailures } = life.records;
  // JS handlers of port calls (`Await.port_call!`): name -> function (value) -> string or promise.
  const portCalls = new Map([...given, ...life.calls]);

  // Running tasks: id -> task (`newTask`). A task keeps its scopes (pf.Task, R8): the
  // body scope first, then each open `Task.scope!`; a scope holds its spawned children,
  // its WebSocket connections and its defers.
  const ioTasks = new Map();
  // Spawned children by id, from `Task.spawn!` until the scope that owns them closes.
  const spawned = new Map();
  // Key tables of `latest!`/`cancel!`, one per anchor block: "anchor\nkey" -> task id.
  const taskKeys = new Map();
  // Tasks in `when!`: they wake after the next update.
  let parked = [];
  // Task nodes mounted by the update being applied: [block, index, label], started after it.
  const starts = [];
  // Subscriptions to a value (media, match, status) mounted by the update being applied: [id,
  // stop, send] (`follow` of `startSub`).
  const mounted = [];
  // The label of the task node whose starter runs now, for the task path (R12).
  let naming = '';
  let nextScope = 1;
  // R15: at most this many live tasks; a start above it is a task canceled at once. A
  // canceled task that waits this many more times is abandoned.
  const MAX_TASKS = 10000;
  const WATCHDOG_WAITS = 100;
  // R13: task work of one turn (a macrotask) runs this many ms before `yield!` gives the turn.
  const BUDGET_MS = 8;
  let turnStart = -1;

  // A scope: its children, what its end closes (`conns`: a function per WebSocket and
  // transfer), its defers.
  const scope = () => ({ id: nextScope++, children: [], conns: [], defers: [] });

  // A task: its parent (a spawned child) or its starter (a task started by a task), its
  // label for the path, its scopes, the abort of its current wait, its key table entry,
  // `status` once it ended (3: a result, 2: none) and `ended`, a promise of that.
  function newTask(id, parent, starter) {
    const t = { id, parent, prefix: parent ? pathOf(parent) : starter ? pathOf(starter) : '', label: parent ? 'spawn' : naming || (starter ? 'run' : ''), scopes: [scope()], abort: null, key: null, status: 0, waits: 0 };
    t.ended = new Promise((done) => (t.done = done));
    ioTasks.set(id, t);
    return t;
  }

  const pathOf = (t) => (t ? [t.prefix, t.label].filter((s) => s !== '').join(' > ') || 'task' : 'task');

  // Run task `t` now. Other tasks can wait at the same time.
  function startTask(t) {
    if (ioTasks.size > MAX_TASKS) {
      x.task_ctl(t.id, 1);
      console.error(`boink: more than ${MAX_TASKS} tasks: [${pathOf(t)}] canceled at once (R15)`);
    }
    pendingTasks++;
    runTaskAsync(t.id).then(
      (ok) => endTask(t, ok ? 3 : 2),
      (err) => {
        // A trap in the task (stack overflow, crash): the host gives the stack back. Its
        // tree is canceled from the root down (R14), so its ancestors unwind.
        // The engine's own stack can end before the canary: the same error as its trap.
        const e = String(err).replace(/^RangeError: Max.*/, 'RuntimeError: unreachable');
        const msg = drainLog() || e;
        const canceled = x.task_ctl(t.id, 0) !== 1;
        x.task_abort(t.id);
        let root = t;
        while (root.parent) root = root.parent;
        if (root !== t) cancelTask(root.id);
        if (canceled) {
          // R9 on the web: a canceled task that reads through an `each` item that is
          // gone traps ("stale each index"). It was canceled, so it ends quietly there
          // (its defers apply; its heap leaks), as if its read had been its last wait.
          console.warn(`boink: canceled task [${pathOf(t)}] ended at: ${msg}`);
        } else {
          taskErrors.push(e);
          taskFailures.push(`${pathOf(t)}: ${msg}`);
          console.error(`boink: task failed [${pathOf(t)}]: ${msg}`, err);
        }
        endTask(t, 2);
      },
    );
  }

  // The end of a task: its scopes close (children canceled and ended, connections
  // closed, defers applied last first; R8), its key is free; a root task's write applies,
  // a child's result stays for `Task.await!`.
  async function endTask(t, status) {
    if (t.status) return;
    t.status = -1;
    flush();
    while (t.scopes.length > 0) await closeScope(t.scopes.pop());
    ioTasks.delete(t.id);
    if (t.key !== null && taskKeys.get(t.key) === t.id) taskKeys.delete(t.key);
    t.status = status;
    if (!t.parent && status === 3 && guarded(() => x.finish_task(t.id))) apply();
    t.done();
    pendingTasks--;
  }

  async function closeScope(sc) {
    for (const c of sc.children) if (!c.status) cancelTask(c.id);
    for (const c of sc.children) await c.ended;
    for (const c of sc.children) {
      if (spawned.get(c.id) === c) spawned.delete(c.id);
      if (c.status === 3) x.drop_reply(c.id);
    }
    for (const f of sc.conns) f();
    for (let k = sc.defers.length - 1; k >= 0; k--) if (guarded(() => x.finish_task(sc.defers[k]))) apply();
  }

  // Apply what tasks wrote and started since the last update (or read their promises).
  function flush() {
    if (x.cmd_len() > 0 || x.effects_len() > 0 || queued.length > 0) apply();
    else if (check) checkPromises();
    root[WAKE]?.();
  }

  // Cancel task `id` and its descendants (R6). Its wait gives status 2 at once.
  function cancelTask(id) {
    const t = ioTasks.get(id);
    if (!t) return;
    if (x.task_ctl(id, 1) === 0) t.abort?.();
    for (const sc of t.scopes) for (const c of sc.children) if (!c.status) cancelTask(c.id);
  }

  function cancelKey(anchor, key) {
    const k = `${anchor}\n${key}`;
    const id = taskKeys.get(k);
    if (id === undefined) return;
    taskKeys.delete(k);
    cancelTask(id);
  }

  // Kind 17: the task with this key in the task's key table is canceled, and this task takes the
  // key. `first` (`num` 1, `first!`): the task with the key keeps it, and this one gets 7 (an
  // entry leaves the table at a cancel by key, and at its task's end).
  function takeKey(task, key, first) {
    const k = `${x.task_ctl(task, 2)}\n${key}`;
    const old = taskKeys.get(k);
    if (old !== undefined && old !== task) if (first) return 7; else cancelTask(old);
    taskKeys.set(k, task);
    const t = ioTasks.get(task);
    if (t) {
      t.key = k;
      t.label = key;
    }
  }

  // An `Io.Answer` for `Io.of_task`: body, text, num (8 bytes) and the text length (4 bytes), little endian.
  function answer(out, status, text = '', num = 0, body = new Uint8Array()) {
    const t = encoder.encode(text);
    const b = new Uint8Array(body.length + t.length + 12);
    b.set(body);
    b.set(t, body.length);
    const v = new DataView(b.buffer);
    v.setBigUint64(body.length + t.length, BigInt(Math.max(0, Math.floor(num))), true);
    v.setUint32(body.length + t.length + 8, t.length, true);
    writeOut(out, b);
    return status;
  }

  function writeOut(out, b) {
    if (b.length === 0) return;
    const [p, l] = writeBytes(b);
    new Uint32Array(x.memory.buffer, out, 2).set([p, l]);
  }

  // An `Io.call!` of task `task` (wait kind 100 + k; kinds in docs/gpu/DESIGN.md 5.3).
  // The kinds that do not wait come through `js_io` (a plain import: the task does not
  // suspend, and `task` is NONE outside a task) and give a number; the others through
  // `js_wait` (JSPI) and give a promise.
  function ioCall(kind, num, ap, al, cp, cl, out, task) {
    const live = x.task_ctl(task, 0) === 1;
    const k = kind - 100;
    const text = str(ap, al);
    const bytes = () => u8().slice(cp, cp + cl);
    // Worker submit (140), cancel (142) and service close (151), `Asset.close!` (147),
    // `Audio.free!` (155) and `Audio.send!` (156) answer at once: the id of a job is made here, and
    // the add-on gets them in order. A canceled task still closes, frees and sends. The waits of
    // the add-ons are below.
    if ([140, 142, 147, 151, 155, 156].includes(k)) {
      const name = addonOf(k);
      // A canceled task still closes its service too (core `Worker.stream!`).
      if (!live && name == 'jobs' && k !== 151) return 2;
      const id = k === 140 ? ++jobsMade : num;
      streams(name, k, id, text, bytes(), ioTasks.get(task));
      return answer(out, 200, '', id);
    }
    // The kinds of an add-on wait as kind 1 does; not 127 (a GPU free), 188 (announce), 231 (a JS
    // handle free) and 234 (a JS stream stop), which do not wait.
    switch ((k > 77 && k < 80 || k > 104 && k != 186 && k != 187) && k != 127 && k != 188 && k != 231 && k != 234 ? 1 : k) {
      case 0:
        return 0;
      case 4: {
        const [s, , b] = random(num);
        return answer(out, s, '', 0, b);
      }
      case 5:
        return answer(out, 200, '', Date.now());
      case 18:
        return answer(out, 200, '', performance.now());
      case 10:
        // No standard input in a page: end of input.
        return 0;
      case 11:
        if (live) (num === 2 ? console.error : console.log)(text);
        return 200;
      case 12:
        cancelKey(x.task_ctl(task, 2), text);
        return 200;
      case 14: {
        const path = pathOf(ioTasks.get(task));
        taskErrors.push(text);
        taskFailures.push(`${path}: ${text}`);
        console.error(`boink: task failed [${path}]: ${text}`);
        return 200;
      }
      case 15:
      case 19:
        return 200;
      case 17:
        return (live && takeKey(task, text, num)) || 200;
      case 62: {
        // Open a scope (`Task.scope!`). The spawns and defers so far go to the old one.
        drainEffects();
        const t = ioTasks.get(task);
        if (!t) return answer(out, 3, 'Task.scope! outside a task');
        const sc = scope();
        t.scopes.push(sc);
        return answer(out, 200, '', sc.id);
      }
      case 188:
        if (live) announce(text);
        return 200;
      case 127:
        // A GPU free: no add-on yet, no handle to free.
        return streams['=gpu']?.(k, num)[0] ?? 200;
      case 231:
      case 234:
        // With no add-on yet there is no handle or stream.
        return answer(out, ...(streams['=effects']?.(k, num) ?? [4]));
      case 21:
      case 22:
      case 25:
      case 28:
        return wsNow(k, num, text, bytes(), out);
      case 70:
      case 71:
      case 72:
      case 73:
      case 74:
      case 75:
      case 76:
      case 82:
      case 83:
      case 84: {
        // A canceled task writes and saves nothing (status 2).
        if (!live && [71, 72, 75, 76, 82].includes(k)) return 2;
        const [s, t, b, n] = (k < 80 ? store : pickedFile)(k, num, text, bytes());
        return answer(out, s, t, n, b);
      }
      case 1:
      case 2:
      case 3:
      case 13:
      case 16:
      case 20:
      case 23:
      case 24:
      case 40:
      case 41:
      case 60:
      case 61:
      case 63:
      case 77:
      case 80:
      case 81:
      case 186: {
        const t = ioTasks.get(task);
        // A join, a first or a scope close needs the spawns and defers made so far.
        if (k >= 60) drainEffects();
        if (k !== 63 && !live) {
          // R15: a canceled task that keeps waiting is abandoned: it never resumes.
          if (t && ++t.waits > WATCHDOG_WAITS) {
            console.error(`boink: task abandoned [${pathOf(t)}]: canceled, and it waited ${WATCHDOG_WAITS} more times (R15)`);
            taskFailures.push(`${pathOf(t)}: abandoned`);
            endTask(t, 2);
            return new Promise(() => {});
          }
          return 2;
        }
        queueMicrotask(flush);
        return ioWait(t, task, k, num, text, bytes(), out);
      }
      default:
        return answer(out, 3, `not on the web: kind ${k}`);
    }
  }

  // True while this turn's task work has budget left (R13).
  function budgetLeft() {
    const now = performance.now();
    if (turnStart < 0) {
      turnStart = now;
      setTimeout(() => (turnStart = -1));
    }
    return now - turnStart < BUDGET_MS;
  }

  // A wait of an instance that ended never ends: its task never resumes (KT6).
  const alive = (v) => (life.dead ? never() : v);

  // A kind that waits. Canceling the task aborts it: status 2 (a scope close goes on).
  async function ioWait(t, task, k, num, text, c, out) {
    const ac = new AbortController();
    let canceled = false;
    const stop = new Promise((done) => {
      if (t) t.abort = () => ((canceled = true), ac.abort(), done());
    });
    let status = 200;
    let body = new Uint8Array();
    let rtext = '';
    let rnum = 0;
    try {
      // `Print.page!`: after this turn's patches, and outside the wasm that asked.
      if (k === 186) await sleep(0), print();
      // No add-on has these: desktop, folders, TCP and SQLite are not on the web.
      else if (k > 179 && k < 230 && k != 200) [status, rtext] = [3, 'not on the web'];
      else if (k > 77 && k < 80 || k > 104) [status, rtext = '', body = new Uint8Array(), rnum = 0] = await Promise.race([streams(addonOf(k), k, num, text, c, t, ac), stop.then(() => [2])]);
      else if (k === 2) await Promise.race([sleep(num), stop]);
      else if (k === 3) {
        if (!budgetLeft()) await Promise.race([sleep(0), stop]);
      } else if (k === 13) await Promise.race([new Promise((done) => parked.push(done)), stop]);
      else if (k === 16) body = new Uint8Array(await crypto.subtle.digest(text, c));
      else if (k === 40 || k === 41) [status, rtext = ''] = await Promise.race([clipboard(k, text), stop.then(() => [2])]);
      else if (k === 60) {
        // Join a child: 3 when it gave a result, 2 when not (or this task was canceled).
        const ch = spawned.get(num);
        if (ch && !(ch.status > 0)) await Promise.race([ch.ended, stop]);
        status = ch && ch.status === 3 ? 3 : 2;
      } else if (k === 61) {
        // The first of these children to end: its index.
        const ids = text.split(',').map(Number);
        const over = () => ids.findIndex((id) => !(spawned.get(id)?.status <= 0));
        if (over() < 0) await Promise.race([...ids.map((id) => spawned.get(id).ended), stop]);
        rnum = Math.max(0, over());
      } else if (k === 63) {
        // Close the scope `num` (and any left open inside it).
        if (t) {
          const at = t.scopes.findIndex((sc) => sc.id === num);
          while (at >= 0 && t.scopes.length > at) await closeScope(t.scopes.pop());
        }
        canceled = false;
      } else if (k > 76 && k < 82) [status, rtext = '', body = new Uint8Array(), rnum = 0] = await Promise.race([(k < 80 ? store : pickedFile)(k, num, text), stop.then(() => [2])]);
      else if (k === 20) return alive(await wsConnect(t, num, text, out, stop));
      else if (k === 23 || k === 24) return alive(await wsReceive(num, k === 24 ? Number(text) : -1, out, stop));
      else {
        // "METHOD URL\nname\tvalue..." (repeated names kept); a `boink-` name is a directive
        // for the host, never a header (core Http, H6): `boink-max-bytes` the body limit,
        // `boink-file` the picked file (or a part of it) that is the body, `boink-credentials` and
        // `boink-redirect` fetch's options, `boink-init` (JSON) the other fetch options, spread
        // first so they never replace these. The answer: status 4 for an opaque response
        // (no-cors, a manual redirect), else the headers and `boink-url` the final URL.
        const [first, ...lines] = text.split('\n');
        const sp = first.indexOf(' ');
        const headers = [];
        const d = {};
        for (const line of lines) {
          const [n, ...v] = line.split('\t');
          if (n.startsWith('boink-')) d[n.slice(6)] = v.join('\t');
          else if (v.length) headers.push([n, v.join('\t')]);
        }
        const opts = { ...(d.init && JSON.parse(d.init)), method: first.slice(0, sp), headers, credentials: d.credentials, redirect: d.redirect, signal: ac.signal, body: d.file ? fileBody(d.file) : c.length ? c : null };
        if (d.file && !opts.body) throw (rtext = 'no such file');
        let late = false;
        const timer = num > 0 ? setTimeout(() => ((late = true), ac.abort()), num) : null;
        try {
          const r = await fetch(first.slice(sp + 1), opts);
          const buf = new Uint8Array(await r.arrayBuffer());
          if (buf.length > d['max-bytes']) [status, rtext] = [0, 'BodyTooLarge'];
          else [status, rtext, body] = [r.type[0] == 'o' ? 4 : r.status, [...r.headers, ['boink-url', r.url]].map(([n, v]) => `${n}\t${v}`).join('\n'), buf];
        } catch (e) {
          [status, rtext] = [late ? 1 : 0, e && e.message ? e.message : String(e)];
        } finally {
          clearTimeout(timer);
        }
      }
    } catch {
      status = 0;
    } finally {
      if (t) t.abort = null;
    }
    if (life.dead) return never();
    if (k !== 63 && (canceled || x.task_ctl(task, 0) !== 1)) return answer(out, 2);
    return answer(out, status, rtext, rnum, body);
  }

  // ---- WebSockets (pf.WebSocket; kinds 20 to 28 of docs/gpu/DESIGN.md 5.3) ----

  // Open connections: id -> { ws, queue: messages, wake: wakes a receiver, closed: the
  // closure once it ended, us: we closed it, max: the message limit }.
  const sockets = new Map();
  let nextSocket = 1;

  // Kind 20: "url\nprotocols", the message limit. 200 and the id, owned by the current scope.
  async function wsConnect(t, max, text, out, stop) {
    const [url, protos] = text.split('\n');
    let ws;
    try {
      const u = new URL(url, location.href);
      if (u.protocol === 'http:' || u.protocol === 'https:') u.protocol = u.protocol === 'http:' ? 'ws:' : 'wss:';
      ws = new WebSocket(u.href, protos ? protos.split(',') : []);
    } catch (e) {
      return answer(out, 0, `connect failed: ${e && e.message ? e.message : e}`);
    }
    ws.binaryType = 'arraybuffer';
    const s = { ws, queue: [], wake: null, closed: null, us: false, max };
    const opened = await Promise.race([
      new Promise((done) => {
        ws.onopen = () => done(1);
        ws.onclose = () => done(0);
      }),
      stop.then(() => 2),
    ]);
    if (opened !== 1) {
      ws.onclose = null;
      if (opened === 2) ws.close();
      return answer(out, opened === 2 ? 2 : 0, 'connect failed');
    }
    const id = (s.id = nextSocket++);
    sockets.set(id, s);
    ws.onmessage = (e) => {
      const n = typeof e.data === 'string' ? encoder.encode(e.data).length : e.data.byteLength;
      if (n > s.max) {
        // A longer message fails the connection with 1009 (roc-websocket's limit).
        s.us = true;
        ws.close();
        s.closed = { code: 1009, reason: 'message too big', clean: 0, by: 1 };
      } else s.queue.push(e.data);
      s.wake?.();
    };
    ws.onclose = (e) => {
      s.closed ??= { code: e.code, reason: e.reason, clean: e.wasClean ? 1 : 0, by: s.us ? 1 : e.code === 1006 ? 2 : 0 };
      s.wake?.();
    };
    t?.scopes.at(-1)?.conns.push(() => (wsClose(s, 1000, 'scope ended'), sockets.delete(s.id)));
    return answer(out, 200, ws.protocol, id);
  }

  const wsClosed = (out, c) => answer(out, 3, c.reason, c.code, new Uint8Array([c.clean, c.by]));

  // Kinds 23, 24 (within `ms`): the next message (1 text, 2 binary), the closure, or 7 timed out.
  async function wsReceive(id, ms, out, stop) {
    const s = sockets.get(id);
    if (!s) return wsClosed(out, { code: 1006, reason: '', clean: 0, by: 2 });
    let late = false;
    const timer = ms >= 0 ? new Promise((done) => setTimeout(() => ((late = true), done()), ms)) : null;
    let canceled = false;
    stop.then(() => (canceled = true));
    for (;;) {
      if (s.queue.length > 0) {
        const m = s.queue.shift();
        return typeof m === 'string' ? answer(out, 200, m, 1) : answer(out, 200, '', 2, new Uint8Array(m));
      }
      if (s.closed) return wsClosed(out, s.closed);
      await Promise.race([new Promise((done) => (s.wake = done)), stop, ...(timer ? [timer] : [])]);
      s.wake = null;
      // A canceled or timed-out receive loses nothing: the message stays queued.
      if (canceled) return answer(out, 2);
      if (late && s.queue.length === 0 && !s.closed) return answer(out, 7);
    }
  }

  // Kinds that do not wait: 21 send text, 22 binary, 25 close ("code", reason), 28 buffered amount.
  function wsNow(k, id, text, bytes, out) {
    const s = sockets.get(id);
    if (!s || s.closed) return wsClosed(out, s ? s.closed : { code: 1006, reason: '', clean: 0, by: 2 });
    if (k === 28) return answer(out, 200, '', s.ws.bufferedAmount);
    if (s.ws.readyState !== WebSocket.OPEN) return answer(out, 4);
    if (k === 25) {
      try {
        s.ws.close(Number(text), decoder.decode(bytes));
      } catch (e) {
        return answer(out, 8, `${text}: ${e && e.message ? e.message : e}`);
      }
      s.us = true;
      return 200;
    }
    s.ws.send(k === 21 ? text : bytes);
    return 200;
  }

  // The end of the scope that owns a connection.
  function wsClose(s, code, reason) {
    if (s.closed || s.ws.readyState >= WebSocket.CLOSING) return;
    s.us = true;
    s.ws.close(code, reason);
  }

  // The import of a wait (kinds in packages/core/Await.roc; 100 and up: `Io` calls,
  // `ioCall`). It reads the arguments first: they can be on the stack of the task,
  // which other calls use while it waits. Then it writes the body with js_alloc,
  // puts [ptr, len] at `out` (on the heap) and gives the status. It never throws.
  function wait(kind, num, ap, al, bp, bl, cp, cl, out, task) {
    if (kind >= 100) return ioCall(kind, num, ap, al, cp, cl, out, task);
    return awaitWait(kind, num, ap, al, bp, bl, cp, cl, out);
  }

  async function awaitWait(kind, num, ap, al, bp, bl, cp, cl, out) {
    const a = str(ap, al);
    const b = str(bp, bl);
    const c = u8().slice(cp, cp + cl);
    let status = 0;
    let body = new Uint8Array();
    try {
      if (kind === 1) {
        const opts = { method: a };
        if (cl > 0) opts.body = c;
        const r = await fetch(b, opts);
        body = new Uint8Array(await r.arrayBuffer());
        status = r.status;
      } else if (kind === 2) {
        await sleep(num);
        status = 200;
      } else if (kind === 3 || kind === 4) {
        const f = kind === 4 ? files.get(num) : null;
        if (kind === 3 || f) {
          body = new Uint8Array(await crypto.subtle.digest(a, kind === 3 ? c : await f.arrayBuffer()));
          status = 200;
        }
      } else if (kind === 5) {
        body = encoder.encode(String(Date.now()));
        status = 200;
      } else if (kind === 6) {
        body = encoder.encode(currentUrl());
        status = 200;
      } else if (kind === 7) {
        const f = portCalls.get(a);
        if (f) {
          body = encoder.encode(String(await f(decoder.decode(c))));
          status = 200;
        }
      }
    } catch {
      status = 0;
    }
    if (life.dead) return never();
    if (body.length > 0) {
      const [p, l] = writeBytes(body);
      new Uint32Array(x.memory.buffer, out, 2).set([p, l]);
    }
    return status;
  }

  // Print the host's log. Gives its last line (a crash message, in the check host).
  function drainLog() {
    const n = x.log_len();
    if (n === 0) return '';
    const p = x.log_ptr();
    const w = new Uint32Array(x.memory.buffer, p, n);
    let last = '';
    for (let i = 0; i + 2 < n; i += 3) console.log((last = str(w[i], w[i + 1])));
    x.log_clear();
    return last;
  }

  function writeStr(s) {
    const b = encoder.encode(s);
    const p = x.js_alloc(b.length);
    u8().set(b, p);
    return [p, b.length];
  }

  // Call into the host. On a trap, show the crash message from the log, and the instance ends
  // (KT6, `restartable`). A call into an instance that ended does nothing: false.
  function guarded(f) {
    if (life.dead) return false;
    try {
      const r = f();
      // A turn that does not refresh the view can write lines too.
      drainLog();
      // An idle frame loop (game.js) starts again after an update.
      root[WAKE]?.();
      return r;
    } catch (e) {
      try {
        drainLog();
      } catch {}
      life.trap(e);
      return false;
    }
  }

  // The handlers of a node are its property HANDLERS, and the event gives the path to the root: a
  // form field can take the place of a named property of its form (`parentNode`), not of these.
  function onEvent(e) {
    const t = e.target;
    // I1: the preedit of a composition reaches no `input` handler; its commit comes at its end.
    // A commit's own `input` after `compositionend` (Firefox, as Joy's runtime.js records) was delivered already.
    if (e.type === 'input' && (e.isComposing || composing.has(t) || (committed.has(t) && e.inputType === 'insertCompositionText'))) return;
    // KE1: a key of a composition reaches no key handler.
    if ((e.type === 'keydown' || e.type === 'keyup') && composingKey(e)) return;
    // EV2: `hover` is `pointerenter` (true) and `pointerleave` (false) of the mouse and a pen.
    const hover = e.type === 'pointerenter' || e.type === 'pointerleave';
    if (hover && e.pointerType === 'touch') return;
    const type = hover ? 'hover' : e.type;
    const path = e.composedPath();
    const from = path.slice(path.indexOf(t));
    // The handlers of a custom element run after its own listeners, which can change its value: a
    // listener that is added now is the last one of the element. Also for an event of its child.
    const near = isCustom(t) ? t : scan(from, type, e.bubbles)?.[0]?.[3];
    const run = () => {
      handle(e, type, t, from, e.bubbles);
      // G4 (R-a): a held click runs after the change of its field.
      if (e.type === 'change' && heldClick?.t === t) runHeld();
    };
    // An event that does not bubble comes to its target only.
    if (!near || !isCustom(near) || (near !== t && !e.bubbles)) return run();
    late.set(e, run);
    unlisten(near, e.type, runLate);
    listenOn(near, e.type, runLate, { once: true, signal: owned.signal });
  }
  // The events that wait for the listeners of a custom element. One that does not come to it (the
  // element stopped it) runs no handler.
  const late = new WeakMap();
  const runLate = (e) => {
    late.get(e)?.();
    late.delete(e);
  };

  // An event the runtime delivers itself (the `input` of a composition's commit, or of the
  // deletion of a canceled one; a control the user changed before the boot, JF3), on the path
  // from the field to the root.
  function deliver(t, type = 'input') {
    const path = [];
    for (let n = t; n; n = n === root ? null : parentOf(n)) path.push(n);
    handle(null, type, t, path, true);
  }

  // The handlers of `type` on `path` (the target first), nearest first: [block, handler, flags,
  // node] each, and in `.flags` their flags ORed (JF4). After a `|stop` handler none is found;
  // null when a leaving block is on the path (a leaving block is inert: its events reach no
  // handler).
  function scan(path, type, bubbles) {
    const found = [];
    let flags = 0;
    for (const n of path) {
      if (n[LEAVING]) return null;
      const hs = flags & 16 ? null : n[HANDLERS];
      if (hs?.[type] && !(hs[type][2] & OUTSIDE)) {
        found.push([...hs[type], n]);
        flags |= hs[type][2];
      }
      // `onsl-change|checked`: the value that the handler reads is the fifth of its entry.
      if (hs && isCustom(n))
        for (const k in hs)
          if (k.startsWith(type + '|')) {
            found.push([...hs[k], n, k.slice(type.length + 1)]);
            flags |= hs[k][2];
          }
      // An event that does not bubble (blur, focus, hover) is only for its target.
      if (n === root || !bubbles) break;
    }
    found.flags = flags;
    return found;
  }

  // G4 (EV2, ev-events.md 5): every handler of one action sees the committed value. The click
  // that toggles a checkbox or radio button, with an `input` or `change` handler (or a bind) on
  // its path, is held: its data and its handlers are taken at the click, and they run after the
  // field's `change` (R-a, `onEvent`), at the start of the next event (R-d, `handle`), or in a
  // task (R-e: no change came, as for a click that code of the page prevented). A handler whose
  // element the change removed or made leave does not run: the host runs no handler of a block
  // that is gone or leaving (`dispatch` gives 0).
  let heldClick = null;
  const nextTask = new MessageChannel();
  nextTask.port1.onmessage = () => runHeld();
  function runHeld() {
    const h = heldClick;
    heldClick = null;
    if (!h) return;
    answering = h.field;
    try {
      for (const f of h.found) dispatch(f);
    } finally {
      answering = null;
    }
    if (h.field) showModel(h.field);
  }

  // Run a handler of `scan` with its data (undefined: none, `selected` told why). A custom element
  // then shows the model, but not while more of its binds of the same event wait (`more`): the
  // model does not have those values yet.
  function dispatch([block, handler, , n, data], more) {
    const t0 = performance.now();
    if (data === undefined) return;
    if (guarded(() => x.dispatch(...two(block), handler, ...writeStr(data)))) apply(t0);
    if (n[GIVEN] && !more) showGiven(n);
  }

  function handle(e, type, t, path, bubbles, given) {
    if (painting) return;
    // R-d: a held click runs first, but for its own field's `input` and `change` (R-a).
    if (heldClick && !(heldClick.t === t && (type === 'input' || type === 'change'))) runHeld();
    if (type === 'input') canceled.delete(t);
    // Each value is that at the event, so all are read before a handler runs.
    const binds = t[GIVEN] ? readBinds(t, type) : [];
    // The field the event edits: its target, or for a click in the first summary of a details,
    // the details (it toggles `open`).
    let field = t;
    if (type === 'click') {
      const s = kindOf(t) === 1 ? closestOf(t, 'summary') : null;
      const d = s && parentOf(s);
      if (d && kindOf(d) === 1 && nameOf(d) === 'details' && [...childrenOf(d)].find((c) => kindOf(c) === 1 && nameOf(c) === 'summary') === s) field = d;
    }
    const found = scan(path, type, bubbles);
    const write = () => binds.forEach((b, i) => dispatch(b, i + 1 < binds.length));
    if (!found?.length) return write();
    const flags = found.flags;
    // Rule B: whether a handler of the field itself runs (a handler around it never answers).
    const own = found.some((h) => h[3] === field);
    // G6: one action, one click. The click of a label with a field reaches no handler: the
    // browser's click of the field follows (G4), unless a `|prevent` handler cancels it.
    const label = type === 'click' && !(flags & 8) && kindOf(t) === 1 && closestOf(t, 'a[href],button,input,select,textarea,label');
    if (label && nameOf(label) === 'label' && label.control && !label.control.disabled) return;
    if (flags & 8) e?.preventDefault();
    // A form with a submit handler does not load a page.
    if (type === 'submit') e.preventDefault();
    // B1: the details' own click handler answers its toggle, so the browser's toggle (after
    // the click, from the `open` the update left) does not run; the model's `open` shows.
    if (own && field !== t) e.preventDefault();
    // Event data: a key event (KE1, `keyData`; `keypress` the key name), the checked state of a checkbox, the value of a
    // field, for a submit the value of the form's first text field, for a scroll
    // "TOP HEIGHT" of the box (px). For a transition or animation
    // event: its property or animation name, then " ::before" or " ::after" when a
    // pseudo-element runs it (the same data as the Blitz host). FM10: a number field with text
    // that is no number (the browser's `value` is "") sends U+0015, which `Bind.entry` reads as
    // `Bad("")`; a `select multiple` sends its chosen values joined by ",".
    // A pointer event, a click or a menu (EV2): `pointerData` for the element of each handler.
    // `hover`: "true" or "false"; a wheel: `wheelData`; `given`: the data of pointer.js (or of
    // observe.js, media.js). `loadedmetadata`: "DURATION\tWIDTH\tHEIGHT" (`Media.info`).
    const anim = e?.propertyName ?? e?.animationName;
    const ptr = /^(pointer|click|auxclick|contextmenu)/.test(type) && given == null;
    const data = given ?? (anim != null ? anim + (e.pseudoElement ? ' ' + e.pseudoElement : '') : type === 'submit' ? submitData(t) : type === 'scroll' ? scrollData(t) : type === 'hover' ? String(e.type === 'pointerenter') : type === 'wheel' ? wheelData(e, t) : type === 'loadedmetadata' ? `${t.duration}\t${t.videoWidth | 0}\t${t.videoHeight | 0}` : ptr ? '' : t && t.type === 'file' ? fileData(t) : type === 'keydown' || type === 'keyup' ? keyData(e) : type.startsWith('key') ? e.key : t && (t.type === 'checkbox' || t.type === 'radio') ? String(t.checked) : t?.validity?.badInput ? '\x15' : t?.multiple && t.selectedOptions ? [...t.selectedOptions].map((o) => o.value) + '' : t && t.value != null ? String(t.value) : '');
    for (const h of found) h[4] = h[4] ? selected(e, h[3], h[4]) : ptr ? pointerData(e, t, h[3], h[2], type) : data;
    write();
    // G4: hold the click of a toggle (not a prevented one, R-b; not one of a bound radio button
    // that was selected already, R-c) while an `input` or `change` handler is on its path.
    if (type === 'click' && !(flags & 8) && /^(checkbox|radio)$/.test(t.type) && nameOf(t) === 'input' && !(t.type === 'radio' && t[MODEL]?.checked) && path.some((n) => n[HANDLERS]?.input || n[HANDLERS]?.change)) {
      heldClick = { t, found, field: own ? field : null };
      nextTask.port2.postMessage(0);
      return;
    }
    answering = own ? field : null;
    try {
      for (const f of found) dispatch(f);
    } finally {
      answering = null;
    }
    if (own) showModel(field);
  }

  // ---- clicks outside (`|outside`) ----

  // Event type -> the elements that have an `|outside` handler of it.
  const outsiders = new Map();
  function watchOutside(n, type) {
    let elements = outsiders.get(type);
    if (!elements) {
      outsiders.set(type, (elements = new Set()));
      listenOn(document, type, (e) => runOutside(e, elements), { capture: true, signal: owned.signal });
    }
    elements.add(n);
  }

  // Run the handlers of the elements that the event's path does not have (a target in a shadow
  // root counts by the path). A leaving block is inert: its elements get no event, and its events
  // run no handler. An element that is gone is forgotten here.
  function runOutside(e, elements) {
    if (painting) return;
    if (heldClick) runHeld();
    const path = e.composedPath();
    if (path.some((n) => n[LEAVING])) return;
    const found = [];
    for (const n of elements) {
      if (!isIn(n)) elements.delete(n);
      else if (!path.includes(n) && !inLeave(n)) {
        const [block, handler, flags] = n[HANDLERS][e.type];
        found.push([block, handler, flags, n, pointerData(e, e.target, n, flags, e.type)]);
      }
    }
    for (const f of found) {
      if (f[2] & 8) e.preventDefault();
      if (f[2] & 16) e.stopPropagation();
      dispatch(f);
    }
  }

  // ---- custom elements (docs/BOINK_SCHEMA.md 11.2) ----

  const badValue = (n, name, why) => console.error(`boink: <${nameOf(n)}> ${name}: ${why}`);

  // The view gives `name` the value `text` (`Js` of core): JSON, or `'` and a text. `wire` is its JSON
  // as the browser writes it, to compare with; `text` keeps the digits of a big number; `key` is the property.
  function take(n, name, text) {
    let v;
    try {
      v = text[0] === "'" ? text.slice(1) : JSON.parse(text);
    } catch {
      return badValue(n, name, 'no JSON value');
    }
    if (!n[GIVEN]) {
      n[GIVEN] = {};
      // An element whose script comes later gets its values again: a property set before would hide
      // the setter of its class.
      if (!n.matches(':defined')) customElements.whenDefined(nameOf(n)).then(() => showGiven(n, true));
    }
    n[GIVEN][name] = { text, wire: json(v), key: n[GIVEN][name]?.key };
    give(n, name);
  }

  function give(n, attr) {
    const g = n[GIVEN][attr];
    // A composition ends with `showGiven`.
    if (composing.has(n)) return;
    const defined = n.matches(':defined');
    const key = (g.key ??= defined ? propertyOf(n, attr) : undefined);
    let v = JSON.parse(g.wire);
    if ([attr, key ?? ''].some((k) => refuses(k, String(v), nameOf(n)))) v = null;
    if (key) {
      try {
        // A text field holds a number as text.
        if (json(n[key]) !== json(v) && !(typeof v === 'number' && n[key] === String(v))) n[key] = v;
      } catch (e) {
        console.error(e);
      }
    } else if (v === null || v === false) dropAttr(n, attr);
    else if (typeof v !== 'object') setAttr(n, attr, v === true ? '' : typeof v === 'string' ? v : g.text);
    else if (defined) badValue(n, attr, 'no such property for a list or a record');
  }

  // After a handler of its own the element shows the model: its value, its checked state and its
  // binds (`all`: each value). What it does then is an echo of the model.
  function showGiven(n, all) {
    const before = painting;
    painting = true;
    for (const k in n[GIVEN]) if (all || (n[GIVEN][k].key && (k === 'value' || k === 'checked' || n[HANDLERS]?.['.' + k] || n[HANDLERS]?.["'" + k]))) give(n, k);
    painting = before;
  }

  // The binds of `n` that listen to `type` read their property: `.name` as JSON, `'name` as text.
  // A property that did not get a value yet has the element's own start value.
  function readBinds(n, type) {
    const read = [];
    for (const ev in n[HANDLERS]) {
      const name = ev.slice(1);
      const g = n[GIVEN][name];
      if (!/^[.']/.test(ev) || !g?.key || !bindEvents(n, name).includes(type)) continue;
      const v = n[g.key];
      const wire = json(v) ?? 'null';
      if (wire !== g.wire) read.push([...n[HANDLERS][ev], n, ev[0] === '.' ? wire : String(v ?? '')]);
    }
    return read;
  }

  // The data of `onsl-change|checked` (a property of `n`) and of `onx|detail.value`, as JSON.
  function selected(e, n, name) {
    const [first, ...path] = name.split('.');
    const v = first === 'detail' ? path.reduce((o, k) => o?.[k], e?.detail) : n[propertyOf(n, name)];
    const wire = json(v ?? null);
    if (!wire) badValue(n, `on${e.type}|${name}`, 'no JSON value');
    return wire;
  }

  // ---- form fields (JF1) ----

  // The field shows the model's value after an edit that its own handler answered (rule B):
  // the text with the selection rules S1 to S5, a checkbox's state, a radio group's states, a
  // select's option (a details' `open` is the model's: its toggle was canceled). A field with no
  // hole keeps what the user did.
  function showModel(f) {
    const m = f[MODEL];
    if (!m || !isIn(f)) return;
    const b = edits.get(f);
    edits.delete(f);
    if (nameOf(f) === 'select') {
      picks.add(f);
      syncSelects();
    } else if (m.value !== undefined && f.value !== m.value) {
      const v = m.value;
      const sel = selectionOf(f);
      const cur = f.value;
      f.value = v;
      if (sel) {
        // S1, S3, S4: the selection from before the edit when the text is the one from before;
        // else a caret at the distance from the end that the edit left.
        const [s, e, d] = b && b.v === v ? [b.s, b.e, b.d] : Array(2).fill(v.length - (cur.length - sel[1])).concat('none');
        f.setSelectionRange(inText(v, s), inText(v, e), d);
      }
    }
    if (m.checked !== undefined) {
      if (f.type === 'radio' && f.name !== '') {
        // R2, R3: the group (name, form owner, tree; HTML 4.10.5.1.16), only its radios with a hole.
        const top = f.getRootNode();
        const group = [...(kindOf(top) === 9 ? Document : kindOf(top) === 11 ? DocumentFragment : Element).prototype.querySelectorAll.call(top, 'input')].filter((r) => r.type === 'radio' && r.name === f.name && r.form === f.form && r[MODEL]?.checked !== undefined);
        for (const r of group) if (!r[MODEL].checked) r.checked = false;
        for (const r of group) if (r[MODEL].checked) r.checked = true;
      } else if (f.checked !== m.checked) f.checked = m.checked;
    }
  }

  // S5: an offset in `v`, at most its end and never inside a character (a surrogate pair).
  const inText = (v, i) => {
    i = Math.max(0, Math.min(i, v.length));
    return i > 0 && /[\uDC00-\uDFFF]/.test(v[i] ?? '') && /[\uD800-\uDBFF]/.test(v[i - 1]) ? i - 1 : i;
  };

  // L1: each select of `picks` (a value write, or options added, moved or removed) chooses the
  // model's option: the first of that value, or none (`selectedIndex` -1). Its options' `selected`
  // attributes are the static render's (SSR3).
  function syncSelects() {
    for (const s of picks) {
      const v = s[MODEL]?.value;
      if (v === undefined || !isIn(s)) continue;
      let k = -1;
      const opts = [...s.options];
      opts.forEach((o, j) => {
        const on = o.value === v;
        if (on && k < 0) k = j;
        if (hasAttr(o, 'selected') !== on) flipAttr(o, 'selected', on);
      });
      if (s.selectedIndex !== k) s.selectedIndex = k;
    }
    picks.clear();
  }

  // The selection and text of a field before an edit: at its `beforeinput`, or at the start of a
  // composition (S3); kept until the end of the batch of the edit's `input` (`showModel`).
  listenOn(root, 'beforeinput', (e) => composing.has(e.target) || noteEdit(e.target), { capture: true, signal: owned.signal });
  listenOn(root, 'input', (e) => composing.has(e.target) || edits.delete(e.target), { signal: owned.signal });
  listenOn(
    root,
    'compositionstart',
    (e) => {
      composing.add(e.target);
      noteEdit(e.target);
    },
    { capture: true, signal: owned.signal },
  );
  listenOn(
    root,
    'compositionend',
    (e) => {
      const f = e.target;
      composing.delete(f);
      if (e.data !== '') {
        // I2, I4: a commit is delivered once, as an `input` of the field. A value written during
        // the composition is dropped: the field's own handler answers the commit, or no one does.
        committed.add(f);
        setTimeout(() => committed.delete(f));
        deliver(f);
        edits.delete(f);
        if (f[GIVEN]) showGiven(f);
        return;
      }
      // I3, I5: a cancel. The input methods of Linux clear the preedit and then commit: a commit
      // (an `input` of the field) before a later task makes it one commit. Else the deletion of
      // a selection the composition replaced goes to the field's handlers, or the value written
      // during the composition shows.
      const start = edits.get(f);
      canceled.add(f);
      setTimeout(() => {
        if (!canceled.delete(f) || composing.has(f)) return;
        if (start && f.value !== start.v) deliver(f);
        else showHeld(f);
      });
    },
    { capture: true, signal: owned.signal },
  );

  function noteEdit(f) {
    const s = selectionOf(f);
    if (s) edits.set(f, { s: s[0], e: s[1], d: s[2], v: f.value });
  }

  // A value the model got while the field composed, which no answer showed.
  function showHeld(f) {
    const v = f[MODEL]?.value;
    if (f[GIVEN]) showGiven(f);
    edits.delete(f);
    if (v !== undefined && isIn(f) && f.value !== v) f.value = v;
  }

  // EV2, the wire of `Input.pointer` and `Input.wheel` (ev-events.md 7): whole numbers, points,
  // sizes and movement in hundredths of a CSS px (`c`). The modifiers with the Apple rule of KE1.
  const c = (v) => Math.round((v || 0) * 100);
  const mods = (e) => (apple ? e.metaKey : e.ctrlKey) | (e.shiftKey << 1) | (e.altKey << 2) | ((apple ? e.ctrlKey : e.metaKey) << 3);
  const boxOf = (el) => (el instanceof Element ? rectOf(el) : { left: 0, top: 0, width: 0, height: 0 });

  // A pointer event: `X Y LX LY LW LH MX MY B BS F K ID CL T P TP TX TY TW CW CH`, `local` in the
  // box of `n`, the element whose handler runs; the button + 1 (0 none), the held buttons' W3C
  // bits, the modifiers + 16 primary, the kind (0 mouse, 1 pen, 2 touch, 3 a key), the pointer
  // id, the click count, the time in µs, the pressures in thousandths, the tilt and twist in
  // hundredths of a degree, the contact. A click or menu of a key (no pointer type, `detail`
  // 0; a menu not of the secondary button) is at the centre of the target, count 1. A samples
  // reader (flag 2) gets the samples of pointer.js after it.
  function pointerData(e, t, n, flags, type) {
    const key = !e.pointerType && (type === 'contextmenu' ? e.button !== 2 : e.detail === 0);
    const k = key && boxOf(t);
    const x = key ? k.left + k.width / 2 : e.clientX;
    const y = key ? k.top + k.height / 2 : e.clientY;
    const r = boxOf(n);
    const w = [x, y, x - r.left, y - r.top, r.width, r.height, e.movementX, e.movementY].map(c);
    w.push((e.button ?? -1) + 1, e.buttons | 0, mods(e) | (e.isPrimary << 4), key ? 3 : { pen: 1, touch: 2 }[e.pointerType] | 0, Math.max(0, e.pointerId ?? 1), /click/.test(type) ? (key ? 1 : e.detail) : 0, Math.round(e.timeStamp * 1000));
    w.push(...[e.pressure, e.tangentialPressure].map((p) => Math.round((p || 0) * 1000)), ...[e.tiltX, e.tiltY, e.twist, e.width ?? 1, e.height ?? 1].map(c));
    return w.join(' ') + (flags & 2 && hooks ? hooks.samples(e, n) : '');
  }

  // A wheel turn: `X Y DX DY DZ Z F`, a line the target's line height, a page the height of its
  // scroll box; Z 1 with Control (a trackpad's pinch comes as Control and the wheel).
  function wheelData(e, t) {
    const s = getComputedStyle(t);
    let b = t;
    if (e.deltaMode === 2) while (b && b.scrollHeight <= b.clientHeight) b = parentOf(b);
    const k = e.deltaMode === 1 ? parseFloat(s.lineHeight) || parseFloat(s.fontSize) * 1.2 : e.deltaMode === 2 ? (b ?? document.scrollingElement).clientHeight : 1;
    return [e.clientX, e.clientY, e.deltaX * k, e.deltaY * k, e.deltaZ * k].map(c).join(' ') + ` ${+e.ctrlKey} ${mods(e)}`;
  }

  // The scroll offset and the client height of a scroll box (the document's for the page).
  function scrollData(t) {
    const b = t && t.nodeType === 9 ? t.scrollingElement : t;
    return b instanceof Element ? `${Math.round(scrolled(b))} ${heightOf(b)}` : '';
  }

  // The value of the first text field (an `input` that takes text, or a `textarea`) of a form.
  function submitData(form) {
    for (const f of form instanceof HTMLFormElement ? fieldsOf(form) : []) {
      if (f.localName === 'textarea' || (f.localName === 'input' && /^(text|search|email|url|tel|password|number)$/.test(f.type))) return String(f.value);
    }
    return '';
  }

  // A picked file: id, size, mime and name, split by tabs. "" when no file.
  function fileData(t) {
    const f = t.files && t.files[0];
    if (!f) return '';
    const id = files.next++;
    files.set(id, f);
    return `${id}\t${f.size}\t${f.type}\t${f.name}`;
  }

  // One listener for each type on the root. `hover` listens to `pointerenter` and `pointerleave`.
  // A wheel listener is passive until a wheel handler has `|prevent` (EV2: it does not hold the
  // page's scroll).
  function listen(type, flags) {
    const hard = type === 'wheel' && flags & 8;
    const key = hard ? '!' : type;
    if (listening.has(key)) return;
    listening.add(key);
    for (const t of type === 'hover' ? ['pointerenter', 'pointerleave'] : [type]) listenOn(root, t, hard ? onEvent : type === 'wheel' ? (e) => listening.has('!') || onEvent(e) : onEvent, { capture: true, passive: type === 'wheel' && !hard, signal: owned.signal });
  }

  // ---- render law check ----

  const esc = (t) => t.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  const escAttr = (t) => esc(t).replace(/"/g, '&quot;');

  // Mark the nodes that the view makes, for `canon`.
  function ours(n) {
    for (const c of childrenOf(contentOf(n))) {
      c[OURS] = true;
      ours(c);
    }
  }

  // A canonical form: comments dropped, adjacent texts joined, attributes sorted, `svg:` and `math:`
// before SVG and MathML tags; without leaving nodes, an animation's phase attributes, a details' open,
  // the size that gpu.js gives a `<canvas data-gpu>`, the content of a static part. A custom element
  // can change its attributes and add children: no attributes, and with `live` only the view's children.
  function canon(node, live) {
    let out = '';
    let text = '';
    for (const c of childrenOf(contentOf(node))) {
      // A leaving block's nodes are not the view's any more.
      if (c[LEAVING]) continue;
      if (live && !c[OURS] && node !== root && isCustom(node)) continue;
      const kind = kindOf(c);
      if (kind === 3) {
        text += c.data;
        continue;
      }
      if (kind !== 1) continue;
      out += esc(text);
      text = '';
      const attrs = [...attrsOf(c)].filter((a) => !isCustom(c) && !PHASE.has(a.name) && (a.name !== 'open' || nameOf(c) !== 'details') && !(/^(width|height)$/.test(a.name) && hasAttr(c, 'data-gpu'))).map((a) => `${a.name}="${escAttr(a.value)}"`).sort();
      const tag = (nsOf(c) === SVG_NS ? 'svg:' : nsOf(c) === MATH_NS ? 'math:' : '') + nameOf(c);
      out += `<${[tag, ...attrs].join(' ')}>${hasAttr(c, STATIC) ? '' : canon(c, live)}</${tag}>`;
    }
    return out + esc(text);
  }

  function checkPromises() {
    const p = x.debug_report?.() ?? 0;
    if (p === 0) return;
    const len = new Uint32Array(x.memory.buffer, p, 1)[0];
    for (const line of str(p + 4, len).split('\n')) {
      if (line === '') continue;
      promises.push(line);
      console.error(`boink: ${line}`);
    }
  }

  // The child nodes as the canon sees them: elements and joined texts.
  function kids(node) {
    const out = [];
    for (const c of childrenOf(contentOf(node))) {
      if (kindOf(c) === 3) {
        if (out.length > 0 && typeof out[out.length - 1] === 'string') out[out.length - 1] += c.data;
        else out.push(c.data);
      } else if (kindOf(c) === 1) out.push(c);
    }
    return out;
  }

  const shown = (n) => (n === undefined ? 'nothing' : typeof n === 'string' ? `text ${JSON.stringify(n.length > 20 ? n.slice(0, 20) + '...' : n)}` : `<${nameOf(n)}>`);

  // The first place where the HTML parser gives other nodes than the view: [path, view node, parsed node].
  function firstDiff(a, b, path) {
    const ka = kids(a);
    const kb = kids(b);
    for (let k = 0; k < Math.max(ka.length, kb.length); k++) {
      const u = ka[k];
      const v = kb[k];
      if (typeof u === 'object' && typeof v === 'object' && nameOf(u) === nameOf(v)) {
        const d = firstDiff(u, v, [...path, nameOf(u)]);
        if (d) return d;
      } else if (u !== v) return [path, u, v];
    }
    return null;
  }

  // Lines told already: one line for each place, not one for each update.
  const nestingSeen = new Set();

  // A static render that the HTML parser changes cannot be served as it is (docs 11.9).
  // The parse is in an inert document (no browsing context: no load, no handler runs, as a fragment
  // of the live document runs `<img onerror>` even detached). A context element of `root`'s name and
  // namespace in it, and a Range in that document, parse as the children of `root` do (a `tr` or a
  // `td` at the top, an SVG root): `DOMParser` would need a wrapper that matches the context.
  let inert;
  function checkNesting(html, view) {
    const r = inert.createRange();
    r.selectNodeContents(inert.createElementNS(root.namespaceURI, root.localName));
    const parsed = r.createContextualFragment(html);
    if (canon(parsed) === canon(view)) return;
    const d = firstDiff(view, parsed, [root.localName]);
    if (d === null) return;
    const line = `broken promise: html nesting: at ${d[0].join(' > ')}, the view has ${shown(d[1])}, the HTML parser gives ${shown(d[2])}. A server render of this view does not hydrate as it is: use valid HTML nesting`;
    if (nestingSeen.has(line)) return;
    nestingSeen.add(line);
    promises.push(line);
    console.error(`boink: ${line}`);
  }

  function checkLaw() {
    const p = x.render_static();
    if (!p) return;
    const len = new Uint32Array(x.memory.buffer, p, 1)[0];
    const html = str(p + 4, len);
    inert ??= document.implementation.createHTMLDocument('');
    const view = build(html, childNs(root), inert);
    checkNesting(html, view);
    const want = canon(view);
    const got = canon(root, true);
    law.checks++;
    if (want !== got) {
      law.fails++;
      law.first ??= { want, got };
      console.error('boink: render law broken', { want, got });
    }
  }

  // What the instance owns goes when it ends (KT6): its listeners on the root, its subscriptions
  // (intervals, frames, window and document listeners), its keyed timers and its sockets. A
  // plain timer or a reply that comes later finds it dead (`guarded`).
  life.drop = () => {
    owned.abort();
    for (const stop of subs.values()) stop();
    if (gone) showTitle();
    for (const t of keyed.values()) clearTimeout(t.handle);
    for (const s of sockets.values()) wsClose(s, 1001, 'the app restarts');
    for (const f of files.values()) if (f.url) URL.revokeObjectURL(f.url);
  };
  // A mount clears the root first: a "Loading" text of the page, or what a trap left. The check
  // host says a restart (K4).
  while (!hydrate && firstOf(root)) removeNode(firstOf(root));
  if (check) x.debug_on?.(life.n, life.limit);
  const [fp, fl] = writeStr(flags);
  const t0 = performance.now();
  guarded(() => x.start(fp, fl, hydrating));
  if (!life.dead) apply(t0);
  if (held && !life.dead) deliverHeld();
  // A static part that this mount made (a repair of hydration, a restart) is empty: pages.js fills it.
  if (site && !life.dead && root.querySelector(`[${STATIC}]:empty`)) addon('pages').then((m) => m.refill(site));
  // An app with a `game` (core Frame): gpu.js loads game.js, which runs the frame loop.
  if (!life.dead && x.frame(0)) streams('gpu', 0, x, guarded, apply);
  // The pointer add-on that the first update asked for is there before the mount ends: a
  // press right after it is captured (EV2).
  await withPointer.p;
  return {
    exports: x,
    lazy: lazyAt,
    law,
    promises,
    stats,
    hydration,
    liveBlocks: () => x.live_blocks(),
    dropped: () => x.stat_dropped(),
    subs: () => subs.size,
    // The specs of built-in kinds parsed so far: one per spec text (8.5).
    keyframes: () => registered,
    tasks: () => pendingTasks,
    taskErrors,
    taskFailures,
    sockets: () => sockets.size,
    // Tasks that wait now, and the bytes of their stacks the host keeps.
    waiting: () => x.task_waiting(),
    saved: () => x.task_saved(),
    sendPort,
    onPort: (name, f) => outPorts.set(name, f),
    onPortCall: (name, f) => portCalls.set(name, f),
    // `boink dev` of an exported site (dev-client.js).
    site,
    // `boink dev` level 2 (dev-client.js): `f(exports)` calls `dev_specs`, then its ops are
    // applied. The static render is the build's markup after it, so the law check stops.
    devApply: (f) => {
      const r = guarded(() => f(x));
      if (r) {
        devMarkup = true;
        apply();
      }
      return r;
    },
  };
}
