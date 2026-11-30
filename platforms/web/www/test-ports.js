// The port hooks of the web spec runner (docs/BOINK_SPECS.md 6.15, row SP5e). Test-only: no
// release page loads it. serve.mjs puts it in the page, before runtime.js, only when the page
// URL has `ports` (tests/spec/web.roc adds it for a spec with `emit-port`, `answer-port` or
// `expect-port-sent`). The steps read the same things as the native runner's
// (packages/spec/Native.roc): the sends of each port in order, the fires of a message, the
// answers of port calls by their place.
//
// Sends: runtime.js keeps the JS handlers of outgoing ports in a Map, where it sets its own
// port `boink.focus` first, at the mount, before the app's `init!` runs. The hook finds that
// Map by that set and records every send (`[name, value]`), `init!`'s too, before the page's
// handler (if any) gets it. `testPorts.sent(name, k)` is the k-th send on `name` (from 1),
// as `expect-port-sent`.
//
// Messages: `testPorts.emit(app, name, value)` is `app.sendPort(name, value)` and gives the
// number of subscriptions it fired (the wasm export `fire`, counted here), so `emit-port`
// fails as on native when nothing listens. (The `resub` hook also wraps the exports: the
// runner refuses a spec with both, `Step.port_refusal`.)
//
// Port calls (`Await.port_call!`): `testPorts.install(app)`, after the mount, takes the Map of
// `app.onPortCall` (found by a set) and answers each call by its place from 1, as
// `answer-port N`: `testPorts.answer(n, 'reply', json)` gives the JSON; `throw`, `too-large`,
// `timeout` and no answer fail the call (`NoReply`, as on native). A call before the mount
// ended is not counted.
//
// `install` gives 'ok', or why a hook found nothing to hook (runtime.js changed): no Map set
// `boink.focus` first ("the port hooks found no port map"), the wasm had no export `fire`
// ("... no fire export"), or `onPortCall` set no Map ("... no port-call map"). The runner
// gives that as the spec's error line, so a hook that misses fails the spec, not one step.
(() => {
  const sent = [];
  const answers = new Map();
  let fires = 0;
  let calls = 0;
  let outMap = false;
  let fireExport = false;
  const set = Map.prototype.set;
  const get = Map.prototype.get;
  Map.prototype.set = function (k, v) {
    if (k === 'boink.focus') {
      Map.prototype.set = set;
      outMap = true;
      this.get = (name) => {
        const f = get.call(this, name);
        return (value) => {
          sent.push([name, String(value)]);
          return f?.(value);
        };
      };
    }
    return set.call(this, k, v);
  };
  const inst = WebAssembly.instantiate;
  WebAssembly.instantiate = async (...a) => {
    const r = await inst.apply(WebAssembly, a);
    if (!(r instanceof WebAssembly.Instance)) return r;
    const real = r.exports;
    if (typeof real.fire !== 'function') return r;
    fireExport = true;
    const x = { ...real };
    x.fire = (...args) => {
      fires++;
      return real.fire(...args);
    };
    return { exports: x };
  };
  window.testPorts = {
    sent(name, k) {
      const of = sent.filter(([n]) => n === name);
      return k >= 1 && k <= of.length ? 'ok ' + of[k - 1][1] : 'none ' + of.length;
    },
    emit(app, name, value) {
      const before = fires;
      app.sendPort(name, value);
      return fires - before;
    },
    install(app) {
      if (!outMap) return 'the port hooks found no port map (runtime.js set no Map of outgoing ports with boink.focus first)';
      if (!fireExport) return 'the port hooks found no fire export (WebAssembly.instantiate gave no instance with fire)';
      let m = null;
      Map.prototype.set = function (k, v) {
        m = this;
        return set.call(this, k, v);
      };
      try {
        app.onPortCall('', () => '');
      } finally {
        Map.prototype.set = set;
      }
      if (!m) return 'the port hooks found no port-call map (app.onPortCall set no Map)';
      m.delete('');
      m.get = () => (value) => {
        const a = answers.get(++calls);
        if (a && a[0] === 'reply') return a[1];
        throw new Error(a ? a[0] : 'no answer-port for port call ' + calls);
      };
      return 'ok';
    },
    answer(n, how, text) {
      answers.set(n, [how, text]);
      return 'ok';
    },
  };
})();
