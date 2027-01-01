// tape.js: the recorder of core `Tape` (packages/core/Tape.roc has the layout). `boink build` puts it
// in a site only for an app whose wasm holds "boink:core.Tape.take!" (zig/boink/src/site.zig), and
// its boot code loads it before `mount`. It has no `export`, so that a test can load it as a plain
// script of the page.
//
// It stands between runtime.js and the wasm: it wraps the exports `frame`, `start` and those that run
// a handler, and the imports `js_wait` and `js_io`, through which each call of a task goes. An app
// that starts again after a trap has a new tape, and the tape of the trap is kept.
//
// `globalThis[Symbol.for('boink.tape')]` is the recorder. test-tape.js plays a tape: it replaces
// `frame` and `call`.
(() => {
  const FIXED_WORDS = 200;
  const BASE_WORDS = 37;
  const FRAME_NS = 16666667;
  const TURN = { arrival: 1, wide: 2, words: 4, events: 8, readbacks: 16, mail: 32 };
  const [ASK, ANSWER, PAGE, END] = [128, 129, 130, 131];
  // How a replay answers a call: with its own answer, with that of the tape after it made the call,
  // or with that of the tape and no call.
  const [OWN, BOTH, TAPED] = [0, 1, 2];
  const HOLDS = { keys: 1, texts: 2, answers: 4 };
  const TAKE = 241;
  const PAGE_PORT = 0x80000003;

  const range = (first, last) => Array.from({ length: last - first + 1 }, (_, i) => first + i);
  // The kinds of `Io` on a tape (docs/gpu/DESIGN.md 5.3, packages/core). The others follow from the
  // calls and the turns: yield, `when!`, scopes, keys, print, digests, frees and job ids.
  const forms = new Map();
  const taped = (form, ...kinds) => kinds.forEach((k) => forms.set(k, form));
  taped(OWN, ...range(120, 126), 131, 132, 134, 135, 141, ...range(143, 146), 148, 150, 152);
  taped(BOTH, 128, 133, 136, 137, 138, 149, 153, 154);
  taped(TAPED, 5, 18, 2, 19, 78, 79, 129, 130, 157, 158);
  // Answers from outside of the app and its files.
  const outside = [1, ...range(20, 28), ...range(70, 77), 80, 81, 82, 84, ...range(105, 109), 159];
  taped(TAPED, ...outside);

  const fnv = (bytes, h = 0x811c9dc5) => {
    for (const b of bytes) h = Math.imul(h ^ b, 16777619);
    return h >>> 0;
  };
  const utf8 = new TextEncoder();
  const text8 = new TextDecoder('utf-8', { ignoreBOM: true });

  // Bytes that grow.
  function writer() {
    let bytes = new Uint8Array(1 << 12);
    let n = 0;
    const room = (more) => {
      if (n + more <= bytes.length) return;
      const old = bytes;
      (bytes = new Uint8Array(2 * (n + more))).set(old);
    };
    const w = {
      byte: (b) => (room(1), (bytes[n++] = b)),
      // An unsigned LEB128 number, up to 2^53.
      v(x) {
        for (; x > 127; x = Math.floor(x / 128)) w.byte((x % 128) | 128);
        w.byte(x);
      },
      u32(x) {
        for (let k = 0; k < 32; k += 8) w.byte((x >>> k) & 255);
      },
      raw: (b) => (room(b.length), bytes.set(b, n), (n += b.length)),
      list: (b) => (w.v(b.length), w.raw(b)),
      text: (s) => w.list(utf8.encode(s)),
      done: () => bytes.slice(0, n),
    };
    return w;
  }

  // The words of the input block that follow from the turn before: `at` has the block and `vsync`,
  // the gap of the last vsync turn that had one.
  const wide = (block, i) => block[i] + block[i + 1] * 2 ** 32;
  const setWide = (block, i, x) => ((block[i] = x % 2 ** 32), (block[i + 1] = Math.floor(x / 2 ** 32)));
  function step(at, words, gap, arrival) {
    const { block } = at;
    const now = wide(block, 4) + gap;
    if (!arrival && gap) at.vsync = gap;
    block[0] = 1;
    block[1] = words;
    if (!arrival) setWide(block, 2, wide(block, 2) + 1);
    setWide(block, 4, now);
    setWide(block, 6, now + (at.vsync || FRAME_NS));
    setWide(block, 8, gap);
    block[13] = arrival ? block[13] + 1 : 0;
  }
  const start = () => ({ block: new Uint32Array(FIXED_WORDS), vsync: 0 });

  // `mail` without the texts that are the body of an answer in hex: { own, refs }, where a ref is
  // [the own bytes before it, the number of the call]. `heard`: the answers that no turn had yet.
  function without(mail, heard) {
    if (!heard.length) return { own: mail, refs: [] };
    const all = Array.from(mail, (b) => String.fromCharCode(b)).join('');
    const refs = [];
    const own = writer();
    const found = heard.map((h) => ({ h, at: all.indexOf(h.hex) })).filter((f) => f.at >= 0).sort((a, b) => a.at - b.at);
    let end = 0;
    for (const { h, at } of found) {
      if (at < end) continue;
      own.raw(mail.subarray(end, at));
      refs.push([at - end, h.number]);
      end = at + h.hex.length;
      heard.splice(heard.indexOf(h), 1);
    }
    own.raw(mail.subarray(end));
    return { own: own.done(), refs };
  }
  // The bytes `own` as runs: how many are as in `old` at the same place, how many are new, and those.
  function runs(w, own, old) {
    w.v(own.length);
    for (let i = 0; i < own.length; ) {
      const from = i;
      while (i < own.length && own[i] === old[i]) i++;
      const start = i;
      // A run of fewer than 3 equal bytes is not shorter than those bytes.
      let same = 0;
      while (i < own.length && same < 3) same = own[i] === old[i++] ? same + 1 : 0;
      if (same === 3) i -= 3;
      w.v(start - from);
      w.v(i - start);
      w.raw(own.subarray(start, i));
    }
  }

  // One tape: `flags` of the page, and its records.
  function tape(flags) {
    const w = writer();
    const at = start();
    let turns = 0;
    let holds = 0;
    let asks = 0;
    let last = -1;
    // The last answers whose body can come back in `mail`, and the own bytes of the last `mail`.
    const heard = [];
    let old = new Uint8Array();
    const tag = (t) => (w.byte(t), (last = t));
    return {
      turns: () => turns,
      page: () => last !== PAGE && tag(PAGE),
      // Gives the number of the call.
      ask(kind) {
        tag(ASK);
        w.v(kind);
        return asks++;
      },
      // `a`: { status, num, text, body }.
      answer(number, kind, a) {
        const form = forms.get(kind);
        if (outside.includes(kind) && a.status !== 2) holds |= HOLDS.answers;
        tag(ANSWER);
        w.v(asks - 1 - number);
        w.v(a.status);
        w.byte(form);
        if (form === OWN) return w.u32(fnv(a.body, fnv(utf8.encode(a.text))));
        w.v(a.num);
        w.text(a.text);
        w.list(a.body);
        if (a.body.length < 8 || a.body.length > 4096) return;
        heard.push({ number, hex: Array.from(a.body, (b) => b.toString(16).padStart(2, '0')).join('') });
        if (heard.length > 32) heard.shift();
      },
      // `words`: the input block of 37 or 200 words. `lists`: `events`, `readbacks` and `mail`.
      turn(words, lists, hash) {
        const arrival = words[13] > 0;
        const gap = wide(words, 8);
        step(at, words.length, gap, arrival);
        const changed = [];
        for (let i = 0; i < FIXED_WORDS; i++) if ((words[i] ?? 0) !== at.block[i]) changed.push(i);
        if (words.subarray(14, 30).some((x) => x)) holds |= HOLDS.keys;
        if (tells(lists[2])) holds |= HOLDS.texts;
        tag((arrival && TURN.arrival) | (words.length === FIXED_WORDS && TURN.wide) | (changed.length && TURN.words) | (lists[0].length && TURN.events) | (lists[1].length && TURN.readbacks) | (lists[2].length && TURN.mail));
        w.v(gap);
        if (changed.length) w.v(changed.length);
        let before = -1;
        for (const i of changed) {
          const d = ((words[i] ?? 0) - at.block[i]) | 0;
          w.v(i - before - 1);
          w.v(((d << 1) ^ (d >> 31)) >>> 0);
          at.block[i] = words[i] ?? 0;
          before = i;
        }
        for (const l of lists.slice(0, 2)) if (l.length) w.list(l);
        if (lists[2].length) {
          const { own, refs } = without(lists[2], heard);
          w.v(refs.length);
          for (const [place, number] of refs) w.v(place), w.v(asks - 1 - number);
          runs(w, own, old);
          old = own;
        }
        w.u32(hash);
        turns++;
      },
      bytes(ended = true) {
        const out = writer();
        out.raw(utf8.encode('tape'));
        out.u32(3);
        out.text('web');
        out.text(R.code);
        out.v(holds);
        out.text(flags);
        out.raw(w.done());
        if (ended) out.byte(END), out.v(turns);
        return out.done();
      },
    };
  }

  // Whether the list of answers `mail` has a text of the page (`Frame.tell!`).
  function tells(mail) {
    const v = new DataView(mail.buffer, mail.byteOffset, mail.length);
    for (let at = 4; at + 8 <= mail.length; at += 4 * v.getUint32(at, true)) if (v.getUint32(at + 4, true) === PAGE_PORT) return true;
    return false;
  }

  const R = {
    FIXED_WORDS, BASE_WORDS, TURN, ASK, ANSWER, PAGE, END, OWN, BOTH, TAPED, forms, fnv, start, step, setWide, wide,
    // "app:" and the hash of the wasm of the game, in hex. '' before the game starts.
    code: '',
    // The tape of the running instance, and that of the last one that a trap ended.
    now: null,
    crashed: null,
    // One turn: `run()` calls Roc and gives [the address of the answer, the command list].
    frame(turn, run) {
      const input = turn.read();
      let hash = 0;
      try {
        const [result, commands] = run();
        hash = fnv(commands);
        return result;
      } finally {
        // A turn that traps is on the tape too, so a replay traps in it.
        R.now.turn(input.words, input.lists, hash);
      }
    },
    // One call of a task: `run()` gives its status or a promise of it, `io.read(status)` the answer,
    // and `io.write(answer)` replaces it. `io.sync`: the call cannot wait, and `io.task` is -1 outside
    // a task. `io.ask` makes another call.
    call(kind, run, io) {
      const t = R.now;
      const number = t.ask(kind);
      const end = (status) => (t.answer(number, kind, io.read(status)), status);
      const status = run();
      return typeof status === 'number' ? end(status) : status.then(end);
    },
  };
  globalThis[Symbol.for('boink.tape')] = R;

  let x = null;
  const mem = () => x.memory.buffer;
  const copy = (at, n) => new Uint8Array(mem(), at, n).slice();
  // The answer of a call at `out`: [address, length] of its body, its text, its number (8 bytes)
  // and the length of its text (core `Io.of_task`).
  const answerAt = (out) => ({
    read(status) {
      const [at, n] = new Uint32Array(mem(), out, 2);
      if (n < 12) return { status, num: 0, text: '', body: new Uint8Array() };
      const b = copy(at, n);
      const v = new DataView(b.buffer);
      const end = n - 12 - v.getUint32(n - 4, true);
      return { status, num: v.getUint32(n - 12, true) + v.getUint32(n - 8, true) * 2 ** 32, text: text8.decode(b.subarray(end, n - 12)), body: b.slice(0, end) };
    },
    write({ status, num, text, body }) {
      const t = utf8.encode(text);
      const n = body.length + t.length + 12;
      const at = x.js_alloc(n);
      const b = new Uint8Array(mem(), at, n);
      b.set(body);
      b.set(t, body.length);
      const v = new DataView(mem(), at + n - 12, 12);
      v.setUint32(0, num % 2 ** 32, true);
      v.setUint32(4, Math.floor(num / 2 ** 32), true);
      v.setUint32(8, t.length, true);
      new Uint32Array(mem(), out, 2).set([at, n]);
      return status;
    },
  });
  const textAt = (at, n) => text8.decode(new Uint8Array(mem(), at, n));
  const call = (kind, num, ap, al, out, run, more) => {
    // A wait of core `Await` and no call of `Io`.
    if (kind < 100) return R.now.page(), run();
    const io = { ...answerAt(out), ...more, num };
    if (kind - 100 === TAKE) {
      const body = num ? R.crashed?.bytes(false) : R.now.bytes();
      return io.write({ status: body ? 200 : 7, num: 0, text: '', body: body ?? new Uint8Array() });
    }
    if (!forms.has(kind - 100)) return run();
    io.text = textAt(ap, al);
    return R.call(kind - 100, run, io);
  };

  const { Suspending, compile, instantiate } = WebAssembly;
  if (Suspending) {
    WebAssembly.Suspending = function (wait) {
      // The arguments of `ask` go into the memory of the wasm, as those of a task.
      const ask = (task) => async (kind, num, text, body = new Uint8Array()) => {
        const t = utf8.encode(text);
        const at = x.js_alloc(8 + t.length + body.length);
        const b = new Uint8Array(mem(), at, 8 + t.length + body.length);
        b.fill(0, 0, 8);
        b.set(t, 8);
        b.set(body, 8 + t.length);
        return answerAt(at).read(await wait(100 + kind, num, at + 8, t.length, 0, 0, at + 8 + t.length, body.length, at, task));
      };
      return new Suspending((kind, num, ap, al, bp, bl, cp, cl, out, task) => call(kind, num, ap, al, out, () => wait(kind, num, ap, al, bp, bl, cp, cl, out, task), { ask: ask(task) }));
    };
  }
  // The hash of each compiled module: a page also compiles the decoder of packs.
  const hashes = new WeakMap();
  WebAssembly.compile = async (bytes) => {
    const hash = fnv(new Uint8Array(bytes.buffer ?? bytes, bytes.byteOffset ?? 0, bytes.byteLength));
    const module = await compile.call(WebAssembly, bytes);
    hashes.set(module, hash.toString(16).padStart(8, '0'));
    return module;
  };
  WebAssembly.instantiate = async (module, given) => {
    const io = given?.env?.js_io;
    if (io) given.env.js_io = (kind, num, ap, al, cp, cl, out, task) => call(kind, num, ap, al, out, () => io(kind, num, ap, al, cp, cl, out, task), { sync: true, task });
    const instance = await instantiate.call(WebAssembly, module, given);
    const real = instance.exports;
    if (!real?.frame) return instance;
    R.code = `app:${hashes.get(module)}`;
    R.crashed = R.now;
    R.now = tape('');
    x = real;
    const wrapped = { ...real };
    wrapped.start = (at, n, hydrating) => {
      R.now = tape(textAt(at, n));
      return real.start(at, n, hydrating);
    };
    for (const name of ['dispatch', 'fire', 'reply_time', 'reply_call']) {
      if (real[name]) wrapped[name] = (...a) => (R.now.page(), real[name](...a));
    }
    wrapped.frame = (p) => {
      // 0 and 1 ask for the spec and for an update. They are no turns.
      if (p <= 1) return real.frame(p);
      const turn = {
        at: p,
        // game.js reuses the block of `words`, and Roc frees the lists.
        read() {
          const d = new Uint32Array(mem(), p, 8).slice();
          return { words: new Uint32Array(mem(), d[0], d[1] / 4).slice(), lists: [2, 4, 6].map((k) => copy(d[k], d[k + 1])) };
        },
      };
      return R.frame(turn, () => {
        const result = real.frame(p);
        const [at, n] = new Uint32Array(mem(), result, 2);
        return [result, new Uint8Array(mem(), at, n)];
      }, real);
    };
    return { exports: wrapped };
  };
})();
