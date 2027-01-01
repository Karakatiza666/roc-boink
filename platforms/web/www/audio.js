// audio.js: core Audio on the web (packages/core/Audio.roc has the wire). `boink build` puts it in
// a site only for an app whose wasm holds "boink:core.Audio.open!" (zig/boink/src/site.zig). The
// policy of that site has `worker-src 'self'`. runtime.js loads it at the first kind 153 to 156.
//
// `audio(files, prefix, root, module, signal, addon, streams)` gives the handler
// `(k, num, text, body, task, ac)`: [status, text, body, num], or a promise of it. `free!` (155) and
// `send!` (156) do not wait: they have no `ac`, and nobody reads their answer. `ac.signal` aborts
// with the task, `signal` when the app ends.
//
// This one file has two roles, and the scope tells which one:
// - The page: opens the audio context, gives numbers to clips, and is the host service of port
//   0x80000001 for game.js ("Host services" there): `post` takes commands, `fill` writes words 192
//   to 196 of the fixed block (packages/core/Frame.roc `decode`).
// - The worklet, on the audio thread: runs the mixer (audio.mixer.wasm). It allocates only for a
//   new clip.
// The decoders run in a worker, audio.decode.js. It sends samples to the worklet through a port of
// their own, so a busy page does not stop the music.
//
// The other files are beside this one: `audio.H.js` has `audio.H.mixer.wasm` and `audio.H.decode.js`.
// `zig build host` makes the wasm files from platforms/web/audio/. A single web file has none, and
// `open!` is 3 there.
//
// The page does not wait for the worklet: a browser can hold its messages until the first press.
// `load!` answers when the file is decoded. The samples go to the worklet after that, and a voice
// that starts earlier waits for them.
//
// Messages to the worklet: a post is an ArrayBuffer, the rest are objects with one of the keys
// `clip`, `free`, `hide`, `reset`, `port`. The worklet tells `base` (the frame of the context at
// which the mixer began), `gone` (a clip that it has forgotten) and `lost` (a clip with no memory).

const PORT = 0x80000001;
// The mixer has 288 MB with its own tables, see `addAudioWasm` in build.zig.
const CLIP_BYTES = 240 * 2 ** 20;
const CLIP_SLOTS = 4096;
// The frames that the worklet asks for at once, as in audio.decode.js.
const PART = 4096;
// A press can come some time before the context runs. `Audio.play!` of that press still sounds.
const HOLD_MS = 250;

if (typeof registerProcessor === 'function') registerProcessor('boink-mixer', mixerProcessor());

// ---------------------------------------------------------------- the page

export function audio(files, prefix, root, module, signal, addon, streams) {
  // The mixer of the app once `open!` came, a promise of { answer } or of the fields of `openMixer`.
  let opening = null;
  let layout = '';
  let mixer = null;
  return async (k, num, text, body, task, ac) => {
    if (k < 153 || k > 156) return [3, `no audio kind ${k}`];
    if (k === 153) {
      if (opening && layout !== String(body)) return [9, 'the mixer is open with other buses'];
      layout = String(body);
      opening ??= openMixer(body.slice(), root, signal, streams);
      const m = await opening;
      if (m.answer) opening = null;
      else mixer = m;
      return m.answer ?? [200, '', undefined, PORT];
    }
    if (!mixer) return [3, 'no Audio.open! before'];
    if (k === 154) return mixer.load(num, text, task, ac);
    if (k === 155) mixer.free(num);
    if (k === 156 && num === PORT) mixer.send(body);
    return [200];
  };
}

