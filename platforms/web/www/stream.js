// stream.js: the web host of core Http's transfers (`Http.open!`, F10; kinds 105 to 109 of
// docs/gpu/DESIGN.md 5.3). An add-on: runtime.js calls the page's importer, `await
// options.addons.stream()`, the first time a task opens a transfer, then `stream(files)` (the
// picked files by id), which returns the handler of the kinds:
// `(k, num, text, body, task)` gives a promise of [status, text, body, num], never a rejection.
//
//   105 open: `num` the timeout until the head (0 none), `text` and `body` as kind 1 (directives
//       included: `boink-max-bytes`, `boink-file`, `boink-credentials`, `boink-redirect`,
//       `boink-init`, `boink-stream`). 200 and the transfer's id; the task's scope calls its abort at
//       its end.
//   106 the next event (waits): 200 with `num` 1 sent (`text` "SENT\tTOTAL"), 2 the head (`text`
//       the status, then `name\tvalue` lines and `boink-url`), 3 a chunk (`body`), 4 the end
//       (again on each later read); or 0 network error (`text`), 1 timeout.
//   107 a chunk of a `boink-stream` body (waits while the stream is full); 108 its end; 109 abort.
//
// Three ways to send. No body: fetch, its response body read as a stream, chunk by chunk. A body
// or a picked file: XMLHttpRequest, as fetch reports no upload progress (`Sent` from
// `upload.onprogress`); XHR has no response stream, so the body is one chunk at the load, and it
// always follows redirects and has none of fetch's other options (`boink-redirect`, `boink-init`).
// `boink-stream`: fetch with a ReadableStream body and `duplex: "half"` (Chromium, over HTTP/2);
// where the browser has no request streams the open answers so.
export function stream(files) {
  const all = new Map();
  let nextId = 1;
  return async (k, num, text, body, task) => {
    if (k === 105) return open(num, text, body, task);
    const s = all.get(num);
    if (!s) return [0, 'no such transfer'];
    if (k === 106) return s.next();
    if (k === 109) return s.stop(), [200];
    if (!s.w) return [0, 'not a body_stream transfer'];
    // A write waits while the stream is full (`ready`); the request's failure errors the stream.
    try {
      if (k === 107) await s.w.ready, s.w.write(body).catch(no);
      else s.w.close().catch(no);
      return [200];
    } catch (e) {
      return [0, msg(e)];
    }
  };

  function open(timeout, text, body, task) {
    const [first, ...lines] = text.split('\n');
    const sp = first.indexOf(' ');
    const [method, url] = [first.slice(0, sp), first.slice(sp + 1)];
    const headers = [];
    const d = {};
    for (const line of lines) {
      const [n, ...v] = line.split('\t');
      if (n.startsWith('boink-')) d[n.slice(6)] = v.join('\t');
      else if (v.length) headers.push([n, v.join('\t')]);
    }
    const max = d['max-bytes'] ? +d['max-bytes'] : Infinity;
    // `boink-file`: the picked file `ID`, or its part `ID\tSTART\tLEN`.
    const [fileId, at, len] = (d.file ?? '').split('\t');
    let file = d.file && files.get(+fileId);
    if (d.file && !file) return [0, 'no such file'];
    if (len !== undefined) file = file.slice(+at, +at + +len);
    // The events not read yet, the read that waits for one, the end once it came.
    const q = [];
    let wake = null;
    let over = false;
    let late = false;
    const push = (e) => {
      if (over) return;
      if (e[0] !== 200 || e[3] === 4) over = true;
      q.push(e);
      wake?.();
    };
    const fail = (e) => push([late ? 1 : 0, late ? '' : msg(e)]);
    const ac = new AbortController();
    let xhr = null;
    const id = nextId++;
    const s = {
      next: async () => {
        while (!q.length && !over) await new Promise((done) => (wake = done));
        wake = null;
        return q.length ? q.shift() : [200, '', undefined, 4];
      },
      // Abort (`cancel!`, the scope's end): the reads after it give the end.
      stop: () => {
        if (!over) (over = true), (q.length = 0), ac.abort(), xhr?.abort(), wake?.();
      },
    };
    all.set(id, s);
    task?.scopes.at(-1)?.conns.push(() => (s.stop(), all.delete(id)));
    const timer = timeout > 0 ? setTimeout(() => ((late = true), ac.abort(), xhr?.abort()), timeout) : 0;
    const head = (status, pairs, final) => {
      clearTimeout(timer);
      push([200, [status, ...pairs.map(([n, v]) => `${n}\t${v}`), `boink-url\t${final}`].join('\n'), undefined, 2]);
    };
    if (body.length || file) {
      const x = (xhr = new XMLHttpRequest());
      x.open(method, url);
      for (const [n, v] of headers) x.setRequestHeader(n, v);
      x.responseType = 'arraybuffer';
      x.withCredentials = d.credentials === 'include';
      x.upload.onprogress = x.upload.onload = (e) => push([200, `${e.loaded}\t${e.lengthComputable ? e.total : ''}`, undefined, 1]);
      x.onreadystatechange = () => {
        if (x.readyState === 2) head(x.status, x.getAllResponseHeaders().trim().split(/\r?\n/).filter(Boolean).map((l) => [l.slice(0, l.indexOf(':')), l.slice(l.indexOf(':') + 1).trim()]), x.responseURL);
      };
      x.onload = () => {
        const b = new Uint8Array(x.response || 0);
        if (b.length > max) return fail(new Error('BodyTooLarge'));
        if (b.length) push([200, '', b, 3]);
        push([200, '', undefined, 4]);
      };
      x.onerror = x.ontimeout = () => fail(new Error('network error'));
      x.onabort = () => late && fail();
      x.send(file || body);
      return [200, '', undefined, id];
    }
    const opts = { ...(d.init && JSON.parse(d.init)), method, headers, credentials: d.credentials, redirect: d.redirect, signal: ac.signal };
    if (d.stream) {
      // Request streams: the browser reads `duplex` and sets no content-type for a stream body.
      let dup = false;
      const ok = !new Request(location.href, { method: 'POST', body: new ReadableStream(), get duplex() {
        return (dup = true), 'half';
      } }).headers.has('content-type');
      if (!(ok && dup)) return all.delete(id), [0, 'request streams: not in this browser'];
      const ts = new TransformStream();
      s.w = ts.writable.getWriter();
      opts.body = ts.readable;
      opts.duplex = 'half';
    }
    (async () => {
      try {
        const r = await fetch(url, opts);
        head(r.type[0] == 'o' ? 0 : r.status, [...r.headers], r.url);
        const rd = r.body?.getReader();
        let n = 0;
        for (;;) {
          const got = rd && (await rd.read());
          if (!got || got.done) break;
          n += got.value.length;
          if (n > max) throw new Error('BodyTooLarge');
          push([200, '', got.value, 3]);
          // Read on only once the task took the chunks (the stream's own backpressure).
          while (q.length > 2 && !over) await new Promise((done) => setTimeout(done, 10));
        }
        push([200, '', undefined, 4]);
      } catch (e) {
        fail(e);
        s.w?.abort(e).catch(no);
      }
    })();
    return [200, '', undefined, id];
  }
}

const msg = (e) => (e && e.message ? e.message : String(e));
const no = () => {};
