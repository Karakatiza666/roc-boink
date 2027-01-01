// Dev server for the Boink examples, adapted from Joy's www/serve.mjs
// (Apache-2.0, licenses/joy/), changed. Run from the repo root: node platforms/web/www/serve.mjs <port> <opt>
// Each app is under its own prefix, for example /counter/. The wasm comes
// from build/<opt>/<app>.wasm. A page
// with the marker <!--ssr--> gets build/<opt>/<app>.html there. A page URL with
// `manual-time` (the web spec runner) also gets the test clock, test-clock.js, as the
// page's first script (docs/BOINK_SPECS.md 6.1); no other page loads it. With `bare` (a
// spec with `(setup (bare))`, 6.11), the page comes without its stylesheets (6.5, 6.7). With `resub`, the page also gets the web host
// line's hook, test-resub.js (6.7). With `template`, the hook of the web host line `template`,
// test-template.js (TR1). With `tape`, the tape hook, test-tape.js. With `ports`, the port hooks, test-ports.js (6.15). With `js`, the
// JS effect hook, test-js.js (6.27). With
// `hold`, the boot hold, test-hold.js (6.18). With `nojspi`, a browser without JSPI,
// test-nojspi.js (RD1a). With `blocked-storage`, blocked site data, test-blocked-storage.js (6.23). With `http`, the HTTP stubs of the spec runner, test-http.js (6.22). Every page gets check-repairs.js, the check
// flavor's lines of hydration's repairs (JF3 M7). With
// `quiet` (scripts/safari-spec.py: Safari's WebDriver has no init script), the count of what
// can still reply to the app, tests/spec/quiet.js, as the page's very first script, before the
// test clock, as the web runner's `addInitScript` (6.1).
import http from 'node:http';
import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';

const port = Number(process.argv[2] ?? 8788);
const opt = process.argv[3] ?? 'speed';
const headers = (type) => ({ 'content-type': type, 'cache-control': 'no-store' });