async function openMixer(layout, root, signal, streams) {
  const here = import.meta.url;
  if (!/^https?:.*\.js$/.test(here)) return { answer: [3, 'core.Audio: not in a single web file'] };
  if (typeof AudioContext !== 'function' || !globalThis.isSecureContext) return { answer: [3, 'core.Audio: the page needs https and Web Audio'] };
  let wasm;
  let trial;
  try {
    const got = await fetch(here.replace(/js$/, 'mixer.wasm'), { signal });
    if (!got.ok) throw new Error(`audio.mixer.wasm: status ${got.status}`);
    wasm = await got.arrayBuffer();
    trial = (await WebAssembly.instantiate(wasm)).instance.exports;
  } catch (e) {
    return { answer: [signal.aborted ? 2 : 0, e.message] };
  }
  // A mixer that never plays checks the buses, because the worklet may answer much later.
  const place = trial.scratch(layout.length);
  if (!place) return { answer: [9, 'the buses are too many bytes'] };
  new Uint8Array(trial.memory.buffer).set(layout, place);
  const refused = trial.start(48000, layout.length);
  if (refused) return { answer: refused === 1 ? [8] : [9, 'the buses of the mix are not right'] };
  const playsHidden = !!trial.plays_hidden();

  // With this type, the mute switch of an iPhone does not silence the page.
  if (navigator.audioSession) navigator.audioSession.type = 'playback';
  const ctx = new AudioContext({ latencyHint: 'interactive' });
  let node;
  try {
    await ctx.audioWorklet.addModule(here);
    if (signal.aborted) throw new Error('the app has ended');
    node = new AudioWorkletNode(ctx, 'boink-mixer', { numberOfInputs: 0, outputChannelCount: [2], processorOptions: { wasm, layout } });
  } catch (e) {
    ctx.close();
    return { answer: [signal.aborted ? 2 : 3, `core.Audio: ${e.message}`] };
  }
  node.connect(ctx.destination);
  node.onprocessorerror = () => console.error('boink: the audio mixer stopped');

  // The state of `fill`. `parked`: this file has suspended the context of a hidden page.
  let running = false;
  let parked = false;
  let epoch = 0;
  let base = 0;
  let held = [];
  const post = (bytes) => {
    const copy = bytes.slice().buffer;
    node.port.postMessage(copy, [copy]);
  };
  const sync = () => {
    if (parked || ctx.state === 'closed') return;
    const runs = ctx.state === 'running';
    if (runs && !running) {
      // `post` dropped the commands of the locked page. The new epoch tells the game to send its
      // loops, its music and its buses again.
      epoch++;
      node.port.postMessage({ reset: true });
      const now = performance.now();
      for (const h of held) if (now - h.at < HOLD_MS) post(h.bytes);
      held = [];
    }
    running = runs;
  };
  ctx.addEventListener('statechange', sync, { signal });
  const resume = () => ctx.resume().then(sync, () => {});
  const press = () => {
    if (ctx.state !== 'running' && ctx.state !== 'closed' && !parked) resume();
  };
  for (const kind of ['pointerdown', 'pointerup', 'touchend', 'keydown', 'click']) addEventListener(kind, press, { capture: true, passive: true, signal });
  if (navigator.userActivation?.hasBeenActive) resume();
  sync();

  let parking;
  const watch = () => {
    const hidden = document.hidden;
    node.port.postMessage({ hide: hidden });
    clearTimeout(parking);
    if (hidden) {
      // The buses fade out in 100 ms.
      if (running && !playsHidden) parking = setTimeout(() => ((parked = true), ctx.suspend()), 200);
    } else if (parked) {
      parked = false;
      resume();
      // A context that the browser does not start again is locked until the next press.
      parking = setTimeout(sync, 1000);
    }
  };
  document.addEventListener('visibilitychange', watch, { signal });
  if (document.hidden) watch();

  const clock = clockOf(ctx, () => base);
  const clips = clipTable(here, node, signal, streams);
  node.port.onmessage = ({ data }) => {
    if ('base' in data) base = data.base;
    if ('gone' in data) clips.gone(data.gone);
    if ('lost' in data) console.error(`boink: no memory for the samples of clip ${data.lost}`);
  };

  const hub = (root[Symbol.for('boink.services')] ??= {});
  (hub.ports ??= new Map()).set(PORT, {
    post: (bytes) => running && post(bytes),
    fill: (fixed) => {
      const ns = clock(fixed[4] + fixed[5] * 2 ** 32);
      const latency = Math.round(((ctx.baseLatency || 0) + (ctx.outputLatency || 0)) * 1e9);
      fixed.set([running ? 2 : 1, epoch, ns % 2 ** 32, Math.floor(ns / 2 ** 32), latency], 192);
    },
  });
  signal.addEventListener('abort', () => {
    hub.ports.delete(PORT);
    clearTimeout(parking);
    ctx.close();
  });

  const send = (bytes) => {
    if (running) return post(bytes);
    const now = performance.now();
    held = held.filter((h) => now - h.at < HOLD_MS);
    held.push({ at: now, bytes: bytes.slice() });
  };
  return { send, load: clips.load, free: clips.free };
}

// The time of the mixer in ns at `now`, a time of the frame loop in ns. A context mixes several ms at
// once and then waits, so its time moves in steps. The clock follows the top of the steps: no sample
// after it is mixed yet, and it runs evenly, so two sounds keep their distance to the sample. It goes
// down only by 5 ms or more, when the highest step of one to two seconds is that much lower. It
// jumps when it is far off, as in a test with its own clock. It stands while the context does.
function clockOf(ctx, base) {
  const JUMP = 50e6;
  let distance = null;
  let last = 0;
  // The highest steps of this second and of the one before, and the end of this second.
  let top;
  let before;
  let end;
  return (now) => {
    if (ctx.state !== 'running') {
      distance = null;
      return last;
    }
    const off = Math.max(0, ctx.currentTime - base() / ctx.sampleRate) * 1e9 - now;
    if (distance === null || Math.abs(off - distance) > JUMP) {
      distance = top = before = off;
      end = now + 1e9;
    }
    top = Math.max(top, off);
    if (now >= end) {
      const high = Math.max(top, before);
      if (high < distance - 5e6) distance = high;
      before = top;
      top = off;
      end = now + 1e9;
    }
    distance = Math.max(distance, off);
    last = Math.max(last, Math.round(now + distance), 0);
    return last;
  };
}

