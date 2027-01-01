// The JS of Fx.roc (the cases js-* of tests/e2e/web_apis.mjs). What the test cannot see in the
// page goes to `globalThis.fx_log`.
const log = (line) => (globalThis.fx_log ??= []).push(line);

export const echo = (input) => input;

export function refuse(text, fx) {
  throw fx.fail({ Refused: text });
}

export function explode(text) {
  throw new Error(text);
}

export const wrong = () => ({ count: 'three' });

export function nothing() {}

let slowCalls = 0;

export function slow(ms, fx) {
  const n = ++slowCalls;
  return new Promise((done) => {
    const timer = setTimeout(() => done(`done ${n}`), ms);
    fx.signal.addEventListener('abort', () => {
      clearTimeout(timer);
      log(`aborted ${n} ${fx.signal.aborted}`);
    });
  });
}

export const counter = (start, fx) => fx.own({ count: start }, (c) => log(`freed ${c.count}`));

export const bump = ({ at }) => ++at.counter.count;

export function ticks({ count }, fx) {
  let n = 0;
  const timer = setInterval(() => {
    fx.emit(++n);
    if (n === count) fx.end();
  }, 20);
  return () => {
    clearInterval(timer);
    log(`stopped ${count}`);
  };
}

export function named({ name }, fx) {
  log(`started ${name}`);
  const timer = setInterval(() => fx.emit(name), 20);
  return () => {
    clearInterval(timer);
    log(`stopped ${name}`);
  };
}

export function broken(_args, fx) {
  setTimeout(() => {
    fx.emit(1);
    fx.end(fx.fail({ Refused: 'lost' }));
    fx.end(fx.fail({ Refused: 'again' }));
    fx.emit(2);
  }, 20);
}

export function stillborn() {
  throw new Error('no start');
}

export function handed(_args, fx) {
  fx.emit(counter(100, fx));
}

export async function size(id, fx) {
  const file = fx.file(id);
  if (!file) throw fx.fail('Missing');
  const head = new Uint8Array(await file.slice(0, 4).arrayBuffer());
  return { size: file.size, head: [...head].map((b) => b.toString(16).padStart(2, '0')).join('') };
}

export const make_file = (text, fx) => fx.add_file(new Blob([text], { type: 'text/plain' }), 'made.txt');
