// effects.js: the web host of core `Js` (JS effects; kinds 230 to 239 of docs/gpu/DESIGN.md 5.3).
// An add-on: runtime.js calls the page's importer, `await options.addons.effects()`, the first time
// a task asks a JS effect, then `effects(files, prefix, root, module, signal, addon, streams, fx, warn)`:
// `files` the picked files by id (`files.next` the next id), `signal` the end of the app instance,
// `fx` the mount option of that name (the URL of each effect module: `{ Pdf: '/_boink/fx/Pdf.3f2a.js' }`),
// `warn` true in dev and check builds. It returns the handler of the kinds: `(k, num, text, body,
// task, ac)` gives [status, text, body, num] or a promise of it, never a rejection; `ac` is the
// AbortController of the task's wait, which a cancel aborts.
//
//   230 call: `text` "boink:core.Js\tMODULE.NAME\nJSON". The module loads at its first call. 200 and
//       the answer JSON ("" for `undefined`); 6 the JSON of `fx.fail(v)`; 7 the message of another
//       throw; 4 a handle of the input was freed; 5 no module or export; 9 the answer has no JSON form.
//   231 free the handle `num`: 200, or 4 when there is none. It does not wait.
//   232 start a stream: `text` as 230. 200 and the listener id once the JS function returns; errors
//       as 230.
//   233 the next value of the listener `num` (waits): 200 the value JSON; 8 the stream ended; 6, 7
//       or 9 as 230; 4 no such listener.
//   234 stop the listener `num`: 200, or 4. It does not wait.
//   235 to 239 are kept: 3.
//   0 the subscription of `<boink:listen>` (no kind: runtime.js asks it): `text` as 230, `body` the
//       function that takes each event, `v\tJSON` a value, `f\tJSON` a failure, `t\tMESSAGE` a
//       throw, `e\t` the end. After `f`, `t` or `e` the stream is stopped. It gives the stop function.
//
// The second argument of an endpoint function is `fx`: `signal` (aborted at a cancel, or when the
// stream stops), `fail(v)` (an Error to throw: `v` is the JSON of the endpoint's error), `own(object,
// free)` (a handle for Roc), `file(id)` and `add_file(blob, name)` (picked files), and for a stream
// `emit(v)` and `end(error)`: no error ends the stream, `fx.fail(v)` or another error fails it.
//
// Handles and listeners belong to the task's current scope (`task.scopes`), which frees and stops
// them at its end; all of them go with the app instance (`signal`). A handle crosses as
// `{"boink_handle":N}`: the answer's `fx.own` values become that form, and that form in an input
// becomes the object again. A JS component makes handles too (js.js), so the table is on `root`.
export function effects(files, _prefix, root, _module, signal, _addon, _streams, fx = {}, warn) {
  const modules = new Map();
  // The hook of the web spec runner (test-js.js), in dev and check builds.
  const test = warn ? globalThis.testJs : undefined;
  const handles = (root[Symbol.for('boink.handles')] ??= Object.assign(new Map(), { next: 1 }));
  const listeners = new Map();
  let nextListener = 1;

  class Fail extends Error {
    constructor(value) {
      super('fx.fail');
      this.value = value;
    }
  }

  // A value of `fx.own` until an answer carries it to Roc, which gives it an id.
  class Owned {
    constructor(object, free) {
      this.object = object;
      this.free = free;
    }
  }

  const free = (id) => {
    const h = handles.get(id);
    if (!h) return false;
    handles.delete(id);
    try {
      h.free?.(h.object);
    } catch (e) {
      console.error('boink: the free function of a JS handle threw', e);
    }
    return true;
  };

  // The JSON of `value`; each `fx.own` value in it becomes a handle of `scope`.
  const encode = (value, scope) =>
    JSON.stringify(value, (_key, v) => {
      if (v instanceof Owned) {
        if (!v.id) {
          v.id = handles.next++;
          handles.set(v.id, v);
          scope?.conns.push(() => free(v.id));
        }
        return { boink_handle: v.id };
      }
      if (typeof Node === 'function' && v instanceof Node) throw new TypeError('a DOM node has no JSON form');
      return v;
    });

  // An answer for a throw of the JS: its typed failure (6), or the message (7).
  const thrown = (name, e) => {
    if (e instanceof Fail) {
      try {
        return [6, JSON.stringify(e.value) ?? 'null'];
      } catch (why) {
        return [9, `the failure: ${why.message}`];
      }
    }
    if (warn) console.warn(`boink: ${name} threw:`, e);
    return [7, e instanceof Error ? e.message : String(e)];
  };

  // The endpoint function of "MODULE.NAME" and the input of `text`; or the answer that ends the call.
  async function prepare(text) {
    const at = text.indexOf('\n');
    const name = text.slice(text.indexOf('\t') + 1, at < 0 ? undefined : at);
    const dot = name.lastIndexOf('.');
    const url = fx[name.slice(0, dot)];
    let m;
    try {
      if (url && !modules.has(url)) modules.set(url, import(url));
      m = await modules.get(url);
    } catch (e) {
      console.error(`boink: ${name}: the JS module did not load`, e);
    }
    const run = m?.[name.slice(dot + 1)];
    if (typeof run !== 'function') {
      if (warn) console.warn(`boink: ${name}: no JS module or export of that name: build the app again`);
      return { done: [5, name] };
    }
    const gone = [];
    let input;
    try {
      input = JSON.parse(at < 0 ? '' : text.slice(at + 1), (_key, v) => {
        if (!v || typeof v !== 'object' || Object.keys(v).length !== 1 || typeof v.boink_handle !== 'number') return v;
        if (handles.has(v.boink_handle)) return handles.get(v.boink_handle).object;
        gone.push(v.boink_handle);
        return null;
      });
    } catch (e) {
      return { done: [9, `${name}: the input: ${e.message}`] };
    }
    if (gone.length) return { done: [4, `handle ${gone[0]}`] };
    return { name, run: test ? test.run(name, text.slice(at + 1), run) : run, input };
  }

  // The `fx` of one call or stream: `made` keeps its `own` values, so the ones that never reach Roc
  // are freed.
  function context(fxSignal, made, more) {
    return {
      signal: fxSignal,
      fail: (value) => new Fail(value),
      own: (object, freeObject) => {
        const o = new Owned(object, freeObject);
        made.push(o);
        return o;
      },
      file: (id) => files.get(id),
      add_file: (blob, name) => {
        const id = files.next++;
        files.set(id, name == null ? blob : new File([blob], name, { type: blob.type }));
        return id;
      },
      ...more,
    };
  }

  const dropUnsent = (made) => {
    for (const o of made.splice(0)) {
      if (o.id) continue;
      try {
        o.free?.(o.object);
      } catch (e) {
        console.error('boink: the free function of a JS handle threw', e);
      }
    }
  };

  async function call(text, task, ac) {
    const p = await prepare(text);
    if (p.done) return p.done;
    const made = [];
    let reply;
    try {
      const value = await p.run(p.input, context(ac.signal, made));
      if (ac.signal.aborted) reply = [2];
      else {
        try {
          reply = [200, encode(value, task?.scopes.at(-1)) ?? ''];
        } catch (e) {
          if (warn) console.warn(`boink: ${p.name}: the answer has no JSON form:`, e);
          reply = [9, e.message];
        }
      }
    } catch (e) {
      reply = thrown(p.name, e);
    }
    dropUnsent(made);
    return reply;
  }

  // ---- streams ----

  const wake = (l) => {
    const w = l.wake;
    l.wake = null;
    w?.();
  };

  const callStop = (l) => {
    try {
      if (typeof l.stop === 'function') l.stop();
    } catch (e) {
      console.error(`boink: ${l.name}: the stop function threw`, e);
    }
  };

  // The JS side of a stream stops, once: its signal aborts, its stop function runs (if the start
  // gave it already) and the handles it made and never sent are freed.
  const halt = (l) => {
    if (l.halted) return;
    l.halted = true;
    l.ac.abort();
    callStop(l);
    dropUnsent(l.made);
  };

  const finish = (l, answer) => {
    if (l.end) return;
    l.end = answer;
    halt(l);
    wake(l);
    l.sink?.(eventText(answer));
  };

  const emit = (l, value) => {
    if (l.end) return;
    let json;
    try {
      json = encode(value, l.scope) ?? 'null';
    } catch (e) {
      return finish(l, [9, e.message]);
    }
    if (l.sink) return l.sink(`v\t${json}`);
    if (l.queue.length >= 256) {
      l.queue.shift();
      if (warn && !l.dropped) console.warn(`boink: ${l.name}: 256 values not read, the oldest dropped`);
      l.dropped = true;
    }
    l.queue.push(json);
    wake(l);
  };

  // A stream that has not started. `scope` owns the handles of its values; `sink` takes its events
  // (`<boink:listen>`), else `next!` reads them from `queue`.
  const newStream = (scope, sink) => ({ name: '', queue: [], end: null, wake: null, stop: null, halted: false, ac: new AbortController(), made: [], scope, sink });

  // Run the stream endpoint of `text` into `l`. Gives the answer of a start that failed, or nothing.
  async function begin(text, l) {
    const p = await prepare(text);
    if (p.done) return p.done;
    l.name = p.name;
    // Stopped while the module loaded.
    if (l.halted) return;
    const ctx = context(l.ac.signal, l.made, {
      emit: (value) => emit(l, value),
      end: (error) => finish(l, error === undefined ? [8] : thrown(p.name, error)),
    });
    try {
      l.stop = await p.run(p.input, ctx);
    } catch (e) {
      halt(l);
      return thrown(p.name, e);
    }
    // The stream ended during its start: the stop function that the start gave runs now.
    if (l.halted) {
      callStop(l);
      dropUnsent(l.made);
    }
  }

  async function listen(text, task, ac) {
    const l = newStream(task?.scopes.at(-1));
    const failed = await begin(text, l);
    if (failed) return failed;
    if (ac.signal.aborted) {
      halt(l);
      return [2];
    }
    const id = nextListener++;
    listeners.set(id, l);
    l.scope?.conns.push(() => stopListener(id));
    return [200, '', undefined, id];
  }

  // The text of the event of `<boink:listen>` for the answer that ends a stream.
  const eventText = ([status, text]) => {
    if (status === 8) return 'e\t';
    if (status === 6) return `f\t${text}`;
    if (status === 4) return `t\t${text} was freed`;
    if (status === 5) return `t\tno JS module or export ${text}: build the app again`;
    return `t\t${text}`;
  };

  // `<boink:listen>`: it starts at once, and a change of its arguments is a new subscription.
  function subscribe(text, go) {
    const scope = { conns: [] };
    const l = newStream(scope, go);
    const id = nextListener++;
    listeners.set(id, l);
    begin(text, l).then((failed) => failed && finish(l, failed));
    return () => {
      stopListener(id);
      scope.conns.forEach((f) => f());
    };
  }

  const next = (l, ac) =>
    l.queue.length
      ? [200, l.queue.shift()]
      : l.end ??
        new Promise((done) => {
          l.wake = () => done(next(l, ac));
          ac.signal.addEventListener('abort', () => ((l.wake = null), done([2])), { once: true });
        });

  function stopListener(id) {
    const l = listeners.get(id);
    if (!l) return false;
    listeners.delete(id);
    // A stop from outside is no event.
    l.sink = null;
    finish(l, [8]);
    return true;
  }

  signal.addEventListener('abort', () => {
    for (const id of [...listeners.keys()]) stopListener(id);
    for (const id of [...handles.keys()]) free(id);
  });

  return (k, num, text, body, task, ac) => {
    if (k === 0) return subscribe(text, body);
    if (k === 230) return call(text, task, ac);
    if (k === 231) return [free(num) ? 200 : 4, `handle ${num}`];
    if (k === 232) return listen(text, task, ac);
    if (k === 233) {
      const l = listeners.get(num);
      return l ? next(l, ac) : [4, `listener ${num}`];
    }
    if (k === 234) return [stopListener(num) ? 200 : 4, `listener ${num}`];
    return [3, `JS effects have no kind ${k}`];
  };
}
