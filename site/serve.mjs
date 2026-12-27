// The built site as GitHub Pages serves it: node serve.mjs [port]. `/x` is x.html, an unknown URL is
// 404.html with status 404, and all of it is under the base path of Site.roc.
import { createServer } from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const site = path.dirname(fileURLToPath(import.meta.url));
const dist = path.join(site, 'dist');
const base = readFileSync(path.join(site, 'Site.roc'), 'utf8').match(/^\tbase = "(.*)"$/m)[1];
const port = Number(process.argv[2] ?? 8790);
const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.css': 'text/css', '.wasm': 'application/wasm', '.svg': 'image/svg+xml', '.ico': 'image/x-icon', '.woff2': 'font/woff2', '.xml': 'application/xml', '.txt': 'text/plain; charset=utf-8' };
const file = (p) => {
  const full = path.join(dist, p);
  if (!full.startsWith(dist)) return null;
  try {
    return readFileSync(full);
  } catch {
    return null;
  }
};
createServer((req, res) => {
  const { pathname } = new URL(req.url, 'http://x');
  if (pathname === '/') return res.writeHead(302, { location: `${base}/` }).end();
  let p = null;
  try {
    p = pathname === base || pathname.startsWith(`${base}/`) ? decodeURIComponent(pathname.slice(base.length)) : null;
  } catch {}
  const names = p === null ? [] : p === '' || p === '/' ? ['index.html'] : [p, `${p}.html`, `${p}/index.html`];
  const name = names.find((n) => file(n));
  res.writeHead(name ? 200 : 404, { 'content-type': types[path.extname(name ?? '404.html')] ?? 'application/octet-stream', 'cache-control': 'no-cache' }).end(file(name ?? '404.html'));
}).listen(port, '127.0.0.1', () => console.log(`http://127.0.0.1:${port}${base}/`));
