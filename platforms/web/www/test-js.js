// The JS effect hook of the web spec runner (docs/BOINK_SPECS.md 6.27). Test-only: no release
// page loads it. serve.mjs puts it in the page, before runtime.js, only when the page URL has
// `js` (tests/spec/web.roc adds it for a spec with a JS effect step). effects.js, in dev and
// check builds only, asks `testJs.run(name, input, run)` for the function of each call and stream
// start of `name`. The staged answer of `name` answers it; with none, the real JS `run` does.
// The `answer-js` steps before every other step come with the URL (`js=[[name, how, text]]`), so
// the calls of `init!` can take them; the others come from `testJs.answer`.
(() => {
  // Before test-clock.js takes the timers.
  const later = window.setTimeout.bind(window);
  const calls = new Map();
  const staged = new Map();
  const streams = new Set();
  const of = (map, name) => map.get(name) ?? map.set(name, []).get(name);
  const answer = (name, how, text) => of(staged, name).push([how, text]);
  for (const a of JSON.parse(new URL(location.href).searchParams.get('js') || '[]')) answer(...a);
  // Wait up to 2 s: a module loads, and a stream starts, after the step that asked for it.
  const until = async (done) => {
    for (let waited = 0; !done() && waited < 2000; waited += 10) await new Promise((r) => later(r, 10));
  };
  const running = (name) => [...streams].filter((s) => s.name === name);
  window.testJs = {
    run(name, json, run) {
      return (input, fx) => {
        of(calls, name).push(json);
        const [how, text] = of(staged, name).shift() ?? [];
        const stream = typeof fx.emit === 'function';
        if (stream) {
          const s = { name, fx };
          streams.add(s);
          fx.signal.addEventListener('abort', () => streams.delete(s));
        }
        // A staged `ok` or `handle` starts a stream without its real JS: `emit-js` drives it.
        if (how === 'fail') throw fx.fail(JSON.parse(text));
        if (how === 'throw') throw new Error(text);
        if (how === 'hold') return new Promise((done) => fx.signal.addEventListener('abort', () => done()));
        if (how === 'ok') return stream ? undefined : JSON.parse(text);
        if (how === 'handle') return stream ? undefined : fx.own({});
        return run(input, fx);
      };
    },
    answer(name, how, text) {
      answer(name, how, text);
      return 'ok';
    },
    // The input of the k-th call of `name` (from 1) as 'ok JSON', or 'none N' for N calls.
    async call(name, k) {
      await until(() => of(calls, name).length >= k);
      const all = of(calls, name);
      return all.length >= k ? 'ok ' + all[k - 1] : 'none ' + all.length;
    },
    async listening(name, n) {
      await until(() => running(name).length === n);
      return String(running(name).length);
    },
    // Send an event to each running stream of `name`: '' or why not.
    async emit(name, how, text) {
      await until(() => running(name).length > 0);
      const all = running(name);
      if (!all.length) return 'no stream of ' + JSON.stringify(name) + ' runs';
      for (const { fx } of all) {
        if (how === 'value') fx.emit(JSON.parse(text));
        else if (how === 'end') fx.end();
        else fx.end(fx.fail(JSON.parse(text)));
      }
      return '';
    },
  };
})();
