// assets.js: core Asset on the web (packages/core/Asset.roc has the wire). `boink build` puts it in
// a site only for an app whose wasm holds "boink:core.Asset.open!" or "boink:core.TextRaster"
// (zig/boink/src/site.zig). runtime.js loads it at the first kind 143 to 147.
//
// `assets(files, prefix, root, module, signal, addon, streams)` gives the handler
// `(k, num, text, body, task, ac)`: [status, text, body, num], or a promise of it, never a
// rejection. The runtime copies `body` into the wasm memory at once, so it can be a view of a file.
// `ac.signal` aborts with the task. `close!` (147) does not wait: it has no `ac`, and nobody reads
// its answer.
//
// - The files of the app are in `../assets/` from this file (`import.meta.url`): `dist/assets/` of a
//   site. A single web file has none (7).
// - A downloaded file is a Blob, so the browser keeps its bytes outside of the JS heap and only the
//   part in use is read. The open files of one path share one download.
// - Other add-ons use the kinds below and nothing else of this file: `await streams('assets', 144,
//   file, slice)` gives [status, text, bytes] for a slice, `streams('assets', 143, 1, '', bytes)`
//   makes a file. A caller must not change or transfer these bytes, because a file made from bytes
//   gives views of them. The last arguments `task` and `ac` are optional.
// - `boink dev` tells of changed files with `dispatchEvent(new CustomEvent('boink:assets', { detail:
//   PATHS, cancelable: true }))` on `window`, PATHS a list of paths in `assets/`. It gives false when
//   a task of the app takes the paths (`changed!`). Otherwise the page must load again.

const inPage = !new URL(import.meta.url).pathname.endsWith('.js');
const folder = inPage ? null : new URL('../assets/', import.meta.url);
// No deflate stream makes more bytes than this from one byte.
const MAX_INFLATE = 1032;

export function assets(files, prefix, root, module, signal, addon, streams) {
  // The open files by id: { len, bytes } of `of_bytes!`, or { len, blob, download } of `open!`.
  const open = new Map();
  let next = 1;
  // The downloads of the open files by path: { path, users, stop, blob } (`blob` a promise).
  const downloads = new Map();
  // Kind 146: the changed paths that no task has read, the tasks that read them, and the calls that wait.
  const changed = new Set();
  const watchers = new Set();
  const waiting = new Set();

  const onChange = (e) => {
    // A file that is open keeps its old bytes. The next `open!` downloads the new ones.
    for (const path of e.detail) downloads.delete(path);
    if (!watchers.size) return;
    e.preventDefault();
    for (const path of e.detail) changed.add(path);
    for (const wake of waiting) wake();
  };
  addEventListener('boink:assets', onChange, { signal });
  signal.addEventListener('abort', () => {
    for (const d of downloads.values()) d.stop.abort();
    open.clear();
  });

  function add(file) {
    const id = next++;
    open.set(id, file);
    return [200, `${file.len}`, undefined, id];
  }

  function leave(d) {
    if (--d.users) return;
    d.stop.abort();
    if (downloads.get(d.path) === d) downloads.delete(d.path);
  }

  async function openPath(path, abort) {
    if (path.split('/').some((name) => !name || name === '.' || name === '..') || /[\\:\x00-\x1f]/.test(path)) throw [9, `"${path}" is not a path in assets/`];
    let d = downloads.get(path);
    if (!d) {
      const stop = new AbortController();
      d = { path, users: 0, stop, blob: download(path, stop.signal) };
      downloads.set(path, d);
    }
    d.users++;
    try {
      const blob = await Promise.race([d.blob, aborted(abort)]);
      const answer = add({ len: blob.size, blob, download: d });
      // A task that is canceled in this moment does not get the id.
      abort.addEventListener('abort', () => close(answer[3]));
      return answer;
    } catch (e) {
      leave(d);
      throw e;
    }
  }

  function close(id) {
    const file = open.get(id);
    open.delete(id);
    if (file?.download) leave(file.download);
  }

  async function changes(task, abort) {
    const scope = task?.scopes.at(-1);
    if (scope && !watchers.has(scope)) {
      watchers.add(scope);
      scope.conns.push(() => watchers.delete(scope));
    }
    if (!changed.size) {
      let wake;
      const woken = new Promise((done) => waiting.add((wake = done)));
      await Promise.race([woken, aborted(abort)]).finally(() => waiting.delete(wake));
    }
    const paths = [...changed].join('\n');
    changed.clear();
    return [200, paths];
  }

  async function run(k, num, text, body, task, abort) {
    const [head] = text.split('\t');
    if (k === 143) return num ? add({ len: body.length, bytes: body }) : openPath(head, abort);
    if (k === 146) return changes(task, abort);
    const file = open.get(num);
    if (!file) throw [9, `stale or wrong file ${num}`];
    const s = sliceOf(file, head);
    if (k === 144) return s.codec === 'picture' ? pixels(s) : [200, '', await bytesOf(s, abort)];
    throw [3, `no asset kind ${k}`];
  }

  return (k, num, text, body, task, ac) => {
    if (k === 147) return close(num), [200];
    const abort = ac?.signal ?? new AbortController().signal;
    return run(k, num, text, body, task, abort).catch((e) => {
      if (abort.aborted) return [2];
      if (Array.isArray(e)) return e;
      return e instanceof RangeError ? [8] : [0, msg(e)];
    });
  };
}

