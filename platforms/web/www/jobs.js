// jobs.js: the web host of `core.Worker` (kinds 140 to 142, docs/design/gpu-worker-design.md 7.4):
// a pool of dedicated workers. An add-on: runtime.js calls the page's importer,
// `await options.addons.jobs()`, at the first job, then `jobs(files, prefix, root, module, signal)`
// (`module` the app's compiled wasm, `signal` aborts when the app's instance ends). The handler
// takes `(k, id, text, body, task)`, and for the wait `(k, id, text, body, task, ac)`:
//   140  submit: `text` "NAME\tTIMEOUT_MS\tON_CANCEL" (1: Finish), `body` the input. The job
//        belongs to the task: its end (also a cancel) cancels the job.
//   141  wait: [200, '', output], [2] canceled, [7] timed out, [11, why] lost, [3, why] no workers.
//   142  cancel: a queued job never starts; a running one is stopped (`terminate`), or with Finish
//        runs on and its answer is dropped.
//   150  open a service: `text` "NAME\tMARK", `body` the start bytes. [200, '', -, port], [11, why]
//        when its start fails or crashes. A service is not the task's: it lives until 151 or the
//        end of the app's instance.
//   151  close: the worker of the port is terminated; its waiting messages get [12].
//   152  one message to a service, and wait for its answer (`Worker.call!`; frames post
//        with command lists): [200, '', answer], [11, why] when the service crashed, [12] when the
//        port is closed or lost.
// The `Post` records of a frame list (game.js) go the same way as 152. game.js is told of a lost
// port and of one with more than 8 messages waiting.
// A job runs in a wasm instance of its own, made for it in the worker: the app's `roc_job`
// (export `run_job`), never `roc_init`. A timeout and a stop terminate the worker. A service has
// a worker of its own (not one of the pool) that keeps one instance: `service(0, ...)` gives the
// service's `Run` box, and each message is one `service(run, ...)`, which consumes the box and
// gives the next one. The messages are copies of bytes (no SharedArrayBuffer).
// The worker's script is `work` below, from a blob URL, so a built site needs no other file (a
// page with a Content-Security-Policy needs `worker-src blob:`).

// Runs in the worker. It takes no name from this module: its source text is the worker.
function work() {
  let module;
  // The kept instance of a service, and its `Run` box.
  let kept;
  let run = 0;
  let x;
  const decoder = new TextDecoder();
  const mem = () => new Uint8Array(x.memory.buffer);
  const make = async () => {
    const env = {};
    for (const i of WebAssembly.Module.imports(module)) {
      if (i.module === 'env' && i.kind === 'function') {
        env[i.name] = () => {
          throw new Error(`boink: a job cannot call ${i.name}`);
        };
      }
    }
    x = (await WebAssembly.instantiate(module, { env })).exports;
  };
  const put = (bytes) => {
    const p = x.js_alloc(bytes.length);
    mem().set(bytes, p);
    return [p, bytes.length];
  };
  // The name, a 0 byte, the bytes: the message of `Worker.run_message` and `Worker.start_message`.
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
  onmessage = async ({ data }) => {
    if (data.module) {
      module = data.module;
      return;
    }
    if (data.step) {
      // One message of the service: the box is consumed and the next one comes back.
      try {
        if (!kept) throw new Error('the service is lost');
        const t0 = performance.now();
        const out = x.service(run, ...put(data.step));
        const ms = performance.now() - t0;
        const [r, p, n] = new Uint32Array(x.memory.buffer, out, 3);
        if (!x.stack_canary_ok()) throw new Error('stack overflow');
        run = r;
        const bytes = mem().slice(p, p + n);
        postMessage({ bytes, ms, heap: x.memory.buffer.byteLength }, [bytes.buffer]);
      } catch (e) {
        kept = false;
        postMessage({ error: crashed(e), lost: true });
      }
      return;
    }
    try {
      await make();
      if (data.service !== undefined) {
        const out = x.service(0, ...put(named(data.service, data.input)));
        const [r, p, n] = new Uint32Array(x.memory.buffer, out, 3);
        if (!x.stack_canary_ok()) throw new Error('stack overflow');
        if (!r) return postMessage({ error: decoder.decode(mem().slice(p, p + n)) });
        run = r;
        kept = true;
        return postMessage({ started: true });
      }
      const out = x.run_job(...put(named(data.name, data.input)));
      // A list: 1 and the output, 0 and the error text; empty when `main` has no jobs.
      const [p, n] = new Uint32Array(x.memory.buffer, out, 2);
      if (!x.stack_canary_ok()) throw new Error('stack overflow');
      const bytes = mem().slice(p + 1, p + n);
      if (n && mem()[p] === 1) postMessage({ bytes }, [bytes.buffer]);
      else postMessage({ error: n ? decoder.decode(bytes) : 'no jobs in main' });
    } catch (e) {
      postMessage({ error: crashed(e) });
    }
  };
}

// How long a canceled Finish job may run on without a timeout.
const FINISH_MS = 600000;
// A port with more messages than this waiting is reported behind, once.
const BEHIND = 8;

// For tests: workers made, ended (terminated), and jobs running and queued; services open,
// their steps, the time of the steps in their workers (ms) and the largest service memory.
const stats = { started: 0, terminated: 0, running: 0, queued: 0, services: 0, steps: 0, stepMs: 0, heap: 0 };

export function jobs(_files, _prefix, root, module, signal) {
  // The frame loop of game.js posts through this object and hears of the ports (`lost`, `behind`).
  const hub = (root[Symbol.for('boink.services')] ??= {});
  const limit = Math.max(1, Math.min(4, (navigator.hardwareConcurrency || 2) - 1));
  const all = new Map(); // id -> job, until its task ends
  const queue = [];
  const idle = [];
  const workers = new Set(); // every live worker, idle or not
  let url;
  const script = () => (url ??= URL.createObjectURL(new Blob([`(${work})()`], { type: 'text/javascript' })));
  // The open services by port: the worker, the answers that are waited for (in message order),
  // and why the service was lost.
  const services = new Map();
  let ports = 0;

  const end = (w) => {
    if (!workers.delete(w)) return;
    w.terminate();
    stats.terminated++;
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
          w = new Worker(script());
          w.postMessage({ module });
          workers.add(w);
          stats.started++;
        } catch (e) {
          settle(job, [3, `no worker: ${e.message}`]);
          continue;
        }
      }
      job.worker = w;
      stats.running++;
      w.onmessage = ({ data }) => {
        job.worker = null;
        stats.running--;
        idle.push(w);
        settle(job, data.error === undefined ? [200, '', data.bytes] : [11, data.error]);
        pump();
      };
      w.onerror = (e) => {
        e.preventDefault();
        lose(job, e.message || 'the worker failed');
        pump();
      };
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
  // A service ends: its worker stops, and each waiting message gets `answer`.
  const shut = (port, answer) => {
    const sv = services.get(port);
    if (!sv) return;
    services.delete(port);
    sv.worker.terminate();
    stats.services--;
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
          const next = sv.waits.shift();
          // The first answer that is waited for gets why; later ones are refused.
          if (data.lost) return next?.([11, data.error]), lose_port(port, data.error);
          stats.steps++;
          stats.stepMs += data.ms;
          stats.heap = Math.max(stats.heap, data.heap);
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
      w.postMessage({ service: name, input }, [input.buffer]);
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

export function jobStats() {
  return { ...stats };
}
