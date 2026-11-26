// The test clock of the web spec runner (docs/BOINK_SPECS.md 6.1). Test-only: no release
// page loads it. serve.mjs puts it in the page, before runtime.js, only when the page URL
// has `manual-time` (tests/spec/web.roc opens each app so).
// It takes the place of the page's setInterval and clearInterval: an interval (runtime.js
// uses one for each `every` source) does not run by itself; it waits for
// `testClock.advance(ms)`, which ticks each interval at the multiples of its period on a
// clock that starts at 0, as `Native.advance`. In a tick, the first `Date.now()` gives the
// clock's time (runtime.js reads it once, for the data of the `every` source); later calls
// give the real time again. An interval that an earlier tick of the same time stopped does
// not fire. At most 100,000 ticks in one call.
// `testClock.tick(ms)` fires the intervals of period `ms` once, at the clock's time, and
// gives their count.
(() => {
  const timers = new Map(); // id -> [period, callback], in the order they started
  let now = 0;
  let next = 1;
  const realNow = Date.now;
  const fire = (f) => {
    Date.now = () => ((Date.now = realNow), now);
    try {
      f();
    } finally {
      Date.now = realNow;
    }
  };
  window.setInterval = (f, ms, ...args) => {
    const id = next++;
    timers.set(id, [Number(ms) || 0, () => f(...args)]);
    return id;
  };
  window.clearInterval = (id) => timers.delete(id);
  window.testClock = {
    advance(ms) {
      const stop = now + ms;
      for (let n = 0; now < stop; n++) {
        if (n > 100000) throw new Error('boink: more than 100000 ticks in one advance');
        const ps = [...timers.values()].map(([p]) => p).filter((p) => p > 0);
        now = Math.min(stop, ...ps.map((p) => (Math.floor(now / p) + 1) * p));
        for (const [id, t] of [...timers]) if (t[0] > 0 && now % t[0] === 0 && timers.get(id) === t) fire(t[1]);
      }
      return now;
    },
    tick(ms) {
      const ts = [...timers.values()].filter(([p]) => p === ms);
      ts.forEach(([, f]) => fire(f));
      return ts.length;
    },
  };
})();
