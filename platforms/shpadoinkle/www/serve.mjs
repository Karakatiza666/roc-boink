// Dev server for the Shpadoinkle examples, as reference/joy/www/serve.mjs is for
// Joy. Run from the repo root: node platforms/shpadoinkle/www/serve.mjs <port> <opt>
// Each app is under its own prefix, for example /counter/. The wasm comes
// from build/<opt>/<app>.wasm. A page
// with the marker <!--ssr--> gets build/<opt>/<app>.html there.
import http from 'node:http';
import { readFile } from 'node:fs/promises';

const port = Number(process.argv[2] ?? 8788);
const opt = process.argv[3] ?? 'speed';
const headers = (type) => ({ 'content-type': type, 'cache-control': 'no-store' });

function routeFor(app, rest) {
  const ex = `examples/${app}`;
  switch (rest) {
    case '/':
      return { files: [`${ex}/www/index.html`, 'platforms/shpadoinkle/www/index.html'], type: 'text/html' };
    case '/style.css':
      return { files: [`${ex}/www/style.css`], type: 'text/css' };
    case '/runtime.js':
      return { files: ['platforms/shpadoinkle/www/runtime.js'], type: 'text/javascript' };
    case '/app.wasm':
      return { files: [`build/${opt}/${app}.wasm`], type: 'application/wasm' };
    default:
      // A data file of an app, for example examples/calculator_shp/www/answer.
      return /^\/[a-z0-9_]+$/.test(rest) ? { files: [`${ex}/www${rest}`], type: 'text/plain' } : null;
  }
}

// Routes for the effect examples (examples/fetch.roc and upload.roc).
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
  // GET /search?q=<query> (examples/search.roc): the words that contain the query,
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
  // POST /signup (examples/search.roc): after 400 ms, "welcome <name>", or 409 for "taken".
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
  if (req.method === 'POST' && path === '/upload') {
    req.resume();
    req.on('end', () => {
      res.writeHead(200, headers('text/plain'));
      res.end('ok');
    });
    return true;
  }
  return false;
}

http
  .createServer(async (req, res) => {
    const path = decodeURIComponent(new URL(req.url, 'http://localhost').pathname);
    if (api(req, res, path)) return;
    const at = path.indexOf('/', 1);
    if (at < 0 && path.length > 1) {
      res.writeHead(301, { location: `${path}/` });
      return res.end();
    }
    const app = path.slice(1, at);
    const route = /^[a-z0-9_]+$/.test(app) ? routeFor(app, path.slice(at)) : null;
    for (const file of route?.files ?? []) {
      try {
        let body = await readFile(file);
        // A page with the marker gets the static render of its app (hydration, docs 11.7).
        if (route.type === 'text/html' && body.includes('<!--ssr-->')) {
          const ssr = await readFile(`build/${opt}/${app}.html`, 'utf8').catch(() => '');
          body = body.toString().replace('<!--ssr-->', () => ssr);
        }
        res.writeHead(200, headers(route.type));
        return res.end(body);
      } catch {}
    }
    res.writeHead(404, headers('text/plain'));
    res.end('not found');
  })
  .on('error', (err) => {
    console.error(err.code === 'EADDRINUSE' ? `port ${port} is already in use` : err.message);
    process.exit(1);
  })
  .listen(port, '127.0.0.1');
