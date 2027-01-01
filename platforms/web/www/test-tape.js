// The tape hook of the web spec runner: it records with tape.js, which the page loads before it, and
// plays a tape (core `Tape` has the layout). Test-only: no site has it. serve.mjs puts both files in
// the page, before runtime.js, only when the page URL has `tape` (tests/spec/web.roc adds it for a
// spec with a `(host tape ...)` line).
//
// A page plays the tape that `keep` or `window.tapeToPlay` (base64) left for it. Any other page
// records, and its first turn waits for `record()` unless `window.tapeAtOnce` is set. A tape of another
// build of the game is refused when the game starts, unless `window.tapeOfAnyBuild` is set.
//   testTape.started()    whether the loop has asked for a turn
//   testTape.record()     the turns start
//   testTape.save()       the tape as hex text
//   testTape.keep(hex)    the next load of this page plays this tape
//   testTape.refused()    why the tape does not play, or ''
//   testTape.left()       turns of the tape still to play
//   testTape.turns()      turns so far
//   testTape.waits()      the record of the tape that the page waits for
//   testTape.result()     '' when every turn played had the hash of the tape, else the first that
//                         differs and what else differs from the recording
//   testTape.parse(bytes) { host, code, holds, flags, records, end }, or a string: no tape at all
//   testTape.sizes(turn)  the bytes of the tape by source, from this turn on: { turns, net, calls }
//
// A replay keeps the order of the tape: a call of a task gets its answer, and a turn runs, only when
// each record before it has happened. Two checks are less strict here than in hostlib/tape: tasks can
// change the order of calls of different kinds, and a task can make a call after the last one of its kind
// on the tape. What such a fault changes in a turn still shows in the hash of that turn.
(() => {
  const R = globalThis[Symbol.for('boink.tape')];
  const { TURN } = R;
  const KEY = 'boink.test-tape';
  // The kinds of a tape with answers only of the tape that wait (runtime.js `js_wait`).
  const WAITS = [1, 2, 20, 23, 24, 77, 80, 81];
  const FILE_KINDS = [143, 144];

  // `end`: whole, open (no end record), cut or damaged. `records` holds those before the end.
  function parse(bytes) {
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    if (bytes.length < 8 || view.getUint32(0, true) !== 0x65706174) return 'not a tape';
    const contract = view.getUint32(4, true);
    if (contract !== 2 && contract !== 3) return `tape contract ${contract}, this page plays contracts 2 and 3`;
    let p = 8;
    const need = (n) => {
      if (n > bytes.length - p) throw 'cut';
      return (p += n) - n;
    };
    const byte = () => bytes[need(1)];
    const u32 = () => view.getUint32(need(4), true);
    const v = () => {
      let x = 0;
      for (let k = 0; k < 10; k++) {
        const b = byte();
        x += (b & 127) * 2 ** (7 * k);
        if (b < 128) return x;
      }
      throw 'damaged';
    };
    const list = () => {
      const n = v();
      const at = need(n);
      return bytes.slice(at, at + n);
    };
    const text = () => new TextDecoder('utf-8', { ignoreBOM: true }).decode(list());
    const records = [];
    const out = { host: '', code: '', holds: 0, flags: '', records, end: 'open' };
    const at = R.start();
    let turns = 0;
    let asks = 0;
    const answered = new Set();
    // Of the answers that no `mail` has referred to: number to body. And the own bytes of the last `mail`.
    const bodies = new Map();
    let old = [];
    let refers = false;
    const mail = () => {
      const refs = [];
      for (let n = v(); n > 0; n--) {
        const place = v();
        const number = asks - 1 - v();
        if (!bodies.has(number)) throw 'damaged';
        refs.push([place, hex(bodies.get(number))]);
        bodies.delete(number);
        refers = true;
      }
      const size = v();
      const own = [];
      while (own.length < size) {
        const same = v();
        if (same > Math.max(0, Math.min(size, old.length) - own.length)) throw 'damaged';
        for (let k = 0; k < same; k++) own.push(old[own.length]);
        const more = v();
        if (more > size - own.length) throw 'damaged';
        for (let k = need(more), end = k + more; k < end; k++) own.push(bytes[k]);
      }
      old = own;
      const out = [];
      let at = 0;
      for (const [place, text] of refs) {
        if (place > size - at) throw 'damaged';
        for (const end = at + place; at < end; at++) out.push(own[at]);
        for (let k = 0; k < text.length; k++) out.push(text.charCodeAt(k));
      }
      for (; at < size; at++) out.push(own[at]);
      return Uint8Array.from(out);
    };
    const record = (tag) => {
      if (tag < 128) {
        if (tag > 63) throw 'damaged';
        const gap = v();
        const words = tag & TURN.wide ? R.FIXED_WORDS : R.BASE_WORDS;
        R.step(at, words, gap, !!(tag & TURN.arrival));
        let i = -1;
        for (let n = tag & TURN.words ? v() : 0; n > 0; n--) {
          i += v() + 1;
          if (i >= R.FIXED_WORDS) throw 'damaged';
          const z = v();
          if (z >= 2 ** 32) throw 'damaged';
          at.block[i] += (z >>> 1) ^ -(z & 1);
        }
        const from = p;
        refers = false;
        const lists = [TURN.events, TURN.readbacks, TURN.mail].map((bit) => (!(tag & bit) ? new Uint8Array() : bit === TURN.mail && contract === 3 ? mail() : list()));
        return { tag: 0, arrival: !!(tag & TURN.arrival), block: at.block.slice(), words, lists, net: refers ? p - from : 0, hash: u32(), turn: turns++ };
      }
      if (tag === R.ASK) return { tag, kind: v(), number: asks++ };
      if (tag === R.PAGE) return { tag };
      if (tag !== R.ANSWER) throw 'damaged';
      const number = asks - 1 - v();
      if (number < 0 || answered.has(number)) throw 'damaged';
      const r = { tag, number, status: v(), form: byte() };
      if (r.form > R.TAPED) throw 'damaged';
      if (r.form === R.OWN) r.hash = u32();
      else (r.num = v()), (r.text = text()), (r.body = list());
      if (r.form !== R.OWN) bodies.set(number, r.body);
      answered.add(number);
      return r;
    };
    try {
      Object.assign(out, { host: text(), code: text(), holds: v(), flags: text() });
      while (p < bytes.length) {
        const from = p;
        const tag = byte();
        if (tag === R.END) {
          if (v() !== turns || p < bytes.length) throw 'damaged';
          out.end = 'whole';
        } else records.push({ ...record(tag), size: p - from });
      }
    } catch (e) {
      if (typeof e !== 'string') throw e;
      out.end = e;
    }
    return out;
  }

  const hex = (bytes) => Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
  const of64 = (text) => Uint8Array.from(atob(text), (c) => c.charCodeAt(0));
  const kept = window.tapeToPlay ?? sessionStorage.getItem(KEY);
  sessionStorage.removeItem(KEY);

  let refused = '';
  let tape = null;
  if (kept) {
    tape = parse(of64(kept));
    if (typeof tape === 'string') refused = tape;
    else if (tape.end === 'cut' || tape.end === 'damaged') refused = `the tape is ${tape.end} after ${tape.records.length} records`;
    if (refused) tape = null;
  }

  // ---- recording: the turns wait for `record`

  let waiting = false;
  let held = !window.tapeAtOnce;
  let still = 0;
  // No turn: an empty command list, and the loop goes on.
  function noTurn(turn, real) {
    waiting = true;
    still ||= real.js_alloc(20);
    new Uint32Array(real.memory.buffer, still, 5).set([0, 0, 1, 0, 0]);
    return still;
  }
  const recordTurn = R.frame;
  R.frame = (turn, run, real) => (held || refused ? noTurn(turn, real) : recordTurn(turn, run));

  // ---- playing

  const records = tape?.records ?? [];
  const answers = new Map(records.filter((r) => r.tag === R.ANSWER).map((r) => [r.number, r]));
  // The calls that cannot wait and came before their place: they have their answers.
  const early = new Set();
  const kinds = records.filter((r) => r.tag === R.ASK).map((r) => r.kind);
  const turnCount = records.filter((r) => r.tag === 0).length;
  // The next record, and the calls that the page made: number to { kind, io, own }.
  let next = 0;
  const calls = new Map();
  // The calls on the tape that the page has not made, by kind. Two tasks that run side by side can change
  // places, so a call takes the next number of its kind.
  const unmade = new Map();
  for (const r of records) if (r.tag === R.ASK) unmade.set(r.kind, [...(unmade.get(r.kind) ?? []), r.number]);
  const made = new Set();
  // A call after the end of the tape has a number below 0.
  let over = 0;
  let played = 0;
  // From an answer of the tape until its task had time to go on.
  let settling = false;
  let pageAt = -1;
  let differs = '';
  // The turns that the page plays before it stands still.
  let until = Infinity;
  const notes = new Set();
  const paths = new Map();
  const refuse = (why) => (differs ||= why);

  // Why the build of the tape is not this one, or ''.
  function otherBuild() {
    if (tape.host !== 'web' || tape.code === R.code) return '';
    const why = `the tape is of another build of the game (${tape.code}, this one is ${R.code})`;
    if (tape.code.startsWith('app:')) return why;
    // An older recorder wrote the hash alone, and in a game with packs that of their decoder.
    if (`app:${tape.code}` === R.code) return '';
    return `${why}, or an older recorder made it in a game with packs, where the hash is not that of the game: record it again`;
  }
  // Whether the tape plays in the game that runs now.
  function plays() {
    if (!window.tapeOfAnyBuild) refused ||= otherBuild();
    return !refused;
  }

  // After an answer the task goes on, up to its next call. The next record waits for that.
  function settle() {
    let rounds = 3;
    const { port1, port2 } = new MessageChannel();
    port1.onmessage = () => {
      if (--rounds) return port2.postMessage(0);
      port1.close();
      settling = false;
      walk();
    };
    port2.postMessage(0);
  }

  // Pass the marks of the page and the calls that the page has made. Gives the record after them.
  function pass() {
    for (; next < records.length; next++) {
      const r = records[next];
      if (r.tag === R.PAGE) pageAt = played;
      else if (r.tag === R.ANSWER && early.delete(r.number)) continue;
      else if (r.tag !== R.ASK || !made.has(r.number)) return r;
    }
    return undefined;
  }

  // The next record is a call that no task has made: wake the tasks in `when!`, once for each such call.
  // An update with no write also wakes them, and the tape does not hold it (hostlib/tape `looks`).
  let looked = -1;
  let wakes = false;
  let lastIo = null;
  function look() {
    if (settling || looked === next || !lastIo || pass()?.tag !== R.ASK) return;
    looked = next;
    wakes = true;
    lastIo.ask(3, 0, '');
  }
  if (tape) {
    const { instantiate } = WebAssembly;
    WebAssembly.instantiate = async (...a) => {
      const instance = await instantiate.apply(WebAssembly, a);
      const real = instance.exports;
      if (!real?.frame || !real.cmd_len) return instance;
      // `flush` of the runtime updates when there are ops. `apply` reads `cmd_ptr` first, and gets the true length.
      let reads = false;
      const cmd_ptr = () => ((reads = true), real.cmd_ptr());
      const cmd_len = () => {
        const n = real.cmd_len();
        if (reads) return (reads = false), n;
        if (!wakes) return n;
        wakes = false;
        return n || 1;
      };
      return { exports: { ...real, cmd_ptr, cmd_len } };
    };
  }

  // Go up to the next turn, or to a record that did not happen yet.
  function walk() {
    if (settling) return;
    const r = pass();
    if (r?.tag !== R.ANSWER) return;
    const c = calls.get(r.number);
    if (!c || (r.form !== R.TAPED && !c.own)) return;
    calls.delete(r.number);
    next++;
    settling = true;
    c.done(r);
  }

  // The status that the task gets for answer `r` of the tape to call `c`.
  async function given(c, r) {
    if (r.form === R.TAPED) return c.io.write(r);
    const { own } = c;
    if (r.form === R.OWN) {
      if (FILE_KINDS.includes(c.kind)) {
        const path = c.kind === 143 ? c.io.text.split('\t')[0] : paths.get(c.io.num);
        if (path && own.status === 200) paths.set(c.kind === 143 ? own.num : c.io.num, path);
        if (path && (own.status !== r.status || R.fnv(own.body, R.fnv(new TextEncoder().encode(own.text))) !== r.hash)) notes.add(`the asset ${path} is not that of the recording`);
      }
      return own.status;
    }
    if (c.kind === 137 && !within(r.text, own.text)) return notes.add('this GPU has lower limits or fewer formats than that of the recording'), own.status;
    if (c.kind === 149 && own.status === 200 && r.status === 200) {
      const num = c.io.num === 0 ? await fitted(c.io, own, r) : own.num;
      return c.io.write({ ...r, num });
    }
    return c.io.write(r);
  }

  // Whether each limit of `taped` ("NAME NUMBER" on each line) is one of this device too.
  function within(taped, own) {
    const has = new Map(own.split('\n').map((l) => l.split(' ')).map(([name, n]) => [name, Number(n)]));
    return taped.split('\n').every((l) => (has.get(l.split(' ')[0]) ?? 0) >= Number(l.split(' ')[1]));
  }

  // The file of the pixels of a sheet of this device, with each text in its box of the tape.
  async function fitted(io, own, r) {
    if (hex(own.body) === hex(r.body)) return own.num;
    notes.add('the fonts of this device are not those of the recording');
    const px = io.text.split('\t')[1].endsWith(' colour') ? 4 : 1;
    const sheet = (b) => {
      const v = new DataView(b.buffer, b.byteOffset, b.length);
      return { width: v.getUint32(0, true), height: v.getUint32(4, true), count: v.getUint32(16, true), box: (i) => [0, 1, 2, 3, 4, 5].map((k) => (k < 4 ? v.getUint32(20 + 28 * i + 4 * k, true) : Math.round(v.getFloat32(20 + 28 * i + 4 * k, true)))) };
    };
    const [a, b] = [sheet(own.body), sheet(r.body)];
    const size = px * a.width * a.height;
    const from = (await io.ask(144, own.num, `0 ${size} ${size} raw`)).body;
    const to = new Uint8Array(px * b.width * b.height);
    for (let i = 0; i < Math.min(a.count, b.count); i++) {
      const [ax, ay, aw, ah, aLeft, aTop] = a.box(i);
      const [bx, by, bw, bh, bLeft, bTop] = b.box(i);
      for (let y = 0; y < bh; y++) {
        for (let q = 0; q < bw; q++) {
          const sx = q + bLeft - aLeft;
          const sy = y + aTop - bTop;
          if (sx < 0 || sy < 0 || sx >= aw || sy >= ah) continue;
          const at = px * (a.width * (ay + sy) + ax + sx);
          to.set(from.subarray(at, at + px), px * (b.width * (by + y) + bx + q));
        }
      }
    }
    return (await io.ask(143, 1, '', to)).num;
  }

  if (tape) {
    R.call = (kind, run, io) => {
      if (!plays()) return run();
      if (!unmade.has(kind) && made.size < kinds.length) refuse(`the game makes a call of kind ${kind}, and the tape has none`);
      const number = unmade.get(kind)?.shift() ?? --over;
      made.add(number);
      const c = { kind, io, own: null, done: null };
      if (io.sync) {
        const r = answers.get(number);
        if (pass() === r && r) next++;
        // The tape ended before this call. Its last turns still need their hashes.
        else if (!r && io.task !== -1) return run();
        // A task can come early: when its `yield!` ends depends on the speed of the machine.
        else if (io.task !== -1) early.add(number);
        else return refuse(`call ${number} of the game (kind ${kind}) is not at its place on the tape`), run();
        return r.form === R.TAPED ? io.write(r) : run();
      }
      lastIo = io;
      calls.set(number, c);
      const answer = new Promise((done) => (c.done = done));
      // The runtime shows what the tasks wrote when one of them waits, and that wakes `when!`. A call
      // that only the tape answers does not wait in the runtime, so a yield does.
      if (WAITS.includes(kind)) io.ask(3, 0, '');
      if (answers.has(number) && answers.get(number).form !== R.TAPED) run().then((status) => ((c.own = io.read(status)), walk()));
      walk();
      return answer.then((taped) => given(c, taped)).then((status) => (settle(), status));
    };
    R.frame = (turn, run, real) => {
      if (!plays()) return noTurn(turn, real);
      walk();
      const r = records[next];
      if (!differs && r?.tag === R.ASK) look();
      if (settling || differs || played === until || r?.tag !== 0) return noTurn(turn, real);
      const lists = r.lists.map((l) => {
        if (!l.length) return [0, 0];
        const at = real.js_alloc(l.length);
        new Uint8Array(real.memory.buffer, at, l.length).set(l);
        return [at, l.length];
      });
      const desc = new Uint32Array(real.memory.buffer, turn.at, 8);
      new Uint32Array(real.memory.buffer, desc[0], r.words).set(r.block.subarray(0, r.words));
      desc.set([4 * r.words, ...lists.flat()], 1);
      const [result, commands] = run();
      if (R.fnv(commands) !== r.hash) refuse(`turn ${played}: the command list differs`);
      played++;
      next++;
      // An idle loop would wait for an update, which a tape does not hold.
      new Uint32Array(real.memory.buffer, result, 3)[2] = 1;
      walk();
      return result;
    };
  }

  function result() {
    if (refused) return refused;
    if (!differs) return '';
    const why = [differs, ...notes];
    if (otherBuild()) why.push(otherBuild());
    if (pageAt >= 0) why.push(`a handler of the page ran before turn ${pageAt}: a page changes the game with Frame.tell!`);
    return why.join('; ');
  }

  window.testTape = {
    parse,
    // game.js loads after the mount, so the first frames can come before the loop.
    started: () => waiting,
    record() {
      if (tape || refused) return 'this page plays a tape';
      if (!held) return 'the page records already';
      held = false;
      return '';
    },
    save: () => (tape || held ? '' : hex(R.now.bytes())),
    keep: (text) => (sessionStorage.setItem(KEY, btoa((text.match(/../g) ?? []).map((h) => String.fromCharCode(parseInt(h, 16))).join(''))), ''),
    refused: () => refused,
    left: () => (tape ? turnCount - played : 0),
    turns: () => (tape ? played : R.now.turns()),
    // `net`: the calls of WebSockets, and the lists of a turn that refer to their answers.
    sizes(turn) {
      const out = { turns: 0, net: 0, calls: 0 };
      let passed = 0;
      for (const r of records) {
        if (passed >= turn && r.tag === 0) (out.turns += r.size - r.net), (out.net += r.net);
        else if (passed >= turn) out[[R.ASK, R.ANSWER].includes(r.tag) && kinds[r.number] >= 20 && kinds[r.number] <= 28 ? 'net' : 'calls'] += r.size;
        if (r.tag === 0) passed++;
      }
      return out;
    },
    waits() {
      const r = records[next];
      return !r || r.tag === 0 ? '' : r.tag === R.ASK ? `call ${r.number} of kind ${r.kind}` : `the answer to call ${r.number} of kind ${kinds[r.number]}`;
    },
    result,
    until: (turn) => (until = turn),
    // Whether the page stands still at `until`, with each answer before that turn given.
    stands: () => played === until && !settling && pass()?.tag !== R.ANSWER,
  };
})();
