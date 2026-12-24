// Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
// The web dev server of `boink dev` (docs/TEMPLATES_DESIGN.md 12.1, D1). boink starts it; do not
// run it alone: node dev.mjs <port> <app www dir> <build dir>
//
// It serves one app under its base path (`Web.base` of Build.roc; `/` redirects to it) as a
// built site is served, with unhashed names. boink writes the shell and the boot into
// <build dir>/site/ (the text `boink build` writes, site.zig; and the file `base`), and the
// server adds the dev client (/__boink/dev.js) to the shell. It serves
//   <base>/_boink/boot.js        the boot of <build dir>/site/
//   <base>/_boink/runtime.js     runtime.js of this directory (with the saved model, below)
//   <base>/_boink/app.wasm       <build dir>/app.wasm
//   <base>/_boink/router.js ...  the add-ons of this directory
//   <base>/<path>                a file of the app's www/, in its subdirectories too
//   <base>/<path>                any other path with no file extension: the shell (history
//                                fallback: the router of the page decides, as a static host
//                                with a fallback does)
// Before the first good build there is no shell: a page URL gets a "building" page, which
// loads again at the first `reload`.
// boink writes one JSON message per line on stdin:
//   {"type":"reload","build":N,"nokeep":"..."}  a good build N is in <build dir>/app.wasm;
//                                 `nokeep`: why it has no `keep` ("" when it has one; D4d)
//   {"type":"fail","text":"..."}  a build failed: its report (the last good build stays)
//   {"type":"specs","build":N,"seq":M,"data":"..."}  level 2 (D2): new markup of build N
//                                 with no build; the page swaps its op list (dev-client.js)
// The server sends each one to every page over the event stream /__boink/events (SSE).
// A page that connects gets "hello" with the current build, error, specs and nokeep.
// Dev mode level 3 (D4d, docs/DEV-MODEL-KEEP.md 7.2): /runtime.js is served with one line
// before `start` that gives the host the model the last page saved (`keep_put`, from
// sessionStorage; dev-client.js saves it when the page goes; not in a restart after a trap,
// which mounts from `init!`, KT6). The page posts its line
// (`kept (N bytes)` or `not kept: <reason>; fresh start`) to /__boink/keep, and the server
// prints it on stderr, which is boink's terminal. runtime.js itself does not change.
// The server ends when stdin ends (boink stopped). Nothing here is in a release build of an
// app: of the release bundles only the check platforms have it (scripts/release.sh).
import http from 'node:http';
import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const [port, www, buildDir] = [Number(process.argv[2] ?? 8788), process.argv[3], process.argv[4]];
const here = path.dirname(fileURLToPath(import.meta.url));
const headers = (type) => ({ 'content-type': type, 'cache-control': 'no-store' });
const types = { '.html': 'text/html', '.css': 'text/css', '.js': 'text/javascript', '.mjs': 'text/javascript', '.json': 'application/json', '.svg': 'image/svg+xml', '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.gif': 'image/gif', '.webp': 'image/webp', '.ico': 'image/x-icon', '.woff2': 'font/woff2', '.txt': 'text/plain', '.wasm': 'application/wasm' };
const site = path.join(buildDir, 'site');
const addons = new Set(['router', 'pointer', 'stream', 'locks', 'gpu', 'jobs', 'game', 'render']);

const state = { build: 0, error: '', specs: null, nokeep: '' };
const pages = new Set();

