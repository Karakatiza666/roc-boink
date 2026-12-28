// The tape hook of the web spec runner (core `Tape` has the layout). Test-only: no release page
// loads it. serve.mjs puts it in the page, before runtime.js, only when the page URL has `tape`
// (tests/spec/web.roc adds it for a spec with a `(host tape ...)` line).
//
// It wraps the export `frame`. The loop of game.js runs as always, but no turn reaches Roc until
// `record` or `load`: the model stays as `init!` left it, so a tape starts at the first turn.
//   testTape.started()    whether the loop has asked for a turn
//   testTape.record()     each turn from now on is recorded
//   testTape.save()       the tape as hex text
//   testTape.load(hex)    '' or why the tape is damaged; then each turn takes the input of the next
//                         turn of the tape, and its command list is checked against the hash
//   testTape.left()       turns of the tape still to play
//   testTape.result()     '' when every turn played had the hash of the tape, else the first that
//                         differs
//   testTape.parse(bytes) the turns of a tape, or a string that says why it is damaged
// A tape does not hold the answers of tasks (files, saves, labels, facts).
(() => {
  const FIXED_WORDS = 200;
  const HEAD_WORDS = 7;
  const MAGIC = 0x65706174;
  const pad = (n) => Math.ceil(n / 4) * 4;
  const fnv = (bytes) => {
    let h = 0x811c9dc5;
    for (const b of bytes) h = Math.imul(h ^ b, 16777619);
    return h >>> 0;
  };
  const state = { mode: 'hold', waiting: false, flags: new Uint8Array(0), turns: [], at: 0, played: 0, bad: '', last: new Uint32Array(FIXED_WORDS) };

  function parse(bytes) {
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const word = (at) => view.getUint32(at, true);
    if (bytes.length < 16 || word(0) !== MAGIC) return 'not a tape';
    if (word(4) !== 1) return `tape contract ${word(4)}`;
    const body = word(8);
    if (body % 4 || body > bytes.length || body < 16 + pad(word(12))) return 'the head of the tape is damaged';
    const turns = [];
    const fixed = new Uint32Array(FIXED_WORDS);
    for (let at = body; at < bytes.length; ) {
      const bad = (why) => `turn ${turns.length}: ${why}`;
      if (at + 4 * HEAD_WORDS > bytes.length) return bad('cut');
      const [size, changes, events, readbacks, mail, hash, number] = Array.from({ length: HEAD_WORDS }, (_, k) => word(at + 4 * k));
      if (changes > FIXED_WORDS || size !== 4 * HEAD_WORDS + 8 * changes + pad(events) + pad(readbacks) + pad(mail) || size > bytes.length - at) return bad('its size does not match its counts');
      if (number !== turns.length) return bad(`it has the number ${number}`);
      let p = at + 4 * HEAD_WORDS;
      for (let k = 0; k < changes; k++, p += 8) {
        if (word(p) >= FIXED_WORDS) return bad(`no input word ${word(p)}`);
        fixed[word(p)] = word(p + 4);
      }
      if (fixed[0] !== 1 || (fixed[1] !== 37 && fixed[1] !== FIXED_WORDS)) return bad('no input block');
      const lists = [events, readbacks, mail].map((n) => {
        const list = bytes.subarray(p, p + n);
        p += pad(n);
        return list;
      });
      turns.push({ fixed: fixed.slice(0, fixed[1]), lists, hash });
      at += size;
    }
    return turns;
  }

  function serialize() {
    const n = state.flags.length;
    const parts = [new Uint8Array(new Uint32Array([MAGIC, 1, 16 + pad(n), n]).buffer), new Uint8Array(pad(n))];
    parts[1].set(state.flags);
    for (const t of state.turns) parts.push(t);
    const out = new Uint8Array(parts.reduce((s, p) => s + p.length, 0));
    let at = 0;
    for (const p of parts) out.set(p, at), (at += p.length);
    return out;
  }

  // One turn for the tape: `fixed` words, the three lists (copies) and the hash of the commands.
  function record(fixed, lists, hash) {
    const changes = [];
    for (let i = 0; i < FIXED_WORDS; i++) {
      const w = fixed[i] ?? 0;
      if (w !== state.last[i]) changes.push(i, w);
      state.last[i] = w;
    }
    const size = 4 * HEAD_WORDS + 4 * changes.length + lists.reduce((s, l) => s + pad(l.length), 0);
    const turn = new Uint8Array(size);
    new Uint32Array(turn.buffer, 0, HEAD_WORDS + changes.length).set([size, changes.length / 2, ...lists.map((l) => l.length), hash, state.turns.length, ...changes]);
    let at = 4 * HEAD_WORDS + 4 * changes.length;
    for (const l of lists) turn.set(l, at), (at += pad(l.length));
    state.turns.push(turn);
  }

  const hex = (bytes) => Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
  window.testTape = {
    parse,
    // game.js loads after the mount, so the first frames can come before the loop.
    started: () => state.waiting,
    record() {
      if (state.mode !== 'hold') return `the tape is in mode ${state.mode}; a page records once`;
      state.mode = 'record';
      return '';
    },
    save: () => (state.mode === 'record' ? hex(serialize()) : ''),
    load(text) {
      if (state.mode !== 'hold') return `the tape is in mode ${state.mode}; a page plays from its start`;
      const turns = parse(Uint8Array.from(text.match(/../g) ?? [], (h) => parseInt(h, 16)));
      if (typeof turns === 'string') return turns;
      state.turns = turns;
      state.mode = 'play';
      return '';
    },
    left: () => (state.mode === 'play' ? state.turns.length - state.at : 0),
    turns: () => (state.mode === 'play' ? state.played : state.turns.length),
    result: () => state.bad,
  };

  const instantiate = WebAssembly.instantiate;
  WebAssembly.instantiate = async (...a) => {
    const r = await instantiate.apply(WebAssembly, a);
    if (!(r instanceof WebAssembly.Instance)) return r;
    const real = r.exports;
    if (!real.frame) return r;
    const x = { ...real };
    const mem = () => real.memory.buffer;
    const copy = (ptr, len) => new Uint8Array(mem(), ptr, len).slice();
    let still = 0;
    x.start = (ptr, len, hydrating) => {
      state.flags = copy(ptr, len);
      return real.start(ptr, len, hydrating);
    };
    x.frame = (p) => {
      // 0 and 1 ask for the spec and for an update; they are no turns.
      if (p <= 1) return real.frame(p);
      if (state.mode === 'hold' || (state.mode === 'play' && state.at >= state.turns.length)) {
        // No turn: an empty command list, and the loop goes on.
        state.waiting = true;
        still ||= real.js_alloc(20);
        new Uint32Array(mem(), still, 5).set([0, 0, 1, 0, 0]);
        return still;
      }
      let taped;
      if (state.mode === 'play') {
        taped = state.turns[state.at++];
        const lists = taped.lists.map((l) => {
          if (!l.length) return [0, 0];
          const at = real.js_alloc(l.length);
          new Uint8Array(mem(), at, l.length).set(l);
          return [at, l.length];
        });
        const desc = new Uint32Array(mem(), p, 10);
        new Uint32Array(mem(), desc[0], taped.fixed.length).set(taped.fixed);
        desc.set([4 * taped.fixed.length, ...lists.flat()], 1);
      }
      const desc = new Uint32Array(mem(), p, 8).slice();
      const input = state.mode === 'record' && {
        fixed: new Uint32Array(mem(), desc[0], desc[1] / 4).slice(),
        lists: [copy(desc[2], desc[3]), copy(desc[4], desc[5]), copy(desc[6], desc[7])],
      };
      const result = real.frame(p);
      const [cp, cl] = new Uint32Array(mem(), result, 2);
      const hash = fnv(new Uint8Array(mem(), cp, cl));
      if (input) record(input.fixed, input.lists, hash);
      if (taped) {
        if (hash !== taped.hash) state.bad ||= `turn ${state.played}: the command list differs`;
        state.played++;
        // An idle loop would wait for an update, which a tape does not hold.
        new Uint32Array(mem(), result, 3)[2] = 1;
      }
      return result;
    };
    return { exports: x };
  };
})();
