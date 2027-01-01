// audio.decode.js: the worker of audio.js, which decodes the sounds of core Audio. It gets clips from the page and
// asks of the worklet for streams, and sends samples to the worklet.
//
// A codec has `open(bytes)`, which gives a sound: { channels, rate, frames, loop } with `read(count)` for the next
// frames, interleaved and none at the end, `seek(frame)`, `again()` for a second reader and `close()`. Each of them
// can give a promise, and throws an error with a `status` of `Asset`. The codecs are audio.decode.wasm for WAV, MP3
// and Ogg Vorbis, and audio.opus.js for the Opus slices of asset packs. Each is fetched at the first sound that needs it.

// The frames of one part of a stream or a clip.
const PART = 4096;
// A clip that is longer is a stream in the mode `Auto`.
const LONG_SECONDS = 10;
// The bytes of clips that go to the worklet in 16 ms. More of them could delay its next block.
const PACE = 2 ** 20;
// hostlib/opus/slice.zig `magic`.
const OPUS = '\x8eBkOpus\x01';

const fileOf = (end) => import.meta.url.replace(/decode\.js$/, end);
const fault = (status, text) => Object.assign(new Error(text), { status });

const codecs = {};
function codecOf(bytes) {
  const name = String.fromCharCode(...bytes.subarray(0, 8)) === OPUS ? 'opus' : 'decode';
  const made = (codecs[name] ??= name === 'opus' ? import(fileOf('opus.js')).then((m) => m.opus(() => wasmCodec('opus.wasm'), fault)) : wasmCodec('decode.wasm'));
  // The next sound tries again.
  made.catch(() => delete codecs[name]);
  return made.catch((e) => {
    throw fault(0, `the audio decoder did not start: ${e.message}`);
  });
}

async function wasmCodec(file) {
  const got = await fetch(fileOf(file));
  if (!got.ok) throw new Error(`audio.${file}: status ${got.status}`);
  const x = (await WebAssembly.instantiate(await got.arrayBuffer())).instance.exports;
  const failure = () => {
    const text = new Uint8Array(x.memory.buffer, x.error_text(), 128);
    return fault(x.error_status(), new TextDecoder().decode(text.slice(0, text.indexOf(0))));
  };
  // `file`: the place and the length of the bytes, which the first reader gives back.
  const reader = (decoder, file, isFirst) => {
    const channels = x.channels(decoder);
    const frames = x.frames(decoder);
    return {
      channels,
      frames,
      rate: x.rate(decoder),
      loop: [0, frames],
      read(count) {
        const n = x.decode_next(decoder, count);
        if (n < 0) throw failure();
        return new Int16Array(x.memory.buffer, x.samples(), n * channels).slice();
      },
      seek(frame) {
        if (!x.seek_to(decoder, frame)) throw failure();
      },
      again() {
        const other = x.start_again(decoder, ...file);
        if (!other) throw failure();
        return reader(other, file, false);
      },
      close() {
        x.finish(decoder);
        if (isFirst) x.bytes_free(...file);
      },
    };
  };
  return {
    open(bytes) {
      const place = x.bytes_new(bytes.length);
      if (!place) throw fault(8);
      new Uint8Array(x.memory.buffer).set(bytes, place);
      const decoder = x.start(place, bytes.length);
      if (decoder) return reader(decoder, [place, bytes.length], true);
      const why = failure();
      x.bytes_free(place, bytes.length);
      throw why;
    },
  };
}

// The port to the worklet.
let out;
// Clip to { sound, parts }: the sound of a stream, or the decoded parts of a clip.
const clips = new Map();
const rings = new Map();
const queue = [];
onmessage = ({ data }) => {
  if (data.port) {
    out = data.port;
    out.onmessage = ({ data: m }) => ring(m);
  } else {
    queue.push(data);
    work();
  }
};

// Between two parts of a clip the worker reads its messages, so the streams go on.
const breath = new MessageChannel();
const pause = () => new Promise((done) => {
  breath.port1.onmessage = done;
  breath.port2.postMessage(0);
});

