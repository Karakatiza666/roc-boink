// audio.opus.js: the codec of audio.decode.js for the Opus slices of asset packs (hostlib/opus/slice.zig has the
// format). The decoder is that of the browser (WebCodecs), or audio.opus.wasm in a browser that has none or whose
// samples are not at their exact places.

// The packets that run through the decoder before a place in the middle, in units of 2.5 ms: 200 ms.
const WARM = 80;
// The packets that the browser decodes at once.
const AHEAD = 4;
// The time without a sample after which a decoder counts as broken.
const PATIENCE_MS = 5000;

// Two slices with a click in each channel, and the frames of the clicks. `zig build opus-test` makes them.
const PROBES = [
  ['jkJrT3B1cwEWaEMBAjAIAHgAgLsAANACAABX/HA9KcISFLK9IRC0zmunLeTetPY1T8jRpzekvsCYQRs0bS7jWw2cdaL18ofum5fCzP+XBtf80VIANkOFPSIU2ANHxq9WykEwvTBw6myIbcdzzP8P55Mb', 300, 433],
  ['jkJrT3B1cwF0hSC0ARAIAGgAgD4AANACAAAICxhIC+RVxnTZiEiGAqFZvsm1p0gmSIWgw3mkfpwx2XjY9jktPpeQcYgyHjSm', 601],
];

export async function opus(fallback, fault) {
  const browser = typeof AudioDecoder === 'function' && (await isExact(fault).catch(() => false));
  if (browser) return { open: (bytes) => new Reader(headOf(bytes, fault), fault) };
  const wasm = await fallback();
  return {
    open(bytes) {
      const { loop } = headOf(bytes, fault);
      const withLoop = (r) => ({ ...r, loop, again: () => withLoop(r.again()) });
      return withLoop(wasm.open(bytes));
    },
  };
}

async function isExact(fault) {
  for (const [text, ...clicks] of PROBES) {
    const r = new Reader(headOf(Uint8Array.from(atob(text), (c) => c.charCodeAt(0)), fault), fault);
    try {
      const all = await r.read(r.frames);
      for (const [channel, click] of clicks.entries()) {
        const one = all.filter((_, i) => i % r.channels === channel).map(Math.abs);
        if (one.indexOf(Math.max(...one)) !== click) return false;
      }
    } finally {
      r.close();
    }
  }
  return true;
}

function headOf(bytes, fault) {
  const cut = fault(9, 'the sound file is cut off');
  const damaged = fault(9, 'the sound file is damaged');
  if (bytes.length < 28) throw cut;
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.length);
  const looped = bytes[12] & 4;
  const channels = bytes[12] & 3;
  // The frames of the browser for each one of libopus.
  const step = 48 / bytes[13];
  const units = bytes[14];
  const packetFrames = (units * 120) / step;
  const skip = view.getUint16(16, true);
  const rate = view.getUint32(18, true);
  const frames = view.getUint32(22, true);
  if (bytes[12] & ~7 || channels < 1 || channels > 2 || ![1, 2, 3, 4, 6].includes(step) || units < 1 || units > 48 || !rate || !frames) throw damaged;
  let at = looped ? 34 : 26;
  if (bytes.length < at) throw cut;
  const loop = looped ? [view.getUint32(26, true), view.getUint32(30, true)] : [0, frames];
  if (loop[0] >= loop[1] || loop[1] > frames) throw damaged;
  const count = Math.ceil((skip + frames) / packetFrames);
  if (count > bytes.length) throw cut;
  const lengths = [];
  for (let i = 0; i < count; i++) {
    const n = bytes[at++];
    lengths.push(n < 252 ? n : n + 4 * bytes[at++]);
  }
  const packets = lengths.map((n) => bytes.subarray(at, (at += n)));
  if (!(at <= bytes.length)) throw cut;
  if (at < bytes.length || crc32(bytes.subarray(12)) !== view.getUint32(8, true)) throw damaged;
  return { channels, step, units, packetFrames, skip, rate, frames, loop, packets };
}

