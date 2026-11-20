// Shpadoinkle runtime: run the block host (platforms/shpadoinkle/host/host.zig) and apply
// its ops to the DOM. Nodes are addressed by integer handles into `nodes`.
//
// Ops (u32 words, see platforms/shpadoinkle/host/ops.zig):
//   TEMPLATE(1) id html_ptr html_len n_refs (path_len path...)*
//   CLONE(2) tmpl base before | TEXT(3) h value | ATTR(4) h name value
//   PROP(5) h name value | BOOL(6) h name flag | ON(7) h event block handler
//   MOVE(8) first last before | REMOVE(9) first last
//   SUB(10) block index kind arg | UNSUB(11) block index
// A name is an sref (interned, as in the Joy runtime). A value is inline:
// its byte length, then the bytes in little-endian words.
//
// Events: one listener for each event type on the root, in the capture
// phase, so events that do not bubble (blur) also arrive. A handler runs on
// the nearest element first, then on its ancestors. An event that does not
// bubble runs only the handlers of its target. Events that the ops fire while
// they are applied (blur of a moved element) are dropped. The event data is the
// key name (key events), "true"/"false" (checkbox, radio), or the value.
//
// Check mode (`check: true`): after each update, compare the live DOM with
// the static render of the model (`Html.render`). This is the render law
// (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 6.1). Results are in `app.law`.
// The check host also checks the conventions the types do not enforce (6.7):
// a broken promise (`focus_keyed` key, quiet handler lens, duplicate `each`
// key) is one line in `app.promises`. The release host has no such check.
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
// Hydration (`hydrate: true`): the root already holds the static render of
// the model (`Html.render`, made on the server). The first update adopts
// those nodes by template path instead of cloning: `adoptBlock` walks each
// template next to the server DOM, splits merged text by the known lengths,
// and adds the anchor comments that the static render does not have. When
// the server DOM does not match, the root is cleared and mounted as usual.
// `app.hydration` tells which one ran, and why not (docs 11.7).
//
// Direct-style tasks (experimental, docs 5.3): effect TASK runs a task through
// `WebAssembly.promising(run_task)`. A wait in the task calls the import
// `js_wait`, a `WebAssembly.Suspending` function (JSPI), so the task stops in
// place. Then `finish_task` applies its write. Many tasks can wait at the same
// time: the host keeps the shadow stack of each waiting task (host.zig, "Tasks").
//
// `Io` tasks (`Html.on_click_run`, `ctx.latest!`, task nodes; docs/gpu/DESIGN.md
// 4.1, 5.1-5.3, phase 18) run the same way. Their `Io.call!` kind k is wait kind
// 100 + k (`ioCall`): a kind that does not wait is answered at once (JSPI still
// suspends the task to the next microtask); HTTP, sleep, yield, `when!` and digest
// wait (`ioWait`). Their reads and writes of the model are host calls
// (`Host.access!`), which do not suspend. Writes apply at once; the ops are applied after
// the task's next wait or its end (`flush`). Cancellation: the host cancels a
// task whose owner block goes (a hidden `show`, a removed item, a new `task_of`
// key); JS cancels by key (`latest!`, `cancel!`; the key tables are here, one per
// anchor block) and aborts the wait of a canceled task (the fetch, the timer):
// it gives status 2, `Err(Canceled)` in Roc. `defer!` writes apply at the end of
// the task, last first, also when it was canceled or crashed. A task node (a
// "task" subscription) starts after the update that mounted it.
//
// Subscriptions (SUB, UNSUB) start and stop with their block. A source fires
// with `fire(block, index, data)`. Effects come from the host's effect queue
// (platforms/shpadoinkle/host/host.zig, "Effects"); a result goes back through the
// `reply_*` export of its payload type.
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
const NONE = 0xffffffff;

const HTML_NS = 'http://www.w3.org/1999/xhtml';
const SVG_NS = 'http://www.w3.org/2000/svg';
const MATH_NS = 'http://www.w3.org/1998/Math/MathML';
const XLINK_NS = 'http://www.w3.org/1999/xlink';
const VOID = new Set(['area', 'br', 'col', 'embed', 'hr', 'img', 'input', 'link', 'meta', 'source', 'track', 'wbr']);
const ENTITY = { amp: '&', lt: '<', gt: '>', quot: '"' };
const unescape = (t) => (t.includes('&') ? t.replace(/&(amp|lt|gt|quot);/g, (_, e) => ENTITY[e]) : t);
const TAG = /<([^\s>]+)/y;
const ATTRIBUTE = /\s+([^\s=>]+)(?:="([^"]*)")?/y;

// Elements whose children are HTML again, as the HTML parser has it:
// HTML integration points of SVG, text integration points of MathML.
const HTML_IN = { [SVG_NS]: new Set(['foreignObject', 'desc', 'title']), [MATH_NS]: new Set(['mi', 'mo', 'mn', 'ms', 'mtext']) };

