//! The op buffer that www/runtime.js applies. Words are u32. A name is an sref
//! (hostlib/intern.zig). A value is inline: its length, then its bytes.
//!   TEMPLATE id, html ptr, html len, n refs, (path len, path...) for each ref
//!   CLONE tmpl, base handle, before handle (NONE: end of the root)
//!   TEXT h, value | ATTR h, name, value | PROP h, name, value | BOOL h, name, 0/1
//!   MEDIA h, name, value (a media hole: `bind:paused` and the other binds of `<audio>` and
//!   `<video>`; runtime.js gives it to media.js)
//!   ON h, event, block handle, handler word: the handler index, bit 30 `|prevent`, bit 31
//!      `|stop` (JF4), bits 29 to 26 the pointer flags (compile.zig `Handler.wire`)
//!   MOVE first, last, before | REMOVE first, last
//!   SUB block handle, sub index, kind, arg | UNSUB block handle, sub index
//!   INTRO first, last | LEAVE block handle, first, last (docs/ANIMATION_DESIGN.md 4.6:
//!   the block's intro, or its outro: JS calls `boink_left(handle)` when it ended)
//!   REVIVE first, last (4.4: a leaving block came back; JS reverses its outro)
//!   FLIP anchor (4.5: an each with `animate` is about to insert, remove or move items; JS
//!   records the places of the marked items before the anchor and plays the moves after the ops)
//!   LAZY n, then n words: block handle, slot, anchor, len, start, end, pin, shift, range sub,
//!   initial, overscan, stripe, then the first node of each kid (WN3: a lazy each refreshed; runtime.js sizes its spacers)
//! A block handle (engine `Handle`, u64) is two words: the low word (the block index), then the
//! high word (the generation, below 2^21). The exports that take a handle take the same two words.

const lib = @import("hostlib");
const mem = lib.mem;
const wordbuf = lib.wordbuf;

pub const TEMPLATE: u32 = 1;
pub const CLONE: u32 = 2;
pub const TEXT: u32 = 3;
pub const ATTR: u32 = 4;
pub const PROP: u32 = 5;
pub const BOOL: u32 = 6;
pub const ON: u32 = 7;
pub const MOVE: u32 = 8;
pub const REMOVE: u32 = 9;
pub const SUB: u32 = 10;
pub const UNSUB: u32 = 11;
pub const INTRO: u32 = 12;
pub const LEAVE: u32 = 13;
pub const REVIVE: u32 = 14;
pub const FLIP: u32 = 15;
pub const LAZY: u32 = 16;
pub const MEDIA: u32 = 17;

pub var CMDS = wordbuf.WordBuf{};
var COUNT: u32 = 0;

/// Counts the resets: an op list from before a reset was applied by JS (E8 frees
/// a switch branch's template, whose HTML a TEMPLATE op names, only then).
pub var GEN: u32 = 0;

pub fn reset() void {
    CMDS.len = 0;
    COUNT = 0;
    GEN +%= 1;
}

/// DOM ops since the last reset. TEMPLATE, SUB, UNSUB, INTRO, LEAVE, REVIVE, FLIP and LAZY are not DOM ops.
pub fn count() u32 {
    return COUNT;
}

pub inline fn push(word: u32) void {
    CMDS.push(wordbuf.CMDS_INITIAL, word);
}

pub fn op(code: u32) void {
    if (code != TEMPLATE and code < SUB) COUNT += 1;
    push(code);
}

/// A name from a template (attribute or event). Template strings live for the whole run.
pub fn pushName(s: anytype) void {
    const sp = mem.strAt(@intFromPtr(s));
    lib.intern.pushSref(&CMDS, wordbuf.CMDS_INITIAL, sp.p, sp.l);
}

/// A name from host memory that lives for the whole run.
pub fn pushNameBytes(v: []const u8) void {
    lib.intern.pushSref(&CMDS, wordbuf.CMDS_INITIAL, @intFromPtr(v.ptr), v.len);
}

pub fn pushInline(v: []const u8) void {
    CMDS.pushInline(wordbuf.CMDS_INITIAL, @intFromPtr(v.ptr), v.len);
}
