// jobs.js: the web host of `core.Worker` (kinds 140 to 142, docs/design/gpu-worker-design.md 7.4):
// a pool of dedicated workers. An add-on: runtime.js calls the page's importer,
// `await options.addons.jobs()`, at the first job, then `jobs(files, prefix, root, module, signal)`
// (`module` the app's compiled wasm, `signal` aborts when the app's instance ends). The handler
// takes `(k, id, text, body, task)`, and for the wait `(k, id, text, body, task, ac)`:
//   140  submit: `text` "NAME\tTIMEOUT_MS\tON_CANCEL\tMEMORY_MIB\tON_QUIT\tMARK" (1: Finish;
//        MEMORY_MIB and ON_QUIT are not read here), `body` the input. The job belongs to the task: its end (also a
//        cancel) cancels the job.
//   141  wait: [200, '', output], [2] canceled, [7] timed out, [11, why] lost, [3, why] no workers.
//   142  cancel: a queued job never starts; a running one is stopped (`terminate`), or with Finish
//        runs on and its answer is dropped.
//   150  open a service: `text` as 140 (only NAME is read), `body` the start bytes.
//        [200, '', -, port], [11, why]
//        when its start fails or crashes. A service is not the task's: it lives until 151 or the
//        end of the app's instance.
//   151  close: the worker of the port is terminated; its waiting messages get [12].
//   152  one message to a service, and wait for its answer (`Worker.call!`; frames post
//        with command lists): [200, '', answer], [11, why] when the service crashed, [12] when the
//        port is closed or lost.
// The `Post` records of a frame list (game.js) go the same way as 152. game.js is told of a lost
// port and of one with more than 8 messages waiting.
// Lanes: the pool workers, at most min(cores - 1, 16) (at least 1; `globalThis.BOINK_WORKERS`
// sets it, as the native env variable). A lane keeps one wasm instance for its jobs and fork
// chunks; the app's `roc_job` (export `run_job`), never `roc_init`. A lane past its memory bound
// makes its instance again after the message (`globalThis.BOINK_LANE_BYTES` sets the bound), and
// always after a crash. A timeout and a stop terminate the lane.
// A service has a worker of its own (not a lane) that keeps one instance: `service(0, ...)` gives
// the service's `Run` box, and each message is one `service(run, ...)`, which consumes the box and
// gives the next one, or a fork (docs/design/perf/worker-fork-join.md 8). The service worker sends
// chunks to lanes through a `MessageChannel` port for each (service, lane) pair, so the page sees
// no chunk, and runs chunks in its own instance too (0 copies). The results join in chunk order.
// `globalThis.BOINK_FORK_SHUFFLE` (a seed): each fork runs in its service worker only, in a
// seeded order, on a fresh or a used lane context at random. Bytes cross as transferred copies
// (no SharedArrayBuffer; docs/design/perf/web-shared-memory.md replaces this transport later).
// The worker's script is `work` below, from a blob URL, so a built site needs no other file (a
// page with a Content-Security-Policy needs `worker-src blob:`).

