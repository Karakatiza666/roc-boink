// The HTTP stubs of the web spec runner (docs/BOINK_SPECS.md 6.22, row SP5). Test-only: no
// release page loads it. serve.mjs puts it in the page, before
// runtime.js (it reads the test clock when a request is made), only when the page URL has `http`
// (tests/spec/web.roc adds it for a spec with
// `stub-http`, `stub-http-reject`, `expect-request`, `run-effect` or `expect-pending-effects`).
//
// It takes the place of `fetch`, so a task's request (runtime.js: `Io` kind 1 and the `Await`
// request) is answered as the native runner answers it (packages/spec/Native.roc):
//   - the last `stub-http` for the request's URL (the string the app gave) answers it, and a
//     `stub-http-reject` that names that stub's label, or the URL, rejects it instead; a request
//     no stub names goes on to the network (the dev server's own routes, the app's wasm);
//   - the stub is read when the request is made, and its answer comes `:after` ms of the test
//     clock later (testClock.advance), at once when `:after` is 0; a canceled request (its
//     AbortSignal) is not answered;
//   - a stub with `:chunks` answers a transfer (`Http.open!`, stream.js reads the response body)
//     with a body stream whose chunk N comes N × `:every` ms after the head, the end with the
//     last chunk, as the native runner's reads (Native.roc, wait kind 206); its abort stops the
//     chunks; a whole read of that response (kind 1: `arrayBuffer`) gets the chunks joined at once;
//   - a `timeout` rejection is the app's own time limit (the timer runtime.js set just before
//     the request) fired at once, so the app sees what it sees when its limit passes; an
//     app with no limit gets a network failure; a `network` rejection is a TypeError;
//   - every request is kept (`method`, the URL, the headers the app sent, the body as text),
//     answered or not, for `expect`.
// A request that a stub names is an effect, numbered in send order from 1. `run(n)` answers
// effect n now, whatever its `:after`; `pending()` counts the effects not answered yet.
// A reload loses the stubs and the requests: the page loads again.
(() => {
  const inner = window.fetch;
  const stubs = [];
  const sent = [];
  const effects = [];
  const decoder = new TextDecoder();
  // The headers as runtime.js gives them (an array of pairs, repeated names kept), a Headers or an object.
  const headersOf = (h) => (h instanceof Headers ? [...h.entries()] : Array.isArray(h) ? h : Object.entries(h ?? {})).map(([name, value]) => [String(name), String(value)]);
  const bodyOf = (b) => (b == null ? '' : typeof b === 'string' ? b : b instanceof Uint8Array || b instanceof ArrayBuffer ? decoder.decode(b) : '');
  // The stub for a URL, as Native.stub_for: the last stub, or the rejection that names its label or the URL.
  const lookup = (url) => {
    let found = null;
    let label = url;
    for (const s of stubs) {
      if (s.reject === undefined && s.url === url) [found, label] = [s, s.label];
      else if (s.reject !== undefined && (s.label === label || s.label === url)) found = s;
    }
    return found;
  };
  const encoder = new TextEncoder();
  const respond = (s, signal) => {
    const init = { status: s.status, headers: s.headers };
    if ([101, 204, 205, 304].includes(s.status)) return new Response(null, init);
    if (!s.chunks?.length) return new Response(s.body, init);
    const timers = [];
    const stop = () => timers.forEach(clearTimeout);
    const r = new Response(
      new ReadableStream({
        start(c) {
          s.chunks.forEach((x, i) =>
            timers.push(
              setTimeout(() => {
                c.enqueue(encoder.encode(x));
                if (i === s.chunks.length - 1) c.close();
              }, (i + 1) * s.every),
            ),
          );
          signal?.addEventListener('abort', () => { stop(); try { c.error(new DOMException('The operation was aborted.', 'AbortError')); } catch {} }, { once: true });
        },
        cancel: stop,
      }),
      init,
    );
    r.arrayBuffer = async () => (stop(), encoder.encode(s.chunks.join('')).buffer);
    return r;
  };
  window.fetch = (input, init = {}) => {
    const url = typeof input === 'string' ? input : input.url;
    const method = init.method ?? (typeof input === 'string' ? 'GET' : input.method);
    // The time limit runtime.js set in this turn, just before it called fetch.
    const limit = window.testClock?.justSet?.() ?? 0;
    sent.push({ method, url, headers: headersOf(init.headers), body: bodyOf(init.body) });
    const hit = lookup(url);
    if (!hit) return inner(input, init);
    const effect = { n: effects.length + 1, method, url, done: false };
    effects.push(effect);
    return new Promise((resolve, reject) => {
      let timer = 0;
      const end = (how) => {
        if (effect.done) return;
        effect.done = true;
        clearTimeout(timer);
        how();
      };
      const abort = () => end(() => reject(new DOMException('The operation was aborted.', 'AbortError')));
      if (init.signal) {
        if (init.signal.aborted) return abort();
        init.signal.addEventListener('abort', abort, { once: true });
      }
      const answer = () => {
        if (hit.reject === undefined) return end(() => resolve(respond(hit, init.signal)));
        if (hit.reject === 'timeout' && limit && testClock.fire(limit)) return; // its abort ends the request
        end(() => reject(new TypeError(hit.detail || 'Failed to fetch')));
      };
      effect.run = answer;
      timer = setTimeout(answer, hit.after ?? 0);
    });
  };
  window.testHttp = {
    stub(label, url, status, body, headers, after, chunks = [], every = 0) {
      stubs.push({ label, url, status, body, headers, after, chunks, every });
    },
    reject(label, reject, detail) {
      stubs.push({ label, reject, detail });
    },
    pending: () => effects.filter((e) => !e.done).length,
    run(n) {
      const e = effects[n - 1];
      if (!e) return `no effect ${n}: ${effects.length} sent`;
      if (e.done) return `effect ${n} (${e.method} ${e.url}) already ran`;
      e.run();
      return '';
    },
    // The requests sent that are `method` `url` with each header (the name in any case, the
    // value exactly) and the body (null: any); '' when their number is `count`.
    expect(url, method, headers, body, count) {
      const got = sent.filter(
        (r) =>
          r.url === url &&
          r.method === method &&
          headers.every(([n, v]) => r.headers.some(([m, w]) => m.toLowerCase() === n.toLowerCase() && w === v)) &&
          (body === null || r.body === body),
      ).length;
      if (got === count) return '';
      const all = sent.length === 0 ? 'none' : sent.map((r) => `${r.method} ${r.url}`).join(', ');
      return `${got} of the app's requests are ${method} ${url} (${count} expected; it sent ${all})`;
    },
  };
})();