// The namespace of a child element of `parent` (an element or a fragment).
function childNs(parent) {
  const ns = parent.namespaceURI;
  return (ns === SVG_NS || ns === MATH_NS) && !HTML_IN[ns].has(parent.localName) ? ns : HTML_NS;
}

// A fragment from the HTML of a template or of the static render, built with
// DOM calls: no parser rules, so nesting stays as the view has it. Only the
// forms the host and `Html.render` write: tags, quoted attributes, the four
// escapes, and empty comments (anchors). `ns`: the namespace of the top
// elements, from the element the fragment goes in (an `svg` part of a parent
// template is SVG).
function build(html, ns = HTML_NS) {
  const frag = document.createDocumentFragment();
  const stack = [frag];
  let i = 0;
  while (i < html.length) {
    const top = stack[stack.length - 1];
    const into = top.localName === 'template' ? top.content : top;
    if (html[i] !== '<') {
      const j = html.indexOf('<', i);
      const end = j < 0 ? html.length : j;
      into.append(unescape(html.slice(i, end)));
      i = end;
    } else if (html.startsWith('<!--', i)) {
      const end = html.indexOf('-->', i + 4);
      into.append(document.createComment(html.slice(i + 4, end)));
      i = end + 3;
    } else if (html[i + 1] === '/') {
      stack.pop();
      i = html.indexOf('>', i) + 1;
    } else {
      TAG.lastIndex = i;
      const tag = TAG.exec(html)[1];
      i = TAG.lastIndex;
      const tns = tag === 'svg' ? SVG_NS : tag === 'math' ? MATH_NS : top === frag ? ns : childNs(top);
      const el = tns === HTML_NS ? document.createElement(tag) : document.createElementNS(tns, tag);
      for (;;) {
        ATTRIBUTE.lastIndex = i;
        const a = ATTRIBUTE.exec(html);
        if (a === null) break;
        i = ATTRIBUTE.lastIndex;
        const v = unescape(a[2] ?? '');
        if (a[1].startsWith('xlink:')) el.setAttributeNS(XLINK_NS, a[1], v);
        else el.setAttribute(a[1], v);
      }
      i = html.indexOf('>', i) + 1;
      into.append(el);
      if (!(tns === HTML_NS && VOID.has(tag))) stack.push(el);
    }
  }
  return frag;
}

// JSPI: a wasm call can wait for a promise (direct-style tasks, docs 5.3).
const JSPI = typeof WebAssembly.Suspending === 'function' && typeof WebAssembly.promising === 'function';
// Imports of an app: the wait of a direct-style task. Without JSPI a wait does not wait (status 0).
// A Suspending import that gives a value, not a promise, returns without suspending.
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
function imports(module, wait) {
  const env = {};
  for (const i of WebAssembly.Module.imports(module)) {
    if (i.module !== 'env' || i.kind !== 'function') continue;
    if (i.name === 'js_wait') {
      env[i.name] = JSPI ? new WebAssembly.Suspending(wait) : () => 0;
    } else env[i.name] = () => {
      throw new Error(`shpadoinkle: no import ${i.name}`);
    };
  }
  return { env };
}