// The clips of the app: numbers, memory, and the worker, which starts at the first `load!`.
function clipTable(here, node, signal, streams) {
  // Slot to { bytes, freed } of the clips that the worklet or the worker holds.
  const slots = new Map();
  let used = 0;
  // Counts the loads. The number of a clip is its slot and a part of this count.
  let made = 0;
  let worker = null;
  const waiting = new Map();

  const start = () => {
    if (worker) return;
    worker = new Worker(here.replace(/js$/, 'decode.js'), { type: 'module' });
    const { port1, port2 } = new MessageChannel();
    node.port.postMessage({ port: port1 }, [port1]);
    worker.postMessage({ port: port2 }, [port2]);
    worker.onmessage = ({ data }) => waiting.get(data.id)?.(data);
    const broken = (e) => {
      worker?.terminate();
      worker = null;
      for (const done of waiting.values()) done({ status: 0, text: `the audio decoder did not start: ${e.message ?? 'blocked'}` });
    };
    worker.onerror = broken;
  };
  signal.addEventListener('abort', () => worker?.terminate());

  const forget = (id) => {
    const slot = slots.get(id % CLIP_SLOTS);
    if (slot?.id !== id) return;
    used -= slot.bytes;
    slots.delete(id % CLIP_SLOTS);
  };

  const load = async (file, text, task, ac) => {
    const [slice, mode] = text.split('\t');
    if (slice.endsWith(' picture')) return [9, 'a picture is no sound'];
    const [status, why, bytes] = await streams('assets', 144, file, slice, new Uint8Array(), task, ac);
    if (status !== 200) return [status, why];
    if (ac?.signal.aborted) return [2];
    let at = 0;
    do made++;
    while ((at = made % CLIP_SLOTS) === 0 || (slots.has(at) && slots.size < CLIP_SLOTS - 1));
    if (slots.has(at)) return [8, 'too many clips'];
    // Below 2^31, and a slot comes back with another number.
    const id = made % 2 ** 31;
    slots.set(at, { id, bytes: 0 });
    start();
    const copy = bytes.slice().buffer;
    const answer = new Promise((done) => {
      waiting.set(id, done);
      ac?.signal.addEventListener('abort', () => done({ status: 2 }));
    });
    worker.postMessage({ load: id, file: copy, mode: +mode, room: CLIP_BYTES - used }, [copy]);
    const got = await answer;
    waiting.delete(id);
    const { frames, channels, rate, loop, streamed, size } = got;
    // Another load may have taken the room in the meantime.
    const full = got.status === 200 && used + size > CLIP_BYTES;
    if (got.status !== 200 || full) {
      worker?.postMessage({ drop: id });
      forget(id);
      return full ? [8] : [got.status, got.text];
    }
    slots.get(at).bytes = size;
    used += size;
    node.port.postMessage({ clip: id, frames, channels, rate, loop, streamed });
    worker.postMessage({ go: id });
    return [200, `${Math.round((frames / rate) * 1e9)}\t${channels}`, undefined, id];
  };

  const free = (id) => {
    if (slots.get(id % CLIP_SLOTS)?.id !== id) return;
    node.port.postMessage({ free: id });
  };
  // The worklet does not play the clip any more.
  const gone = (id) => {
    worker?.postMessage({ drop: id });
    forget(id);
  };
  return { load, free, gone };
}

// ---------------------------------------------------------------- the worklet

