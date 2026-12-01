// A static server for the built apps: node serve.mjs DIR PORT (127.0.0.1).
import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { extname, join, normalize } from 'node:path';

const [dir, port] = process.argv.slice(2);
const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.wasm': 'application/wasm' };
createServer(async (req, res) => {
  const path = normalize(new URL(req.url, 'http://h').pathname);
  const file = path.endsWith('/') ? join(path, 'index.html') : path;
  try {
    const body = await readFile(join(dir, file));
    res.writeHead(200, { 'Content-Type': types[extname(file)] ?? 'application/octet-stream' });
    res.end(body);
  } catch {
    res.writeHead(404);
    res.end();
  }
}).listen(Number(port), '127.0.0.1');
