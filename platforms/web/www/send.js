// send.js: the sent lists of core Gpu (`Gpu.send!` and `Gpu.wait!`, kinds 136 with `num` 1 to 4 and
// 138) for game.js, which loads it (the page's add-on `send`) at the first one. An app without
// them loads none of it.

// The GPU time of a sent list: `mark` puts a timestamp at its start and its end, `ns()` (after
// the submit) gives the time between them, or 0 when the device wrote none.
function timer(d) {
  const q = d.createQuerySet({ type: 'timestamp', count: 2 });
  // QUERY_RESOLVE | COPY_SRC, and MAP_READ | COPY_DST.
  const [a, b] = [516, 9].map((usage) => d.createBuffer({ size: 16, usage }));
  return {
    mark(e, end) {
      e.beginComputePass({ timestampWrites: { querySet: q, [end ? 'endOfPassWriteIndex' : 'beginningOfPassWriteIndex']: end } }).end();
      if (end) e.resolveQuerySet(q, 0, 2, a, 0), e.copyBufferToBuffer(a, 0, b, 0, 16);
    },
    ns: () => b.mapAsync(1).then(() => {
      const [from, to] = new BigUint64Array(b.getMappedRange());
      b.destroy();
      return Number(to - from);
    }, () => 0),
  };
}

// Forget the ticket of a list that nobody waits for: its error is still told.
function drop(m, id) {
  m.get(id)?.p.then(([status, why]) => status === 200 || console.error(`boink: Gpu list not waited for: ${why}`));
  m.delete(id);
}

// The answer [status, text, body, num] of kind `k`. `env.task.sent`: the sent lists of the task by
// ticket, { p: the answer of kind 138, ok: ended, reads, sc: its scope }. `s` is the state of
// game.js, and `submitted(time)` checks and submits the list there.
export async function send(k, num, ac, env, s, d, submitted) {
  const m = (env.task.sent ??= new Map());
  if (k === 138) {
    const x = m.get(num);
    if (!x) return [9, `stale or wrong ticket ${num}`];
    const a = await x.p;
    m.delete(num);
    return a;
  }
  // `num`: ahead. Wait for the oldest list of `num` unfinished ones.
  let open;
  while (!ac.signal.aborted && (open = [...m.values()].filter((x) => !x.ok))[num - 1]) {
    await Promise.race([open[0].p, new Promise((r) => ac.signal.addEventListener('abort', r, { once: true }))]);
  }
  // A canceled task sends nothing (nothing below waits before the submit).
  if (ac.signal.aborted) return [2];
  const [answer, x] = submitted(d.features.has('timestamp-query') ? timer(d) : null);
  if (answer) return answer;
  x.p.then(() => {
    x.ok = 1;
    // At most 64 ended lists are kept: the oldest one with no read goes.
    const ended = [...m].filter(([, y]) => y.ok);
    if (ended.length > 64) drop(m, ended.find(([, y]) => !y.reads)?.[0]);
  });
  const sc = (x.sc = env.task.scopes.at(-1));
  m.set(++s.n, x);
  sc.gpu ||= sc.conns.push(() => m.forEach((y, id) => y.sc === sc && drop(m, id)));
  return [200, '', undefined, s.n];
}
