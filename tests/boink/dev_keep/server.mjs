// A stand-in for platforms/web/www/dev.mjs in tests/boink/dev_keep: no HTTP. It prints a
// URL line, as the server does when it listens, then appends each message of boink dev
// to <build dir>/messages.txt, and ends when its stdin ends.
// Usage (by boink dev --server=): node server.mjs <port> <www dir> <build dir>
import { appendFileSync } from 'node:fs';
import path from 'node:path';
import readline from 'node:readline';

const log = path.join(process.argv[4], 'messages.txt');
console.log('http://127.0.0.1:0/ (stub)');
readline.createInterface({ input: process.stdin }).on('line', (l) => appendFileSync(log, l + '\n'));