function crc32(bytes) {
  let crc = -1;
  for (const b of bytes) {
    crc ^= b;
    for (let i = 0; i < 8; i++) crc = (crc >>> 1) ^ (crc & 1 && 0xedb88320);
  }
  return ~crc >>> 0;
}

class Reader {
  constructor(head, fault) {
    const { channels, rate, frames, loop } = head;
    Object.assign(this, { head, fault, channels, rate, frames, loop });
    this.seek(0);
  }

  again() {
    return new Reader(this.head, this.fault);
  }

  close() {
    if (this.decoder && this.decoder.state !== 'closed') this.decoder.close();
    this.decoder = null;
  }

  seek(frame) {
    const { skip, step, units, packetFrames } = this.head;
    this.close();
    this.at = Math.min(frame, this.frames);
    const target = skip + this.at;
    // The next packet.
    this.packet = Math.max(0, Math.floor(target / packetFrames) - Math.floor(WARM / units));
    // The frames of the browser before the next one that counts.
    this.drop = (target - this.packet * packetFrames) * step;
    // Decoded parts, interleaved, and their frames.
    this.parts = [];
    this.have = 0;
    this.flushed = false;
    this.broken = false;
  }

  start() {
    // A decoder from before a `seek` can still tell something.
    const told = (job) => (data) => {
      if (decoder === this.decoder) job(data);
      this.wake?.();
    };
    const fail = told(() => (this.broken = true));
    const decoder = new AudioDecoder({
      output: (data) => {
        told(() => this.take(data))();
        data.close();
      },
      error: fail,
    });
    this.flush = () => decoder.flush().then(told(() => {}), fail);
    decoder.addEventListener('dequeue', () => this.wake?.());
    decoder.configure({ codec: 'opus', sampleRate: 48000, numberOfChannels: this.channels });
    this.decoder = decoder;
  }

  // Each `step`-th frame is one of the slice: libopus at a lower rate gives the same ones.
  take(data) {
    const n = data.numberOfFrames;
    const { step } = this.head;
    // WebKit gives two equal channels for a sound with one.
    if (data.sampleRate !== 48000 || data.numberOfChannels < this.channels) return void (this.broken = true);
    const count = Math.max(0, Math.ceil((n - this.drop) / step));
    const part = new Int16Array(count * this.channels);
    const plane = new Float32Array(n);
    for (let c = 0; c < this.channels; c++) {
      data.copyTo(plane, { planeIndex: c, format: 'f32-planar' });
      for (let i = 0; i < count; i++) part[i * this.channels + c] = Math.max(-32768, Math.min(32767, Math.round(32768 * plane[this.drop + i * step])));
    }
    this.drop += count * step - n;
    if (count) this.parts.push(part);
    this.have += count;
  }

  async read(count) {
    const want = Math.min(count, this.frames - this.at);
    if (want > 0 && !this.decoder) this.start();
    const { packets, units } = this.head;
    let last = performance.now();
    while (this.have < want) {
      const had = this.have;
      if (this.broken) throw this.fault(9, 'the sound file is damaged');
      if (this.packet < packets.length && this.decoder.decodeQueueSize < AHEAD) {
        const time = units * 2500;
        this.decoder.decode(new EncodedAudioChunk({ type: 'key', timestamp: this.packet * time, duration: time, data: packets[this.packet++] }));
        continue;
      }
      if (this.packet === packets.length && !this.flushed) {
        // The last samples come only after `flush`.
        this.flushed = true;
        this.flush();
      }
      await new Promise((done) => {
        this.wake = done;
        setTimeout(done, 20);
      });
      if (this.have > had) last = performance.now();
      else if (performance.now() - last > PATIENCE_MS) this.broken = true;
    }
    const out = new Int16Array(want * this.channels);
    let at = 0;
    while (at < out.length) {
      const part = this.parts[0];
      const some = part.subarray(0, out.length - at);
      out.set(some, at);
      at += some.length;
      if (some.length < part.length) this.parts[0] = part.subarray(some.length);
      else this.parts.shift();
    }
    this.have -= want;
    this.at += want;
    return out;
  }
}