function routeFor(app, rest) {
  const ex = `examples/${app}`;
  // A template app has no page files of its own: it takes those of its L3 twin (examples/todomvc, examples/todomvc_l3).
  const l3 = `${ex}_l3`;
  // A served spec app of tests/spec (scripts/spec-web.sh builds it); rec_cap is rec_tree with other flags.
  const spec = `tests/spec/${app === 'rec_cap' ? 'rec_tree' : app}`;
  switch (rest) {
    case '/':
      return { files: [`${ex}/www/test-page.html`, `${ex}/www/index.html`, `${l3}/www/test-page.html`, `${l3}/www/index.html`, `${spec}/www/test-page.html`, 'platforms/web/www/index.html'], type: 'text/html' };
    case '/style.css':
      return { files: [`${ex}/www/style.css`, `${l3}/www/style.css`], type: 'text/css' };
    case '/runtime.js':
      return { files: ['platforms/web/www/runtime.js'], type: 'text/javascript' };
    case '/router.js':
      return { files: ['platforms/web/www/router.js'], type: 'text/javascript' };
    case '/stream.js':
      return { files: ['platforms/web/www/stream.js'], type: 'text/javascript' };
    case '/locks.js':
      return { files: ['platforms/web/www/locks.js'], type: 'text/javascript' };
    case '/gpu.js':
      return { files: ['platforms/web/www/gpu.js'], type: 'text/javascript' };
    case '/game.js':
      return { files: ['platforms/web/www/game.js'], type: 'text/javascript' };
    case '/render.js':
      return { files: ['platforms/web/www/render.js'], type: 'text/javascript' };
    case '/send.js':
      return { files: ['platforms/web/www/send.js'], type: 'text/javascript' };
    case '/controls.js':
      return { files: ['platforms/web/www/controls.js'], type: 'text/javascript' };
    case '/devices.js':
      return { files: ['platforms/web/www/devices.js'], type: 'text/javascript' };
    case '/assets.js':
      return { files: ['platforms/web/www/assets.js'], type: 'text/javascript' };
    case '/pictures.js':
      return { files: ['platforms/web/www/pictures.js'], type: 'text/javascript' };
    case '/blocks.js':
      return { files: ['platforms/web/www/blocks.js'], type: 'text/javascript' };
    case '/packs.js':
      return { files: ['platforms/web/www/packs.js'], type: 'text/javascript' };
    case '/text.js':
      return { files: ['platforms/web/www/text.js'], type: 'text/javascript' };
    case '/audio.js':
      return { files: ['platforms/web/www/audio.js'], type: 'text/javascript' };
    case '/saves.js':
      return { files: ['platforms/web/www/saves.js'], type: 'text/javascript' };
    case '/audio.mixer.wasm':
    case '/audio.decode.wasm':
    case '/packs.decode.wasm':
    case '/packs.heights.wasm':
      return { files: [`platforms/web/www${rest}`], type: 'application/wasm' };
    case '/region.js':
      return { files: ['platforms/web/www/region.js'], type: 'text/javascript' };
    case '/jobs.js':
      return { files: ['platforms/web/www/jobs.js'], type: 'text/javascript' };
    case '/paste.js':
      return { files: ['platforms/web/www/paste.js'], type: 'text/javascript' };
    case '/observe.js':
      return { files: ['platforms/web/www/observe.js'], type: 'text/javascript' };
    case '/media.js':
      return { files: ['platforms/web/www/media.js'], type: 'text/javascript' };
    case '/pointer.js':
      return { files: ['platforms/web/www/pointer.js'], type: 'text/javascript' };
    case '/test-clock.js':
      return { files: ['platforms/web/www/test-clock.js'], type: 'text/javascript' };
    case '/test-resub.js':
      return { files: ['platforms/web/www/test-resub.js'], type: 'text/javascript' };
    case '/tape.js':
      return { files: ['platforms/web/www/tape.js'], type: 'text/javascript' };
    case '/test-tape.js':
      return { files: ['platforms/web/www/test-tape.js'], type: 'text/javascript' };
    case '/test-http.js':
      return { files: ['platforms/web/www/test-http.js'], type: 'text/javascript' };
    case '/test-ports.js':
      return { files: ['platforms/web/www/test-ports.js'], type: 'text/javascript' };
    case '/test-js.js':
      return { files: ['platforms/web/www/test-js.js'], type: 'text/javascript' };
    case '/check-repairs.js':
      return { files: ['platforms/web/www/check-repairs.js'], type: 'text/javascript' };
    case '/test-hold.js':
      return { files: ['platforms/web/www/test-hold.js'], type: 'text/javascript' };
    case '/test-nojspi.js':
      return { files: ['platforms/web/www/test-nojspi.js'], type: 'text/javascript' };
    case '/test-blocked-storage.js':
      return { files: ['platforms/web/www/test-blocked-storage.js'], type: 'text/javascript' };
    case '/test-template.js':
      return { files: ['platforms/web/www/test-template.js'], type: 'text/javascript' };
    case '/test-quiet.js':
      return { files: ['tests/spec/quiet.js'], type: 'text/javascript' };
    case '/app.wasm':
      return { files: [`build/${opt}/${app}.wasm`], type: 'application/wasm' };
    default:
      // An asset of an app, and one that its plugins made.
      if (/^\/assets\/(?!.*\.\.)[^\\]+$/.test(rest)) return { files: [ex, l3, spec].flatMap((dir) => [`${dir}${rest}`, `${dir}/.boink/app${rest}`]), type: 'application/octet-stream' };
      // A data file of an app, for example examples/calculator_l3/www/answer.
      return /^\/[a-z0-9_]+$/.test(rest) ? { files: [`${ex}/www${rest}`], type: 'text/plain' } : null;
  }
}

// F6 (examples/api_l3/app.roc): the users, the ids that /flaky has failed once, and the cookie login.
const users = [
  { id: 1, name: 'ann', email: 'ann@example.com' },
  { id: 2, name: 'bob', email: 'bob@example.com' },
  { id: 3, name: 'cy', email: 'cy@example.com' },
];
const flaked = new Set();
// FM4 (examples/form): the hits of /api/names/<name>, the signup POSTs, the dropped requests.
let formStats = { names: {}, posts: 0, aborts: [] };
// GET /held/<name> requests that wait for /held-release/<name> (tests/e2e/comps_test.roc), by name:
// the set that waits and the number of requests seen.
const held = new Map();

