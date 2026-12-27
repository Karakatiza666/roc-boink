// The test clock of the web spec runner (docs/BOINK_SPECS.md 6.1 and 6.5). Test-only: no
// release page loads it. serve.mjs puts it in the page, before runtime.js, only when the page
// URL has `manual-time` (tests/spec/web.roc opens each app so).
//
// Intervals (SP2c). It takes the place of the page's setInterval and clearInterval: an
// interval (runtime.js uses one for each `every` source) does not run by itself; it waits for
// `testClock.advance(ms)`, which ticks each interval at the multiples of its period on a
// clock that starts at 0, as `Native.advance`. In a tick, the first `Date.now()` gives the
// clock's time (runtime.js reads it once, for the data of the `every` source); later calls
// give the real time again. An interval that an earlier tick of the same time stopped does
// not fire. At most 100,000 ticks in one call.
// Timeouts (SP5e). A setTimeout with a delay above 0 (runtime.js: `ctx.after!` and keyed
// timers, task sleeps, request and receive time limits) waits for `advance` too: it fires
// once at (the clock's time when it was set + its delay), after the intervals of that time,
// in the order of those times, then of the calls; in its callback the first `Date.now()`
// gives the clock's time, as in a tick. A delay of 0 (a yield: runtime.js's turn budget, a
// focus after an update) keeps the real setTimeout, and clearTimeout clears either kind.
// `testClock.realTimeout` is the real setTimeout, for the runner's own waits in the page.
// `testClock.tick(ms)` fires the intervals of period `ms` once, at the clock's time, and
// gives their count.
//
// Animations and frames (SP3e; the virtual clock of tests/e2e/parity.mjs, step A3w of
// docs/ANIMATION_DESIGN.md 8.2.1). A browser's own clock does not move CSS animations on
// demand, so each animation (CSS animation, CSS transition, Web Animation) is paused when
// the clock first sees it (`testClock.sync()`, which the runner calls after each action)
// and starts there; `advance` seeks it to (the clock's time - its start), and past its end
// gives it finish(), so the browser's own end handling applies (events, fill). The page's
// requestAnimationFrame is the clock's: its callbacks run only at an `advance`, once, after
// the seek (`advance(0)` is a frame at the same time), with the clock's time as the time
// stamp, so a `frame` subscription gets the exact time. `testClock.frames` counts the
// callbacks run since the start; `testClock.animating()` is true while an animation has not
// finished or a frame callback is pending. `testClock.settle()` resolves after two of the
// browser's own frames, when the animation events of a seek have been sent.
// `testClock.rest()` resolves when no smooth scroll runs (they run in real time), 2 s at most:
// the runner calls it before a key. Chromium drops a scroll key that comes when a scroll is at
// its target and its `scrollend` is still to come.
// `testClock.follow(ms)` and `testClock.followStep()` move the clock for the web runner's
// `until`, as the Blitz harness's `until` moves its animation clock: frames of 16 ms
// while a frame callback is pending, else with the real time since `follow`, at most ms in
// all; `followStep()` is false when the time is spent.
(() => {
  const scrolling = new Set(); // the document and the elements with a scroll that has not ended
  // An older Safari has no `scrollend`: nothing to wait for.
  if ('onscrollend' in window) document.addEventListener('scroll', (e) => scrolling.add(e.target), true);
  document.addEventListener('scrollend', (e) => scrolling.delete(e.target), true);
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
  const realTimeout = window.setTimeout.bind(window);
  const realClear = window.clearTimeout.bind(window);
  const timeouts = new Map(); // id -> [due, callback], in the order they were set
  let nextTimeout = 1e9; // apart from the real ids
  let fresh = 0; // the timeout set in the turn that is running (`justSet`)
  window.setTimeout = (f, ms, ...args) => {
    const d = Number(ms) || 0;
    if (d <= 0 || typeof f !== 'function') return realTimeout(f, ms, ...args);
    const id = nextTimeout++;
    timeouts.set(id, [now + d, () => f(...args)]);
    fresh = id;
    Promise.resolve().then(() => fresh === id && (fresh = 0));
    return id;
  };
  window.clearTimeout = (id) => (timeouts.has(id) ? timeouts.delete(id) : realClear(id));
  const intervals = (ms) => {
    const stop = now + ms;
    for (let n = 0; now < stop; n++) {
      if (n > 100000) throw new Error('boink: more than 100000 ticks in one advance');
      const ps = [...timers.values()].map(([p]) => p).filter((p) => p > 0);
      const dues = [...timeouts.values()].map(([due]) => due);
      now = Math.min(stop, ...ps.map((p) => (Math.floor(now / p) + 1) * p), ...dues);
      for (const [id, t] of [...timers]) if (t[0] > 0 && now % t[0] === 0 && timers.get(id) === t) fire(t[1]);
      const due = [...timeouts].filter(([, t]) => t[0] <= now).sort((a, b) => a[1][0] - b[1][0]);
      for (const [id, t] of due) {
        if (timeouts.get(id) !== t) continue;
        timeouts.delete(id);
        fire(t[1]);
      }
    }
  };

  let vt = 0; // the animations' time: `now` after each advance
  const start = new Map(); // animation -> its start on the clock
  const sync = () => {
    for (const a of document.getAnimations()) {
      if (start.has(a)) continue;
      start.set(a, vt);
      a.pause();
      a.currentTime = 0;
    }
  };
  const seek = () => {
    for (const [a, s] of start) {
      if (a.playState === 'idle' || a.playState === 'finished') {
        if (a.playState === 'idle') start.delete(a);
        continue;
      }
      const t = vt - s;
      const end = a.effect ? a.effect.getComputedTiming().endTime : 0;
      if (t >= end) a.finish();
      else a.currentTime = t;
    }
  };
  // The callbacks asked for before a frame run in it, in order.
  const realRaf = window.requestAnimationFrame.bind(window);
  const raf = new Map();
  let rafId = 0;
  let frames = 0;
  window.requestAnimationFrame = (f) => {
    raf.set(++rafId, f);
    return rafId;
  };
  window.cancelAnimationFrame = (id) => raf.delete(id);
  const frame = () => {
    const fs = [...raf.values()];
    raf.clear();
    for (const f of fs) {
      frames++;
      f(vt);
    }
  };
  const advance = (ms) => {
    sync();
    vt += ms;
    seek();
    frame();
    intervals(ms);
    return now;
  };
  let follow = null;

  window.testClock = {
    advance,
    // The id of the timeout set in the turn that is running (0: none), and a timeout's callback
    // run now with the time unchanged: the HTTP stubs' view of a request's time limit (test-http.js).
    justSet: () => fresh,
    fire(id) {
      const t = timeouts.get(id);
      if (!t) return false;
      timeouts.delete(id);
      fire(t[1]);
      return true;
    },
    realTimeout,
    tick(ms) {
      const ts = [...timers.values()].filter(([p]) => p === ms);
      ts.forEach(([, f]) => fire(f));
      return ts.length;
    },
    sync() {
      sync();
      return vt;
    },
    // Two of the browser's own frames: the animation events of a seek or a finish are sent
    // in a frame's rendering steps, so after this they have run (parity.mjs waited 3 frames).
    settle: () => new Promise((ok) => realRaf(() => realRaf(() => ok(String(vt))))),
    rest: () =>
      new Promise((ok) => {
        const end = performance.now() + 2000;
        const look = () => ([...scrolling].some((t) => t.isConnected) && performance.now() < end ? realRaf(look) : ok(''));
        look();
      }),
    get frames() {
      return frames;
    },
    animating: () => raf.size > 0 || document.getAnimations().some((a) => a.playState !== 'finished'),
    follow(ms) {
      follow = { limit: ms, t0: performance.now(), moved: 0 };
      return ms;
    },
    followStep() {
      const f = follow;
      if (!f) return false;
      if (raf.size > 0) {
        if (f.moved + 16 > f.limit) return false;
        advance(16);
        f.moved += 16;
        return true;
      }
      const to = Math.min(performance.now() - f.t0, f.limit);
      if (to > f.moved) {
        advance(to - f.moved);
        f.moved = to;
      }
      return to < f.limit;
    },
  };
})();
