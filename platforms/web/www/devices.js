// devices.js: core Facts, `Controls.labels!`, and the words of the input block that controls.js does
// not have (packages/core/Controls.roc has their table). `boink build` puts it in a site only for an
// app whose wasm holds "boink:core.Controls+devices" or "boink:core.Facts" (zig/boink/src/site.zig).
//
// `devices(files, prefix, root, module, signal, addon, streams)`, for runtime.js, gives the handler
// `(k, num, text, body, task, ac)` of kinds 157 (labels) and 158 (facts): [status, text] or a
// promise of it.
//
// `service(canvas, root)`, for game.js, makes the host service of port 0x80000002 when a frame loop
// starts: `{ post, fill }` ("Host services" in game.js). `canvas()` is the surface element or null.
// `post(bytes)` takes the rumble and focus records of `Controls.port`. `fill(fixed, vsync, canvas,
// width, height)` runs after controls.js filled words 14 to 36 of `fixed`. Its words are 37 to 182
// (word i of the input block is word 14 + i of `fixed`), and bit 1 and up of word 36.
// Where the browser lacks something:
// - Keyboard Map (none in Firefox and Safari; an empty one counts as none): the label of a letter
//   or writing key is learned from its `keydown`, so `labels!` has only the keys pressed so far.
//   The count in word 22 tells the app.
// - Rumble: `vibrationActuator`, else `hapticActuators` (one strength, the larger of the two), else
//   nothing. Pad 4 is `navigator.vibrate`. A refusal is ignored.
// - A gamepad whose `mapping` is not "standard": its buttons keep their raw order (22 at most).
//   Its family is Other, axes 0 to 3 are the sticks, and the trigger words are 0.
// - A gamepad `id` with no vendor number: family Other.
// - Wheel: browsers report no notches, so 100 px (3 lines, 1 page) are one notch, and the service
//   keeps the remainder. A trackpad pinch arrives as Control and the wheel. Its scale factor is
//   exp(-dy / 100).
// - Coalesced events: the service does not read them, because the last event has the place of a
//   finger.
// - The rotation words (38, 39) are 0.

// A copy of the key codes and of the text field test of controls.js: an add-on has no `import`,
// and controls.js has a size limit. device_web.mjs checks that both read the same keys.
const series = (prefix, first, count) => Array.from({ length: count }, (_, i) => prefix + (first + i));
const KEYS = [...[...'ABCDEFGHIJKLMNOPQRSTUVWXYZ'].map((c) => 'Key' + c), ...series('Digit', 0, 10), ...series('Numpad', 0, 10), ...series('F', 1, 12), ...'Space Enter Escape Tab Backspace ArrowUp ArrowDown ArrowLeft ArrowRight ShiftLeft ShiftRight ControlLeft ControlRight AltLeft AltRight MetaLeft MetaRight Minus Equal BracketLeft BracketRight Backslash Semicolon Quote Backquote Comma Period Slash CapsLock Insert Delete Home End PageUp PageDown NumpadAdd NumpadSubtract NumpadMultiply NumpadDivide NumpadDecimal NumpadEnter'.split(' '), ...series('F', 13, 12), ...'IntlBackslash IntlRo IntlYen ContextMenu NumLock'.split(' ')];
const typing = (t) => t.isContentEditable || /^(TEXTAREA|SELECT)$/.test(t.tagName) || (t.tagName === 'INPUT' && !/^(button|checkbox|radio|range|submit|reset|color|file|image)$/.test(t.type));

// Word indices in `fixed`, each 14 + the word of the input block.
const FLAGS = 36, KEYS_RELEASED = 37, BUTTONS_RELEASED = 41, WHEEL = 42, NOTCHES = 45, SURFACE = 46,
  VIRTUAL = 49, PADS = 54, TOUCHES = 86, CHANGES = 166;