export async function mount({ wasm, root, flags = '', check = false, hydrate = false }) {
  const bytes = typeof wasm === 'string' ? await (await fetch(wasm)).arrayBuffer() : wasm;
  const module = await WebAssembly.compile(bytes);
  // The wait import needs the instance, so it calls `wait` (below) late.
  const instance = await WebAssembly.instantiate(module, imports(module, (...a) => wait(...a)));
  const x = instance.exports;
  const decoder = new TextDecoder();
  const encoder = new TextEncoder();
  const u8 = () => new Uint8Array(x.memory.buffer);
  const str = (ptr, len) => decoder.decode(u8().subarray(ptr, ptr + len));

  const nodes = [root];
  const templates = [];
  const strings = [];
  const listening = new Set();
  const law = { checks: 0, fails: 0, first: null };
  // Broken promises the check host found, one string each.
  const promises = [];
  // Running subscriptions: "block:index" -> stop function.
  const subs = new Map();
  // Port listeners: name -> Set of "block:index". JS handlers of outgoing ports: name -> function.
  const ports = new Map();
  const outPorts = new Map();
  // Files picked in file inputs, by id. The bytes stay in JS.
  const files = new Map();
  let nextFile = 1;
  // Timers with a key (debounce): key -> { handle, id }.
  const keyed = new Map();
  // write: bytes Roc allocated in the handler or reply of the last update (copies show here).
  const stats = { calls: 0, ops: 0, ms: 0, write: 0 };
  // Adopt the server DOM on the first update. `hydrated`: true when it matched.
  let hydrating = hydrate && root.firstChild !== null;
  const hydration = { hydrated: false, error: null };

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
    for (let n = nodes[first]; ; n = n.nextSibling) {
      out.push(n);
      if (n === end) break;
    }
    return out;
  }

  function insert(node, before) {
    if (before === NONE) root.appendChild(node);
    else nodes[before].parentNode.insertBefore(node, nodes[before]);
  }

  // `t0`: when the update started, for `stats.ms` (host and DOM work, without the law check).
  function apply(t0 = performance.now()) {
    const w = new Uint32Array(x.memory.buffer, x.cmd_ptr(), x.cmd_len());
    let mode = APPLY;
    if (hydrating) {
      hydrating = false;
      mode = hydrateFrom(w) ? ADOPTED : APPLY;
    }
    run(w, mode);
    stats.calls = x.stat_calls();
    // It also empties the op list (host.zig, `stat_ops`).
    stats.ops = x.stat_ops();
    stats.write = x.stat_write();
    stats.ms = performance.now() - t0;
    drainLog();
    if (check) {
      checkPromises();
      checkLaw();
    }
    runEffects();
    // The model changed: tasks in `when!` look again; a task whose owner went stops waiting.
    if (parked.length > 0) for (const done of parked.splice(0)) done();
    for (const [id, t] of ioTasks) if (t.abort && x.task_ctl(id, 0) !== 1) t.abort();
    // Task nodes mounted by this update start now, as their handler (`View.task`).
    while (starts.length > 0) fire(...starts.shift(), '');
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
      runOps(w, mode);
    } finally {
      painting = false;
    }
  }

  function runOps(w, mode) {
    let i = 0;
    let s;
    while (i < w.length) {
      const op = w[i++];
      if (mode === SCAN && op !== TEMPLATE && op !== CLONE && op !== TEXT) {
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
          templates[id] = { html, refs, frags: new Map() };
          break;
        }
        case CLONE: {
          const t = templates[w[i++]];
          const base = w[i++];
          const before = w[i++];
          if (mode === SCAN) scanned.clones.push({ t, base, before });
          if (mode !== APPLY) break;
          const frag = fragOf(t, childNs(before === NONE ? root : nodes[before].parentNode)).cloneNode(true);
          for (let r = 0; r < t.refs.length; r++) {
            let n = frag;
            for (const ix of t.refs[r]) n = n.childNodes[ix];
            nodes[base + r] = n;
          }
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
            n.replaceWith(t);
            nodes[h] = t;
          } else n.data = s;
          break;
        }
        case ATTR: {
          const n = nodes[w[i++]];
          let name;
          [name, i] = sref(w, i);
          [s, i] = inline(w, i);
          n.setAttribute(name, s);
          break;
        }
        case PROP: {
          const n = nodes[w[i++]];
          let name;
          [name, i] = sref(w, i);
          [s, i] = inline(w, i);
          // The property shows the value. The attribute keeps the DOM equal to the static render.
          // Only HTML elements: SVG properties (className, width) are read-only objects.
          if (n.namespaceURI === HTML_NS && n[name] !== s) n[name] = s;
          n.setAttribute(name, s);
          break;
        }
        case BOOL: {
          const n = nodes[w[i++]];
          let name;
          [name, i] = sref(w, i);
          const on = w[i++] === 1;
          if (name in n) n[name] = on;
          n.toggleAttribute(name, on);
          break;
        }
        case ON: {
          const n = nodes[w[i++]];
          let ev;
          [ev, i] = sref(w, i);
          (n.__shp ??= {})[ev] = [w[i++], w[i++]];
          listen(ev);
          break;
        }
        case MOVE: {
          const list = range(w[i++], w[i++]);
          const before = w[i++];
          // A move takes the focus away. Give it back, with the text selection.
          const a = document.activeElement;
          const keep = a && a !== document.body && list.some((n) => n.contains(a)) ? a : null;
          const sel = keep ? selectionOf(keep) : null;
          for (const n of list) insert(n, before);
          if (keep && document.activeElement !== keep) {
            keep.focus();
            if (sel) keep.setSelectionRange(...sel);
          }
          break;
        }
        case REMOVE: {
          for (const n of range(w[i++], w[i++])) n.remove();
          break;
        }
        case SUB: {
          const block = w[i++];
          const index = w[i++];
          let kind, arg;
          [kind, i] = sref(w, i);
          [arg, i] = inline(w, i);
          subs.set(`${block}:${index}`, startSub(block, index, kind, arg));
          break;
        }
        case UNSUB: {
          const id = `${w[i++]}:${w[i++]}`;
          subs.get(id)?.();
          subs.delete(id);
          break;
        }
        default:
          throw new Error(`shpadoinkle: unknown op ${op} at word ${i - 1}`);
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

  // The word after op `op`, whose fields start at `i`. Only for the ops SCAN does not read.
  function skipOp(w, i, op) {
    const skipName = () => (i += (w[i] & 3) === 1 ? 1 : 3);
    const skipInline = () => (i += 1 + ((w[i] + 3) >> 2));
    switch (op) {
      case ATTR:
      case PROP:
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
        return i + 2;
      case MOVE:
        return i + 3;
      case REMOVE:
      case UNSUB:
        return i + 2;
      case SUB:
        i += 2;
        skipName();
        skipInline();
        return i;
      default:
        throw new Error(`shpadoinkle: unknown op ${op} at word ${i - 1}`);
    }
  }

  // ---- hydration ----

  // Adopt the server DOM in `root` for the first update `w`. True when it
  // matched. Else the root is cleared, so the update mounts as usual.
  function hydrateFrom(w) {
    scanned = { clones: [], texts: new Map() };
    run(w, SCAN);
    const { clones, texts } = scanned;
    scanned = null;
    // The children of each slot anchor, in order (CLONE "before" is the anchor).
    const kids = new Map();
    for (const c of clones.slice(1)) {
      if (!kids.has(c.before)) kids.set(c.before, []);
      kids.get(c.before).push(c);
    }
    try {
      if (clones.length === 0 || clones[0].before !== NONE) throw new Error('no root block');
      const end = adoptBlock(clones[0], root, root.firstChild, kids, texts);
      if (end !== null) throw new Error('extra nodes after the view');
      hydration.hydrated = true;
      return true;
    } catch (e) {
      hydration.error = e.message;
      console.warn(`shpadoinkle: the server HTML does not match the view (${e.message}). Mounting from the templates.`);
      root.replaceChildren();
      return false;
    }
  }

  // Adopt the nodes of block `c` from `cur` on, in `parent`. Returns the node after the block.
  function adoptBlock(c, parent, cur, kids, texts) {
    const t = c.t;
    t.byPath ??= new Map(t.refs.map((p, r) => [p.join(','), r]));
    const top = fragOf(t, childNs(parent)).childNodes;
    for (let k = 0; k < top.length; k++) cur = adoptNode(top[k], [k], c.base, t, parent, cur, kids, texts);
    return cur;
  }

  function adoptNode(tn, path, base, t, parent, cur, kids, texts) {
    const r = t.byPath.get(path.join(','));
    const fail = (what) => {
      throw new Error(`${what} at template path ${path.join('.')}`);
    };
    if (tn.nodeType === 1) {
      if (cur === null || cur.nodeType !== 1 || cur.localName !== tn.localName) fail(`no <${tn.localName}>`);
      if (r !== undefined) nodes[base + r] = cur;
      let c = cur.firstChild;
      const cs = tn.childNodes;
      for (let k = 0; k < cs.length; k++) c = adoptNode(cs[k], [...path, k], base, t, cur, c, kids, texts);
      if (c !== null) fail(`extra nodes in <${tn.localName}>`);
      return cur.nextSibling;
    }
    if (tn.nodeType === 3) {
      // Static text. The parser joined it with the text of a hole next to it.
      if (cur === null || cur.nodeType !== 3 || !cur.data.startsWith(tn.data)) fail('no static text');
      if (cur.data.length > tn.data.length) cur.splitText(tn.data.length);
      if (r !== undefined) nodes[base + r] = cur;
      return cur.nextSibling;
    }
    if (r === undefined) fail('a comment without a ref');
    const h = base + r;
    // A text hole: its value is the start of the server text. An empty value has no node.
    if (texts.has(h)) {
      const v = texts.get(h);
      if (v === '') {
        nodes[h] = parent.insertBefore(document.createComment(''), cur);
        return cur;
      }
      if (cur === null || cur.nodeType !== 3 || !cur.data.startsWith(v)) fail('no hole text');
      if (cur.data.length > v.length) cur.splitText(v.length);
      nodes[h] = cur;
      return cur.nextSibling;
    }
    // A slot anchor: adopt its children, then add the anchor after them.
    for (const c of kids.get(h) ?? []) cur = adoptBlock(c, parent, cur, kids, texts);
    nodes[h] = parent.insertBefore(document.createComment(''), cur);
    return cur;
  }

  // ---- subscriptions ----

  function fire(block, index, data) {
    if (painting) return;
    const [p, l] = writeStr(data);
    if (guarded(() => x.fire(block, index, p, l))) apply();
  }

  // Key event data: key, code and flags (1 ctrl, 2 shift, 4 alt, 8 meta, 16 repeat), split by tabs.
  const keyData = (e) =>
    `${e.key}\t${e.code}\t${(e.ctrlKey ? 1 : 0) | (e.shiftKey ? 2 : 0) | (e.altKey ? 4 : 0) | (e.metaKey ? 8 : 0) | (e.repeat ? 16 : 0)}`;

  const currentUrl = () => location.pathname + location.search + location.hash;

  // Start a source. Returns its stop function.
  function startSub(block, index, kind, arg) {
    const go = (data) => fire(block, index, data);
    switch (kind) {
      case 'every': {
        const h = setInterval(() => go(String(Date.now())), Number(arg));
        return () => clearInterval(h);
      }
      case 'window': {
        const f = (e) => go(e.type.startsWith('key') ? e.key : '');
        window.addEventListener(arg, f);
        return () => window.removeEventListener(arg, f);
      }
      case 'key': {
        // arg: event, prevent flag, keys (an empty list matches all keys), split by newlines.
        const [event, prevent, ...keys] = arg.split('\n');
        const f = (e) => {
          if (keys.length > 0 && !keys.includes(e.key)) return;
          if (prevent === '1') e.preventDefault();
          go(keyData(e));
        };
        document.addEventListener(event, f);
        return () => document.removeEventListener(event, f);
      }
      case 'port': {
        const id = `${block}:${index}`;
        if (!ports.has(arg)) ports.set(arg, new Map());
        ports.get(arg).set(id, go);
        return () => ports.get(arg).delete(id);
      }
      case 'url': {
        const f = () => go(currentUrl());
        window.addEventListener('popstate', f);
        return () => window.removeEventListener('popstate', f);
      }
      // A task node (`View.task`): its handler starts the task after this update. The
      // host cancels the task when the node's block goes, so there is nothing to stop.
      case 'task':
        starts.push([block, index]);
        return () => {};
      default:
        console.error(`shpadoinkle: unknown subscription ${kind}`);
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
    const w = new Uint32Array(x.memory.buffer, x.effects_ptr(), n);
    const out = [];
    let i = 0;
    const text = () => {
      let v;
      [v, i] = inline(w, i);
      return v;
    };
    const u64 = () => w[i++] + w[i++] * 4294967296;
    const headers = () => {
      const h = {};
      for (let k = w[i++]; k > 0; k--) h[text()] = text();
      return h;
    };
    while (i < n) {
      const code = w[i++];
      const e = { code };
      if (code === 1 || code === 2 || code === 3 || code === 5 || code === 6 || code === 7 || code === 15 || code === 16) e.id = w[i++];
      if (code === 1) {
        Object.assign(e, { method: text(), url: text(), headers: headers(), timeout: u64() });
        [e.body, i] = inlineBytes(w, i);
      } else if (code === 2) Object.assign(e, { method: text(), url: text(), headers: headers(), file: w[i++] });
      else if (code === 3) Object.assign(e, { key: text(), ms: u64() });
      else if (code === 5) {
        e.algorithm = text();
        [e.data, i] = inlineBytes(w, i);
      } else if (code === 6) Object.assign(e, { algorithm: text(), file: w[i++] });
      else if (code === 12) Object.assign(e, { name: text(), value: text() });
      else if (code === 4) Object.assign(e, { text: text(), scope: w[i++] });
      else if (code === 16) e.task = w[i++];
      else if (code !== 7 && code !== 15) e.text = text();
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
  function replyHttp(id, status, headers, body) {
    const [hp, hl] = writeStr(headers.map(([k, v]) => `${k}\t${v}`).join('\n'));
    const [bp, bl] = writeBytes(body);
    if (guarded(() => x.reply_http(id, status, hp, hl, bp, bl))) apply();
  }
  function replyTime(id) {
    if (guarded(() => x.reply_time(id, Date.now()))) apply();
  }
  function replyBytes(id, b) {
    const [p, l] = writeBytes(b);
    if (guarded(() => x.reply_bytes(id, p, l))) apply();
  }
  function replyStr(id, v) {
    const [p, l] = writeStr(v);
    if (guarded(() => x.reply_str(id, p, l))) apply();
  }

  // A fetch. Status 0: no response. Status 1: the timeout ran out.
  function http(e, body) {
    const opts = { method: e.method, headers: e.headers };
    if (body != null && !(body instanceof Uint8Array && body.length === 0)) opts.body = body;
    let timer = null;
    let late = false;
    if (e.timeout > 0) {
      const c = new AbortController();
      opts.signal = c.signal;
      timer = setTimeout(() => ((late = true), c.abort()), e.timeout);
    }
    fetch(e.url, opts)
      .then((r) => r.arrayBuffer().then((buf) => [r.status, [...r.headers.entries()], new Uint8Array(buf)]))
      .then(
        ([status, hs, b]) => (clearTimeout(timer), replyHttp(e.id, status, hs, b)),
        () => (clearTimeout(timer), replyHttp(e.id, late ? 1 : 0, [], new Uint8Array())),
      );
  }

  function digest(id, algorithm, data) {
    crypto.subtle.digest(algorithm, data).then(
      (buf) => replyBytes(id, new Uint8Array(buf)),
      () => replyBytes(id, new Uint8Array()),
    );
  }

  function dropKeyed(key) {
    const t = keyed.get(key);
    if (!t) return;
    clearTimeout(t.handle);
    keyed.delete(key);
    x.drop_reply(t.id);
  }

  function dialog(selector) {
    const el = document.querySelector(selector);
    return el && typeof el.showModal === 'function' ? el : null;
  }

  function runEffects() {
    for (const e of readEffects()) {
      switch (e.code) {
        case 1:
          http(e, e.body);
          break;
        case 2: {
          const f = files.get(e.file);
          if (f) http(e, f);
          else replyHttp(e.id, 0, [], new Uint8Array());
          break;
        }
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
          digest(e.id, e.algorithm, e.data);
          break;
        case 6: {
          const f = files.get(e.file);
          if (f) f.arrayBuffer().then((buf) => digest(e.id, e.algorithm, buf), () => replyBytes(e.id, new Uint8Array()));
          else replyBytes(e.id, new Uint8Array());
          break;
        }
        case 7:
          replyStr(e.id, currentUrl());
          break;
        case 8:
          console.log(e.text);
          break;
        case 9:
          location.assign(e.text);
          break;
        case 10:
          history.pushState(null, '', e.text);
          break;
        case 11:
          history.replaceState(null, '', e.text);
          break;
        case 12:
          outPorts.get(e.name)?.(e.value);
          break;
        case 13: {
          // The view can set `open` already (to keep the render law). Open it again as a modal.
          const d = dialog(e.text);
          if (d && !d.matches(':modal')) {
            if (d.open) d.close();
            d.showModal();
          }
          break;
        }
        case 14: {
          const d = dialog(e.text);
          if (d && d.open) d.close();
          break;
        }
        case 15:
          runTask(e.id);
          break;
        case 16: {
          // A defer of a task: it applies when the task ends. Of a task that ended: now.
          const t = ioTasks.get(e.task);
          if (t) t.defers.push(e.id);
          else if (guarded(() => x.finish_task(e.id))) apply();
          break;
        }
        default:
          console.error(`shpadoinkle: unknown effect ${e.code}`);
      }
    }
  }

  // ---- direct-style tasks (experimental) ----

  const runTaskAsync = JSPI ? WebAssembly.promising(x.run_task) : null;
  // Tasks not finished yet, and the errors of failed tasks, for tests.
  let pendingTasks = 0;
  const taskErrors = [];
  // JS handlers of port calls (`Await.port_call!`): name -> function (value) -> string or promise.
  const portCalls = new Map();

  // Running tasks: id -> { defers: reply ids, abort: stops its wait, key: its key table entry }.
  const ioTasks = new Map();
  // Key tables of `latest!`/`cancel!`, one per anchor block: "anchor\nkey" -> task id.
  const taskKeys = new Map();
  // Tasks in `when!`: they wake after the next update.
  let parked = [];
  // Task nodes mounted by the update being applied: [block, index], started after it.
  const starts = [];

  // Run task `id` now. Other tasks can wait at the same time.
  function runTask(id) {
    if (!runTaskAsync) {
      console.error('shpadoinkle: a direct-style task needs JSPI (WebAssembly.Suspending)');
      x.drop_reply(id);
      return;
    }
    const t = { defers: [], abort: null, key: null };
    ioTasks.set(id, t);
    pendingTasks++;
    runTaskAsync(id)
      .then(
        (ok) => {
          endTask(id, t);
          if (ok && guarded(() => x.finish_task(id))) apply();
        },
        (err) => {
          // A trap in the task (stack overflow, crash): the host gives the stack back.
          drainLog();
          x.task_abort(id);
          endTask(id, t);
          taskErrors.push(String(err));
          console.error('shpadoinkle: task failed', err);
        },
      )
      .finally(() => pendingTasks--);
  }

  // The end of a task: apply its writes and defers (last first, R8), free its key.
  function endTask(id, t) {
    flush();
    ioTasks.delete(id);
    if (t.key !== null && taskKeys.get(t.key) === id) taskKeys.delete(t.key);
    for (let k = t.defers.length - 1; k >= 0; k--) if (guarded(() => x.finish_task(t.defers[k]))) apply();
  }

  // Apply what tasks wrote and started since the last update.
  function flush() {
    if (x.cmd_len() > 0 || x.effects_len() > 0) apply();
  }

  function cancelTask(id) {
    if (x.task_ctl(id, 1) === 0) ioTasks.get(id)?.abort?.();
  }

  function cancelKey(anchor, key) {
    const k = `${anchor}\n${key}`;
    const id = taskKeys.get(k);
    if (id === undefined) return;
    taskKeys.delete(k);
    cancelTask(id);
  }

  // Kind 17: the task with this key in the task's key table is canceled, and this task takes the key.
  function takeKey(task, key) {
    const k = `${x.task_ctl(task, 2)}\n${key}`;
    const old = taskKeys.get(k);
    if (old !== undefined && old !== task) cancelTask(old);
    taskKeys.set(k, task);
    const t = ioTasks.get(task);
    if (t) t.key = k;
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
  // A number now for a kind that does not wait, a promise for one that waits.
  // (JSPI suspends the task for both; the reads and writes of the model are host
  // calls that do not suspend.)
  function ioCall(kind, num, ap, al, cp, cl, out, task) {
    const live = x.task_ctl(task, 0) === 1;
    const k = kind - 100;
    const text = str(ap, al);
    switch (k) {
      case 0:
        return 0;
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
      case 14:
        taskErrors.push(text);
        console.error(`shpadoinkle: task failed: ${text}`);
        return 200;
      case 15:
      case 19:
        return 200;
      case 17:
        if (live) takeKey(task, text);
        return 200;
      case 1:
      case 2:
      case 3:
      case 13:
      case 16:
        if (!live) return 2;
        queueMicrotask(flush);
        return ioWait(task, k, num, text, u8().slice(cp, cp + cl), out);
      default:
        return answer(out, 3, `not on the web: kind ${k}`);
    }
  }

  // A kind that waits. Canceling the task aborts it: status 2.
  async function ioWait(task, k, num, text, c, out) {
    const t = ioTasks.get(task);
    const ac = new AbortController();
    let canceled = false;
    const stop = new Promise((done) => {
      if (t) t.abort = () => ((canceled = true), ac.abort(), done());
    });
    let status = 200;
    let body = new Uint8Array();
    let rtext = '';
    try {
      if (k === 2) await Promise.race([sleep(num), stop]);
      else if (k === 3) await Promise.race([sleep(0), stop]);
      else if (k === 13) await Promise.race([new Promise((done) => parked.push(done)), stop]);
      else if (k === 16) body = new Uint8Array(await crypto.subtle.digest(text, c));
      else {
        // "METHOD URL\nname\tvalue..."; `shp-max-bytes` is the body limit, not a header.
        const [first, ...lines] = text.split('\n');
        const sp = first.indexOf(' ');
        const headers = {};
        let max = Infinity;
        for (const line of lines) {
          const tab = line.indexOf('\t');
          if (tab < 0) continue;
          if (line.slice(0, tab) === 'shp-max-bytes') max = Number(line.slice(tab + 1));
          else headers[line.slice(0, tab)] = line.slice(tab + 1);
        }
        const opts = { method: first.slice(0, sp), headers, signal: ac.signal };
        if (c.length > 0) opts.body = c;
        let late = false;
        const timer = num > 0 ? setTimeout(() => ((late = true), ac.abort()), num) : null;
        try {
          const r = await fetch(first.slice(sp + 1), opts);
          const buf = new Uint8Array(await r.arrayBuffer());
          if (buf.length > max) [status, rtext] = [0, 'BodyTooLarge'];
          else [status, rtext, body] = [r.status, [...r.headers.entries()].map(([n, v]) => `${n}\t${v}`).join('\n'), buf];
        } catch (e) {
          [status, rtext] = [late ? 1 : 0, e && e.message ? e.message : String(e)];
        } finally {
          clearTimeout(timer);
        }
      }
    } catch {
      status = 0;
    }
    if (t) t.abort = null;
    if (canceled || x.task_ctl(task, 0) !== 1) return answer(out, 2);
    return answer(out, status, rtext, 0, body);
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
    if (body.length > 0) {
      const [p, l] = writeBytes(body);
      new Uint32Array(x.memory.buffer, out, 2).set([p, l]);
    }
    return status;
  }

  function drainLog() {
    const n = x.log_len();
    if (n === 0) return;
    const w = new Uint32Array(x.memory.buffer, x.log_ptr(), n);
    for (let i = 0; i + 2 < n; i += 3) console.log(str(w[i], w[i + 1]));
    x.log_clear();
  }

  function writeStr(s) {
    const b = encoder.encode(s);
    const p = x.js_alloc(b.length);
    u8().set(b, p);
    return [p, b.length];
  }

  // Call into the host. On a trap, show the crash message from the log.
  function guarded(f) {
    try {
      return f();
    } catch (e) {
      drainLog();
      throw e;
    }
  }

  function onEvent(e) {
    if (painting) return;
    const type = e.type;
    const found = [];
    for (let n = e.target; n; n = n.parentNode) {
      const h = n.__shp && n.__shp[type];
      if (h) found.push(h);
      // An event that does not bubble (blur, focus, mouseenter) is only for its target.
      if (n === root || !e.bubbles) break;
    }
    if (found.length === 0) return;
    // A form with a submit handler does not load a page.
    if (type === 'submit') e.preventDefault();
    // Event data: the key name, the checked state of a checkbox, the value of a
    // field, or for a submit the value of the form's first text field.
    const t = e.target;
    const data = type === 'submit' ? submitData(t) : t && t.type === 'file' ? fileData(t) : type.startsWith('key') ? e.key : t && (t.type === 'checkbox' || t.type === 'radio') ? String(t.checked) : t && t.value != null ? String(t.value) : '';
    for (const [block, handler] of found) {
      const t0 = performance.now();
      const [p, l] = writeStr(data);
      if (guarded(() => x.dispatch(block, handler, p, l))) apply(t0);
    }
  }

  // The value of the first text field (an `input` that takes text, or a `textarea`) of a form.
  function submitData(form) {
    for (const f of form.elements ?? []) {
      if (f.localName === 'textarea' || (f.localName === 'input' && /^(text|search|email|url|tel|password|number)$/.test(f.type))) return String(f.value);
    }
    return '';
  }

  // A picked file: id, size, mime and name, split by tabs. "" when no file.
  function fileData(t) {
    const f = t.files && t.files[0];
    if (!f) return '';
    const id = nextFile++;
    files.set(id, f);
    return `${id}\t${f.size}\t${f.type}\t${f.name}`;
  }

  function listen(type) {
    if (listening.has(type)) return;
    listening.add(type);
    root.addEventListener(type, onEvent, true);
  }

  // ---- render law check ----

  const esc = (t) => t.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  const escAttr = (t) => esc(t).replace(/"/g, '&quot;');

  // A canonical form: comments dropped, adjacent texts joined, attributes sorted, `svg:` and `math:` before SVG and MathML tags.
  function canon(node) {
    let out = '';
    let text = '';
    for (const c of node.childNodes) {
      if (c.nodeType === 3) {
        text += c.data;
        continue;
      }
      if (c.nodeType !== 1) continue;
      out += esc(text);
      text = '';
      const attrs = [...c.attributes].map((a) => `${a.name}="${escAttr(a.value)}"`).sort();
      const tag = (c.namespaceURI === SVG_NS ? 'svg:' : c.namespaceURI === MATH_NS ? 'math:' : '') + c.localName;
      out += `<${[tag, ...attrs].join(' ')}>${canon(c.content ?? c)}</${tag}>`;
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
      console.error(`shpadoinkle: ${line}`);
    }
  }

  // The child nodes as the canon sees them: elements and joined texts.
  function kids(node) {
    const out = [];
    for (const c of (node.content ?? node).childNodes) {
      if (c.nodeType === 3) {
        if (out.length > 0 && typeof out[out.length - 1] === 'string') out[out.length - 1] += c.data;
        else out.push(c.data);
      } else if (c.nodeType === 1) out.push(c);
    }
    return out;
  }

  const shown = (n) => (n === undefined ? 'nothing' : typeof n === 'string' ? `text ${JSON.stringify(n.length > 20 ? n.slice(0, 20) + '...' : n)}` : `<${n.localName}>`);

  // The first place where the HTML parser gives other nodes than the view: [path, view node, parsed node].
  function firstDiff(a, b, path) {
    const ka = kids(a);
    const kb = kids(b);
    for (let k = 0; k < Math.max(ka.length, kb.length); k++) {
      const u = ka[k];
      const v = kb[k];
      if (typeof u === 'object' && typeof v === 'object' && u.localName === v.localName) {
        const d = firstDiff(u, v, [...path, u.localName]);
        if (d) return d;
      } else if (u !== v) return [path, u, v];
    }
    return null;
  }

  // Lines told already: one line for each place, not one for each update.
  const nestingSeen = new Set();

  // A static render that the HTML parser changes cannot be served as it is (docs 11.9).
  function checkNesting(html, view) {
    const r = document.createRange();
    r.selectNodeContents(root);
    const parsed = r.createContextualFragment(html);
    if (canon(parsed) === canon(view)) return;
    const d = firstDiff(view, parsed, [root.localName]);
    if (d === null) return;
    const line = `broken promise: html nesting: at ${d[0].join(' > ')}, the view has ${shown(d[1])}, the HTML parser gives ${shown(d[2])}. A server render of this view does not hydrate as it is: use valid HTML nesting`;
    if (nestingSeen.has(line)) return;
    nestingSeen.add(line);
    promises.push(line);
    console.error(`shpadoinkle: ${line}`);
  }

  function checkLaw() {
    const p = x.render_static();
    const len = new Uint32Array(x.memory.buffer, p, 1)[0];
    const html = str(p + 4, len);
    const view = build(html, childNs(root));
    checkNesting(html, view);
    const want = canon(view);
    const got = canon(root);
    law.checks++;
    if (want !== got) {
      law.fails++;
      law.first ??= { want, got };
      console.error('shpadoinkle: render law broken', { want, got });
    }
  }

  if (check) x.debug_on?.();
  const [fp, fl] = writeStr(flags);
  const t0 = performance.now();
  guarded(() => x.start(fp, fl));
  apply(t0);
  return {
    exports: x,
    law,
    promises,
    stats,
    hydration,
    liveBlocks: () => x.live_blocks(),
    dropped: () => x.stat_dropped(),
    subs: () => subs.size,
    tasks: () => pendingTasks,
    taskErrors,
    // Tasks that wait now, and the bytes of their stacks the host keeps.
    waiting: () => x.task_waiting(),
    saved: () => x.task_saved(),
    sendPort,
    onPort: (name, f) => outPorts.set(name, f),
    onPortCall: (name, f) => portCalls.set(name, f),
  };
}