// Routes for the effect examples (examples/fetch_l3/app.roc, examples/upload_l3/app.roc and examples/api_l3/app.roc).
// Absolute paths, so they are not app prefixes.
function api(req, res, path) {
  if (req.method === 'GET' && path === '/quote') {
    res.writeHead(200, headers('application/json'));
    res.end(JSON.stringify(['A real fetch, answered by the dev server.']));
    return true;
  }
  if (req.method === 'GET' && path === '/slow') {
    setTimeout(() => {
      res.writeHead(200, headers('application/json'));
      res.end('["late"]');
    }, 2000);
    return true;
  }
  // GET /after/<ms>: the answer comes after <ms> milliseconds (tasks.roc).
  const after = /^\/after\/(\d+)$/.exec(path);
  if (req.method === 'GET' && after) {
    setTimeout(() => {
      res.writeHead(200, headers('application/json'));
      res.end(JSON.stringify(`after ${after[1]}`));
    }, Number(after[1]));
    return true;
  }
  // GET /held/<name>: the answer comes when /held-release/<name> is called, not after a time, so a test
  // does not race a timer. A request the client drops (an abort) leaves the set. GET /held-count/<name>
  // answers `<waiting>/<seen>`: how many wait, and how many came in all, so a test can tell the
  // new request from an old one that is still being aborted. GET /held-release/<name> answers
  // all that wait with `held <name>` and replies with how many it answered.
  const hold = /^\/held(|-count|-release)\/([a-z0-9_]+)$/.exec(path);
  if (req.method === 'GET' && hold) {
    const [, verb, key] = hold;
    const entry = held.get(key) ?? { waiting: new Set(), seen: 0 };
    const { waiting } = entry;
    held.set(key, entry);
    if (verb === '') {
      entry.seen += 1;
      waiting.add(res);
      res.on('close', () => waiting.delete(res));
      return true;
    }
    const count = waiting.size;
    if (verb === '-release') {
      for (const r of [...waiting]) {
        r.writeHead(200, headers('application/json'));
        r.end(JSON.stringify(`held ${key}`));
      }
      waiting.clear();
    }
    res.writeHead(200, headers('text/plain'));
    res.end(verb === '-count' ? `${count}/${entry.seen}` : String(count));
    return true;
  }
  // GET /search?q=<query> (examples/search_l3/app.roc): the words that contain the query,
  // one per line. A one-letter query takes 600 ms, a longer one 60 ms, so a newer
  // search answers before an older one; "boom" fails with 500.
  if (req.method === 'GET' && path === '/search') {
    const q = new URL(req.url, 'http://localhost').searchParams.get('q') ?? '';
    const words = ['apple', 'apricot', 'banana', 'blueberry', 'cherry', 'grape', 'papaya'];
    setTimeout(() => {
      if (q === 'boom') {
        res.writeHead(500, headers('text/plain'));
        return res.end('boom');
      }
      res.writeHead(200, headers('text/plain'));
      res.end(words.filter((w) => w.includes(q)).join('\n'));
    }, q.length <= 1 ? 600 : 60);
    return true;
  }
  // POST /signup (examples/search_l3/app.roc): after 400 ms, "welcome <name>", or 409 for "taken".
  if (req.method === 'POST' && path === '/signup') {
    const parts = [];
    req.on('data', (c) => parts.push(c));
    req.on('end', () =>
      setTimeout(() => {
        const name = Buffer.concat(parts).toString();
        res.writeHead(name === 'taken' ? 409 : 200, headers('text/plain'));
        res.end(name === 'taken' ? 'taken' : `welcome ${name}`);
      }, 400),
    );
    return true;
  }
  // GET /api/users[?q=<text>]: the users whose name contains the text. POST /api/users (JSON
  // name and email): 201 with the new user, or 422 with `{"errors":[{"field","message"}]}`.
  if (path === '/api/users' && req.method === 'GET') {
    const q = (new URL(req.url, 'http://localhost').searchParams.get('q') ?? '').toLowerCase();
    res.writeHead(200, headers('application/json'));
    res.end(JSON.stringify(users.filter((u) => u.name.includes(q))));
    return true;
  }
  if (path === '/api/users' && req.method === 'POST') {
    const parts = [];
    req.on('data', (c) => parts.push(c));
    req.on('end', () => {
      let body = {};
      try {
        body = JSON.parse(Buffer.concat(parts).toString());
      } catch {}
      const errors = [];
      if (!String(body.name ?? '').trim()) errors.push({ field: 'name', message: 'is required' });
      if (!/^[^@\s]+@[^@\s]+$/.test(String(body.email ?? ''))) errors.push({ field: 'email', message: 'must be an address' });
      if (errors.length) {
        res.writeHead(422, headers('application/json'));
        return res.end(JSON.stringify({ errors }));
      }
      const user = { id: users.length + 1, name: body.name.trim(), email: body.email };
      users.push(user);
      res.writeHead(201, headers('application/json'));
      res.end(JSON.stringify(user));
    });
    return true;
  }
  // RT7 (examples/routes): GET /api/posts/<n> is post n (1 to 99, else 404) as JSON title and
  // body; POST /api/posts (JSON title) is 201, or 422 with no title.
  const post = /^\/api\/posts\/(\d+)$/.exec(path);
  if (post && req.method === 'GET') {
    const n = Number(post[1]);
    res.writeHead(n >= 1 && n <= 99 ? 200 : 404, headers('application/json'));
    res.end(n >= 1 && n <= 99 ? JSON.stringify({ title: `Post ${n}`, body: `The text of post ${n}.` }) : '{}');
    return true;
  }
  if (path === '/api/posts' && req.method === 'POST') {
    const parts = [];
    req.on('data', (c) => parts.push(c));
    req.on('end', () => {
      let title = '';
      try {
        title = String(JSON.parse(Buffer.concat(parts).toString()).title ?? '');
      } catch {}
      res.writeHead(title ? 201 : 422, headers('application/json'));
      res.end(title ? '' : JSON.stringify({ errors: [{ field: 'title', message: 'is required' }] }));
    });
    return true;
  }
  // /flaky?id=<id>, any method: 503 the first time for an id, then 200 "ok <id>".
  if (path === '/flaky') {
    req.resume();
    req.on('end', () => {
      const id = new URL(req.url, 'http://localhost').searchParams.get('id') ?? '';
      const first = !flaked.has(id);
      flaked.add(id);
      res.writeHead(first ? 503 : 200, headers('text/plain'));
      res.end(first ? 'try again' : `ok ${id}`);
    });
    return true;
  }
  // POST /login sets the session cookie; GET /me says who it names (401 without it).
  if (req.method === 'POST' && path === '/login') {
    req.resume();
    req.on('end', () => {
      res.writeHead(204, { 'set-cookie': 'session=ann; Path=/; HttpOnly; SameSite=Lax', 'cache-control': 'no-store' });
      res.end();
    });
    return true;
  }
  if (req.method === 'GET' && path === '/me') {
    const who = /(?:^|;\s*)session=([^;]+)/.exec(req.headers.cookie ?? '')?.[1];
    res.writeHead(who ? 200 : 401, headers('text/plain'));
    res.end(who ?? 'no session');
    return true;
  }
  // FM4 (examples/form, tests/e2e/form_test.roc).
  // GET /api/names/<name>: 200 for the taken name ann, 404 for any other (free) name, after 50 ms, or
  // after 1500 ms for a name that starts with "slow". Each request counts a hit for its name; one
  // the client dropped before the answer (an `AbortController` abort) is logged in `aborts`.
  // Only ann is taken: tests/spec/specs/form_task.scm leaves the check of its free name bob unstubbed,
  // so that request reaches this server and must get a 404.
  const name = /^\/api\/names\/([^/]+)$/.exec(path)?.[1];
  if (req.method === 'GET' && name !== undefined) {
    const n = decodeURIComponent(name);
    formStats.names[n] = (formStats.names[n] ?? 0) + 1;
    const timer = setTimeout(() => {
      res.writeHead(n === 'ann' ? 200 : 404, headers('text/plain'));
      res.end(n);
    }, n.startsWith('slow') ? 1500 : 50);
    res.on('close', () => {
      if (!res.writableFinished) formStats.aborts.push(`GET /api/names/${n}`);
      clearTimeout(timer);
    });
    return true;
  }
  // POST /api/signup (JSON name, email, agree, rows): 422 for an email that contains "taken"
  // (`{"errors":[{"path":"email","message":"already registered"}]}`) and for a row labeled "bad"
  // (RFC 9457 style `{"pointer":"#/rows/<index>/label","detail":"not allowed"}`); after 1500 ms a
  // 422 for an email that starts with "slow422" and a 201 for one that starts with "late"; any
  // other body is a 201 at once. Counts every POST and logs one that the client dropped.
  if (req.method === 'POST' && path === '/api/signup') {
    const parts = [];
    req.on('data', (c) => parts.push(c));
    req.on('end', () => {
      formStats.posts += 1;
      let body = {};
      try {
        body = JSON.parse(Buffer.concat(parts).toString());
      } catch {}
      const email = String(body.email ?? '');
      const errors = [];
      if (email.includes('taken') || email.startsWith('slow422')) errors.push({ path: 'email', message: 'already registered' });
      (body.rows ?? []).forEach((l, i) => {
        if (l === 'bad') errors.push({ pointer: `#/rows/${i}/label`, detail: 'not allowed' });
      });
      const timer = setTimeout(
        () => {
          if (errors.length) {
            res.writeHead(422, headers('application/json'));
            return res.end(JSON.stringify({ errors }));
          }
          res.writeHead(201, headers('application/json'));
          res.end(JSON.stringify({ ok: true }));
        },
        email.startsWith('slow422') || email.startsWith('late') ? 1500 : 0,
      );
      res.on('close', () => {
        if (!res.writableFinished) formStats.aborts.push('POST /api/signup');
        clearTimeout(timer);
      });
    });
    return true;
  }
  // PUT /api/drafts: 200. GET /api/form-stats: the counters as JSON. DELETE /api/form-stats: reset.
  if (req.method === 'PUT' && path === '/api/drafts') {
    req.resume();
    req.on('end', () => {
      res.writeHead(200, headers('text/plain'));
      res.end('saved');
    });
    return true;
  }
  if (path === '/api/form-stats') {
    if (req.method === 'DELETE') formStats = { names: {}, posts: 0, aborts: [] };
    res.writeHead(200, headers('application/json'));
    res.end(JSON.stringify(formStats));
    return true;
  }
  // F3 (tests/spec/fetch_directives.roc): /moved redirects to /echo-url, which gives the
  // method, the path, how many `boink-` headers came and the x-rep header (repeats joined).
  if (path === '/moved') {
    res.writeHead(302, { location: '/echo-url' });
    res.end();
    return true;
  }
  if (path === '/echo-url') {
    const boink = Object.keys(req.headers).filter((n) => n.startsWith('boink-')).length;
    res.writeHead(200, headers('text/plain'));
    res.end(`${req.method} ${req.url} boink:${boink} x-rep:${req.headers['x-rep'] ?? ''}`);
    return true;
  }
  // F10 (tests/spec/fetch_directives.roc, the transfers of stream.js): /ndjson sends four lines
  // 40 ms apart, each in a write of its own (chunked, no content-length); POST /count answers
  // how many body bytes came.
  if (req.method === 'GET' && path === '/ndjson') {
    res.writeHead(200, headers('application/x-ndjson'));
    let k = 0;
    const tick = () => (++k > 4 ? res.end() : (res.write(`{"n":${k}}\n`), setTimeout(tick, 40)));
    tick();
    return true;
  }
  if (req.method === 'POST' && path === '/count') {
    let n = 0;
    req.on('data', (c) => (n += c.length));
    req.on('end', () => {
      res.writeHead(200, headers('text/plain'));
      res.end(`got ${n}`);
    });
    return true;
  }
  // Send the body back, with the x-test request header as x-echo.
  if (req.method === 'POST' && path === '/echo') {
    const parts = [];
    req.on('data', (c) => parts.push(c));
    req.on('end', () => {
      res.writeHead(200, { ...headers('text/plain'), 'x-echo': req.headers['x-test'] ?? '' });
      res.end(Buffer.concat(parts));
    });
    return true;
  }
  // GET /api/history (examples/chat_l3/app.roc): the chat history, "user\ttext" lines.
  if (req.method === 'GET' && path === '/api/history') {
    res.writeHead(200, headers('text/plain'));
    res.end(history.join('\n'));
    return true;
  }
  // GET /ws/log: what the WebSocket routes saw (opens and closes, with the request path
  // and query, so a test can tell its own connections), for tests. POST
  // /ws/kick?route=/ws/chat closes those connections from the server (4000), for reconnects.
  if (req.method === 'GET' && path === '/ws/log') {
    res.writeHead(200, headers('application/json'));
    res.end(JSON.stringify(wsLog));
    return true;
  }
  if (req.method === 'POST' && path === '/ws/kick') {
    const only = new URL(req.url, 'http://localhost').searchParams.get('route');
    for (const c of [...conns]) if (!only || c.route === only) c.close(4000, 'kicked');
    res.writeHead(200, headers('text/plain'));
    res.end('ok');
    return true;
  }
  if (req.method === 'POST' && path === '/upload') {
    req.resume();
    req.on('end', () => {
      // A `boink-` request header is a directive for the host; it never goes to a server.
      const leaked = Object.keys(req.headers).some((h) => h.startsWith('boink-'));
      res.writeHead(leaked ? 400 : 200, headers('text/plain'));
      res.end(leaked ? 'a boink- header reached the server' : 'ok');
    });
    return true;
  }
  return false;
}