const SLOTS = 4;
const TOUCH_SLOTS = 10;
const CHANGE_LIMIT = 16;
// Source codes of a change. The code of a key is its bit.
const MOUSE_CODE = 128, PAD_CODE = 160, VIRTUAL_CODE = 192;
// The buttons of a gamepad that have a change code.
const PAD_BUTTONS = 22;
const L2 = 6, R2 = 7;
// The directions of the sticks: bits 22 to 29 of a pad, up, down, left, right for each stick.
const STICK_BITS = 22;
// The press and release levels of an analog button.
const PRESS = 0.5, RELEASE = 0.4;
const WRITING_KEY = /^(Key|Digit|Minus|Equal|Bracket|Backslash|Semicolon|Quote|Backquote|Comma|Period|Slash|Intl)/;
const FAMILIES = { '045e': 0, '054c': 1, '057e': 2, '28de': 3 };
const OTHER_FAMILY = 4;
// The longest effect that Chromium plays.
const RUMBLE_MAX_MS = 5000;

// The labels learned from `keydown`, and the count of word 22.
const learned = new Map();
let labelCount = 0;
let layout = null;
// Keyboard Map gave no key: the labels are learned, as without it.
let emptyMap = false;

const media = (query) => globalThis.matchMedia?.(query).matches ?? false;

function facts() {
  const pad = globalThis.Gamepad?.prototype ?? {};
  const coarse = media('(pointer: coarse)');
  // A single web file (its wasm is in the page) has no URL for the files of audio.js.
  const single = !!document.getElementById('boink-wasm');
  const lines = {
    cores: navigator.hardwareConcurrency || 0,
    audio: !single && 'AudioWorkletNode' in globalThis,
    assets: true,
    'text-glyphs': true,
    'text-shaping': true,
    saves: 'indexedDB' in globalThis,
    pads: 'getGamepads' in navigator,
    rumble: 'vibrationActuator' in pad || 'hapticActuators' in pad || (coarse && 'vibrate' in navigator),
    'touch-first': coarse,
    'pointer-lock': media('(pointer: fine)') && 'requestPointerLock' in Element.prototype,
    'key-labels': !!navigator.keyboard?.getLayoutMap,
  };
  return Object.entries(lines).filter(([, v]) => +v).map(([name, v]) => `${name} ${+v}`).join('\n');
}

const lines = (map) => [...map].map(([code, label]) => `${code}\t${label}`).join('\n');
const layoutLines = () => navigator.keyboard.getLayoutMap().then(lines);

function labels() {
  if (!navigator.keyboard?.getLayoutMap) return [200, lines(learned)];
  const answer = (text) => {
    emptyMap = !text;
    return [200, emptyMap ? lines(learned) : (layout = text)];
  };
  // An iframe of another origin may not read the layout.
  return layoutLines().then(answer, () => answer(''));
}

export function devices() {
  return (k) => (k === 157 ? labels() : k === 158 ? [200, facts()] : [3, `devices: no kind ${100 + k}`]);
}

const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v || 0));
const i16 = (v) => Math.round(clamp(v, -1, 1) * 32767) & 0xffff;
const u16 = (v) => Math.round(clamp(v, 0, 1) * 65535);
const past = (v, was) => v >= (was ? RELEASE : PRESS);

// The buttons of gamepad `p` as bits, with `was` the bits of the last read.
function padBits(p, was) {
  const standard = p.mapping === 'standard';
  let bits = 0;
  p.buttons.slice(0, PAD_BUTTONS).forEach((b, i) => {
    const analog = standard && (i === L2 || i === R2);
    if (analog ? past(b.value, was & (1 << i)) : b.pressed) bits |= 1 << i;
  });
  if (!standard) return bits;
  for (const stick of [0, 1]) {
    const x = p.axes[2 * stick] || 0, y = p.axes[2 * stick + 1] || 0;
    [-y, y, -x, x].forEach((v, way) => {
      const bit = 1 << (STICK_BITS + 4 * stick + way);
      if (past(v, was & bit)) bits |= bit;
    });
  }
  return bits;
}

