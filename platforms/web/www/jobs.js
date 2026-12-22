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
// A job runs in a wasm instance of its own, made for it in the worker: the app's `roc_job`
// (export `run_job`), never `roc_init`. A timeout and a stop terminate the worker.
// The worker's script is `work` below, from a blob URL, so a built site needs no other file (a
// page with a Content-Security-Policy needs `worker-src blob:`).

// Runs in the worker. It takes no name from this module: its source text is the worker.
function work() {
  let module;
  onmessage = async ({ data }) => {
    if (data.module) {
      module = data.module;
      return;
    }
    let x;
    const decoder = new TextDecoder();
    const mem = () => new Uint8Array(x.memory.buffer);
    try {
      const env = {};
      for (const i of WebAssembly.Module.imports(module)) {
        if (i.module === 'env' && i.kind === 'function') {
          env[i.name] = () => {
            throw new Error(`boink: a job cannot call ${i.name}`);
          };
        }
      }
      x = (await WebAssembly.instantiate(module, { env })).exports;
      const put = (bytes) => {
        const p = x.js_alloc(bytes.length);
        mem().set(bytes, p);
        return [p, bytes.length];
      };
      // The message of `Worker.run_message`: the name, a 0 byte, the input.
      const name = new TextEncoder().encode(data.name);
      const msg = new Uint8Array(name.length + 1 + data.input.length);
      msg.set(name);
      msg.set(data.input, name.length + 1);
      const out = x.run_job(...put(msg));
      // A list: 1 and the output, 0 and the error text; empty when `main` has no jobs.
      const [p, n] = new Uint32Array(x.memory.buffer, out, 2);
      if (!x.stack_canary_ok()) throw new Error('stack overflow');
      const bytes = mem().slice(p + 1, p + n);
      if (n && mem()[p] === 1) postMessage({ bytes }, [bytes.buffer]);
      else postMessage({ error: n ? decoder.decode(bytes) : 'no jobs in main' });
    } catch (e) {
      // The message of a crash is in the host's log.
      let why = e.message;
      if (x && x.log_len() >= 3) {
        const [p, n] = new Uint32Array(x.memory.buffer, x.log_ptr() + 4 * (x.log_len() - 3), 2);
        why = decoder.decode(mem().slice(p, p + n));
      }
      postMessage({ error: why });
    }
  };
}

// How long a canceled Finish job may run on without a timeout.
const FINISH_MS = 600000;

// For tests: workers made, ended (terminated), and jobs running and queued.
const stats = { started: 0, terminated: 0, running: 0, queued: 0 };

export function jobs(_files, _prefix, _root, module, signal) {
  const limit = Math.max(1, Math.min(4, (navigator.hardwareConcurrency || 2) - 1));
  const all = new Map(); // id -> job, until its task ends
  const queue = [];
  const idle = [];
  const workers = new Set(); // every live worker, idle or not
  let url;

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
          url ??= URL.createObjectURL(new Blob([`(${work})()`], { type: 'text/javascript' }));
          w = new Worker(url);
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
  signal.addEventListener('abort', () => {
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
