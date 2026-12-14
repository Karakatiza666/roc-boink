// pointer.js: the web host's pointer capture, pointer lock, long press, the moves of a finger and
// the samples of a move (EV2, ev-events.md 4.4, 5 G7, 6.2). An add-on: runtime.js calls the
// page's importer, `await options.addons.pointer()`, at the first ON op of a pointer event, a
// context menu or a pointer flag, then `pointer(api)` with the root, its listeners' signal and
// the runtime's `scan` (the handlers of a type on a path, with their flags: 1 `|lock`, 2 a
// samples reader, 4 `|capture`, 8 `|prevent`, 16 `|stop`), `handle` (runs them), `c` (hundredths
// of a CSS px) and `rectOf`. It gives the hooks `mark`, `samples` and `say`.
//
// - `|capture`: the nearest `onpointerdown|capture` handler on the path of a press takes the
//   pointer (`setPointerCapture`). A capture lost before its `pointerup` or `pointercancel` (the
//   browser's or other code's release) gives the element a `pointercancel` (G7). The element is
//   marked so that a page's CSS without `touch-action` lets no captured drag pan (`:where`: any
//   rule of the page wins).
// - A finger's moves go to the element under it, as a mouse's: without a `|capture` handler on
//   the path, a press of a finger releases the browser's implicit capture.
// - `|lock`: the press asks for the pointer lock for its element; its `onlock` gets true, and
//   false when the lock ends (Escape, `ctx.unlock_pointer!()`).
// - A finger held 500 ms within 10 px, with a `contextmenu` handler on its path, gives a
//   `contextmenu` (kind Touch, no button) where the browser sends none (iOS); `oncontextmenu|prevent`
//   marks the element so that the long press shows no callout and selects no text.
// - A samples reader of `pointermove` gets `;` and a group `X Y LX LY P T` for each coalesced
//   sample (`getCoalescedEvents`), then `|` and the predicted ones.
export function pointer({ root, signal, scan, handle, c, rectOf }) {
  const captured = new Map();
  let locked = null;
  let press = null;
  const on = (t, f, at = root) => at.addEventListener(t, f, { capture: true, signal });
  // A press is taken (`|capture`, `|lock`) at the window, before the handlers run: an effect of
  // a handler (`release_pointer!`) acts on the capture.
  const pathOf = (e) => {
    const p = e.composedPath();
    return p.slice(p.indexOf(e.target));
  };
  const up = (n) => {
    const p = [];
    for (; n; n = n === root ? null : n.parentNode) p.push(n);
    return p;
  };
  const first = (found, flag) => found?.find((h) => h[2] & flag)?.[3];
  const style = document.createElement('style');
  style.textContent = ':where([data-boink-pointer~=capture]){touch-action:none}:where([data-boink-pointer~=menu]){-webkit-touch-callout:none;user-select:none}';
  document.head.append(style);
  const stop = () => {
    clearTimeout(press?.timer);
    press = null;
  };
  on('pointerdown', (e) => {
    const path = pathOf(e);
    const found = scan(path, 'pointerdown', true);
    const cap = first(found, 4);
    if (cap) {
      try {
        cap.setPointerCapture(e.pointerId);
      } catch {}
      captured.set(e.pointerId, cap);
    } else if (e.pointerType === 'touch' && e.target.hasPointerCapture?.(e.pointerId)) e.target.releasePointerCapture(e.pointerId);
    const lock = first(found, 1);
    if (lock) (locked = lock).requestPointerLock()?.catch?.(() => {});
    stop();
    if (e.pointerType === 'touch' && scan(path, 'contextmenu', true)?.length) {
      const d = { clientX: e.clientX, clientY: e.clientY, pointerId: e.pointerId, pointerType: 'touch', isPrimary: e.isPrimary, width: e.width, height: e.height, button: -1, preventDefault() {} };
      press = { e, timer: setTimeout(() => (stop(), handle({ ...d, timeStamp: performance.now() }, 'contextmenu', e.target, path, true)), 500) };
    }
  }, window);
  on('pointermove', (e) => press && press.e.pointerId === e.pointerId && Math.hypot(e.clientX - press.e.clientX, e.clientY - press.e.clientY) > 10 && stop());
  for (const t of ['pointerup', 'pointercancel']) on(t, (e) => (captured.delete(e.pointerId), press?.e.pointerId === e.pointerId && stop()));
  on('contextmenu', stop);
  on('lostpointercapture', (e) => {
    const n = captured.get(e.pointerId);
    if (n !== e.target) return;
    captured.delete(e.pointerId);
    handle(e, 'pointercancel', n, up(n), true);
  });
  on(
    'pointerlockchange',
    () => {
      const n = document.pointerLockElement;
      if (n && n === locked) handle(null, 'lock', n, [n], false, 'true');
      else if (locked && !n) handle(null, 'lock', locked, [locked], false, 'false'), (locked = null);
    },
    document,
  );
  return {
    mark(n, ev, flags) {
      const m = (flags & 4 ? ' capture' : '') + (ev === 'contextmenu' && flags & 8 ? ' menu' : '');
      if (m) Element.prototype.setAttribute.call(n, 'data-boink-pointer', ((Element.prototype.getAttribute.call(n, 'data-boink-pointer') ?? '') + m).trim());
    },
    samples(e, n) {
      const r = rectOf(n);
      const g = (l) => (l ?? []).map((s) => [s.clientX, s.clientY, s.clientX - r.left, s.clientY - r.top].map(c).concat(Math.round(s.pressure * 1000), Math.round(s.timeStamp * 1000)).join(' ')).join(' ');
      return `;${g(e.getCoalescedEvents?.())}|${g(e.getPredictedEvents?.())}`;
    },
    // `release_pointer!` (the pointer id) or `unlock_pointer!` (""): after the update.
    say(v) {
      if (v === '') return document.exitPointerLock();
      const n = captured.get(+v);
      captured.delete(+v);
      n?.releasePointerCapture(+v);
    },
  };
}