async function download(path, signal) {
  if (inPage) throw [7, `${path}: a single web file has no assets`];
  const r = await fetch(new URL(path.split('/').map(encodeURIComponent).join('/'), folder), { signal });
  // Some servers answer a missing path with the page of the app.
  const isPage = r.headers.get('content-type')?.startsWith('text/html') && !/\.html?$/i.test(path);
  if (r.status === 404 || r.status === 410 || (r.ok && isPage)) throw [7, path];
  if (!r.ok) throw [0, `${path}: HTTP ${r.status}`];
  return r.blob();
}

// A slice from its text, `AT LEN SIZE CODEC`.
function sliceOf(file, text) {
  const [at, len, size] = text.split(' ', 3).map(Number);
  const codec = text.split(' ')[3];
  if (!['raw', 'deflate', 'picture'].includes(codec) || ![at, len, size].every((n) => n >= 0)) throw [9, `slice "${text}"`];
  if (at + len > file.len) throw [9, `slice ${at}+${len} of a file of ${file.len} bytes`];
  if (codec === 'raw' && size !== len) throw [9, `size ${size} of a raw slice of ${len} bytes`];
  if (codec === 'deflate' && size > MAX_INFLATE * len) throw [9, `size ${size} of a deflate slice of ${len} bytes`];
  return { file, at, len, size, codec };
}

const blobOf = ({ file, at, len }) => (file.bytes ? new Blob([file.bytes.subarray(at, at + len)]) : file.blob.slice(at, at + len));

// Reads the decoded bytes of a slice in order. `read(n)` gives exactly the next `n` bytes, and
// `end()` must follow the last one.
function reader(s) {
  if (s.codec === 'raw') {
    let { at } = s;
    return {
      async read(n) {
        const from = at;
        at += n;
        return s.file.bytes ? s.file.bytes.subarray(from, at) : new Uint8Array(await s.file.blob.slice(from, at).arrayBuffer());
      },
      end: async () => {},
      cancel() {},
    };
  }
  const stream = blobOf(s).stream().pipeThrough(new DecompressionStream('deflate-raw')).getReader();
  let rest = new Uint8Array();
  let got = 0;
  // Makes `rest` the next bytes of the stream. False at its end.
  const fill = async () => {
    try {
      const { done, value } = await stream.read();
      if (!done) rest = value;
      return !done;
    } catch (e) {
      throw [9, `deflate: ${msg(e)}`];
    }
  };
  return {
    async read(n) {
      const out = new Uint8Array(n);
      for (let at = 0; at < n; ) {
        if (!rest.length && !(await fill())) throw [9, `deflate: ${got + at} bytes, not ${s.size}`];
        const part = rest.subarray(0, n - at);
        out.set(part, at);
        at += part.length;
        rest = rest.subarray(part.length);
      }
      got += n;
      return out;
    },
    // The stream checks its own end, so read up to there.
    async end() {
      do if (rest.length) throw [9, `deflate: more than ${s.size} bytes`];
      while (await fill());
    },
    cancel: () => stream.cancel().catch(() => {}),
  };
}

async function bytesOf(s, abort) {
  const from = reader(s);
  try {
    const bytes = await Promise.race([from.read(s.size), aborted(abort)]);
    await Promise.race([from.end(), aborted(abort)]);
    return bytes;
  } finally {
    from.cancel();
  }
}

// The picture of a slice, with the numbers of the file: straight alpha, no colour conversion.
async function pictureOf(s) {
  try {
    return await createImageBitmap(blobOf(s), { premultiplyAlpha: 'none', colorSpaceConversion: 'none' });
  } catch (e) {
    throw [9, `picture: ${msg(e)}`];
  }
}

// Kind 144 of a picture. WebGL reads the exact numbers. A 2D canvas would multiply the colours with
// the alpha and round them.
async function pixels(s) {
  const picture = await pictureOf(s);
  const { width, height } = picture;
  const gl = new OffscreenCanvas(1, 1).getContext('webgl2');
  try {
    if (!gl) throw [3, 'pixels: this browser has no WebGL 2'];
    const most = gl.getParameter(gl.MAX_TEXTURE_SIZE);
    if (Math.max(width, height) > most) throw [9, `picture: ${width}x${height} pixels, the most is ${most}x${most}`];
    const rgba = new Uint8Array(4 * width * height);
    gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, picture);
    gl.bindFramebuffer(gl.FRAMEBUFFER, gl.createFramebuffer());
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, gl.getParameter(gl.TEXTURE_BINDING_2D), 0);
    gl.readPixels(0, 0, width, height, gl.RGBA, gl.UNSIGNED_BYTE, rgba);
    if (gl.getError()) throw [8];
    return [200, '', rgba, width * 2 ** 32 + height];
  } finally {
    picture.close();
    // A page can have only a few contexts.
    gl?.getExtension('WEBGL_lose_context')?.loseContext();
  }
}

// Rejects when `signal` aborts.
const aborted = (signal) => new Promise((_, no) => (signal.aborted ? no() : signal.addEventListener('abort', () => no(), { once: true })));
const msg = (e) => (e && e.message ? e.message : String(e));