function family(p) {
  const vendor = /(?:vendor:\s*|^)([0-9a-f]{4})\b/i.exec(p.id)?.[1].toLowerCase();
  return p.mapping === 'standard' ? (FAMILIES[vendor] ?? OTHER_FAMILY) : OTHER_FAMILY;
}

const actuator = (p) => p.vibrationActuator ?? p.hapticActuators?.[0];

function rumblePad(p, low, high, ms) {
  const a = p && actuator(p);
  if (!a) return;
  const duration = Math.min(ms, RUMBLE_MAX_MS);
  let played;
  if (a.playEffect) played = duration ? a.playEffect('dual-rumble', { startDelay: 0, duration, strongMagnitude: low, weakMagnitude: high }) : a.reset();
  else played = a.pulse?.(duration ? Math.max(low, high) : 0, duration);
  played?.catch(() => {});
}

// The element with the focus, through shadow roots.
function focused() {
  let n = document.activeElement;
  while (n?.shadowRoot?.activeElement) n = n.shadowRoot.activeElement;
  return n === document.body ? null : n;
}

const FOCUSABLE = 'a[href],area[href],button,input,select,textarea,summary,iframe,[tabindex],[contenteditable]';

// The elements that the menu focus moves among, in the order of the document (a shadow tree at its
// host): those of an open modal dialog, else of the page. A text field is left out: no move leaves it.
// The canvas of the game is left out: it often has the focus when a menu opens, and is no button.
function focusables() {
  const found = [];
  const walk = (n) => {
    for (const e of n.children) {
      if (e.matches(FOCUSABLE) && e.tabIndex >= 0 && !typing(e) && !e.matches(':disabled,canvas[data-gpu]') && !e.closest('[inert]') && e.checkVisibility({ visibilityProperty: true, checkVisibilityCSS: true })) found.push(e);
      walk(e.shadowRoot ?? e);
    }
  };
  walk(document.querySelector('dialog:modal') ?? document.documentElement);
  return found;
}

// The nearest of `list` from `from` in direction `way` (2 up, 3 down, 4 left, 5 right): the gap
// along the direction plus twice the gap across it.
function nearest(list, from, way) {
  const axis = way < 4 ? { at: 'top', end: 'bottom', cross: 'left', crossEnd: 'right' } : { at: 'left', end: 'right', cross: 'top', crossEnd: 'bottom' };
  const sign = way === 2 || way === 4 ? -1 : 1;
  const a = from.getBoundingClientRect();
  const centre = (r, lo, hi) => (r[lo] + r[hi]) / 2;
  let best = null, score = Infinity;
  for (const e of list) {
    const b = e.getBoundingClientRect();
    if (e === from || sign * (centre(b, axis.at, axis.end) - centre(a, axis.at, axis.end)) <= 0) continue;
    const along = Math.max(0, sign > 0 ? b[axis.at] - a[axis.end] : a[axis.at] - b[axis.end]);
    const across = Math.max(0, b[axis.cross] - a[axis.crossEnd], a[axis.cross] - b[axis.crossEnd]);
    const off = Math.abs(centre(b, axis.cross, axis.crossEnd) - centre(a, axis.cross, axis.crossEnd));
    // `off` only breaks a tie between elements in line.
    const s = along + 2 * across + off / 1000;
    if (s < score) (best = e), (score = s);
  }
  return best;
}

// Focus actions: 0 next, 1 previous, 2 up, 3 down, 4 left, 5 right, 6 press. With the focus on
// none of the elements, a press gives it to the first one, which shows the player what a second
// press does.
const PRESS_ACTION = 6;
function focusAction(action) {
  const now = focused();
  if (now && typing(now)) return;
  const list = focusables();
  const at = list.indexOf(now);
  if (action === PRESS_ACTION && at >= 0) return void now.click();
  const forward = action === PRESS_ACTION || action === 0 || action === 3 || action === 5;
  let to;
  if (at < 0) to = list[forward ? 0 : list.length - 1];
  else if (action < 2) to = list[(at + (forward ? 1 : list.length - 1)) % list.length];
  else to = nearest(list, now, action);
  to?.focus({ focusVisible: true });
}