let busy = false;
async function work() {
  if (busy) return;
  busy = true;
  while (queue.length) {
    const m = queue.shift();
    if (m.load) await load(m);
    else if (m.go) await deliver(m.go);
    else if (m.drop) drop(m.drop);
  }
  busy = false;
}

const dropped = (id) => queue.some((m) => m.drop === id);

async function load({ load: id, file, mode, room }) {
  let sound;
  let clip;
  let answer;
  try {
    const bytes = new Uint8Array(file);
    sound = await (await codecOf(bytes)).open(bytes);
    const { channels, rate, loop } = sound;
    let { frames } = sound;
    let size = bytes.length;
    const streamed = mode === 2 || (mode === 0 && frames > LONG_SECONDS * rate);
    if (streamed) clip = { sound };
    else {
      if (2 * frames * channels > room) throw fault(8);
      const parts = [];
      frames = 0;
      for (let part; (part = await sound.read(PART)).length && !dropped(id); ) {
        parts.push(part.buffer);
        frames += part.length / channels;
        if (parts.length % 8 === 0) await pause();
      }
      if (!frames) throw fault(9, 'the sound file has no samples');
      size = 2 * frames * channels;
      clip = { parts };
    }
    clips.set(id, clip);
    answer = { status: 200, frames, channels, rate, loop, streamed, size };
  } catch (e) {
    answer = { status: e.status ?? 0, text: e.message };
  }
  if (!clip?.sound) sound?.close();
  postMessage({ id, ...answer });
}

// Send the samples of a clip to the worklet, at most PACE bytes in 16 ms.
async function deliver(id) {
  const { parts } = clips.get(id) ?? {};
  if (!parts) return;
  let from = 0;
  let sent = 0;
  for (const samples of parts) {
    const size = samples.byteLength;
    if (sent + size > PACE) {
      await new Promise((done) => setTimeout(done, 16));
      sent = 0;
    }
    out.postMessage({ part: id, from, samples }, [samples]);
    from += size / 2;
    sent += size;
  }
  clips.delete(id);
}

function drop(id) {
  const sound = clips.get(id)?.sound;
  clips.delete(id);
  if (!sound) return;
  const last = [];
  for (const [i, r] of rings) if (r.sound === sound) last.push(stop(i));
  // The readers of a sound need its bytes.
  Promise.all(last).then(() => sound.close());
}

function stop(i) {
  const r = rings.get(i);
  rings.delete(i);
  return r?.then(() => r.reader?.close());
}

// The worklet starts a stream, asks for PART more frames, or ends it.
function ring(m) {
  if ('stop' in m) return stop(m.stop);
  if ('ring' in m) {
    stop(m.ring);
    const r = { serial: m.serial, sound: clips.get(m.clip)?.sound, looped: m.looped, at: m.from };
    // The jobs of a ring run one after another. A fault ends the stream.
    let jobs = Promise.resolve();
    r.then = (job) => (jobs = jobs.then(job).catch(() => (r.ended = true)));
    rings.set(m.ring, r);
    r.then(async () => {
      r.reader = await r.sound.again();
      if (r.at) await r.reader.seek(r.at);
    });
    return;
  }
  const r = rings.get(m.more);
  if (r?.serial === m.serial) r.then(() => more(r, m.more));
}

async function more(r, i) {
  const { channels, loop } = r.sound ?? { channels: 1 };
  const samples = new Int16Array(PART * channels);
  let got = 0;
  try {
    // True after a jump in a loop that gave no frame yet.
    let jumped = false;
    while (!r.ended && got < PART) {
      const most = Math.min(PART - got, r.looped ? loop[1] - r.at : PART);
      const part = most > 0 ? await r.reader.read(most) : [];
      if (part.length) {
        samples.set(part, got * channels);
        got += part.length / channels;
        r.at += part.length / channels;
        jumped = false;
      } else if (r.looped && !jumped) {
        jumped = true;
        r.at = loop[0];
        await r.reader.seek(r.at);
      } else r.ended = true;
    }
  } catch {
    r.ended = true;
  }
  if (rings.get(i) !== r) return;
  const part = samples.slice(0, got * channels).buffer;
  out.postMessage({ ring: i, serial: r.serial, asked: PART, channels, samples: part, end: !!r.ended }, [part]);
}