// Runs in the worker: a lane or a service. It takes no name from this module: its source text is
// the worker.
function work() {
  let module;
  let x;
  const decoder = new TextDecoder();
  const mem = () => new Uint8Array(x.memory.buffer);
  const words = (p, n) => new Uint32Array(x.memory.buffer, p, n);
  // A worker instantiates synchronously, so no message runs in the middle of another.
  const make = () => {
    const env = {};
    for (const i of WebAssembly.Module.imports(module)) {
      if (i.module === 'env' && i.kind === 'function') {
        env[i.name] = () => {
          throw new Error(`boink: a job cannot call ${i.name}`);
        };
      }
    }
    x = new WebAssembly.Instance(module, { env }).exports;
  };
  const put = (bytes) => {
    const p = x.js_alloc(bytes.length);
    mem().set(bytes, p);
    return [p, bytes.length];
  };
  // A copy out of the instance, in a buffer of its own to transfer.
  const take = (p, n) => mem().slice(p, p + n);
  const canary = () => {
    if (!x.stack_canary_ok()) throw new Error('stack overflow');
  };
  // The name, a 0 byte, the bytes: the message of `Worker.start_message`.
  const named = (name, bytes) => {
    const n = new TextEncoder().encode(name);
    const msg = new Uint8Array(n.length + 1 + bytes.length);
    msg.set(n);
    msg.set(bytes, n.length + 1);
    return msg;
  };
  // The message of a crash is in the host's log.
  const crashed = (e) => {
    let why = e.message;
    if (x && x.log_len() >= 3) {
      const at = x.log_ptr() + 4 * (x.log_len() - 3);
      const [p, n] = new Uint32Array(x.memory.buffer, at, 2);
      why = decoder.decode(mem().slice(p, p + n));
    }
    return why;
  };

  // ---- Lane: jobs from the page, chunks from service ports.
  // The service ports by id (the page's port number of the service), the contexts by
  // "id:kernel" ({ t: stamp, box }), the shared bytes of the last fork of each port
  // ({ f, p, n } in the instance). An instance made again has none of them: a chunk then answers
  // `missing`, and its service sends the constant and shared bytes again.
  const ports = new Map();
  const ctx = new Map();
  const shared = new Map();
  let bound = 0;
  const reset = () => {
    x = null;
    ctx.clear();
    shared.clear();
  };
  // After a message: an instance past the bound is made again at the next one.
  const check = () => {
    if (!x) return;
    const size = x.memory.buffer.byteLength;
    bound ||= Math.max(4 * size, 64 << 20);
    if (size > bound) {
      reset();
      postMessage({ reset: 1 });
    }
  };
  // Drop a `Lane` box and kept shared bytes in the instance.
  const free = (box, p, n) => x?.lane_run(-1, 0, box, p, n, 0, 0);
  const drop = (id) => {
    for (const [key, c] of ctx) if (key.startsWith(`${id}:`)) free(c.box, 0, 0), ctx.delete(key);
    const s = shared.get(id);
    if (s) free(0, s.p, s.n);
    shared.delete(id);
  };
  const chunk = (id, port, { f, i, s, k, t, c, sh, co }) => {
    const key = `${id}:${k}`;
    try {
      if (!x) make();
      let cx = ctx.get(key);
      if (co) {
        if (cx) free(cx.box, 0, 0);
        ctx.delete(key);
        cx = { t, box: words(x.lane_run(s, k, 0, ...put(co), 0, 0), 1)[0] };
        canary();
        ctx.set(key, cx);
      }
      if (sh) {
        const old = shared.get(id);
        if (old) free(0, old.p, old.n);
        // Empty shared bytes are no block: the host frees an empty one at once.
        shared.set(id, { f, ...(sh.length ? { p: put(sh)[0], n: sh.length } : { p: 0, n: 0 }) });
      }
      const sd = shared.get(id);
      if (!cx || cx.t !== t || !sd || sd.f !== f) return port.postMessage({ f, i, missing: 1 });
      const [box, p, n] = words(x.lane_run(s, k, cx.box, sd.p, sd.n, ...put(c)), 3);
      cx.box = box;
      canary();
      const r = take(p, n);
      port.postMessage({ f, i, r }, [r.buffer]);
    } catch (e) {
      port.postMessage({ f, i, error: crashed(e) });
      reset();
    }
    check();
  };
  const job = (data) => {
    for (const p of ports.values()) p.postMessage({ busy: 1 });
    try {
      if (!x) make();
      // The name, a 0 byte and the input, written into the instance with no copy before.
      const name = new TextEncoder().encode(data.name);
      const n = name.length + 1 + data.input.length;
      const at = x.js_alloc(n);
      const m = mem();
      m.set(name, at);
      m[at + name.length] = 0;
      m.set(data.input, at + name.length + 1);
      // [1, output] or [0, why]: the status is out of band, so the output is copied once.
      const [ok, p, len] = words(x.run_job(at, n), 3);
      canary();
      const bytes = take(p, len);
      if (ok) postMessage({ bytes }, [bytes.buffer]);
      else postMessage({ error: decoder.decode(bytes) });
    } catch (e) {
      postMessage({ error: crashed(e) });
      reset();
    }
    for (const p of ports.values()) p.postMessage({ busy: 0 });
    check();
  };

  // ---- Service: its steps one at a time, and the forks of a step.
  let kept;
  let run = 0;
  let index = 0;
  let seed;
  const steps = [];
  let stepping = false;
  // The lanes by id: { port, fly: the chunks sent and not answered ({ f, i }, oldest first), busy
  // (a job runs on it), f: the fork whose shared bytes it has, t: the "kernel:stamp" of its
  // context }.
  const lanes = new Map();
  let wanted = 0;
  // The fork in progress: { f, n, k, t, left, todo, done, rng }.
  let fork = null;
  let forks = 0;
  // The "kernel:stamp" of this instance's own lane context.
  let here;
  let t0 = 0;
  // Counts of the step for jobStats: chunks run here and on lanes, `missing` answers, bytes
  // copied out of and into this instance for lanes, and the Roc allocations and their bytes of
  // its `service` calls (a check host's `stat_allocs`; perf-010 T4).
  let st;
  const counted = (out) => (x.stat_allocs && ((st.allocs += x.stat_allocs()), (st.abytes += x.stat_alloc_bytes())), out);
  const self = new MessageChannel();
  let kicked = false;
  const kick = () => {
    if (!kicked) (kicked = true), self.port2.postMessage(0);
  };
  const lose = (why) => {
    kept = false;
    fork = null;
    stepping = false;
    steps.length = 0;
    postMessage({ error: why, lost: true });
  };
  // The chunks of the fork in progress on lane `l` that are not done, from the `from`th on.
  const flying = (l, from = 0) => l.fly.slice(from).filter((c) => c.f === fork.f && !fork.done[c.i]).map((c) => c.i);
  // Chunks to run again elsewhere (D5: the first result stands).
  const again = (is) => {
    for (const i of is) if (!fork.todo.includes(i)) fork.todo.push(i);
    dispatch();
    kick();
  };
  // The next chunk to run that is not done.
  const next = () => {
    let i;
    while ((i = fork.todo.pop()) !== undefined && fork.done[i]);
    return i;
  };
  const stepNext = () => {
    if (stepping || !steps.length) return;
    stepping = true;
    t0 = performance.now();
    st = { local: 0, remote: 0, missing: 0, copied: 0, allocs: 0, abytes: 0 };
    try {
      if (!kept) throw new Error('the service is lost');
      turn(counted(x.service(run, ...put(steps.shift()))));
    } catch (e) {
      lose(crashed(e));
    }
  };
  // A turn of the host (`SERVICE_OUT`): an answer, or a fork.
  const turn = (out) => {
    const w = words(out, 14);
    canary();
    if (!w[3]) {
      run = w[0];
      const bytes = take(w[1], w[2]);
      stepping = false;
      postMessage({ bytes, ms: performance.now() - t0, heap: x.memory.buffer.byteLength, ...st }, [bytes.buffer]);
      return stepNext();
    }
    const n = w[4];
    fork = { f: ++forks, n, table: w[5], k: w[6], t: `${w[6]}:${w[7]}:${w[8]}`, consts: [w[9], w[10]], shared: [w[11], w[12]], left: n, done: new Uint8Array(n) };
    index = w[13];
    fork.todo = Array.from({ length: n }, (_, i) => n - 1 - i);
    if (seed !== undefined) {
      // Shuffle mode: a seeded order and context choice (mulberry32), no lanes.
      let a = (seed ^ (forks * 0x9e3779b9)) >>> 0;
      fork.rng = () => {
        a = (a + 0x6d2b79f5) >>> 0;
        let r = Math.imul(a ^ (a >>> 15), 1 | a);
        r ^= r + Math.imul(r ^ (r >>> 7), 61 | r);
        return ((r ^ (r >>> 14)) >>> 0) / 4294967296;
      };
      for (let i = n - 1; i > 0; i--) {
        const j = Math.floor(fork.rng() * (i + 1));
        [fork.todo[i], fork.todo[j]] = [fork.todo[j], fork.todo[i]];
      }
    } else if (n > 1 && lanes.size < n - 1 && wanted < n - 1) {
      wanted = n - 1;
      postMessage({ want: n - 1 });
    }
    if (!n) return join();
    dispatch();
    kick();
  };
  const join = () => {
    fork = null;
    try {
      turn(counted(x.service(1, 0, 0)));
    } catch (e) {
      lose(crashed(e));
    }
  };
  // Feed the lanes: at most 2 chunks in flight on each, one runs and one waits in its port.
  const dispatch = () => {
    if (fork.rng) return;
    for (const [, l] of lanes) {
      while (!l.busy && l.fly.length < 2 && fork.todo.length > 1) {
        const i = next();
        if (i !== undefined) send(l, i);
      }
    }
  };
  const send = (l, i) => {
    const { f, k, t, table } = fork;
    const [p, n] = words(table + 12 * i, 2);
    const msg = { f, i, s: index, k, t, c: take(p, n) };
    const moved = [msg.c.buffer];
    st.copied += n;
    if (l.f !== f) {
      msg.sh = take(...fork.shared);
      moved.push(msg.sh.buffer);
      st.copied += fork.shared[1];
      l.f = f;
    }
    if (l.t !== t) {
      msg.co = take(...fork.consts);
      moved.push(msg.co.buffer);
      st.copied += fork.consts[1];
      l.t = t;
    }
    l.fly.push({ f, i });
    l.port.postMessage(msg, moved);
  };
  // Help: one chunk here, then a yield through `self`, so lane answers are read between chunks.
  // With nothing left to send, a chunk that waits behind another on a lane runs here too; the
  // first result stands (D5).
  self.port1.onmessage = () => {
    kicked = false;
    if (!fork) return;
    let i = next();
    if (i === undefined) {
      for (const [, l] of lanes) i ??= flying(l, 1)[0];
      if (i === undefined) return;
    }
    try {
      // A new context for a new kernel or stamp, and at random in shuffle mode.
      x.fork_run(i, +((fork.rng && fork.rng() < 0.5) || here !== fork.t), 0, 0);
      here = fork.t;
      canary();
    } catch (e) {
      return lose(crashed(e));
    }
    st.local++;
    finish(i);
  };
  const finish = (i) => {
    fork.done[i] = 1;
    if (!--fork.left) return join();
    dispatch();
    kick();
  };
  const answered = (l, { f, i, r, missing, error, busy }) => {
    if (busy !== undefined) {
      l.busy = busy;
      // Chunks behind a job run elsewhere.
      if (fork) again(busy ? flying(l) : []);
      return;
    }
    const at = l.fly.findIndex((c) => c.f === f && c.i === i);
    if (at >= 0) l.fly.splice(at, 1);
    if (!fork || f !== fork.f || fork.done[i]) return fork && dispatch();
    if (error !== undefined) return lose(error);
    if (missing) {
      st.missing++;
      l.f = l.t = null;
      return again([i]);
    }
    try {
      x.fork_run(i, 2, ...put(r));
    } catch (e) {
      return lose(crashed(e));
    }
    st.copied += r.length;
    st.remote++;
    finish(i);
  };

  onmessage = ({ data, ports: moved }) => {
    if (data.module) {
      module = data.module;
      bound = data.bound || 0;
      return;
    }
    if (data.lane !== undefined) {
      // A service: a lane and its port.
      const l = { port: moved[0], fly: [], busy: 0, f: null, t: null };
      lanes.set(data.lane, l);
      l.port.onmessage = ({ data }) => answered(l, data);
      if (fork) dispatch();
      return;
    }
    if (data.gone !== undefined) {
      // A service: a lane ended; its chunks in flight run elsewhere.
      const l = lanes.get(data.gone);
      lanes.delete(data.gone);
      if (l && fork) again(flying(l));
      return;
    }
    if (data.port !== undefined) {
      // A lane: the port of a service.
      const port = moved[0];
      ports.set(data.port, port);
      port.onmessage = ({ data: c }) => chunk(data.port, port, c);
      return;
    }
    if (data.closed !== undefined) {
      // A lane: a service closed. Its waiting chunks are dropped with the port.
      ports.get(data.closed)?.close();
      ports.delete(data.closed);
      drop(data.closed);
      return;
    }
    if (data.step) {
      steps.push(data.step);
      return stepNext();
    }
    if (data.service !== undefined) {
      seed = data.shuffle;
      try {
        make();
        const out = x.service(0, ...put(named(data.service, data.input)));
        const [r, p, n] = words(out, 3);
        canary();
        if (!r) return postMessage({ error: decoder.decode(mem().slice(p, p + n)) });
        run = r;
        kept = true;
        return postMessage({ started: true });
      } catch (e) {
        return postMessage({ error: crashed(e) });
      }
    }
    job(data);
  };
}