// ---- WebSockets (RFC 6455, by hand: Node has no server) for examples/chat_l3/app.roc and
// examples/sockets_l3/app.roc. /ws/echo sends each message back; "close CODE REASON" makes
// the server close; "big N" sends a text of N bytes. /ws/chat sends each message to
// every chat connection; /ws/presence the same for "typing\tuser" events.
const history = ['bot\twelcome'];
const wsLog = [];
const conns = new Set();

function wsFrame(op, payload) {
  const n = payload.length;
  const head = n < 126 ? Buffer.from([0x80 | op, n]) : n < 65536 ? Buffer.from([0x80 | op, 126, n >> 8, n & 255]) : Buffer.concat([Buffer.from([0x80 | op, 127]), (() => { const b = Buffer.alloc(8); b.writeBigUInt64BE(BigInt(n)); return b; })()]);
  return Buffer.concat([head, payload]);
}

function wsAccept(req, socket, route) {
  const key = req.headers['sec-websocket-key'];
  const accept = createHash('sha1').update(`${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11`).digest('base64');
  const proto = (req.headers['sec-websocket-protocol'] ?? '').split(',')[0].trim();
  socket.write(`HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${accept}\r\n${proto ? `Sec-WebSocket-Protocol: ${proto}\r\n` : ''}\r\n`);
  const c = { route, name: req.url, closed: false };
  c.send = (op, data) => !c.closed && socket.write(wsFrame(op, Buffer.isBuffer(data) ? data : Buffer.from(data)));
  c.close = (code, reason) => {
    if (c.closed) return;
    const b = Buffer.alloc(2);
    b.writeUInt16BE(code);
    c.send(8, Buffer.concat([b, Buffer.from(reason)]));
    c.closed = true;
    wsLog.push(`server close ${c.name} ${code} ${reason}`);
    setTimeout(() => socket.end(), 50);
  };
  conns.add(c);
  wsLog.push(`open ${c.name}`);
  let buf = Buffer.alloc(0);
  socket.on('data', (d) => {
    buf = Buffer.concat([buf, d]);
    for (;;) {
      if (buf.length < 2) return;
      const op = buf[0] & 15;
      let n = buf[1] & 127;
      let at = 2;
      if (n === 126) [n, at] = [buf.readUInt16BE(2), 4];
      else if (n === 127) [n, at] = [Number(buf.readBigUInt64BE(2)), 10];
      if (buf.length < at + 4 + n) return;
      const mask = buf.subarray(at, at + 4);
      const data = Buffer.from(buf.subarray(at + 4, at + 4 + n).map((b, i) => b ^ mask[i & 3]));
      buf = buf.subarray(at + 4 + n);
      if (op === 8) {
        const code = data.length >= 2 ? data.readUInt16BE(0) : 1005;
        wsLog.push(`client close ${c.name} ${code} ${data.subarray(2).toString()}`);
        if (!c.closed) {
          c.send(8, data.subarray(0, 2));
          c.closed = true;
        }
        conns.delete(c);
        socket.end();
        return;
      }
      if (op === 9) c.send(10, data);
      else if (op === 1 || op === 2) onMessage(c, op, data);
    }
  });
  socket.on('close', () => conns.delete(c));
  socket.on('error', () => conns.delete(c));
}