function mixerProcessor() {
  const RINGS = 8;
  return class extends AudioWorkletProcessor {
    constructor({ processorOptions: { wasm, layout } }) {
      super();
      const x = (this.x = new WebAssembly.Instance(new WebAssembly.Module(wasm)).exports);
      this.write(layout);
      x.start(sampleRate, layout.length);
      // Clip to { at, count, left, dead }: its samples in the wasm memory, how many there are and how
      // many are still to come. `dead`: freed before all of them came.
      this.clips = new Map();
      // What each ring plays, and the frames that the worker has still to send for it.
      this.rings = Array.from({ length: RINGS }, () => ({ serial: 0, asked: 0, ended: false }));
      this.base = -1;
      this.worker = null;
      this.port.onmessage = ({ data }) => this.told(data);
    }

    memory() {
      if (this.bytes?.buffer !== this.x.memory.buffer) this.bytes = new Uint8Array(this.x.memory.buffer);
      return this.bytes;
    }

    // Copy bytes to the place where the exports read them.
    write(bytes) {
      const at = this.x.scratch(bytes.length);
      if (at) this.memory().set(bytes, at);
      return at;
    }

    told(m) {
      const { x } = this;
      if (m instanceof ArrayBuffer) {
        if (this.write(new Uint8Array(m))) x.post(m.byteLength);
      } else if (m.clip) this.makeClip(m);
      else if (m.free) {
        const c = this.clips.get(m.free);
        // The mixer does not know a clip that got no memory.
        if (c?.lost) return this.bury(m.free, c);
        if (c?.left > 0) c.dead = true;
        x.clip_free(m.free);
        this.collect();
      } else if (m.reset) x.reset();
      else if (m.port) {
        this.worker = m.port;
        m.port.onmessage = ({ data }) => this.samples(data);
      } else if ('hide' in m) x.hide(m.hide);
    }

    // `early`: parts of a clip that came before the page told of it. The two ports have no common order.
    makeClip({ clip, frames, channels, rate, loop, streamed }) {
      const early = this.clips.get(clip)?.early ?? [];
      const count = streamed ? 0 : frames * channels;
      const at = streamed ? (this.x.stream_new(clip, frames, channels, rate, ...loop), 0) : this.x.clip_new(clip, frames, channels, rate, ...loop);
      this.clips.set(clip, { at, count, left: count, dead: false, lost: !streamed && !at });
      if (!streamed && !at) this.port.postMessage({ lost: clip });
      for (const part of early) this.clipPart(part);
    }

    clipPart(m) {
      const c = this.clips.get(m.part);
      if (!c) return this.clips.set(m.part, { early: [m] });
      if (c.early) return c.early.push(m);
      if (c.at) this.memory().set(new Uint8Array(m.samples), c.at + 2 * m.from);
      c.left -= m.samples.byteLength / 2;
      if (c.left > 0) return;
      if (c.dead) this.collect();
      else if (c.at) this.x.clip_ready(m.part);
    }

    // The samples of a clip or of a ring.
    samples(m) {
      if (m.part) return this.clipPart(m);
      const ring = this.rings[m.ring];
      if (ring.serial !== m.serial) return;
      const count = m.samples.byteLength / 2;
      if (count) {
        this.write(new Uint8Array(m.samples));
        this.x.ring_write(m.ring, count, m.channels);
      }
      ring.asked -= m.asked;
      if (m.end) {
        ring.ended = true;
        this.x.ring_end(m.ring);
      }
    }

    // Give back the clips that no voice plays any more.
    collect() {
      for (let id; (id = this.x.clip_gone()); ) {
        const c = this.clips.get(id);
        c.gone = true;
        if (c.left > 0) (this.dying ??= new Set()).add(id);
        else this.bury(id, c);
      }
      for (const id of this.dying ?? []) {
        const c = this.clips.get(id);
        if (c.left <= 0) (this.dying.delete(id), this.bury(id, c));
      }
    }

    bury(id, c) {
      if (c.at) this.x.release(c.at, c.count);
      this.clips.delete(id);
      this.port.postMessage({ gone: id });
    }

    // Ask the worker for the samples of the streams.
    feed() {
      const { x } = this;
      for (let i = 0; i < RINGS; i++) {
        const ring = this.rings[i];
        const at = x.ring_wants(i);
        if (!at) {
          if (ring.serial) this.worker?.postMessage({ stop: i });
          ring.serial = 0;
          continue;
        }
        const [serial, clip, from, looped] = new Uint32Array(x.memory.buffer, at, 4);
        if (ring.serial !== serial) {
          this.rings[i] = { serial, asked: 0, ended: false };
          x.ring_begin(i, serial);
          this.worker?.postMessage({ ring: i, serial, clip, from, looped: !!looped });
        }
        const now = this.rings[i];
        while (!now.ended && x.ring_space(i) - now.asked >= PART) {
          now.asked += PART;
          this.worker?.postMessage({ more: i, serial });
        }
      }
    }

    process(inputs, [[left, right]]) {
      const { x } = this;
      for (let i = 0; i < left.length; i += 128) {
        // The frames of the context that this mixer has not seen: those before it, and skipped ones.
        const base = currentFrame + i - x.frames();
        if (base !== this.base) this.port.postMessage({ base: (this.base = base) });
        const at = x.render();
        if (this.out?.buffer !== x.memory.buffer) this.out = new Float32Array(x.memory.buffer, at, 256);
        left.set(this.out.subarray(0, 128), i);
        right.set(this.out.subarray(128), i);
      }
      this.feed();
      this.collect();
      return true;
    }
  };
}