// How long a canceled Finish job may run on without a timeout.
const FINISH_MS = 600000;
// A port with more messages than this waiting is reported behind, once.
const BEHIND = 8;

// For tests: lanes made, ended (terminated) and made again in place (memory bound or crash),
// jobs running and queued; services open, their steps, the time of the steps in their workers
// (ms) and the largest service memory; fork chunks run in service workers (`local`) and on lanes
// (`remote`), `missing` answers of lanes, and the bytes service workers copied for lanes. Since
// the last `jobStats(true)` (a check host's page, perf-010 T4): the steps (`counted`), and the
// most Roc allocations and requested bytes of one step (`allocs`, `abytes`).
const stats = { started: 0, terminated: 0, resets: 0, running: 0, queued: 0, services: 0, steps: 0, stepMs: 0, heap: 0, local: 0, remote: 0, missing: 0, copied: 0, counted: 0, allocs: 0, abytes: 0 };

export function jobs(_files, _prefix, root, module, signal) {
  // The frame loop of game.js posts through this object and hears of the ports (`lost`, `behind`).
  const hub = (root[Symbol.for('boink.services')] ??= {});
  const g = globalThis;
  const limit = Math.max(1, Math.min(16, Number(g.BOINK_WORKERS) || (navigator.hardwareConcurrency || 2) - 1));
  const bound = Number(g.BOINK_LANE_BYTES) || 0;
  const shuffle = g.BOINK_FORK_SHUFFLE === undefined ? undefined : Number(g.BOINK_FORK_SHUFFLE) >>> 0;
  const all = new Map(); // id -> job, until its task ends
  const queue = [];
  const idle = [];
  const workers = new Set(); // every live lane, idle or not
  let url;
  const script = () => (url ??= URL.createObjectURL(new Blob([`(${work})()`], { type: 'text/javascript' })));
  // The open services by port: the worker, the answers that are waited for (in message order),
  // and why the service was lost.
  const services = new Map();
  let ports = 0;
  let lanes = 0;

  // A channel between a lane and a service: the page keeps no end of it.
  const wire = (w, port, sv) => {
    const c = new MessageChannel();
    w.postMessage({ port }, [c.port1]);
    sv.worker.postMessage({ lane: w.id }, [c.port2]);
  };
  // A new lane, or an Error.
  const spawn = () => {
    const w = new Worker(script());
    w.id = ++lanes;
    w.postMessage({ module, bound });
    workers.add(w);
    stats.started++;
    w.onmessage = ({ data }) => {
      if (data.reset) return stats.resets++;
      const job = w.job;
      if (!job) return;
      w.job = null;
      job.worker = null;
      stats.running--;
      idle.push(w);
      settle(job, data.error === undefined ? [200, '', data.bytes] : [11, data.error]);
      pump();
    };
    w.onerror = (e) => {
      e.preventDefault();
      const job = w.job;
      end(w);
      if (job) lose(job, e.message || 'the worker failed');
      pump();
    };
    for (const [port, sv] of services) wire(w, port, sv);
    return w;
  };
  const end = (w) => {
    if (!workers.delete(w)) return;
    w.terminate();
    stats.terminated++;
    const at = idle.indexOf(w);
    if (at >= 0) idle.splice(at, 1);
    for (const sv of services.values()) sv.worker.postMessage({ gone: w.id });
  };
  // The answer of a job; the first one stands.
  const settle = (job, result) => {
    clearTimeout(job.timer);
    job.result ??= result;
    job.done?.(job.result);
  };
  // Take the job from the queue or from its worker, which ends with it.
  const stop = (job) => {
    const at = queue.indexOf(job);
    if (at >= 0) {
      queue.splice(at, 1);
      stats.queued--;
    } else if (job.worker) {
      job.worker.job = null;
      end(job.worker);
      job.worker = null;
      stats.running--;
    }
    clearTimeout(job.timer);
  };
  const lose = (job, why) => {
    stop(job);
    settle(job, [11, why]);
  };
  const expire = (job) => {
    stop(job);
    settle(job, [7]);
    pump();
  };
  const pump = () => {
    while (queue.length && (idle.length || workers.size < limit)) {
      const job = queue.shift();
      stats.queued--;
      let w = idle.pop();
      if (!w) {
        try {
          w = spawn();
        } catch (e) {
          settle(job, [3, `no worker: ${e.message}`]);
          continue;
        }
      }
      job.worker = w;
      w.job = job;
      stats.running++;
      w.postMessage({ name: job.name, input: job.input }, [job.input.buffer]);
    }
  };
  const cancel = (job) => {
    if (job.result) return;
    if (job.finish && job.worker) {
      // It runs on; nobody takes its answer.
      if (!job.timeout) job.timer = setTimeout(expire, FINISH_MS, job);
      job.result = [2];
      job.done?.(job.result);
      return;
    }
    stop(job);
    settle(job, [2]);
    pump();
  };
  // A service ends: its worker stops, and each waiting message gets `answer`. Lanes drop its
  // port and contexts; a chunk of it that runs on a lane ends, and its answer is lost.
  const shut = (port, answer) => {
    const sv = services.get(port);
    if (!sv) return;
    services.delete(port);
    sv.worker.terminate();
    stats.services--;
    for (const w of workers) w.postMessage({ closed: port });
    for (const done of sv.waits.splice(0)) done(answer);
  };
  const lose_port = (port, why) => {
    shut(port, [12]);
    hub.lost?.(port, why);
  };
  const open = (text, input, ac) =>
    new Promise((done) => {
      const [name] = text.split('\t');
      let w;
      try {
        w = new Worker(script());
      } catch (e) {
        return done([3, `no worker: ${e.message}`]);
      }
      const port = ++ports;
      const sv = { worker: w, waits: [] };
      services.set(port, sv);
      stats.services++;
      // A canceled open stops the service at once.
      const stop = () => (shut(port, [12]), done([2]));
      ac?.signal.addEventListener('abort', stop, { once: true });
      w.onmessage = ({ data }) => {
        ac?.signal.removeEventListener('abort', stop);
        if (data.error !== undefined) return shut(port, [12]), done([11, data.error]);
        sv.open = true;
        w.onmessage = ({ data }) => {
          if (data.want) {
            // A fork wants lanes: start them, up to the limit.
            try {
              while (workers.size < Math.min(limit, data.want)) idle.push(spawn());
            } catch {}
            return;
          }
          const next = sv.waits.shift();
          // The first answer that is waited for gets why; later ones are refused.
          if (data.lost) return next?.([11, data.error]), lose_port(port, data.error);
          stats.steps++;
          stats.stepMs += data.ms;
          stats.heap = Math.max(stats.heap, data.heap);
          for (const k of ['local', 'remote', 'missing', 'copied']) stats[k] += data[k];
          stats.counted++;
          stats.allocs = Math.max(stats.allocs, data.allocs);
          stats.abytes = Math.max(stats.abytes, data.abytes);
          next?.([200, '', data.bytes]);
        };
        done([200, '', new Uint8Array(), port]);
      };
      w.onerror = (e) => {
        e.preventDefault();
        const why = e.message || 'the worker failed';
        sv.waits.shift()?.([11, why]);
        if (sv.open) return lose_port(port, why);
        shut(port, [12]);
        done([11, why]);
      };
      w.postMessage({ module });
      w.postMessage({ service: name, input, shuffle }, [input.buffer]);
      for (const l of workers) wire(l, port, sv);
    });
  // One message: the worker steps its messages in order, so the answers come in that order.
  const post = (port, bytes) => {
    const sv = services.get(port);
    if (!sv) return [12];
    return new Promise((done) => {
      sv.waits.push(done);
      sv.worker.postMessage({ step: bytes }, [bytes.buffer]);
      if (sv.waits.length > BEHIND && !sv.told) {
        sv.told = true;
        hub.behind?.(port, sv.waits.length);
      }
    });
  };
  hub.post = post;

  signal.addEventListener('abort', () => {
    if (hub.post === post) delete hub.post;
    for (const port of [...services.keys()]) shut(port, [12]);
    queue.length = 0;
    for (const job of all.values()) clearTimeout(job.timer);
    for (const w of workers) end(w);
    idle.length = 0;
    all.clear();
    stats.running = stats.queued = 0;
    if (url) URL.revokeObjectURL(url);
  });

  return (k, id, text, body, task, ac) => {
    if (typeof Worker === 'undefined') return [3, 'this page has no workers'];
    if (k === 142) {
      const job = all.get(id);
      if (job) cancel(job);
      return [200];
    }
    if (k === 140) {
      // A task that ended before the add-on came takes no job.
      if (task && !task.scopes.length) return [2];
      const [name, ms, finish] = text.split('\t');
      const job = { name, input: body, timeout: Number(ms), finish: finish === '1', worker: null, result: null, done: null, timer: 0 };
      all.set(id, job);
      task?.scopes[0].conns.push(() => (cancel(job), all.delete(id)));
      if (job.timeout) job.timer = setTimeout(expire, job.timeout, job);
      queue.push(job);
      stats.queued++;
      pump();
      return [200];
    }
    if (k === 150) return open(text, body, ac);
    if (k === 151) return shut(id, [12]), [200];
    if (k === 152) return post(id, body);
    if (k !== 141) return [3, `not on the web: kind ${k}`];
    const job = all.get(id);
    if (!job) return [11, `no job ${id}`];
    return job.result ?? new Promise((done) => {
      job.done = done;
      ac.signal.addEventListener('abort', () => (job.done = null), { once: true });
    });
  };
}

export function jobStats(reset) {
  const s = { ...stats };
  if (reset) stats.counted = stats.allocs = stats.abytes = 0;
  return s;
}