export function service(canvas, root) {
  // What is held. `down` has key bits, `mouse` button bits, `virtual` maps a pointer id to a
  // control number, and `touches` are the slots. `raw`: the buttons of the last mouse event.
  const down = new Set();
  let raw = 0, mouse = 0;
  const virtual = new Map();
  const touches = new Array(TOUCH_SLOTS).fill(null);
  // What happened since the last vsync turn.
  const released = new Uint32Array(4);
  let mouseReleased = 0, virtualPressed = 0, virtualReleased = 0;
  let wheelX = 0, wheelY = 0, zoom = 0;
  let notchX = 0, notchY = 0;
  // The remainder of the wheel motion, in notches.
  let restX = 0, restY = 0;
  let changes = [];
  // Gamepad slots, kept when the gamepad is gone: the same `id` gets its slot again.
  const pads = Array.from({ length: SLOTS }, () => ({ id: null, index: null, gen: 0, connected: false, info: 0, down: 0, pressed: 0, released: 0, left: 0, right: 0, triggers: 0, resync: false }));
  let hasFocus = document.hasFocus();

  const change = (code, isDown, time, pad = 0) => changes.push({ code, down: isDown, pad, time });
  const padChanges = (slot, bits, isDown, time) => {
    for (let i = 0; i < PAD_BUTTONS; i++) if (bits & (1 << i)) change(PAD_CODE + i, isDown, time, slot);
  };
  const virtualDown = () => [...virtual.values()].reduce((bits, n) => bits | (1 << n), 0);
  const releaseKey = (bit, time) => {
    if (!down.delete(bit)) return;
    released[bit >> 5] |= 1 << (bit & 31);
    change(bit, false, time);
  };
  const setMouse = (bits, time) => {
    for (let i = 0; i < 5; i++) if ((mouse ^ bits) & (1 << i)) change(MOUSE_CODE + i, !!(bits & (1 << i)), time);
    mouseReleased |= mouse & ~bits;
    mouse = bits;
  };
  const releaseVirtual = (pointer, time) => {
    const n = virtual.get(pointer);
    if (n === undefined) return;
    virtual.delete(pointer);
    if (virtualDown() & (1 << n)) return;
    virtualReleased |= 1 << n;
    change(VIRTUAL_CODE + n, false, time);
  };
  // A lost focus or a hidden page releases every source.
  const releaseAll = (time) => {
    for (const bit of [...down]) releaseKey(bit, time);
    setMouse((raw = 0), time);
    for (const pointer of [...virtual.keys()]) releaseVirtual(pointer, time);
    for (const t of touches) if (t && !t.ended) t.canceled = true;
    pads.forEach((pad, slot) => {
      padChanges(slot, pad.down, false, time);
      pad.released |= pad.down;
      pad.down = pad.left = pad.right = pad.triggers = 0;
      pad.resync = true;
    });
  };

  const on = (type, f, capture = true) => addEventListener(type, f, capture);
  on('blur', (e) => ((hasFocus = false), releaseAll(e.timeStamp)), false);
  on('focus', () => {
    hasFocus = true;
    // The layout can change while another window has the focus.
    if (layout !== null) layoutLines().then((text) => text !== layout && ((layout = text), labelCount++), () => {});
  }, false);
  document.addEventListener('visibilitychange', (e) => document.hidden && releaseAll(e.timeStamp));
  on('keydown', (e) => {
    const bit = KEYS.indexOf(e.code);
    if (bit < 0 || e.isComposing || e.keyCode === 229 || typing(e.composedPath()[0])) return;
    const label = e.key.toLowerCase();
    const plain = !(e.ctrlKey || e.altKey || e.metaKey);
    if ((emptyMap || !navigator.keyboard?.getLayoutMap) && plain && WRITING_KEY.test(e.code) && [...label].length === 1 && label !== ' ' && (/\p{L}/u.test(label) || !e.shiftKey) && learned.get(e.code) !== label) {
      learned.set(e.code, label);
      labelCount++;
    }
    if (e.repeat || down.has(bit)) return;
    down.add(bit);
    change(bit, true, e.timeStamp);
  });
  on('keyup', (e) => releaseKey(KEYS.indexOf(e.code), e.timeStamp));

  const controlOf = (e) => {
    const value = e.composedPath().find((n) => n.dataset?.control !== undefined)?.dataset.control;
    const n = /^\d+$/.test(value) ? Number(value) : -1;
    return n < 32 ? n : -1;
  };
  // The mouse buttons, by the rule of controls.js: a press counts on the surface or under the lock.
  const buttons = (e) => {
    if (!e.isPrimary) return;
    const fresh = e.buttons & ~raw & 31;
    raw = e.buttons;
    const counts = document.pointerLockElement || e.composedPath()[0] === canvas();
    setMouse((mouse | (counts ? fresh : 0)) & raw, e.timeStamp);
  };
  const touch = (e) => e.pointerType === 'touch' && touches.find((t) => t && !t.ended && !t.canceled && t.pointer === e.pointerId);
  on('pointerdown', (e) => {
    buttons(e);
    const n = controlOf(e);
    if (n >= 0) {
      if (!(virtualDown() & (1 << n))) {
        virtualPressed |= 1 << n;
        change(VIRTUAL_CODE + n, true, e.timeStamp);
      }
      virtual.set(e.pointerId, n);
    }
    if (e.pointerType !== 'touch' || e.composedPath()[0] !== canvas()) return;
    const free = touches.indexOf(null);
    if (free < 0) return;
    const x = e.clientX, y = e.clientY;
    touches[free] = { pointer: e.pointerId, x, y, lastX: x, lastY: y, startX: x, startY: y, time: e.timeStamp, began: true, ended: false, canceled: false };
  });
  const move = (e) => {
    const t = touch(e);
    if (t) (t.x = e.clientX), (t.y = e.clientY);
    return t;
  };
  on('pointermove', (e) => (buttons(e), move(e)));
  on('pointerup', (e) => {
    buttons(e);
    releaseVirtual(e.pointerId, e.timeStamp);
    const t = move(e);
    if (t) t.ended = true;
  });
  on('pointercancel', (e) => {
    if (e.isPrimary) setMouse((raw = 0), e.timeStamp);
    releaseVirtual(e.pointerId, e.timeStamp);
    const t = touch(e);
    if (t) t.canceled = true;
  });
  // A long press must not open a menu, which would cancel the pointer.
  on('contextmenu', (e) => (virtual.size || touches.some(Boolean)) && e.preventDefault());

  const wheel = (e) => {
    const el = e.currentTarget;
    const style = getComputedStyle(el);
    const line = parseFloat(style.lineHeight) || parseFloat(style.fontSize) * 1.2;
    const px = [1, line, document.scrollingElement.clientHeight][e.deltaMode];
    e.preventDefault();
    if (e.ctrlKey) return void (zoom -= (e.deltaY * px) / (100 * Math.LN2));
    wheelX += e.deltaX * px;
    wheelY += e.deltaY * px;
    const perNotch = [100, 3, 1][e.deltaMode];
    // A turn of the other way drops the part of a notch.
    const add = (rest, delta) => (rest * delta < 0 ? 0 : rest) + delta / perNotch;
    restX = add(restX, e.deltaX);
    restY = add(restY, e.deltaY);
    notchX += Math.trunc(restX);
    notchY += Math.trunc(restY);
    restX %= 1;
    restY %= 1;
  };
  // `surface` is the element that has the wheel listener. The CSS stops the browser from
  // scrolling or zooming under a finger on it or on a `data-control` element. `:where` lets any
  // rule of the page win.
  let surface = null;
  const style = document.createElement('style');
  const home = root?.getRootNode?.();
  (home instanceof ShadowRoot ? home : document.head).append(style);
  const attach = (c) => {
    surface?.removeEventListener('wheel', wheel);
    surface = c;
    surface?.addEventListener('wheel', wheel, { passive: false });
    const own = surface ? `,:where(canvas[data-gpu="${CSS.escape(surface.dataset.gpu)}"])` : '';
    style.textContent = `:where([data-control])${own}{touch-action:none;user-select:none;-webkit-user-select:none;-webkit-touch-callout:none}`;
  };
  attach(null);

  // Read the gamepads into the slots, at the start of a vsync turn.
  const poll = (now) => {
    let list = [];
    try {
      list = [...(navigator.getGamepads?.() ?? [])].filter((p) => p?.connected);
    } catch {
      // An iframe without the permission for gamepads.
    }
    const holds = (pad, p) => pad.connected && pad.index === p.index && pad.id === p.id;
    pads.forEach((pad, slot) => {
      if (!pad.connected || list.some((p) => holds(pad, p))) return;
      padChanges(slot, pad.down, false, now);
      pad.released |= pad.down;
      pad.connected = false;
      pad.info = pad.down = pad.left = pad.right = pad.triggers = 0;
    });
    for (const p of list) {
      let slot = pads.findIndex((pad) => holds(pad, p));
      if (slot < 0) {
        const free = (f) => pads.findIndex((pad) => !pad.connected && f(pad));
        slot = free((pad) => pad.id === p.id);
        if (slot < 0) slot = free((pad) => pad.id === null);
        if (slot < 0) slot = free(() => true);
        if (slot < 0) continue;
        const pad = pads[slot];
        if (pad.id !== p.id) pad.gen++;
        Object.assign(pad, { id: p.id, index: p.index, connected: true, down: 0, resync: false });
      }
      const pad = pads[slot];
      pad.info = (1 | (family(p) << 1) | (actuator(p) ? 16 : 0) | (pad.gen << 16)) >>> 0;
      if (!hasFocus) {
        pad.resync = true;
        continue;
      }
      const bits = padBits(p, pad.down);
      // A button that is held when the focus comes back is down, with no press edge.
      if (!pad.resync) {
        const time = p.timestamp > 0 ? Math.min(p.timestamp, now) : now;
        padChanges(slot, bits & ~pad.down, true, time);
        padChanges(slot, pad.down & ~bits, false, time);
        pad.pressed |= bits & ~pad.down;
        pad.released |= pad.down & ~bits;
      }
      pad.resync = false;
      pad.down = bits;
      pad.left = (i16(p.axes[0]) | (i16(p.axes[1]) << 16)) >>> 0;
      pad.right = (i16(p.axes[2]) | (i16(p.axes[3]) << 16)) >>> 0;
      pad.triggers = p.mapping === 'standard' ? (u16(p.buttons[L2]?.value) | (u16(p.buttons[R2]?.value) << 16)) >>> 0 : 0;
    }
  };

  const post = (bytes) => {
    const v = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const word = (i) => v.getUint32(4 * i, true);
    const words = v.byteLength >> 2;
    if (!words || word(0) !== 1) return;
    const moves = [];
    for (let at = 1; at < words; ) {
      const op = word(at) & 0xffff, len = word(at) >>> 16;
      if (!len || at + len > words) break;
      if (op === 1 && len === 5) {
        const pad = word(at + 1), ms = word(at + 4);
        const level = (i) => clamp(v.getFloat32(4 * (at + i), true), 0, 1);
        const low = level(2), high = level(3);
        if (pad === SLOTS) navigator.vibrate?.(low || high ? Math.min(ms, RUMBLE_MAX_MS) : 0);
        else if (pads[pad]?.connected) rumblePad(navigator.getGamepads()[pads[pad].index], low, high, ms);
      } else if (op === 2 && len === 2) moves.push(word(at + 1));
      at += len;
    }
    // A press acts on the focus of before any move of this post.
    for (const m of moves) if (m === PRESS_ACTION) focusAction(m);
    for (const m of moves) if (m < PRESS_ACTION) focusAction(m);
  };

  const fill = (f, vsync, c, width, height) => {
    if (c !== surface) attach(c);
    const now = (f[4] + f[5] * 2 ** 32) / 1e6;
    if (vsync) poll(now);
    const real = new Float32Array(f.buffer);
    f[FLAGS] |= (hasFocus ? 2 : 0) | ((labelCount & 255) << 8);
    f[SURFACE] = width;
    f[SURFACE + 1] = height;
    real[SURFACE + 2] = devicePixelRatio;
    f[VIRTUAL] = virtualDown();
    pads.forEach((pad, slot) => {
      const at = PADS + 8 * slot;
      f.set([pad.info, pad.down, vsync ? pad.pressed : 0, vsync ? pad.released : 0, pad.left, pad.right, pad.triggers], at);
    });
    // The same map from CSS pixels of the page to the surface as controls.js has.
    const r = c?.getBoundingClientRect();
    const [sx, sy, left, top] = r?.width && r.height ? [width / r.width, height / r.height, r.left, r.top] : [devicePixelRatio, devicePixelRatio, 0, 0];
    touches.forEach((t, slot) => {
      const over = t && (t.ended || t.canceled);
      // An arrival turn has the levels only.
      if (!t || (!vsync && over)) return;
      const at = TOUCHES + 8 * slot;
      const phase = vsync ? (t.began ? 2 : 0) | (t.ended ? 4 : 0) | (t.canceled ? 8 : 0) : 0;
      f[at] = (1 | phase | ((t.pointer & 0xffffff) << 8)) >>> 0;
      const delta = vsync ? [(t.x - t.lastX) * sx, (t.y - t.lastY) * sy] : [0, 0];
      real.set([(t.x - left) * sx, (t.y - top) * sy, ...delta, (t.startX - left) * sx, (t.startY - top) * sy], at + 1);
      f[at + 7] = Math.max(0, Math.round(now - t.time));
      if (!vsync) return;
      t.began = false;
      (t.lastX = t.x), (t.lastY = t.y);
      if (over) touches[slot] = null;
    });
    if (!vsync) return;
    f.set(released, KEYS_RELEASED);
    f[BUTTONS_RELEASED] = mouseReleased;
    real.set([wheelX, wheelY, zoom], WHEEL);
    f[NOTCHES] = ((clamp(notchX, -32768, 32767) & 0xffff) | ((clamp(notchY, -32768, 32767) & 0xffff) << 16)) >>> 0;
    f[VIRTUAL + 1] = virtualPressed;
    f[VIRTUAL + 2] = virtualReleased;
    // Oldest first. The oldest go when there are more than CHANGE_LIMIT.
    const last = changes.sort((a, b) => a.time - b.time).slice(-CHANGE_LIMIT);
    f[CHANGES] = last.length;
    last.forEach((ch, i) => {
      const age = clamp(Math.round((now - ch.time) * 10), 0, 0x7ffff);
      f[CHANGES + 1 + i] = (ch.code | (ch.down ? 1 << 10 : 0) | (ch.pad << 11) | (age << 13)) >>> 0;
    });
    released.fill(0);
    changes = [];
    mouseReleased = virtualPressed = virtualReleased = 0;
    wheelX = wheelY = zoom = notchX = notchY = 0;
    for (const pad of pads) pad.pressed = pad.released = 0;
  };

  return { post, fill };
}
