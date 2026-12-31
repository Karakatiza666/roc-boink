// packs.js: the `Packed` slices of core Asset on the web, which only an asset pack has. assets.js loads
// it at the first one. `unpack(bytes, size, signal)` gives the decoded bytes, and `tiles(bytes, first, count,
// signal)` the RGBA8 texels of tiles of a picture, one after another. They reject with [status, text].
//
// The decoders are packs.decode.wasm, and packs.heights.wasm for the cells of a land, from hostlib/pack
// (`zig build host` makes them). A page loads each one at the first slice for it. They run in
// workers, because a slice can take longer than a frame. A worker starts when a slice waits and no
// worker is free, and ends after `IDLE_MS` without work, because a wasm memory never becomes smaller.
//
// This file is also the script of the workers. A single web file has no URL for them, so it cannot
// read these slices.

const WORKER = 'boink-packs';
// One core stays for the page and one for the GPU process.
const MOST_WORKERS = Math.max(1, Math.min(4, (navigator.hardwareConcurrency ?? 2) - 2));
const IDLE_MS = 5000;
// `Kind.heights` of hostlib/pack/pack.zig.
const HEIGHTS = 7;

if (typeof WorkerGlobalScope === 'function' && globalThis.name === WORKER) decoder();

// ---------------------------------------------------------------- the page

const waiting = [];
const workers = new Set();
// The compiled files, by name.
const modules = {};

export function unpack(bytes, size, signal) {
  // The wasm takes a size of 32 bits.
  return size < 2 ** 31 ? ask({ bytes, size }, signal) : Promise.reject([8]);
}

export const tiles = (bytes, first, count, signal) => ask({ bytes, first, count }, signal);

// Makes the decoders ready for a load that comes soon.
export function warm() {
  const here = import.meta.url;
  if (!/^https?:.*\.js$/.test(here)) return;
  modules.decode ??= compile(here.replace(/js$/, 'decode.wasm'), 'decode');
  modules.decode.catch(() => {});
  while (workers.size < MOST_WORKERS) rest(start());
}

function ask(what, signal) {
  const here = import.meta.url;
  if (!/^https?:.*\.js$/.test(here)) return Promise.reject([3, 'packed: not in a single web file']);
  const file = what.bytes[0] === HEIGHTS ? 'heights' : 'decode';
  modules[file] ??= compile(here.replace(/js$/, `${file}.wasm`), file);
  return new Promise((done, fail) => {
    const job = { file, what, done, fail };
    waiting.push(job);
    // A worker that has the slice goes on, and nobody reads its answer.
    signal?.addEventListener('abort', () => {
      const at = waiting.indexOf(job);
      if (at >= 0) waiting.splice(at, 1);
      fail([2]);
    }, { once: true });
    next();
  });
}

async function compile(url, file) {
  try {
    const got = await fetch(url);
    if (!got.ok) throw new Error(`packs.${file}.wasm: status ${got.status}`);
    return await WebAssembly.compile(await got.arrayBuffer());
  } catch (e) {
    // The next slice tries again.
    modules[file] = null;
    throw [0, e.message];
  }
}

// Gives the slices that wait to free workers.
function next() {
  while (waiting.length) {
    const free = [...workers].find((w) => !w.job) ?? (workers.size < MOST_WORKERS && start());
    if (!free) return;
    clearTimeout(free.timer);
    free.job = waiting.shift();
    give(free, free.job);
  }
}

async function give(w, job) {
  try {
    const module = await modules[job.file];
    // The file or the caller can still use the bytes, so the worker gets a copy.
    w.worker.postMessage({ module, file: job.file, ...job.what });
  } catch (e) {
    job.fail(e);
    rest(w);
  }
}

function start() {
  const w = { worker: new Worker(import.meta.url, { type: 'module', name: WORKER }), job: null, timer: 0 };
  workers.add(w);
  w.worker.onmessage = ({ data: { status, out } }) => {
    const { done, fail } = w.job;
    if (status === 2) tellOlder(w.job.file);
    if (status) fail(ANSWERS[status]);
    else done(out);
    rest(w);
  };
  // The script did not start, or a decoder stopped.
  w.worker.onerror = (e) => {
    e.preventDefault();
    end(w);
    w.job?.fail([0, `packed: ${e.message ?? 'the worker did not start'}`]);
    next();
  };
  return w;
}

let toldOlder = false;

// One line for the first slice that the decoders are too old for.
function tellOlder(file) {
  if (toldOlder) return;
  toldOlder = true;
  console.error(`boink: cannot load a pack: packs.${file}.wasm is of an older build than the pack. Build the decoders again (\`zig build host\`) and then the app.`);
}

// The codes of `decode` in hostlib/pack/wasm.zig.
const ANSWERS = { 1: [9, 'packed: the bytes are damaged, or the slice has another size'], 2: [3, 'packed: this app is older than the pack'], 3: [8] };

function rest(w) {
  w.job = null;
  w.timer = setTimeout(end, IDLE_MS, w);
  next();
}

function end(w) {
  workers.delete(w);
  w.worker.terminate();
}

// ---------------------------------------------------------------- the worker

function decoder() {
  const made = {};
  onmessage = async ({ data: { module, file, bytes, size, first, count } }) => {
    const x = (made[file] ??= (await WebAssembly.instantiate(module)).exports);
    const place = x.input(bytes.length);
    if (!place) return postMessage({ status: 3 });
    new Uint8Array(x.memory.buffer, place, bytes.length).set(bytes);
    const status = count ? x.tiles(bytes.length, first, count) : x.decode(bytes.length, size);
    if (status) return postMessage({ status });
    const out = new Uint8Array(x.memory.buffer, x.output(), count ? x.output_len() : size).slice();
    postMessage({ status, out }, [out.buffer]);
  };
}