function send(res, event, data) {
  res.write(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`);
}

function broadcast(event, data) {
  for (const res of pages) send(res, event, data);
}

// The messages from boink, one JSON object per line.
let pending = '';
process.stdin.setEncoding('utf8');
process.stdin.on('data', (chunk) => {
  pending += chunk;
  let at;
  while ((at = pending.indexOf('\n')) >= 0) {
    const line = pending.slice(0, at);
    pending = pending.slice(at + 1);
    if (!line.trim()) continue;
    const msg = JSON.parse(line);
    if (msg.type === 'reload') {
      state.build = msg.build;
      state.error = '';
      state.specs = null;
      state.nokeep = msg.nokeep ?? '';
      broadcast('reload', { build: msg.build, nokeep: state.nokeep });
    } else if (msg.type === 'specs') {
      // A page loaded later gets them in "hello": its wasm has the build's markup.
      state.specs = { build: msg.build, seq: msg.seq, data: msg.data };
      state.error = '';
      broadcast('specs', state.specs);
    } else if (msg.type === 'fail') {
      // The report keeps no terminal colours.
      state.error = msg.text.replace(/\x1b\[[0-9;]*m/g, '');
      broadcast('fail', { text: state.error });
    }
  }
});
process.stdin.on('end', () => process.exit(0));

// runtime.js with the saved model put before `start` (a dev page only).
const startLine = '  guarded(() => x.start(fp, fl, hydrating));\n';
const keepPut =
  "  // boink dev (dev.mjs, D4d): the model the last page saved, for keep.load in start; not in a restart after a trap (KT6).\n" +
  "  try { const k = JSON.parse(sessionStorage.getItem('boink-dev-keep') ?? 'null'); if (!life.n && k?.ok && x.keep_put) x.keep_put(...writeStr(k.text)); } catch {}\n";
async function runtime() {
  const js = await readFile(path.join(here, 'runtime.js'), 'utf8');
  if (!js.includes(startLine)) {
    console.error('boink dev: runtime.js has no start line: update dev.mjs (the model is not kept)');
    return js;
  }
  return js.replace(startLine, keepPut + startLine);
}

// Served until the first good build has written the shell; its dev client loads the page then.
const building = '<!doctype html><html><head><meta charset="utf-8"><title>boink dev</title></head><body><p>boink dev: building. The app loads here when the first build is good.</p></body></html>';

// The shell of boink's site, with the dev client added.
async function page() {
  const html = await readFile(path.join(site, 'index.html'), 'utf8').catch((err) => {
    if (state.build) throw err;
    return building;
  });
  const tag = `<script type="module" src="/__boink/dev.js?build=${state.build}"></script>`;
  return html.includes('</body>') ? html.replace('</body>', `${tag}\n</body>`) : html + tag;
}

// The base path of the site: `/` or `/docs` (no trailing slash).
const baseOf = () => readFile(path.join(site, 'base'), 'utf8').then((t) => t.trim() || '/', () => '/');

// The file of the app's www/ for the URL path `rest` (it starts with /), or null: no segment
// is empty, starts with a dot or leaves www/.
function wwwFile(rest) {
  const parts = rest.split('/').slice(1);
  return parts.some((p) => p === '' || p.startsWith('.') || p.includes('\\')) ? null : path.join(www, ...parts);
}

http
  .createServer(async (req, res) => {
    let url;
    try {
      url = decodeURIComponent(new URL(req.url, 'http://localhost').pathname);
    } catch {
      // `//` is no URL, `%E0` no escape.
      res.writeHead(400, headers('text/plain'));
      return res.end('bad request');
    }
    if (url === '/__boink/events') {
      res.writeHead(200, { ...headers('text/event-stream'), connection: 'keep-alive' });
      send(res, 'hello', state);
      pages.add(res);
      req.on('close', () => pages.delete(res));
      return;
    }
    if (url === '/__boink/keep' && req.method === 'POST') {
      let body = '';
      req.setEncoding('utf8');
      req.on('data', (c) => (body += c));
      req.on('end', () => {
        process.stderr.write(`boink dev: ${body.replace(/[\r\n]+/g, ' ').slice(0, 400)}\n`);
        res.writeHead(204, headers('text/plain'));
        res.end();
      });
      return;
    }
    // The body is made before the status line: a failed read still answers 404.
    const answer = async (type, make) => {
      const body = await make;
      res.writeHead(200, headers(type));
      res.end(body);
    };
    try {
      let file;
      if (url === '/__boink/dev.js') {
        return await answer('text/javascript', readFile(path.join(here, 'dev-client.js')));
      }
      const base = await baseOf();
      // `rest`: the path under the base, starting with /.
      let rest = null;
      if (base === '/') rest = url;
      else if (url === base) rest = '/';
      else if (url.startsWith(base + '/')) rest = url.slice(base.length);
      else if (url === '/') {
        res.writeHead(302, { location: base + '/', 'cache-control': 'no-store' });
        return res.end();
      }
      if (rest === '/' || rest === '/index.html') return await answer('text/html', page());
      if (rest === '/_boink/runtime.js') return await answer('text/javascript', runtime());
      if (rest === '/_boink/boot.js') file = path.join(site, '_boink', 'boot.js');
      else if (rest === '/_boink/app.wasm') file = path.join(buildDir, 'app.wasm');
      else if (rest?.startsWith('/_boink/') && addons.has(rest.slice(8, -3)) && rest.endsWith('.js')) file = path.join(here, rest.slice(8));
      else if (rest && !rest.startsWith('/_boink/')) {
        file = wwwFile(rest);
        // A file of www/; else a path with no file extension is a route of the page.
        const body = file && (await readFile(file).catch(() => null));
        if (body) {
          res.writeHead(200, headers(types[path.extname(file)] ?? 'text/plain'));
          return res.end(body);
        }
        file = null;
        if (req.method === 'GET' && !path.extname(rest)) {
          return await answer('text/html', page());
        }
      }
      if (file) return await answer(types[path.extname(file)] ?? 'text/plain', readFile(file));
    } catch {}
    res.writeHead(404, headers('text/plain'));
    res.end('not found');
  })
  .on('error', (err) => {
    console.error(err.code === 'EADDRINUSE' ? `boink dev: port ${port} is already in use` : `boink dev: ${err.message}`);
    process.exit(1);
  })
  .listen(port, '127.0.0.1', () => {
    // boink waits for this line on stdout before its first build.
    process.stdout.write(`http://127.0.0.1:${port}/\n`);
  });