function onMessage(c, op, data) {
  const text = data.toString();
  if (c.route === '/ws/echo') {
    const close = /^close (\d+) ?(.*)$/.exec(text);
    const big = /^big (\d+)$/.exec(text);
    if (op === 1 && close) c.close(Number(close[1]), close[2]);
    else if (op === 1 && big) c.send(1, 'x'.repeat(Number(big[1])));
    else c.send(op, data);
  } else {
    if (c.route === '/ws/chat') history.push(text);
    for (const o of conns) if (o.route === c.route) o.send(1, data);
  }
}

http
  .createServer(async (req, res) => {
    const url = new URL(req.url, 'http://localhost');
    const path = decodeURIComponent(url.pathname);
    if (api(req, res, path)) return;
    const at = path.indexOf('/', 1);
    if (at < 0 && path.length > 1) {
      res.writeHead(301, { location: `${path}/` });
      return res.end();
    }
    const app = path.slice(1, at);
    const route0 = /^[a-z0-9_]+$/.test(app) ? routeFor(app, path.slice(at)) : null;
    // The history fallback of a routed app (RT4): a request for a page (`accept: text/html`)
    // under the app's prefix, with no file extension and no file of that name, gets the app's
    // page, whose relative URLs (`'./runtime.js'`) then point at the prefix.
    const wantsPage = req.method === 'GET' && /^[a-z0-9_]+$/.test(app) && (req.headers.accept ?? '').includes('text/html') && !/\.[^/]*$/.test(path.slice(at));
    const shell = wantsPage ? { ...routeFor(app, '/'), shell: true } : null;
    for (const [route, file] of [...(route0?.files ?? []).map((f) => [route0, f]), ...(shell?.files ?? []).map((f) => [shell, f])]) {
      try {
        let body = await readFile(file);
        // A page with the marker gets the static render of its app (hydration, docs 11.7).
        if (route.type === 'text/html' && body.includes('<!--ssr-->')) {
          const ssr = await readFile(`build/${opt}/${app}.html`, 'utf8').catch(() => '');
          body = body.toString().replace('<!--ssr-->', () => ssr);
        }
        // `bare` (the web spec runner, for a spec with `(setup (bare))`, 6.11): the page without its style, as the Blitz window has
        // none, so a spec's sizes, places and scroll offsets match the Blitz host's
        // (docs/BOINK_SPECS.md 6.5): the shared page's <style>, and since SP4a (6.7) an app's
        // own page's stylesheets too (tests/parity/specs/todos_flip.scm: parity.mjs ran it on
        // a page with none, and examples/todomvc_l3's style.css makes an add move the rows).
        if (route.type === 'text/html' && url.searchParams.has('bare')) {
          body = body.toString().replace(/<style>[\s\S]*?<\/style>\n?\s*/g, '').replace(/<link rel="stylesheet"[^>]*>\n?\s*/g, '');
        }
        // The test clock, before any script of the page (a classic script runs before a module).
        if (route.type === 'text/html' && url.searchParams.has('manual-time')) {
          body = body.toString().replace('<script', '<script src="test-clock.js"></script>\n  <script');
        }
        // The `resub` hook (a web host line), before runtime.js instantiates the wasm.
        if (route.type === 'text/html' && url.searchParams.has('resub')) {
          body = body.toString().replace('<script', '<script src="test-resub.js"></script>\n  <script');
        }
        // The `template` hook (a web host line, TR1), before runtime.js instantiates the wasm.
        if (route.type === 'text/html' && url.searchParams.has('template')) {
          body = body.toString().replace('<script', '<script src="test-template.js"></script>\n  <script');
        }
        // The tape hook (`(host tape ...)`), before runtime.js instantiates the wasm.
        if (route.type === 'text/html' && url.searchParams.has('tape')) {
          body = body.toString().replace('<script', '<script src="tape.js"></script>\n  <script src="test-tape.js"></script>\n  <script');
        }
        // The port hooks (`emit-port`, `answer-port`, `expect-port-sent`), before runtime.js mounts.
        if (route.type === 'text/html' && url.searchParams.has('ports')) {
          body = body.toString().replace('<script', '<script src="test-ports.js"></script>\n  <script');
        }
        // The JS effect hook (`answer-js`, `emit-js`, ...), before runtime.js mounts.
        if (route.type === 'text/html' && url.searchParams.has('js')) {
          body = body.toString().replace('<script', '<script src="test-js.js"></script>\n  <script');
        }
        // The HTTP stubs (`stub-http`, `expect-request`, ...; test-http.js reads the test clock when a request is made).
        if (route.type === 'text/html' && url.searchParams.has('http')) {
          body = body.toString().replace('<script', '<script src="test-http.js"></script>\n  <script');
        }
        // The lines of hydration's repairs of a check page (M7, check-repairs.js), in every page:
        // runtime.js calls the hook only with `check: true`.
        if (route.type === 'text/html') {
          body = body.toString().replace('<script', '<script src="check-repairs.js"></script>\n  <script');
        }
        // The boot hold (`hold`, a spec with `release-boot`, 6.18), before the page's scripts.
        if (route.type === 'text/html' && url.searchParams.has('hold')) {
          body = body.toString().replace('<script', '<script src="test-hold.js"></script>\n  <script');
        }
        // A browser without JSPI (`nojspi`, RD1a), before the page's scripts.
        if (route.type === 'text/html' && url.searchParams.has('nojspi')) {
          body = body.toString().replace('<script', '<script src="test-nojspi.js"></script>\n  <script');
        }
        // A browser that blocks site data (`blocked-storage`), before the page's scripts.
        if (route.type === 'text/html' && url.searchParams.has('blocked-storage')) {
          body = body.toString().replace('<script', '<script src="test-blocked-storage.js"></script>\n  <script');
        }
        // The count of pending replies (`quiet`), first of all: each replace above puts its
        // script before the page's first one, so this last one comes before the test clock,
        // which wraps quiet.js's wrappers (the header of tests/spec/quiet.js).
        if (route.type === 'text/html' && url.searchParams.has('quiet')) {
          body = body.toString().replace('<script', '<script src="test-quiet.js"></script>\n  <script');
        }
        if (route.shell) body = body.toString().replaceAll("'./", `'/${app}/`).replace(/src="([a-z-]+\.js)"/g, `src="/${app}/$1"`);
        res.writeHead(200, headers(route.type));
        return res.end(body);
      } catch {}
    }
    res.writeHead(404, headers('text/plain'));
    res.end('not found');
  })
  .on('upgrade', (req, socket) => {
    const route = new URL(req.url, 'http://localhost').pathname;
    if (['/ws/echo', '/ws/chat', '/ws/presence'].includes(route)) wsAccept(req, socket, route);
    else socket.end('HTTP/1.1 404 Not Found\r\n\r\n');
  })
  .on('error', (err) => {
    console.error(err.code === 'EADDRINUSE' ? `port ${port} is already in use` : err.message);
    process.exit(1);
  })
  .listen(port, '127.0.0.1');
