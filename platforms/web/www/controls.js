// controls.js: the facts of core Controls on the web, the keys and the pointer of a game. `boink
// build` puts it in a site only for an app that reads a fact: its wasm holds the text
// "boink:core.Controls" (zig/boink/src/site.zig `controls_mark`). game.js loads it (the page's
// add-on `controls`) before the first turn of the frame loop.

// The keys of core Controls in the order of its bits (the W3C `code` names).
const digits = (p) => [...'0123456789'].map((d) => p + d);
const KEYS = [...[...'ABCDEFGHIJKLMNOPQRSTUVWXYZ'].map((c) => 'Key' + c), ...digits('Digit'), ...digits('Numpad'), ...Array.from({ length: 12 }, (_, i) => 'F' + (i + 1)), ...'Space Enter Escape Tab Backspace ArrowUp ArrowDown ArrowLeft ArrowRight ShiftLeft ShiftRight ControlLeft ControlRight AltLeft AltRight MetaLeft MetaRight Minus Equal BracketLeft BracketRight Backslash Semicolon Quote Backquote Comma Period Slash CapsLock Insert Delete Home End PageUp PageDown NumpadAdd NumpadSubtract NumpadMultiply NumpadDivide NumpadDecimal NumpadEnter F13 F14 F15 F16 F17 F18 F19 F20 F21 F22 F23 F24 IntlBackslash IntlRo IntlYen ContextMenu NumLock'.split(' ')];
// A text field: its keys are typing, not the game's.
const typing = (t) => t.isContentEditable || /^(TEXTAREA|SELECT)$/.test(t.tagName) || (t.tagName === 'INPUT' && !/^(button|checkbox|radio|range|submit|reset|color|file|image)$/.test(t.type));
// devices.js reads these. A global, because an add-on has no `import`.
globalThis[Symbol.for('boink.keys')] = { KEYS, typing };

// The keys that scroll a page: the surface keeps them for the game while it has the focus or the
// pointer lock. A chord with Control, Alt or Meta stays the browser's.
const SCROLL = new Set(['Space', 'ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight', 'PageUp', 'PageDown', 'Home', 'End']);

// The facts of core Controls since the loop started: the keys of the page and the pointer, with
// `canvas()` the surface element. `put(f, vsync, c, width, height)` writes words 14 to 36 of
// `Frame.Raw.fixed`; the edges and the motion go to a vsync turn only.
export function controls(canvas) {
  const down = new Uint32Array(8);
  const pressed = new Uint32Array(8);
  // x, y: the last place in the page (null: none yet). raw: the buttons of the last event.
  // seen: x, y give the motion of the next move.
  let x = null, y = null, dx = 0, dy = 0, raw = 0, held = 0, clicked = 0, seen = false;
  const on = (type, f, capture = true) => addEventListener(type, f, capture);
  on('keydown', (e) => {
    const i = KEYS.indexOf(e.code);
    const t = e.composedPath()[0];
    if (i < 0 || e.isComposing || e.keyCode === 229 || typing(t)) return;
    const c = canvas();
    if (c && SCROLL.has(e.code) && !(e.ctrlKey || e.altKey || e.metaKey) && (t === c || document.pointerLockElement)) e.preventDefault();
    if (!e.repeat) pressed[i >> 5] |= 1 << (i & 31);
    down[i >> 5] |= 1 << (i & 31);
  });
  on('keyup', (e) => {
    const i = KEYS.indexOf(e.code);
    if (i >= 0) down[i >> 5] &= ~(1 << (i & 31));
  });
  const pointer = (e) => {
    if (!e.isPrimary) return;
    const locked = document.pointerLockElement;
    if (locked) (dx += e.movementX), (dy += e.movementY);
    else {
      if (seen) (dx += e.clientX - x), (dy += e.clientY - y);
      (x = e.clientX), (y = e.clientY), (seen = true);
    }
    // A button of a press on the surface (or under the lock) counts until its release.
    const fresh = e.buttons & ~raw & 31;
    raw = e.buttons;
    if (fresh && (locked || e.composedPath()[0] === canvas())) (held |= fresh), (clicked |= fresh);
    held &= raw;
    // A finger that left the screen has no place: the next one moves nothing.
    if (e.type === 'pointerup' && e.pointerType === 'touch') seen = false;
  };
  for (const type of ['pointerdown', 'pointermove', 'pointerup']) on(type, pointer);
  const release = () => ((held = 0), (raw = 0));
  on('pointercancel', (e) => e.isPrimary && (release(), (seen = false)));
  on('pointerout', (e) => e.relatedTarget || (seen = false));
  // No capture: the blur of the window, not that of an element.
  on('blur', () => (down.fill(0), release()), false);
  document.addEventListener('visibilitychange', () => document.hidden && (down.fill(0), release()));
  return (f, vsync, c, width, height) => {
    const r = c?.getBoundingClientRect();
    const [sx, sy, left, top] = r?.width && r.height ? [width / r.width, height / r.height, r.left, r.top] : [devicePixelRatio, devicePixelRatio, 0, 0];
    f.set(down, 14);
    const real = new Float32Array(f.buffer, 120, 4);
    if (x !== null) real.set([(x - left) * sx, (y - top) * sy]);
    f[34] = held;
    f[36] = document.pointerLockElement ? 1 : 0;
    if (!vsync) return;
    f.set(pressed, 22);
    real.set([dx, dy], 2);
    f[35] = clicked;
    pressed.fill(0);
    dx = dy = clicked = 0;
  };
}
