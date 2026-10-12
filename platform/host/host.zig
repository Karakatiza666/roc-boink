//! Joy's wasm host in Zig, ported from `rust-reference/host.rs`.
//! Built as one relocatable wasm object that `roc build --target=wasm32` links
//! with the app. The linked module is import-free: JS drives it through
//! exports and linear memory only. Section order and names follow the Rust
//! host, so upstream changes can be ported side by side.

const std = @import("std");
const abi = @import("roc_platform_abi.zig");
const options = @import("build_options");

pub const panic = std.debug.no_panic;

// ---------------------------------------------------------------------------
// Raw memory access. The walkers read host-owned Roc trees by offset.
// ---------------------------------------------------------------------------

inline fn rd8(a: usize) u8 {
    return @as(*const u8, @ptrFromInt(a)).*;
}
inline fn wr8(a: usize, v: u8) void {
    @as(*u8, @ptrFromInt(a)).* = v;
}
inline fn rd32(a: usize) u32 {
    return @as(*align(1) const u32, @ptrFromInt(a)).*;
}
inline fn wr32(a: usize, v: u32) void {
    @as(*align(1) u32, @ptrFromInt(a)).* = v;
}
inline fn rdUsize(a: usize) usize {
    return @as(*align(1) const usize, @ptrFromInt(a)).*;
}
inline fn wrUsize(a: usize, v: usize) void {
    @as(*align(1) usize, @ptrFromInt(a)).* = v;
}
inline fn copyBytes(dst: usize, src: usize, len: usize) void {
    if (len == 0) return;
    const d: [*]u8 = @ptrFromInt(dst);
    const s: [*]const u8 = @ptrFromInt(src);
    @memcpy(d[0..len], s[0..len]);
}
inline fn trap() noreturn {
    @trap();
}

/// Offset of `field` in `T`, with a compile-time check of the field type.
fn fieldOff(comptime T: type, comptime field: []const u8, comptime Want: type) usize {
    if (@FieldType(T, field) != Want)
        @compileError(@typeName(T) ++ "." ++ field ++ " is not " ++ @typeName(Want));
    return @offsetOf(T, field);
}

// ---------------------------------------------------------------------------
// Allocator: size-class free lists over bump-grown linear memory.
// Span header: [capacity @0][free-list next @4][capacity ^ magic @8][requested end @12].
// ---------------------------------------------------------------------------

const PAGE: usize = 64 * 1024;
var NEXT: usize = 0;
var END: usize = 0;

const CLASSES = [16]usize{ 16, 32, 48, 64, 96, 128, 192, 256, 384, 512, 768, 1024, 1536, 2048, 3072, 4096 };
var FREE_HEADS: [16]usize = @splat(0);
var LARGE_HEAD: usize = 0;

inline fn alignUp(n: usize, a0: usize) usize {
    const a = if (a0 == 0) 1 else a0;
    return (n + a - 1) & ~(a - 1);
}

/// Fixed 16-byte header on 16-aligned spans. A known compiler bug passes
/// `roc_dealloc` a pointer up to 12 bytes too high, and a fixed header still
/// recovers the span from it (see `spanOf`).
const HEADER_SIZE: usize = 16;
const SPAN_MAGIC: usize = 0xC0DE_5AFE;

inline fn sealSpan(span: usize) void {
    wrUsize(span + 8, rdUsize(span) ^ SPAN_MAGIC);
}

inline fn spanIsSealed(span: usize) bool {
    const capacity = rdUsize(span);
    return capacity != 0 and capacity % 16 == 0 and rdUsize(span + 8) == capacity ^ SPAN_MAGIC;
}

/// The span for any pointer `roc_dealloc` receives, or 0 when none is sealed.
inline fn spanOf(ptr: usize) usize {
    if (ptr < 32) return 0;
    const candidate = (ptr - 16) & ~@as(usize, 15);
    return if (spanIsSealed(candidate)) candidate else 0;
}

const CLASS_SLOTS: usize = 4096 / 16;
/// CLASS_UP[t/16 - 1]: smallest class whose spans hold `t` bytes.
const CLASS_UP: [CLASS_SLOTS]u8 = blk: {
    @setEvalBranchQuota(100_000);
    var t: [CLASS_SLOTS]u8 = undefined;
    for (0..CLASS_SLOTS) |s| {
        const total = (s + 1) * 16;
        var i: usize = 0;
        while (CLASSES[i] < total) i += 1;
        t[s] = i;
    }
    break :blk t;
};
/// CLASS_DOWN[t/16 - 1]: largest class whose spans fit within `t` bytes.
const CLASS_DOWN: [CLASS_SLOTS]u8 = blk: {
    @setEvalBranchQuota(100_000);
    var t: [CLASS_SLOTS]u8 = undefined;
    for (0..CLASS_SLOTS) |s| {
        const total = (s + 1) * 16;
        var c: usize = 0;
        for (CLASSES, 0..) |cls, i| {
            if (cls <= total) c = i;
        }
        t[s] = c;
    }
    break :blk t;
};

inline fn classOf(total: usize) ?usize {
    if (total == 0 or total > 4096) return null;
    return CLASS_UP[(total + 15) / 16 - 1];
}

/// Bump a fresh 16-aligned span off the top of the heap. 0 on out-of-memory.
fn bumpSpan(total: usize) usize {
    // Roc's boxy runtime also grows memory. When the top of memory is no
    // longer END, restart the bump region above those pages.
    const cur = @wasmMemorySize(0) * PAGE;
    if (cur != END) {
        NEXT = alignUp(cur, 16);
        END = cur;
    }
    const start_ = NEXT;
    const end_ = start_ + total;
    if (end_ > END) {
        const pages = (end_ - END + PAGE - 1) / PAGE;
        if (@wasmMemoryGrow(0, pages) < 0) return 0;
        END += pages * PAGE;
    }
    NEXT = end_;
    return start_;
}

fn takeSpan(total: usize) usize {
    var span: usize = 0;
    if (classOf(total)) |class| {
        const head = FREE_HEADS[class];
        if (head != 0) {
            FREE_HEADS[class] = rdUsize(head + 4);
            span = head;
        } else {
            const sized = CLASSES[class];
            const s = bumpSpan(sized);
            if (s == 0) return 0;
            wrUsize(s, sized);
            span = s;
        }
    } else {
        // Large: first fit over the large list.
        var prev: usize = 0;
        var cur = LARGE_HEAD;
        while (true) {
            if (cur == 0) {
                const sized = alignUp(total, 16);
                const s = bumpSpan(sized);
                if (s == 0) return 0;
                wrUsize(s, sized);
                span = s;
                break;
            }
            if (rdUsize(cur) >= total) {
                const next = rdUsize(cur + 4);
                if (prev == 0) LARGE_HEAD = next else wrUsize(prev + 4, next);
                span = cur;
                break;
            }
            prev = cur;
            cur = rdUsize(cur + 4);
        }
    }
    sealSpan(span);
    return span;
}

fn releaseSpan(span: usize) void {
    const total = rdUsize(span);
    if (classOf(total) != null) {
        const class = CLASS_DOWN[total / 16 - 1];
        wrUsize(span + 4, FREE_HEADS[class]);
        FREE_HEADS[class] = span;
    } else {
        wrUsize(span + 4, LARGE_HEAD);
        LARGE_HEAD = span;
    }
}

fn hostAlloc(length: usize, alignment: usize) usize {
    _ = alignment;
    // Stack overflow check at allocation time (see the canary section).
    var probe: u32 = 0;
    std.mem.doNotOptimizeAway(&probe);
    if (@intFromPtr(&probe) < STACK_LIMIT) {
        @as(*volatile u32, @ptrFromInt(CANARY_BASE)).* = 0;
        trap();
    }
    const total = alignUp(HEADER_SIZE + length, 16);
    const span = takeSpan(total);
    if (span == 0) return 0;
    // Requested end, read by `lazySame` to compare thunk captures.
    wrUsize(span + 12, HEADER_SIZE + length);
    return span + HEADER_SIZE;
}

fn hostDealloc(ptr: usize) void {
    if (ptr == 0) return;
    const span = spanOf(ptr);
    if (span != 0) releaseSpan(span) else DEALLOC_MISS += 1;
}

fn hostRealloc(ptr: usize, new_length: usize, alignment: usize) usize {
    if (ptr == 0) return hostAlloc(new_length, alignment);
    const span = spanOf(ptr);
    if (span == 0) trap();
    const capacity = rdUsize(span);
    const usable = span + capacity - ptr;
    if (new_length <= usable) return ptr;
    const new_ptr = hostAlloc(new_length, alignment);
    if (new_ptr == 0) return 0;
    copyBytes(new_ptr, ptr, usable);
    releaseSpan(span);
    return new_ptr;
}

/// Allocate or trap. Host-internal buffers never continue on out-of-memory.
inline fn allocOrTrap(length: usize, alignment: usize) usize {
    const p = hostAlloc(length, alignment);
    if (p == 0) trap();
    return p;
}
inline fn reallocOrTrap(ptr: usize, new_length: usize, alignment: usize) usize {
    const p = hostRealloc(ptr, new_length, alignment);
    if (p == 0) trap();
    return p;
}

export fn roc_alloc(length: usize, alignment: usize) callconv(.c) ?*anyopaque {
    return @ptrFromInt(hostAlloc(length, alignment));
}
export fn roc_dealloc(ptr: ?*anyopaque, alignment: usize) callconv(.c) void {
    _ = alignment;
    hostDealloc(@intFromPtr(ptr));
}
export fn roc_realloc(ptr: ?*anyopaque, new_length: usize, alignment: usize) callconv(.c) ?*anyopaque {
    return @ptrFromInt(hostRealloc(@intFromPtr(ptr), new_length, alignment));
}

var DEALLOC_MISS: u32 = 0;
export fn dealloc_miss() u32 {
    return DEALLOC_MISS;
}
export fn heap_used() usize {
    return NEXT;
}

// ---------------------------------------------------------------------------
// Stack overflow canary. Keep STACK_SIZE equal to `--wasm-stack-size` in the build.
// ---------------------------------------------------------------------------

const STACK_SIZE: usize = 1024 * 1024;
const CANARY_MARGIN: usize = 8 * 1024;
const CANARY_BYTES: usize = 4 * 1024;
const CANARY_WORD: u32 = 0x4A6F_79C5;
var CANARY_BASE: usize = 0;
var STACK_LIMIT: usize = 0;

fn writeStackCanary() void {
    var probe: u32 = 0;
    std.mem.doNotOptimizeAway(&probe);
    const top = @intFromPtr(&probe);
    // Data first: the stack ends STACK_SIZE below the top. Stack first: it ends at 0.
    const floor = if (top > STACK_SIZE) top - STACK_SIZE else 0;
    const base = alignUp(floor + CANARY_MARGIN, 16);
    CANARY_BASE = base;
    STACK_LIMIT = base + CANARY_BYTES;
    var p = base;
    while (p < base + CANARY_BYTES) : (p += 4) wr32(p, CANARY_WORD);
}

export fn stack_floor() usize {
    return CANARY_BASE;
}

export fn stack_canary_ok() u32 {
    if (CANARY_BASE == 0) return 1;
    var p = CANARY_BASE;
    while (p < CANARY_BASE + CANARY_BYTES) : (p += 4) {
        if (rd32(p) != CANARY_WORD) return 0;
    }
    return 1;
}

/// Increment the refcount word before `data_ptr`. 0 marks static data.
inline fn incref(data_ptr: usize) void {
    if (data_ptr == 0) return;
    const rc: *isize = @ptrFromInt(data_ptr - 4);
    if (rc.* != 0) rc.* += 1;
}

export fn roc_dbg(bytes: [*]const u8, len: usize) callconv(.c) void {
    logPushCopy(@intFromPtr(bytes), len, LOG_LEVEL_DBG);
}
export fn roc_expect_failed(bytes: [*]const u8, len: usize) callconv(.c) void {
    _ = .{ bytes, len };
}
export fn roc_crashed(bytes: [*]const u8, len: usize) callconv(.c) void {
    _ = .{ bytes, len };
    trap();
}

// Host context for erased-callable calls. Compiled Roc code ignores it.
fn ctxAlloc(_: *abi.RocHost, len: usize, a: usize) callconv(.c) *anyopaque {
    return @ptrFromInt(allocOrTrap(len, a));
}
fn ctxDealloc(_: *abi.RocHost, p: *anyopaque, _: usize) callconv(.c) void {
    hostDealloc(@intFromPtr(p));
}
fn ctxRealloc(_: *abi.RocHost, p: *anyopaque, len: usize, a: usize) callconv(.c) *anyopaque {
    return @ptrFromInt(reallocOrTrap(@intFromPtr(p), len, a));
}
fn ctxDbg(_: *abi.RocHost, b: [*]const u8, l: usize) callconv(.c) void {
    roc_dbg(b, l);
}
fn ctxExpect(_: *abi.RocHost, _: [*]const u8, _: usize) callconv(.c) void {}
fn ctxCrashed(_: *abi.RocHost, _: [*]const u8, _: usize) callconv(.c) void {
    trap();
}
var CTX_ENV: u8 = 0;
var ROC_HOST = abi.RocHost{
    .env = @ptrCast(&CTX_ENV),
    .roc_alloc = &ctxAlloc,
    .roc_dealloc = &ctxDealloc,
    .roc_realloc = &ctxRealloc,
    .roc_dbg = &ctxDbg,
    .roc_expect_failed = &ctxExpect,
    .roc_crashed = &ctxCrashed,
};

// ---------------------------------------------------------------------------
// Boundary layouts, all derived from the generated ABI.
// ---------------------------------------------------------------------------

const Html = abi.Html;
const Attr = abi.Attribute;
const Effect = abi.Effect;
const Sub = abi.Sub;
const RocStr = abi.RocStr;
const Callable = abi.RocErasedCallable;

fn ListElem(comptime L: type) type {
    return @typeInfo(@typeInfo(@FieldType(L, "elements_ptr")).optional.child).pointer.child;
}

const SubEvery = @FieldType(abi.SubPayload, "every");
const SubKeyboard = @FieldType(abi.SubPayload, "keyboard");
const SubPortListen = @FieldType(abi.SubPayload, "port_listen");
const SubUrlChanged = @FieldType(abi.SubPayload, "url_changed");
const HeaderPair = ListElem(@FieldType(abi.EffectHttpSendPayload, "_2"));
const BytesList = abi.RocListWith(u8, false);

// Callback argument records. The glue names them by content hash, so a
// change to a record fails the field checks below at compile time.
const HttpArgs = abi.__AnonStruct_a14cd3b7d5755441;
const KeyArgs = abi.__AnonStruct_a13647bb22b2a636;
const PointerArgs = abi.__AnonStruct_87eba01523bf51a7;
const FileArgs = abi.__AnonStruct_67720a8f543a5c5a;
comptime {
    _ = fieldOff(HttpArgs, "status", u16);
    _ = fieldOff(HttpArgs, "body", BytesList);
    _ = fieldOff(KeyArgs, "is_composing", bool);
    _ = fieldOff(PointerArgs, "buttons", u8);
    _ = fieldOff(FileArgs, "mime", RocStr);
}

const NODE_STRIDE: usize = @sizeOf(Html);
const DISC_OFFSET: usize = @offsetOf(Html, "tag");
const HP: usize = @offsetOf(Html, "payload");
const TAG_ELEMENT: u8 = @intFromEnum(abi.HtmlTag.Element);
const TAG_KEYED: u8 = @intFromEnum(abi.HtmlTag.Keyed);
const TAG_LAZY: u8 = @intFromEnum(abi.HtmlTag.Lazy);
const TAG_TEXT: u8 = @intFromEnum(abi.HtmlTag.Text);
const LAZY_CB_OFFSET: usize = HP;
const KEYED_KEY_OFFSET: usize = HP + fieldOff(abi.HtmlKeyedPayload, "_0", RocStr);
const KEYED_CHILD_OFFSET: usize = HP + fieldOff(abi.HtmlKeyedPayload, "_1", *Html);
const ATTRS_OFFSET: usize = HP + fieldOff(abi.HtmlElementPayload, "_1", abi.RocList(Attr));
const CHILDREN_OFFSET: usize = HP + fieldOff(abi.HtmlElementPayload, "_2", abi.RocList(Html));
const LIST_PTR_OFFSET: usize = @offsetOf(abi.RocList(u8), "elements_ptr");
const LIST_LEN_OFFSET: usize = @offsetOf(abi.RocList(u8), "length");
const STR_SIZE: usize = @sizeOf(RocStr);

inline fn listPtr(at: usize) usize {
    return rdUsize(at + LIST_PTR_OFFSET);
}
inline fn listLen(at: usize) usize {
    return rdUsize(at + LIST_LEN_OFFSET);
}

inline fn disc(off: usize) u8 {
    return rd8(off + DISC_OFFSET);
}

inline fn unwrapKeyed(off0: usize) usize {
    var off = off0;
    while (disc(off) == TAG_KEYED) off = rdUsize(off + KEYED_CHILD_OFFSET);
    return off;
}

// Attribute(msg). Field 0 is always the name Str.
const ATTR_STRIDE: usize = @sizeOf(Attr);
const ATTR_DISC_OFFSET: usize = @offsetOf(Attr, "tag");
const AP: usize = @offsetOf(Attr, "payload");
const ATTR_BOOLEAN: u8 = @intFromEnum(abi.AttributeTag.Boolean);
const ATTR_FILE_HANDLER: u8 = @intFromEnum(abi.AttributeTag.FileHandler);
const ATTR_KEY_HANDLER: u8 = @intFromEnum(abi.AttributeTag.KeyHandler);
const ATTR_MSG_HANDLER: u8 = @intFromEnum(abi.AttributeTag.MsgHandler);
const ATTR_POINTER_HANDLER: u8 = @intFromEnum(abi.AttributeTag.PointerHandler);
const ATTR_PROPERTY_HANDLER: u8 = @intFromEnum(abi.AttributeTag.PropertyHandler);
const ATTR_STRING: u8 = @intFromEnum(abi.AttributeTag.String);
const ATTR_VISIBILITY_HANDLER: u8 = @intFromEnum(abi.AttributeTag.VisibilityHandler);
const ATTR_NAME: usize = AP;
const ATTR_BOOL_VAL: usize = AP + fieldOff(abi.AttributeBooleanPayload, "_1", bool);
const ATTR_STR_VAL: usize = AP + fieldOff(abi.AttributeStringPayload, "_1", RocStr);
// MsgHandler(Str, Bool pd, Bool sp, Box msg)
const ATTR_MSG_PD: usize = AP + fieldOff(abi.AttributeMsgHandlerPayload, "_1", bool);
const ATTR_MSG_SP: usize = AP + fieldOff(abi.AttributeMsgHandlerPayload, "_2", bool);
const ATTR_MSG_BOX: usize = AP + fieldOff(abi.AttributeMsgHandlerPayload, "_3", abi.RocBox);
// PropertyHandler(Str, Str prop, Bool pd, Bool sp, Box cb)
const ATTR_PROPERTY_PROP: usize = AP + fieldOff(abi.AttributePropertyHandlerPayload, "_1", RocStr);
const ATTR_PROPERTY_PD: usize = AP + fieldOff(abi.AttributePropertyHandlerPayload, "_2", bool);
const ATTR_PROPERTY_SP: usize = AP + fieldOff(abi.AttributePropertyHandlerPayload, "_3", bool);
const ATTR_PROPERTY_CB: usize = AP + fieldOff(abi.AttributePropertyHandlerPayload, "_4", Callable);
// KeyHandler(Str, List(Str) keys, Bool pd, Bool sp, Box cb)
const ATTR_KEY_HANDLER_KEYS: usize = AP + fieldOff(abi.AttributeKeyHandlerPayload, "_1", abi.RocList(RocStr));
const ATTR_KEY_HANDLER_PD: usize = AP + fieldOff(abi.AttributeKeyHandlerPayload, "_2", bool);
const ATTR_KEY_HANDLER_SP: usize = AP + fieldOff(abi.AttributeKeyHandlerPayload, "_3", bool);
const ATTR_KEY_HANDLER_CB: usize = AP + fieldOff(abi.AttributeKeyHandlerPayload, "_4", Callable);
// PointerHandler(Str, Bool pd, Bool sp, Box cb)
const ATTR_POINTER_PD: usize = AP + fieldOff(abi.AttributePointerHandlerPayload, "_1", bool);
const ATTR_POINTER_SP: usize = AP + fieldOff(abi.AttributePointerHandlerPayload, "_2", bool);
const ATTR_POINTER_CB: usize = AP + fieldOff(abi.AttributePointerHandlerPayload, "_3", Callable);
// FileHandler(Box cb): the callable is the whole payload.
const ATTR_FILE_CB: usize = AP;
// VisibilityHandler(Str margin, Str key, Box msg)
const ATTR_VIS_KEY: usize = AP + fieldOff(abi.AttributeVisibilityHandlerPayload, "_1", RocStr);
const ATTR_VIS_MSG: usize = AP + fieldOff(abi.AttributeVisibilityHandlerPayload, "_2", abi.RocBox);

inline fn adisc(a: usize) u8 {
    return rd8(a + ATTR_DISC_OFFSET);
}

// ---------------------------------------------------------------------------
// Command buffer protocol (see www/runtime.js).
// ---------------------------------------------------------------------------

const OP_ELEMENT_OPEN: u32 = 1;
const OP_ELEMENT_CLOSE: u32 = 2;
const OP_TEXT: u32 = 3;
const OP_MSG_EVENT: u32 = 4;
const OP_SET_TEXT: u32 = 5;
const OP_REPLACE: u32 = 6;
const OP_ATTR: u32 = 7;
const OP_BOOL_ATTR: u32 = 8;
const OP_VALUE_EVENT: u32 = 9;
const OP_PATCH_ATTRS: u32 = 10;
const OP_VISIBLE: u32 = 11;
const OP_REORDER: u32 = 12;
const OP_KEY_EVENT: u32 = 13;
const OP_POINTER_EVENT: u32 = 14;
const OP_FILE_EVENT: u32 = 15;
const OP_REFRESH_HANDLERS: u32 = 16;
const OP_REMOVE_ATTR: u32 = 17;
const OP_REMOVE_EVENT: u32 = 18;
const OP_REMOVE_VIS: u32 = 19;
const REORDER_STAY: u32 = 0;
const REORDER_MOVE: u32 = 1;
const REORDER_NEW: u32 = 2;
const MODE_FULL: u32 = 0;
const MODE_PATCH: u32 = 1;

// `-Dsmall-buffers` shrinks the initial capacities so every render grows them.
const CMDS_INITIAL: usize = if (options.small_buffers) 8 else 4096;
const EFFECTS_INITIAL: usize = if (options.small_buffers) 8 else 2048;
const LOG_INITIAL: usize = if (options.small_buffers) 4 else 512;

const WordBuf = struct {
    ptr: usize = 0,
    cap: usize = 0,
    len: usize = 0,

    /// Append a word, doubling the buffer on demand.
    fn push(self: *WordBuf, initial_cap: usize, word: u32) void {
        if (self.len == self.cap) {
            const new_cap = if (self.cap == 0) initial_cap else self.cap * 2;
            self.ptr = if (self.ptr == 0) allocOrTrap(new_cap * 4, 4) else reallocOrTrap(self.ptr, new_cap * 4, 4);
            self.cap = new_cap;
        }
        wr32(self.ptr + self.len * 4, word);
        self.len += 1;
    }
};

var CMDS = WordBuf{};
var EFFECTS = WordBuf{};
var LOG = WordBuf{};

// Current and previous root nodes. A diff render moves ROOT to PREV_ROOT,
// renders over ROOT, diffs, then drops PREV_ROOT.
var ROOT: Html = undefined;
var PREV_ROOT: Html = undefined;
var HAVE_PREV: bool = false;

// Pre-order subtree sizes of the previous tree (see `buildPrevCounts`).
var PREV_COUNTS_PTR: usize = 0;
var PREV_COUNTS_CAP: usize = 0;

export fn bench_phase_ms(phase: u32) f64 {
    _ = phase;
    return 0.0;
}

inline fn push(word: u32) void {
    CMDS.push(CMDS_INITIAL, word);
}
inline fn setWord(idx: usize, word: u32) void {
    wr32(CMDS.ptr + idx * 4, word);
}

// ---------------------------------------------------------------------------
// String interning for names in the command protocol. Wire encoding (sref):
//   [0, ptr, len] raw | [id<<2|1] known | [id<<2|3, ptr, len] new
// ---------------------------------------------------------------------------

const INTERN_MAX: u32 = 4096;
const INTERN_MAX_LEN: u32 = 64;
var INTERN_ARENA_PTR: usize = 0;
var INTERN_ARENA_CAP: usize = 0;
var INTERN_ARENA_LEN: usize = 0;
// Slots of [arena_off + 1, len, id, hash]. First word 0 marks empty.
var INTERN_TAB_PTR: usize = 0;
var INTERN_TAB_CAP: usize = 0;
var INTERN_COUNT: u32 = 0;

inline fn internSlot(i: usize) usize {
    return INTERN_TAB_PTR + i * 16;
}

fn fnv1a(ptr: usize, len: usize) u32 {
    var h: u32 = 2166136261;
    for (0..len) |i| {
        h ^= rd8(ptr + i);
        h *%= 16777619;
    }
    return h;
}

fn internArenaPush(ptr: usize, len: usize) usize {
    const need = INTERN_ARENA_LEN + len;
    if (need > INTERN_ARENA_CAP) {
        var cap: usize = if (INTERN_ARENA_CAP == 0) 4096 else INTERN_ARENA_CAP * 2;
        while (cap < need) cap *= 2;
        INTERN_ARENA_PTR = if (INTERN_ARENA_PTR == 0) allocOrTrap(cap, 1) else reallocOrTrap(INTERN_ARENA_PTR, cap, 1);
        INTERN_ARENA_CAP = cap;
    }
    const off = INTERN_ARENA_LEN;
    copyBytes(INTERN_ARENA_PTR + off, ptr, len);
    INTERN_ARENA_LEN = need;
    return off;
}

fn internRebuild(cap: usize) void {
    const old_ptr = INTERN_TAB_PTR;
    const old_cap = INTERN_TAB_CAP;
    INTERN_TAB_PTR = allocOrTrap(cap * 16, 4);
    INTERN_TAB_CAP = cap;
    for (0..cap) |i| wr32(internSlot(i), 0);
    if (old_ptr != 0) {
        for (0..old_cap) |i| {
            const s = old_ptr + i * 16;
            if (rd32(s) != 0) {
                var at = @as(usize, rd32(s + 12)) & (cap - 1);
                while (rd32(internSlot(at)) != 0) at = (at + 1) & (cap - 1);
                copyBytes(internSlot(at), s, 16);
            }
        }
        hostDealloc(old_ptr);
    }
}

fn pushRaw(p: usize, l: usize) void {
    push(0);
    push(@intCast(p));
    push(@intCast(l));
}

/// Push the string at (p, l) as an sref, interning it when it qualifies.
fn pushSref(p: usize, l: usize) void {
    if (l == 0 or l > INTERN_MAX_LEN) return pushRaw(p, l);
    if (INTERN_TAB_CAP == 0) internRebuild(1024);
    const h = fnv1a(p, l);
    var at = @as(usize, h) & (INTERN_TAB_CAP - 1);
    while (true) {
        const s = internSlot(at);
        if (rd32(s) == 0) {
            if (INTERN_COUNT >= INTERN_MAX) return pushRaw(p, l);
            const off = internArenaPush(p, l);
            const id = INTERN_COUNT;
            INTERN_COUNT += 1;
            wr32(s, @intCast(off + 1));
            wr32(s + 4, @intCast(l));
            wr32(s + 8, id);
            wr32(s + 12, h);
            push(id << 2 | 3);
            push(@intCast(p));
            push(@intCast(l));
            if ((@as(usize, INTERN_COUNT) + 1) * 4 >= INTERN_TAB_CAP * 3) internRebuild(INTERN_TAB_CAP * 2);
            return;
        }
        if (rd32(s + 4) == l and rd32(s + 12) == h and bytesEqLen(p, INTERN_ARENA_PTR + rd32(s) - 1, l)) {
            push(rd32(s + 8) << 2 | 1);
            return;
        }
        at = (at + 1) & (INTERN_TAB_CAP - 1);
    }
}

inline fn pushSrefStr(off: usize) void {
    const s = strAt(off);
    pushSref(s.p, s.l);
}

const Span = struct { p: usize, l: usize };

/// (data_ptr, len) of the RocStr at `off`. A small string lives inline at `off`.
inline fn strAt(off: usize) Span {
    const len_word = rdUsize(off + @offsetOf(RocStr, "length"));
    if (@as(isize, @bitCast(len_word)) < 0) {
        return .{ .p = off, .l = rd8(off + STR_SIZE - 1) ^ 0x80 };
    }
    return .{ .p = rdUsize(off + @offsetOf(RocStr, "bytes")), .l = len_word };
}

/// Emit the ops for one attribute. The box/callable pointer is the handler id.
fn emitAttr(a: usize) void {
    switch (adisc(a)) {
        ATTR_STRING => {
            push(OP_ATTR);
            pushSrefStr(a + ATTR_NAME);
            pushSrefStr(a + ATTR_STR_VAL);
        },
        ATTR_BOOLEAN => {
            push(OP_BOOL_ATTR);
            pushSrefStr(a + ATTR_NAME);
            push(rd8(a + ATTR_BOOL_VAL));
        },
        ATTR_MSG_HANDLER => {
            push(OP_MSG_EVENT);
            pushSrefStr(a + ATTR_NAME);
            push(rd8(a + ATTR_MSG_PD));
            push(rd8(a + ATTR_MSG_SP));
            push(rd32(a + ATTR_MSG_BOX));
        },
        ATTR_PROPERTY_HANDLER => {
            push(OP_VALUE_EVENT);
            pushSrefStr(a + ATTR_NAME);
            pushSrefStr(a + ATTR_PROPERTY_PROP);
            push(rd8(a + ATTR_PROPERTY_PD));
            push(rd8(a + ATTR_PROPERTY_SP));
            push(rd32(a + ATTR_PROPERTY_CB));
        },
        ATTR_KEY_HANDLER => {
            push(OP_KEY_EVENT);
            pushSrefStr(a + ATTR_NAME);
            push(rd8(a + ATTR_KEY_HANDLER_PD));
            push(rd8(a + ATTR_KEY_HANDLER_SP));
            push(rd32(a + ATTR_KEY_HANDLER_CB));
            const keys = a + ATTR_KEY_HANDLER_KEYS;
            const n = listLen(keys);
            push(@intCast(n));
            for (0..n) |k| {
                const s = strAt(listPtr(keys) + k * STR_SIZE);
                push(@intCast(s.p));
                push(@intCast(s.l));
            }
        },
        ATTR_POINTER_HANDLER => {
            push(OP_POINTER_EVENT);
            pushSrefStr(a + ATTR_NAME);
            push(rd8(a + ATTR_POINTER_PD));
            push(rd8(a + ATTR_POINTER_SP));
            push(rd32(a + ATTR_POINTER_CB));
        },
        ATTR_FILE_HANDLER => {
            push(OP_FILE_EVENT);
            push(rd32(a + ATTR_FILE_CB));
        },
        ATTR_VISIBILITY_HANDLER => {
            push(OP_VISIBLE);
            pushSrefStr(a + ATTR_NAME);
            pushSrefStr(a + ATTR_VIS_KEY);
            push(rd32(a + ATTR_VIS_MSG));
        },
        else => {},
    }
}

/// Walk the Html node at `off`, appending build ops. A Lazy node emits its forced subtree.
fn emit(off0: usize) void {
    const off = resolveLive(off0);
    switch (disc(off)) {
        TAG_TEXT => {
            const s = strAt(off + HP);
            push(OP_TEXT);
            push(@intCast(s.p));
            push(@intCast(s.l));
        },
        TAG_ELEMENT => {
            push(OP_ELEMENT_OPEN);
            pushSrefStr(off + HP);
            const attrs = listPtr(off + ATTRS_OFFSET);
            for (0..listLen(off + ATTRS_OFFSET)) |i| emitAttr(attrs + i * ATTR_STRIDE);
            const children = listPtr(off + CHILDREN_OFFSET);
            for (0..listLen(off + CHILDREN_OFFSET)) |i| emit(children + i * NODE_STRIDE);
            push(OP_ELEMENT_CLOSE);
        },
        else => {},
    }
}

// The model as an opaque Box(Model) pointer, held between calls.
var MODEL: usize = 0;

// ---------------------------------------------------------------------------
// Diff: pre-order indices over the previous tree address the runtime's nodeList.
// ---------------------------------------------------------------------------

fn ensurePrevCounts(n: usize) void {
    if (n <= PREV_COUNTS_CAP) return;
    const new_cap = if (PREV_COUNTS_CAP == 0) @max(n, 64) else @max(PREV_COUNTS_CAP * 2, n);
    PREV_COUNTS_PTR = if (PREV_COUNTS_PTR == 0) allocOrTrap(new_cap * 4, 4) else reallocOrTrap(PREV_COUNTS_PTR, new_cap * 4, 4);
    PREV_COUNTS_CAP = new_cap;
}

inline fn writePrevCount(idx: usize, total: usize) void {
    ensurePrevCounts(idx + 1);
    wr32(PREV_COUNTS_PTR + idx * 4, @intCast(total));
}

/// Fill PREV_COUNTS with subtree sizes in pre-order. A lazy region writes only its total.
fn buildPrevCounts(off0: usize, idx: usize) usize {
    const off = unwrapKeyed(off0);
    if (disc(off) == TAG_LAZY) {
        const total = lazyCount(rdUsize(off + LAZY_CB_OFFSET));
        writePrevCount(idx, total);
        return total;
    }
    var total: usize = 1;
    if (disc(off) == TAG_ELEMENT) {
        const children = listPtr(off + CHILDREN_OFFSET);
        for (0..listLen(off + CHILDREN_OFFSET)) |i| total += buildPrevCounts(children + i * NODE_STRIDE, idx + total);
    }
    writePrevCount(idx, total);
    return total;
}

inline fn prevCount(idx: usize) usize {
    return rd32(PREV_COUNTS_PTR + idx * 4);
}

// ---------------------------------------------------------------------------
// Lazy subtrees: forced once per distinct input, retained by thunk address.
// Entry: [thunk cb, forced node, live mark, node count, contained thunk count].
// ---------------------------------------------------------------------------

const LAZY_ENTRY: usize = 5;
var LAZY_PTR: usize = 0;
var LAZY_LEN: usize = 0;
var LAZY_CAP: usize = 0;
var LAZY_NEW: bool = false;
var LAZY_NESTED: usize = 0;
var SHARED_SKIP: bool = false;
var LAZY_FORCES: u32 = 0;

export fn lazy_forces() u32 {
    return LAZY_FORCES;
}
export fn lazy_entries() u32 {
    return @intCast(LAZY_LEN);
}

inline fn lazyEntry(i: usize) usize {
    return LAZY_PTR + i * LAZY_ENTRY * 4;
}
inline fn le(i: usize, f: usize) u32 {
    return rd32(lazyEntry(i) + f * 4);
}
inline fn leSet(i: usize, f: usize, v: u32) void {
    wr32(lazyEntry(i) + f * 4, v);
}

fn lazyDiffBegin() void {
    for (0..LAZY_LEN) |i| leSet(i, 2, 0);
    LAZY_NEW = false;
    SHARED_SKIP = false;
}

// cb -> entry index hash. Slots are (key, entry) pairs, key 0 empty, 1 tombstone.
var LAZY_IDX_PTR: usize = 0;
var LAZY_IDX_CAP: usize = 0;
var LAZY_IDX_USED: usize = 0;
const IDX_EMPTY: u32 = 0;
const IDX_TOMB: u32 = 1;

inline fn idxSlot(i: usize) usize {
    return LAZY_IDX_PTR + i * 8;
}
inline fn idxHash(cb: usize, cap: usize) usize {
    return ((cb >> 3) *% 2654435761) & (cap - 1);
}

fn lazyMarkEntry(cb: usize) void {
    if (LAZY_IDX_CAP == 0) return;
    var i = idxHash(cb, LAZY_IDX_CAP);
    while (true) {
        const s = idxSlot(i);
        if (rd32(s) == IDX_EMPTY) return;
        if (rd32(s) == cb) leSet(rd32(s + 4), 2, 1);
        i = (i + 1) & (LAZY_IDX_CAP - 1);
    }
}

fn idxRawInsert(cb: usize, entry: usize) void {
    var i = idxHash(cb, LAZY_IDX_CAP);
    while (true) {
        const s = idxSlot(i);
        const k = rd32(s);
        if (k == IDX_EMPTY or k == IDX_TOMB) {
            if (k == IDX_EMPTY) LAZY_IDX_USED += 1;
            wr32(s, @intCast(cb));
            wr32(s + 4, @intCast(entry));
            return;
        }
        i = (i + 1) & (LAZY_IDX_CAP - 1);
    }
}

fn idxRebuild(cap: usize) void {
    if (LAZY_IDX_PTR == 0) {
        LAZY_IDX_PTR = allocOrTrap(cap * 8, 4);
    } else if (cap != LAZY_IDX_CAP) {
        LAZY_IDX_PTR = reallocOrTrap(LAZY_IDX_PTR, cap * 8, 4);
    }
    LAZY_IDX_CAP = cap;
    LAZY_IDX_USED = 0;
    for (0..cap) |i| wr32(idxSlot(i), IDX_EMPTY);
    for (0..LAZY_LEN) |e| idxRawInsert(le(e, 0), e);
}

/// Grow (or purge tombstones) before an insert. Returns true when it rebuilt.
fn idxMakeRoom() bool {
    if (LAZY_IDX_CAP == 0) {
        idxRebuild(64);
        return true;
    }
    if ((LAZY_IDX_USED + 1) * 4 >= LAZY_IDX_CAP * 3) {
        const cap = if ((LAZY_LEN + 1) * 2 >= LAZY_IDX_CAP) LAZY_IDX_CAP * 2 else LAZY_IDX_CAP;
        idxRebuild(cap);
        return true;
    }
    return false;
}

fn idxInsert(cb: usize, entry: usize) void {
    _ = idxMakeRoom();
    idxRawInsert(cb, entry);
}

fn lazyEntryIdx(cb: usize) usize {
    if (LAZY_IDX_CAP == 0) return LAZY_LEN;
    var i = idxHash(cb, LAZY_IDX_CAP);
    while (true) {
        const s = idxSlot(i);
        if (rd32(s) == IDX_EMPTY) return LAZY_LEN;
        if (rd32(s) == cb) return rd32(s + 4);
        i = (i + 1) & (LAZY_IDX_CAP - 1);
    }
}

fn lazyLookup(cb: usize) usize {
    const e = lazyEntryIdx(cb);
    return if (e == LAZY_LEN) 0 else le(e, 1);
}

fn lazyInsert(cb: usize, node: usize) void {
    if (LAZY_LEN == LAZY_CAP) {
        const new_cap = if (LAZY_CAP == 0) 8 else LAZY_CAP * 2;
        LAZY_PTR = if (LAZY_PTR == 0) allocOrTrap(new_cap * LAZY_ENTRY * 4, 4) else reallocOrTrap(LAZY_PTR, new_cap * LAZY_ENTRY * 4, 4);
        LAZY_CAP = new_cap;
    }
    const e = LAZY_LEN;
    leSet(e, 0, @intCast(cb));
    leSet(e, 1, @intCast(node));
    leSet(e, 2, 0);
    leSet(e, 3, 0);
    leSet(e, 4, 0);
    idxInsert(cb, e);
    LAZY_LEN += 1;
    LAZY_NEW = true;
}

fn lazyCount(cb: usize) usize {
    _ = lazyForce(cb);
    return le(lazyEntryIdx(cb), 3);
}

const Measure = struct { nodes: usize, thunks: usize };

/// Node count and direct-thunk count of a subtree. A Lazy node is not walked into.
fn measure(off0: usize) Measure {
    const off = unwrapKeyed(off0);
    switch (disc(off)) {
        TAG_LAZY => return .{ .nodes = lazyCount(rdUsize(off + LAZY_CB_OFFSET)), .thunks = 1 },
        TAG_ELEMENT => {
            var m = Measure{ .nodes = 1, .thunks = 0 };
            const children = listPtr(off + CHILDREN_OFFSET);
            for (0..listLen(off + CHILDREN_OFFSET)) |i| {
                const c = measure(children + i * NODE_STRIDE);
                m.nodes += c.nodes;
                m.thunks += c.thunks;
            }
            return m;
        },
        else => return .{ .nodes = 1, .thunks = 0 },
    }
}

/// Move the retained subtree from `old_cb` to `new_cb` (same input) and mark it live.
fn lazyRekey(old_cb: usize, new_cb: usize) void {
    var e = LAZY_LEN;
    if (LAZY_IDX_CAP != 0) {
        var i = idxHash(old_cb, LAZY_IDX_CAP);
        while (true) {
            const s = idxSlot(i);
            if (rd32(s) == IDX_EMPTY) break;
            if (rd32(s) == old_cb) {
                e = rd32(s + 4);
                wr32(s, IDX_TOMB);
                break;
            }
            i = (i + 1) & (LAZY_IDX_CAP - 1);
        }
    }
    if (e >= LAZY_LEN) return;
    leSet(e, 0, @intCast(new_cb));
    leSet(e, 2, 1);
    // A rebuild reads the entries array, which already holds new_cb.
    if (!idxMakeRoom()) idxRawInsert(new_cb, e);
}

/// The forced subtree for the thunk at `cb`, forcing and retaining it on first sight.
fn lazyForce(cb: usize) usize {
    const hit = lazyLookup(cb);
    if (hit != 0) return hit;
    const buf = allocOrTrap(NODE_STRIDE, 8);
    const payload: *const abi.RocErasedCallablePayload = @ptrFromInt(cb);
    const unit: u8 = 0;
    var ret_desc: ?*const anyopaque = null;
    payload.callable_fn_ptr(&ROC_HOST, @ptrFromInt(buf), @ptrCast(&unit), @ptrFromInt(cb + abi.roc_erased_callable_capture_offset), null, &ret_desc);
    LAZY_FORCES += 1;
    const my = LAZY_LEN;
    lazyInsert(cb, buf);
    // Nested thunks force during this walk and append entries; `my` stays valid.
    const m = measure(buf);
    leSet(my, 3, @intCast(m.nodes));
    leSet(my, 4, @intCast(m.thunks));
    if (m.thunks > 0) LAZY_NESTED += 1;
    return buf;
}

/// Unwrap Keyed nodes and force Lazy nodes until a concrete node comes out.
inline fn resolve(off0: usize) usize {
    var off = unwrapKeyed(off0);
    while (disc(off) == TAG_LAZY) off = unwrapKeyed(lazyForce(rdUsize(off + LAZY_CB_OFFSET)));
    return off;
}

/// `resolve` for the NEW tree: every forced thunk's entry is marked live.
inline fn resolveLive(off0: usize) usize {
    var off = unwrapKeyed(off0);
    while (disc(off) == TAG_LAZY) {
        const cb = rdUsize(off + LAZY_CB_OFFSET);
        off = unwrapKeyed(lazyForce(cb));
        lazyMarkEntry(cb);
    }
    return off;
}

/// Do two thunks denote the same input? Same function and byte-identical captures.
fn lazySame(a: usize, b: usize) bool {
    if (a == b) return true;
    const pa: *const abi.RocErasedCallablePayload = @ptrFromInt(a);
    const pb: *const abi.RocErasedCallablePayload = @ptrFromInt(b);
    if (@intFromPtr(pa.callable_fn_ptr) != @intFromPtr(pb.callable_fn_ptr)) return false;
    const sa = a -% 32;
    const sb = b -% 32;
    if (!spanIsSealed(sa) or !spanIsSealed(sb)) return false;
    const cap_a = a + abi.roc_erased_callable_capture_offset;
    const cap_b = b + abi.roc_erased_callable_capture_offset;
    const end_a = sa + rdUsize(sa + 12);
    const end_b = sb + rdUsize(sb + 12);
    if (end_a < cap_a or end_b < cap_b or end_a - cap_a != end_b - cap_b) return false;
    return bytesEqLen(cap_a, cap_b, end_a - cap_a);
}

/// Mark every entry reachable from the retained tree at `off`.
fn lazyMarkLive(off0: usize) void {
    const off = unwrapKeyed(off0);
    switch (disc(off)) {
        TAG_LAZY => {
            const cb = rdUsize(off + LAZY_CB_OFFSET);
            var content: usize = 0;
            var thunks: u32 = 0;
            if (LAZY_IDX_CAP != 0) {
                var i = idxHash(cb, LAZY_IDX_CAP);
                while (true) {
                    const s = idxSlot(i);
                    if (rd32(s) == IDX_EMPTY) break;
                    if (rd32(s) == cb) {
                        const e = rd32(s + 4);
                        leSet(e, 2, 1);
                        if (content == 0) {
                            content = le(e, 1);
                            thunks = le(e, 4);
                        }
                    }
                    i = (i + 1) & (LAZY_IDX_CAP - 1);
                }
            }
            if (content != 0 and thunks != 0) lazyMarkLive(content);
        },
        TAG_ELEMENT => {
            const children = listPtr(off + CHILDREN_OFFSET);
            for (0..listLen(off + CHILDREN_OFFSET)) |i| lazyMarkLive(children + i * NODE_STRIDE);
        },
        else => {},
    }
}

/// Drop retained subtrees whose thunks the retained tree no longer reaches.
fn lazySweep() void {
    if (LAZY_NEW or LAZY_NESTED > 0 or SHARED_SKIP) lazyMarkLive(@intFromPtr(&ROOT));
    var removed = false;
    var i: usize = 0;
    while (i < LAZY_LEN) {
        if (le(i, 2) == 0) {
            const node = le(i, 1);
            abi.roc_drop_view(@as(*const Html, @ptrFromInt(node)).*);
            hostDealloc(node);
            if (le(i, 4) > 0) LAZY_NESTED -= 1;
            const last = LAZY_LEN - 1;
            for (0..LAZY_ENTRY) |f| leSet(i, f, le(last, f));
            LAZY_LEN -= 1;
            removed = true;
        } else {
            i += 1;
        }
    }
    if (removed and LAZY_IDX_CAP != 0) idxRebuild(LAZY_IDX_CAP);
}

/// Are two plain attributes identical? Handlers are never identical (fresh boxes).
fn attrEq(a: usize, b: usize) bool {
    const d = adisc(a);
    if (d != adisc(b)) return false;
    return switch (d) {
        ATTR_STRING => strEq(a + ATTR_NAME, b + ATTR_NAME) and strEq(a + ATTR_STR_VAL, b + ATTR_STR_VAL),
        ATTR_BOOLEAN => strEq(a + ATTR_NAME, b + ATTR_NAME) and rd8(a + ATTR_BOOL_VAL) == rd8(b + ATTR_BOOL_VAL),
        else => false,
    };
}

/// Attributes mirrored into a live DOM property. Every diff re-emits them.
fn isLiveProp(a: usize) bool {
    const s = strAt(a + ATTR_NAME);
    const name: []const u8 = switch (s.l) {
        5 => "value",
        7 => "checked",
        8 => "selected",
        else => return false,
    };
    return bytesEqLen(s.p, @intFromPtr(name.ptr), s.l);
}

const ATTRS_SAME: u32 = 0;
const ATTRS_REFRESH: u32 = 1;
const ATTRS_CHANGED: u32 = 2;

inline fn sameFlags(a: usize, b: usize, pd: usize, sp: usize) bool {
    return rd8(a + pd) == rd8(b + pd) and rd8(a + sp) == rd8(b + sp);
}

/// Classify two attribute lists: same, only handler ids changed, or changed.
fn attrsDelta(old_off: usize, new_off: usize) u32 {
    const n = listLen(new_off + ATTRS_OFFSET);
    if (listLen(old_off + ATTRS_OFFSET) != n) return ATTRS_CHANGED;
    const old_attrs = listPtr(old_off + ATTRS_OFFSET);
    const new_attrs = listPtr(new_off + ATTRS_OFFSET);
    var handlers = false;
    for (0..n) |i| {
        const a = old_attrs + i * ATTR_STRIDE;
        const b = new_attrs + i * ATTR_STRIDE;
        const d = adisc(a);
        if (d != adisc(b)) return ATTRS_CHANGED;
        switch (d) {
            ATTR_STRING, ATTR_BOOLEAN => {
                if (!attrEq(a, b) or isLiveProp(b)) return ATTRS_CHANGED;
            },
            ATTR_MSG_HANDLER => {
                if (!(strEq(a + ATTR_NAME, b + ATTR_NAME) and sameFlags(a, b, ATTR_MSG_PD, ATTR_MSG_SP))) return ATTRS_CHANGED;
                handlers = true;
            },
            ATTR_PROPERTY_HANDLER => {
                if (!(strEq(a + ATTR_NAME, b + ATTR_NAME) and strEq(a + ATTR_PROPERTY_PROP, b + ATTR_PROPERTY_PROP) and
                    sameFlags(a, b, ATTR_PROPERTY_PD, ATTR_PROPERTY_SP))) return ATTRS_CHANGED;
                handlers = true;
            },
            ATTR_POINTER_HANDLER => {
                if (!(strEq(a + ATTR_NAME, b + ATTR_NAME) and sameFlags(a, b, ATTR_POINTER_PD, ATTR_POINTER_SP))) return ATTRS_CHANGED;
                handlers = true;
            },
            ATTR_KEY_HANDLER => {
                if (!(strEq(a + ATTR_NAME, b + ATTR_NAME) and sameFlags(a, b, ATTR_KEY_HANDLER_PD, ATTR_KEY_HANDLER_SP) and
                    keyListsEq(a + ATTR_KEY_HANDLER_KEYS, b + ATTR_KEY_HANDLER_KEYS))) return ATTRS_CHANGED;
                handlers = true;
            },
            else => return ATTRS_CHANGED,
        }
    }
    return if (handlers) ATTRS_REFRESH else ATTRS_SAME;
}

/// Push a string's bytes into the command buffer: a length word, then packed bytes.
/// Removal names live in the OLD tree, which is dropped before JS reads the buffer.
fn pushInlineStr(p: usize, l: usize) void {
    push(@intCast(l));
    const words = (l + 3) / 4;
    for (0..words) |w| {
        var word: u32 = 0;
        for (0..4) |b| {
            const idx = w * 4 + b;
            if (idx < l) word |= @as(u32, rd8(p + idx)) << @intCast(8 * b);
        }
        push(word);
    }
}

const FILE_EVENT_NAME: []const u8 = "change";

/// The DOM event name a handler attribute binds, or null for other kinds.
fn handlerEventName(a: usize) ?Span {
    return switch (adisc(a)) {
        ATTR_MSG_HANDLER, ATTR_PROPERTY_HANDLER, ATTR_KEY_HANDLER, ATTR_POINTER_HANDLER => strAt(a + ATTR_NAME),
        ATTR_FILE_HANDLER => .{ .p = @intFromPtr(FILE_EVENT_NAME.ptr), .l = FILE_EVENT_NAME.len },
        else => null,
    };
}

inline fn isPlain(d: u8) bool {
    return d == ATTR_STRING or d == ATTR_BOOLEAN;
}

/// Emit an attribute list difference as removals plus sets.
fn emitAttrDiff(old_off: usize, new_off: usize) void {
    const old_attrs = listPtr(old_off + ATTRS_OFFSET);
    const old_n = listLen(old_off + ATTRS_OFFSET);
    const new_attrs = listPtr(new_off + ATTRS_OFFSET);
    const new_n = listLen(new_off + ATTRS_OFFSET);

    for (0..old_n) |i| {
        const a = old_attrs + i * ATTR_STRIDE;
        const d = adisc(a);
        if (isPlain(d)) {
            var found = false;
            for (0..new_n) |j| {
                const b = new_attrs + j * ATTR_STRIDE;
                if (isPlain(adisc(b)) and strEq(a + ATTR_NAME, b + ATTR_NAME)) {
                    found = true;
                    break;
                }
            }
            if (!found) {
                const k = strAt(a + ATTR_NAME);
                push(OP_REMOVE_ATTR);
                pushInlineStr(k.p, k.l);
            }
        } else if (d == ATTR_VISIBILITY_HANDLER) {
            var found = false;
            for (0..new_n) |j| {
                if (adisc(new_attrs + j * ATTR_STRIDE) == ATTR_VISIBILITY_HANDLER) {
                    found = true;
                    break;
                }
            }
            if (!found) push(OP_REMOVE_VIS);
        } else if (handlerEventName(a)) |name| {
            var found = false;
            for (0..new_n) |j| {
                if (handlerEventName(new_attrs + j * ATTR_STRIDE)) |other| {
                    if (bytesEq(name.p, name.l, other.p, other.l)) {
                        found = true;
                        break;
                    }
                }
            }
            if (!found) {
                push(OP_REMOVE_EVENT);
                pushInlineStr(name.p, name.l);
            }
        }
    }

    for (0..new_n) |j| {
        const b = new_attrs + j * ATTR_STRIDE;
        if (isPlain(adisc(b))) {
            // Compare against the LAST old attribute of that name.
            var same = false;
            var i = old_n;
            while (i > 0) {
                i -= 1;
                const a = old_attrs + i * ATTR_STRIDE;
                if (isPlain(adisc(a)) and strEq(a + ATTR_NAME, b + ATTR_NAME)) {
                    same = attrEq(a, b);
                    break;
                }
            }
            if (!same or isLiveProp(b)) emitAttr(b);
        } else {
            emitAttr(b);
        }
    }
}

fn keyListsEq(a: usize, b: usize) bool {
    const n = listLen(a);
    if (n != listLen(b)) return false;
    for (0..n) |k| {
        if (!strEq(listPtr(a) + k * STR_SIZE, listPtr(b) + k * STR_SIZE)) return false;
    }
    return true;
}

/// Compact handler-id refresh for an element whose attributes are otherwise unchanged.
fn emitRefreshHandlers(my: usize, new_off: usize) void {
    push(OP_REFRESH_HANDLERS);
    push(@intCast(my));
    const count_pos = CMDS.len;
    push(0);
    var n: u32 = 0;
    const attrs = listPtr(new_off + ATTRS_OFFSET);
    for (0..listLen(new_off + ATTRS_OFFSET)) |i| {
        const a = attrs + i * ATTR_STRIDE;
        const id = switch (adisc(a)) {
            ATTR_MSG_HANDLER => rd32(a + ATTR_MSG_BOX),
            ATTR_PROPERTY_HANDLER => rd32(a + ATTR_PROPERTY_CB),
            ATTR_POINTER_HANDLER => rd32(a + ATTR_POINTER_CB),
            ATTR_KEY_HANDLER => rd32(a + ATTR_KEY_HANDLER_CB),
            else => continue,
        };
        pushSrefStr(a + ATTR_NAME);
        push(id);
        n += 1;
    }
    setWord(count_pos, n);
}

fn strEq(a: usize, b: usize) bool {
    const x = strAt(a);
    const y = strAt(b);
    if (x.l != y.l) return false;
    if (x.p == y.p) return true;
    return bytesEqLen(x.p, y.p, x.l);
}

fn bytesEqLen(a: usize, b: usize, len: usize) bool {
    var i: usize = 0;
    while (i + 4 <= len) : (i += 4) {
        if (rd32(a + i) != rd32(b + i)) return false;
    }
    while (i < len) : (i += 1) {
        if (rd8(a + i) != rd8(b + i)) return false;
    }
    return true;
}

inline fn bytesEq(ap: usize, al: usize, bp: usize, bl: usize) bool {
    return al == bl and bytesEqLen(ap, bp, al);
}

/// REPLACE node `idx` with a freshly built subtree.
fn replace(idx: usize, new_off: usize) void {
    push(OP_REPLACE);
    push(@intCast(idx));
    const len_pos = CMDS.len;
    push(0);
    const before = CMDS.len;
    emit(new_off);
    setWord(len_pos, @intCast(CMDS.len - before));
}

/// The identity key of a Keyed wrapper, read without forcing what it wraps.
fn nodeKey(off: usize) ?Span {
    if (disc(off) == TAG_KEYED) {
        const k = strAt(off + KEYED_KEY_OFFSET);
        if (k.l > 0) return k;
    }
    return null;
}

/// Do an old and a new child denote the same node?
fn sameIdentity(old_off0: usize, new_off0: usize) bool {
    const ka = nodeKey(old_off0);
    const kb = nodeKey(new_off0);
    if (ka != null and kb != null) return bytesEq(ka.?.p, ka.?.l, kb.?.p, kb.?.l);
    if (ka != null or kb != null) return false;
    var old_disc = disc(old_off0);
    var new_disc = disc(new_off0);
    // A lazy pair matches positionally without forcing. A lazy on one side is
    // judged by its forced content.
    if (old_disc != new_disc) {
        old_disc = disc(resolve(old_off0));
        new_disc = disc(resolveLive(new_off0));
    }
    return old_disc == new_disc;
}

/// Diff old -> new, emitting patch ops. `my` is the pre-order index of `old`.
fn diff(old_off0: usize, new_off0: usize, my: usize) void {
    var old_off = unwrapKeyed(old_off0);
    var new_off = unwrapKeyed(new_off0);
    if (disc(old_off) == TAG_LAZY and disc(new_off) == TAG_LAZY) {
        const old_cb = rdUsize(old_off + LAZY_CB_OFFSET);
        const new_cb = rdUsize(new_off + LAZY_CB_OFFSET);
        if (old_cb == new_cb) {
            lazyMarkEntry(new_cb);
            return;
        }
        if (lazySame(old_cb, new_cb)) {
            lazyRekey(old_cb, new_cb);
            return;
        }
        // Changed input: fill the region's inner pre-order slots, then diff the forced trees.
        const old_content = lazyForce(old_cb);
        _ = buildPrevCounts(old_content, my);
        const new_content = lazyForce(new_cb);
        lazyMarkEntry(new_cb);
        diff(old_content, new_content, my);
        return;
    }
    const old_was_lazy = disc(old_off) == TAG_LAZY;
    old_off = resolve(old_off);
    if (old_was_lazy) _ = buildPrevCounts(old_off, my);
    new_off = resolveLive(new_off);
    const old_disc = disc(old_off);
    const new_disc = disc(new_off);

    if (old_disc != new_disc) return replace(my, new_off);

    if (new_disc == TAG_TEXT) {
        if (!strEq(old_off + HP, new_off + HP)) {
            const s = strAt(new_off + HP);
            push(OP_SET_TEXT);
            push(@intCast(my));
            push(@intCast(s.p));
            push(@intCast(s.l));
        }
        return;
    }

    // Shared subtree: byte-identical payloads are the same retained allocations.
    if (bytesEqLen(old_off, new_off, DISC_OFFSET)) {
        SHARED_SKIP = true;
        return;
    }

    if (!strEq(old_off + HP, new_off + HP)) return replace(my, new_off);

    switch (attrsDelta(old_off, new_off)) {
        ATTRS_SAME => {},
        ATTRS_REFRESH => emitRefreshHandlers(my, new_off),
        else => {
            push(OP_PATCH_ATTRS);
            push(@intCast(my));
            const len_pos = CMDS.len;
            push(0);
            const before = CMDS.len;
            emitAttrDiff(old_off, new_off);
            setWord(len_pos, @intCast(CMDS.len - before));
        },
    }

    diffChildren(my, old_off, new_off);
}

const NO_MATCH: u32 = 0xFFFF_FFFF;

/// Reconcile a child list: prefix/suffix sync, keyed middle, LIS, one REORDER.
fn diffChildren(parent_idx: usize, old_off: usize, new_off: usize) void {
    const old_data = listPtr(old_off + CHILDREN_OFFSET);
    const old_n = listLen(old_off + CHILDREN_OFFSET);
    const new_data = listPtr(new_off + CHILDREN_OFFSET);
    const new_n = listLen(new_off + CHILDREN_OFFSET);
    if (old_n == 0 and new_n == 0) return;
    if (old_data == new_data and old_n == new_n) {
        SHARED_SKIP = true;
        return;
    }
    const Ctx = struct {
        od: usize,
        nd: usize,
        inline fn oldAt(c: @This(), j: usize) usize {
            return c.od + j * NODE_STRIDE;
        }
        inline fn newAt(c: @This(), k: usize) usize {
            return c.nd + k * NODE_STRIDE;
        }
    };
    const c = Ctx{ .od = old_data, .nd = new_data };

    // Scratch: per old child [start, used], per new child [match, stay, tails, prev].
    // Kept small: this frame repeats at every level of the diff recursion.
    const words = 2 * old_n + 4 * new_n;
    var small: [64]u32 = undefined;
    const scratch: [*]u32 = if (words <= 64) &small else @ptrFromInt(allocOrTrap(words * 4, 4));
    const starts = scratch;
    const old_used = scratch + old_n;
    const m4n = scratch + 2 * old_n;
    const stay = scratch + 2 * old_n + new_n;
    const tails = scratch + 2 * old_n + 2 * new_n;
    const prevl = scratch + 2 * old_n + 3 * new_n;

    var next_idx = parent_idx + 1;
    for (0..old_n) |j| {
        starts[j] = @intCast(next_idx);
        next_idx += prevCount(next_idx);
        old_used[j] = 0;
    }
    const old_span = next_idx - (parent_idx + 1);
    for (0..new_n) |k| {
        m4n[k] = NO_MATCH;
        stay[k] = 0;
    }

    // 1. Matching prefix.
    var lo: usize = 0;
    while (lo < old_n and lo < new_n and sameIdentity(c.oldAt(lo), c.newAt(lo))) : (lo += 1) {
        m4n[lo] = @intCast(lo);
        stay[lo] = 1;
        old_used[lo] = 1;
    }

    // 2. Matching suffix. e1/e2 are exclusive ends of the middle.
    var e1 = old_n;
    var e2 = new_n;
    while (e1 > lo and e2 > lo and sameIdentity(c.oldAt(e1 - 1), c.newAt(e2 - 1))) {
        e1 -= 1;
        e2 -= 1;
        m4n[e2] = @intCast(e1);
        stay[e2] = 1;
        old_used[e1] = 1;
    }

    // 3. Match the middles by key. The first holder of a duplicate key wins.
    const mid_old = e1 - lo;
    if (mid_old > 0 and e2 > lo and mid_old <= 8) {
        for (lo..e2) |k| {
            const nk = nodeKey(c.newAt(k)) orelse continue;
            for (lo..e1) |j| {
                const ok = nodeKey(c.oldAt(j)) orelse continue;
                if (bytesEq(nk.p, nk.l, ok.p, ok.l)) {
                    if (old_used[j] == 0) {
                        m4n[k] = @intCast(j);
                        old_used[j] = 1;
                    }
                    break;
                }
            }
        }
    } else if (mid_old > 0 and e2 > lo) {
        var cap: usize = 4;
        while (cap < mid_old * 2) cap *= 2;
        const kscratch: [*]u32 = @ptrFromInt(allocOrTrap((2 * mid_old + cap) * 4, 4));
        const keys = kscratch;
        const table = kscratch + 2 * mid_old;
        for (0..cap) |s| table[s] = 0;
        for (lo..e1) |j| {
            const k = nodeKey(c.oldAt(j)) orelse continue;
            keys[2 * (j - lo)] = @intCast(k.p);
            keys[2 * (j - lo) + 1] = @intCast(k.l);
            var s = @as(usize, fnv1a(k.p, k.l)) & (cap - 1);
            while (true) {
                if (table[s] == 0) {
                    table[s] = @intCast(j - lo + 1);
                    break;
                }
                const held = 2 * (table[s] - 1);
                if (bytesEq(k.p, k.l, keys[held], keys[held + 1])) break;
                s = (s + 1) & (cap - 1);
            }
        }
        for (lo..e2) |k| {
            const nk = nodeKey(c.newAt(k)) orelse continue;
            var s = @as(usize, fnv1a(nk.p, nk.l)) & (cap - 1);
            while (true) {
                const e = table[s];
                if (e == 0) break;
                const j = lo + e - 1;
                const held = 2 * (e - 1);
                if (bytesEq(nk.p, nk.l, keys[held], keys[held + 1])) {
                    if (old_used[j] == 0) {
                        m4n[k] = @intCast(j);
                        old_used[j] = 1;
                    }
                    break;
                }
                s = (s + 1) & (cap - 1);
            }
        }
        hostDealloc(@intFromPtr(kscratch));
    }

    // 4. Longest increasing subsequence of matched old positions: those STAY.
    var lis_len: usize = 0;
    for (lo..e2) |k| {
        const v = m4n[k];
        if (v == NO_MATCH) continue;
        var a: usize = 0;
        var b = lis_len;
        while (a < b) {
            const mid = (a + b) / 2;
            if (m4n[tails[mid]] < v) a = mid + 1 else b = mid;
        }
        prevl[k] = if (a > 0) tails[a - 1] else NO_MATCH;
        tails[a] = @intCast(k);
        if (a == lis_len) lis_len += 1;
    }
    if (lis_len > 0) {
        var k = tails[lis_len - 1];
        while (k != NO_MATCH) {
            stay[k] = 1;
            k = prevl[k];
        }
    }

    var changed = old_n != new_n;
    for (0..new_n) |k| {
        if (m4n[k] == NO_MATCH or stay[k] == 0) changed = true;
    }
    for (0..old_n) |j| {
        if (old_used[j] == 0) changed = true;
    }
    if (changed) {
        var kept: u32 = 0;
        for (0..new_n) |k| {
            if (m4n[k] != NO_MATCH) kept += 1;
        }
        push(OP_REORDER);
        push(@intCast(parent_idx));
        push(@intCast(old_span));
        push(@intCast(new_n));
        push(kept);
        for (0..new_n) |k| {
            const m = m4n[k];
            if (m == NO_MATCH) {
                push(REORDER_NEW);
                const len_pos = CMDS.len;
                push(0);
                const before = CMDS.len;
                emit(c.newAt(k));
                setWord(len_pos, @intCast(CMDS.len - before));
            } else {
                push(if (stay[k] == 1) REORDER_STAY else REORDER_MOVE);
                push(m);
                const start_ = starts[m];
                push(start_);
                push(@intCast(prevCount(start_)));
            }
        }
    }

    // Recurse into matched pairs. Old indices stay valid through any reorder.
    for (0..new_n) |k| {
        const m = m4n[k];
        if (m != NO_MATCH) diff(c.oldAt(m), c.newAt(k), starts[m]);
    }

    if (words > 64) hostDealloc(@intFromPtr(scratch));
}

/// Render the model: a full build the first time, then a diff against the previous tree.
fn renderCurrent() void {
    incref(MODEL); // roc_render consumes one model ref
    if (!HAVE_PREV) {
        ROOT = abi.roc_render(@ptrFromInt(MODEL));
        CMDS.len = 0;
        push(MODE_FULL);
        emit(@intFromPtr(&ROOT));
        HAVE_PREV = true;
    } else {
        PREV_ROOT = ROOT;
        ROOT = abi.roc_render(@ptrFromInt(MODEL));
        CMDS.len = 0;
        push(MODE_PATCH);
        // Reset first: the counting pass can force a previous-tree thunk.
        lazyDiffBegin();
        _ = buildPrevCounts(@intFromPtr(&PREV_ROOT), 0);
        diff(@intFromPtr(&PREV_ROOT), @intFromPtr(&ROOT), 0);
        abi.roc_drop_view(PREV_ROOT);
        // Nothing allocates between the drop and the sweep, so stale keys cannot alias.
        lazySweep();
    }
}

/// Allocate `len` bytes for JS to write into, behind a refcount word of 1.
export fn js_alloc(len: usize) usize {
    const p = allocOrTrap(4 + len, 4);
    wrUsize(p, 1);
    return p + 4;
}

/// A RocStr copied out of memory. Up to 11 bytes become a small string.
fn strCopied(ptr: usize, len: usize) RocStr {
    if (len <= STR_SIZE - 1) {
        var s = RocStr{ .bytes = null, .capacity_or_alloc_ptr = 0, .length = 0 };
        const dst: [*]u8 = @ptrCast(&s);
        for (0..len) |i| dst[i] = rd8(ptr + i);
        dst[STR_SIZE - 1] = @as(u8, @intCast(len)) | 0x80;
        return s;
    }
    const block = allocOrTrap(4 + len, 4);
    wrUsize(block, 1);
    copyBytes(block + 4, ptr, len);
    // Capacity is stored shifted left one bit (low bit = seamless-slice tag).
    return .{ .bytes = @ptrFromInt(block + 4), .capacity_or_alloc_ptr = len << 1, .length = len };
}

/// A RocStr that takes ownership of the js_alloc block at `ptr`.
fn strFromParts(ptr: usize, len: usize) RocStr {
    if (len <= STR_SIZE - 1) {
        const s = strCopied(ptr, len);
        if (ptr != 0) hostDealloc(ptr - 4);
        return s;
    }
    return .{ .bytes = @ptrFromInt(ptr), .capacity_or_alloc_ptr = len << 1, .length = len };
}

// ---------------------------------------------------------------------------
// Effect queue: each effect is serialised as u32 words for the JS runtime.
// U64s cross as two words, low first. Strings and bytes are host-owned copies.
// ---------------------------------------------------------------------------

const CMD_STRIDE: usize = @sizeOf(Effect);
const CMD_DISC_OFFSET: usize = @offsetOf(Effect, "tag");
const EP: usize = @offsetOf(Effect, "payload");
const ET = abi.EffectTag;
const HTTP_METHOD: usize = EP + fieldOff(abi.EffectHttpSendPayload, "_0", RocStr);
const HTTP_URL: usize = EP + fieldOff(abi.EffectHttpSendPayload, "_1", RocStr);
const HTTP_HEADERS: usize = EP + fieldOff(abi.EffectHttpSendPayload, "_2", abi.RocList(HeaderPair));
const HTTP_BODY: usize = EP + fieldOff(abi.EffectHttpSendPayload, "_3", BytesList);
const HTTP_TIMEOUT: usize = EP + fieldOff(abi.EffectHttpSendPayload, "_4", u64);
const HTTP_CALLBACK: usize = EP + fieldOff(abi.EffectHttpSendPayload, "_5", Callable);
const PORT_SEND_NAME: usize = EP + fieldOff(abi.EffectPortSendPayload, "_0", RocStr);
const PORT_SEND_VALUE: usize = EP + fieldOff(abi.EffectPortSendPayload, "_1", RocStr);
const TIMER_MS: usize = EP + fieldOff(abi.EffectTimeAfterPayload, "_0", u32);
const TIMER_CALLBACK: usize = EP + fieldOff(abi.EffectTimeAfterPayload, "_1", Callable);
const HEADER_STRIDE: usize = @sizeOf(HeaderPair);
const HEADER_NAME: usize = fieldOff(HeaderPair, "name", RocStr);
const HEADER_VALUE: usize = fieldOff(HeaderPair, "value", RocStr);
const CRYPTO_ALG: usize = EP + fieldOff(abi.EffectCryptoDigestPayload, "_0", RocStr);
const CRYPTO_BYTES: usize = EP + fieldOff(abi.EffectCryptoDigestPayload, "_1", BytesList);
const CRYPTO_CB: usize = EP + fieldOff(abi.EffectCryptoDigestPayload, "_2", Callable);
const CRYPTO_FILE_ALG: usize = EP + fieldOff(abi.EffectCryptoDigestFilePayload, "_0", RocStr);
const CRYPTO_FILE_ID: usize = EP + fieldOff(abi.EffectCryptoDigestFilePayload, "_1", u32);
const CRYPTO_FILE_START: usize = EP + fieldOff(abi.EffectCryptoDigestFilePayload, "_2", u64);
const CRYPTO_FILE_LEN: usize = EP + fieldOff(abi.EffectCryptoDigestFilePayload, "_3", u64);
const CRYPTO_FILE_CB: usize = EP + fieldOff(abi.EffectCryptoDigestFilePayload, "_4", Callable);
const HTTP_FILE_METHOD: usize = EP + fieldOff(abi.EffectHttpSendFilePayload, "_0", RocStr);
const HTTP_FILE_URL: usize = EP + fieldOff(abi.EffectHttpSendFilePayload, "_1", RocStr);
const HTTP_FILE_HEADERS: usize = EP + fieldOff(abi.EffectHttpSendFilePayload, "_2", abi.RocList(HeaderPair));
const HTTP_FILE_ID: usize = EP + fieldOff(abi.EffectHttpSendFilePayload, "_3", u32);
const HTTP_FILE_START: usize = EP + fieldOff(abi.EffectHttpSendFilePayload, "_4", u64);
const HTTP_FILE_LEN: usize = EP + fieldOff(abi.EffectHttpSendFilePayload, "_5", u64);
const HTTP_FILE_TIMEOUT: usize = EP + fieldOff(abi.EffectHttpSendFilePayload, "_6", u64);
const HTTP_FILE_CB: usize = EP + fieldOff(abi.EffectHttpSendFilePayload, "_7", Callable);
const DEBOUNCE_KEY: usize = EP + fieldOff(abi.EffectTimeDebouncePayload, "_0", RocStr);
const DEBOUNCE_MS: usize = EP + fieldOff(abi.EffectTimeDebouncePayload, "_1", u32);
const DEBOUNCE_CB: usize = EP + fieldOff(abi.EffectTimeDebouncePayload, "_2", Callable);
// Variants with one Str payload keep it at payload offset 0.
const STR_PAYLOAD: usize = EP;

const SUB_STRIDE: usize = @sizeOf(Sub);
const SUB_DISC_OFFSET: usize = @offsetOf(Sub, "tag");
const SP: usize = @offsetOf(Sub, "payload");
const SUB_TAG_EVERY: u8 = @intFromEnum(abi.SubTag.Every);
const SUB_TAG_KEYBOARD: u8 = @intFromEnum(abi.SubTag.Keyboard);
const SUB_TAG_PORT_LISTEN: u8 = @intFromEnum(abi.SubTag.PortListen);
const SUB_TAG_URL_CHANGED: u8 = @intFromEnum(abi.SubTag.UrlChanged);
const EVERY_CB: usize = SP + fieldOff(SubEvery, "on_tick", Callable);
const EVERY_MS: usize = SP + fieldOff(SubEvery, "ms", u32);
const KB_EVENT: usize = SP + fieldOff(SubKeyboard, "event", RocStr);
const KB_KEYS: usize = SP + fieldOff(SubKeyboard, "keys", abi.RocList(RocStr));
const KB_CB: usize = SP + fieldOff(SubKeyboard, "on_key", Callable);
const KB_PD: usize = SP + fieldOff(SubKeyboard, "prevent_default", bool);
const PORT_LISTEN_NAME: usize = SP + fieldOff(SubPortListen, "name", RocStr);
const PORT_LISTEN_CB: usize = SP + fieldOff(SubPortListen, "on_value", Callable);
const URL_CHANGED_CB: usize = SP + fieldOff(SubUrlChanged, "on_change", Callable);

const EFFECT_HTTP: u32 = 1;
const EFFECT_AFTER: u32 = 2;
const EFFECT_NAVIGATE: u32 = 5;
const EFFECT_PUSH_URL: u32 = 6;
const EFFECT_REPLACE_URL: u32 = 7;
const EFFECT_SUB_START: u32 = 8;
const EFFECT_SUB_STOP: u32 = 9;
const EFFECT_KEYBOARD_START: u32 = 10;
const EFFECT_PORT_SEND: u32 = 11;
const EFFECT_PORT_START: u32 = 12;
const EFFECT_URL_START: u32 = 13;
const EFFECT_SHOW_MODAL: u32 = 14;
const EFFECT_CLOSE_MODAL: u32 = 15;
const EFFECT_DEBOUNCE: u32 = 16;
const EFFECT_TIME_CANCEL: u32 = 17;
const EFFECT_HTTP_FILE: u32 = 18;
const EFFECT_CRYPTO_DIGEST: u32 = 19;
const EFFECT_CRYPTO_DIGEST_FILE: u32 = 20;

inline fn pushEffect(word: u32) void {
    EFFECTS.push(EFFECTS_INITIAL, word);
}

fn pushEffectCopy(ptr: usize, len: usize) void {
    if (len == 0) {
        pushEffect(0);
        pushEffect(0);
        return;
    }
    const copy = allocOrTrap(len, 1);
    copyBytes(copy, ptr, len);
    pushEffect(@intCast(copy));
    pushEffect(@intCast(len));
}

fn pushEffectStr(off: usize) void {
    const s = strAt(off);
    pushEffectCopy(s.p, s.l);
}

fn pushEffectU64(off: usize) void {
    pushEffect(rd32(off));
    pushEffect(rd32(off + 4));
}

fn pushEffectHeaders(list: usize) void {
    const n = listLen(list);
    pushEffect(@intCast(n));
    for (0..n) |h| {
        const pair = listPtr(list) + h * HEADER_STRIDE;
        pushEffectStr(pair + HEADER_NAME);
        pushEffectStr(pair + HEADER_VALUE);
    }
}

/// Queue a callback JS will hold. The host keeps a reference until it dispatches.
fn pushEffectCallback(kind: u32, cb_at: usize) void {
    const cb = rdUsize(cb_at);
    incref(cb);
    pushEffect(kind);
    pushEffect(@intCast(cb));
}

/// Serialise every effect of a List(Effect(Msg)) into the effect queue.
fn runCmds(cmds: abi.RocList(Effect)) void {
    const data = @intFromPtr(cmds.elements_ptr);
    for (0..cmds.length) |i| {
        const c = data + i * CMD_STRIDE;
        const tag: ET = @enumFromInt(rd8(c + CMD_DISC_OFFSET));
        switch (tag) {
            .HttpSend => {
                pushEffectCallback(EFFECT_HTTP, c + HTTP_CALLBACK);
                pushEffectStr(c + HTTP_METHOD);
                pushEffectStr(c + HTTP_URL);
                pushEffectCopy(listPtr(c + HTTP_BODY), listLen(c + HTTP_BODY));
                pushEffectU64(c + HTTP_TIMEOUT);
                pushEffectHeaders(c + HTTP_HEADERS);
            },
            .HttpSendFile => {
                pushEffectCallback(EFFECT_HTTP_FILE, c + HTTP_FILE_CB);
                pushEffectStr(c + HTTP_FILE_METHOD);
                pushEffectStr(c + HTTP_FILE_URL);
                pushEffect(rd32(c + HTTP_FILE_ID));
                pushEffectU64(c + HTTP_FILE_START);
                pushEffectU64(c + HTTP_FILE_LEN);
                pushEffectU64(c + HTTP_FILE_TIMEOUT);
                pushEffectHeaders(c + HTTP_FILE_HEADERS);
            },
            .PortSend => {
                pushEffect(EFFECT_PORT_SEND);
                pushEffectStr(c + PORT_SEND_NAME);
                pushEffectStr(c + PORT_SEND_VALUE);
            },
            .Navigate, .PushUrl, .ReplaceUrl, .ShowModal, .CloseModal, .TimeCancel => {
                pushEffect(switch (tag) {
                    .Navigate => EFFECT_NAVIGATE,
                    .PushUrl => EFFECT_PUSH_URL,
                    .ReplaceUrl => EFFECT_REPLACE_URL,
                    .ShowModal => EFFECT_SHOW_MODAL,
                    .CloseModal => EFFECT_CLOSE_MODAL,
                    else => EFFECT_TIME_CANCEL,
                });
                pushEffectStr(c + STR_PAYLOAD);
            },
            .ConsoleLog => {
                const s = strAt(c + STR_PAYLOAD);
                logPushCopy(s.p, s.l, LOG_LEVEL_LOG);
            },
            .TimeAfter => {
                pushEffectCallback(EFFECT_AFTER, c + TIMER_CALLBACK);
                pushEffect(rd32(c + TIMER_MS));
            },
            .TimeDebounce => {
                pushEffectCallback(EFFECT_DEBOUNCE, c + DEBOUNCE_CB);
                pushEffect(rd32(c + DEBOUNCE_MS));
                pushEffectStr(c + DEBOUNCE_KEY);
            },
            .CryptoDigest => {
                pushEffectCallback(EFFECT_CRYPTO_DIGEST, c + CRYPTO_CB);
                pushEffectStr(c + CRYPTO_ALG);
                pushEffectCopy(listPtr(c + CRYPTO_BYTES), listLen(c + CRYPTO_BYTES));
            },
            .CryptoDigestFile => {
                pushEffectCallback(EFFECT_CRYPTO_DIGEST_FILE, c + CRYPTO_FILE_CB);
                pushEffectStr(c + CRYPTO_FILE_ALG);
                pushEffect(rd32(c + CRYPTO_FILE_ID));
                pushEffectU64(c + CRYPTO_FILE_START);
                pushEffectU64(c + CRYPTO_FILE_LEN);
            },
        }
    }
}

// ---------------------------------------------------------------------------
// Subscriptions. Table entries are [kind, ident, cb-list, live-mark]. The slot
// index is the id JS keys its cleanup on. cb-list is [cap][len][cb * len].
// ---------------------------------------------------------------------------

const SUB_WORDS: usize = 4;
const SUB_FREE: u32 = 0;
const SUB_EVERY: u32 = 1;
const SUB_KEYBOARD: u32 = 2;
const SUB_PORT: u32 = 3;
const SUB_URL: u32 = 4;
const URL_IDENT: u32 = 1;
var SUBS_PTR: usize = 0;
var SUBS_CAP: usize = 0;

inline fn subSlot(i: usize) usize {
    return SUBS_PTR + i * SUB_WORDS * 4;
}
inline fn sf(i: usize, f: usize) u32 {
    return rd32(subSlot(i) + f * 4);
}
inline fn sfSet(i: usize, f: usize, v: u32) void {
    wr32(subSlot(i) + f * 4, v);
}

fn takeSubSlot() usize {
    for (0..SUBS_CAP) |s| {
        if (sf(s, 0) == SUB_FREE) return s;
    }
    const old_cap = SUBS_CAP;
    const new_cap = if (old_cap == 0) 8 else old_cap * 2;
    const bytes = new_cap * SUB_WORDS * 4;
    SUBS_PTR = if (SUBS_PTR == 0) allocOrTrap(bytes, 4) else reallocOrTrap(SUBS_PTR, bytes, 4);
    SUBS_CAP = new_cap;
    for (old_cap..new_cap) |s| sfSet(s, 0, SUB_FREE);
    return old_cap;
}

/// Keyboard identity blob: [len u32][prevent_default u8][event][0]([key][0])*.
fn buildKbIdent(e: usize) usize {
    const ev = strAt(e + KB_EVENT);
    const keys = e + KB_KEYS;
    var len: usize = 1 + ev.l + 1;
    for (0..listLen(keys)) |k| len += strAt(listPtr(keys) + k * STR_SIZE).l + 1;
    const blob = allocOrTrap(4 + len, 4);
    wr32(blob, @intCast(len));
    var w = blob + 4;
    wr8(w, rd8(e + KB_PD));
    w += 1;
    copyBytes(w, ev.p, ev.l);
    w += ev.l;
    wr8(w, 0);
    w += 1;
    for (0..listLen(keys)) |k| {
        const ks = strAt(listPtr(keys) + k * STR_SIZE);
        copyBytes(w, ks.p, ks.l);
        w += ks.l;
        wr8(w, 0);
        w += 1;
    }
    return blob;
}

fn kbIdentEq(a: usize, b: usize) bool {
    return bytesEq(a + 4, rd32(a), b + 4, rd32(b));
}

/// Port identity blob: [len u32][name bytes].
fn buildNameIdent(off: usize) usize {
    const s = strAt(off);
    const blob = allocOrTrap(4 + s.l, 4);
    wr32(blob, @intCast(s.l));
    copyBytes(blob + 4, s.p, s.l);
    return blob;
}

fn findSubSlot(kind: u32, ident: usize) ?usize {
    for (0..SUBS_CAP) |s| {
        if (sf(s, 0) != kind) continue;
        const stored: usize = sf(s, 1);
        const hit = switch (kind) {
            SUB_KEYBOARD, SUB_PORT => kbIdentEq(stored, ident),
            else => stored == ident,
        };
        if (hit) return s;
    }
    return null;
}

fn cbListNew() usize {
    const blob = allocOrTrap(8 + 2 * 4, 4);
    wr32(blob, 2);
    wr32(blob + 4, 0);
    return blob;
}
inline fn cbListLen(blob: usize) usize {
    return rd32(blob + 4);
}
inline fn cbAt(blob: usize, i: usize) usize {
    return rd32(blob + 8 + i * 4);
}

fn dropSubCallback(kind: u32, cb: usize) void {
    if (kind == SUB_KEYBOARD) {
        abi.roc_drop_key_callback(@ptrFromInt(cb));
    } else if (kind == SUB_PORT or kind == SUB_URL) {
        abi.roc_drop_value_callback(@ptrFromInt(cb));
    } else {
        abi.roc_drop_timer_callback(@ptrFromInt(cb));
    }
}

fn cbListClear(s: usize) void {
    const blob: usize = sf(s, 2);
    for (0..cbListLen(blob)) |i| dropSubCallback(sf(s, 0), cbAt(blob, i));
    wr32(blob + 4, 0);
}

/// Add `cb` to slot `s` for this sync round. The first declaration replaces last round's list.
fn subAddCallback(s: usize, cb: usize) void {
    if (sf(s, 3) == 0) {
        cbListClear(s);
        sfSet(s, 3, 1);
    }
    incref(cb);
    var blob: usize = sf(s, 2);
    const cap = rd32(blob);
    const len = cbListLen(blob);
    if (len == cap) {
        blob = reallocOrTrap(blob, 8 + cap * 2 * 4, 4);
        wr32(blob, cap * 2);
        sfSet(s, 2, @intCast(blob));
    }
    wr32(blob + 8 + len * 4, @intCast(cb));
    wr32(blob + 4, @intCast(len + 1));
}

/// Claim a fresh slot for (kind, ident) holding `cb`.
fn newSubSlot(kind: u32, ident: u32, cb: usize) usize {
    const s = takeSubSlot();
    sfSet(s, 0, kind);
    sfSet(s, 1, ident);
    sfSet(s, 2, @intCast(cbListNew()));
    sfSet(s, 3, 0);
    subAddCallback(s, cb);
    return s;
}

/// Reconcile the subscription table with the app's list and queue start/stop effects.
fn syncSubs() void {
    incref(MODEL); // roc_subs consumes one model ref
    const subs = abi.roc_subs(@ptrFromInt(MODEL));
    for (0..SUBS_CAP) |s| sfSet(s, 3, 0);
    const data = @intFromPtr(subs.elements_ptr);
    for (0..subs.length) |i| {
        const e = data + i * SUB_STRIDE;
        switch (rd8(e + SUB_DISC_OFFSET)) {
            SUB_TAG_EVERY => {
                const ms = rd32(e + EVERY_MS);
                const cb = rdUsize(e + EVERY_CB);
                if (findSubSlot(SUB_EVERY, ms)) |found| {
                    subAddCallback(found, cb);
                } else {
                    const s = newSubSlot(SUB_EVERY, ms, cb);
                    pushEffect(EFFECT_SUB_START);
                    pushEffect(@intCast(s));
                    pushEffect(ms);
                }
            },
            SUB_TAG_KEYBOARD => {
                const cb = rdUsize(e + KB_CB);
                const ident = buildKbIdent(e);
                if (findSubSlot(SUB_KEYBOARD, ident)) |found| {
                    hostDealloc(ident); // the slot already owns an equal blob
                    subAddCallback(found, cb);
                } else {
                    const s = newSubSlot(SUB_KEYBOARD, @intCast(ident), cb);
                    pushEffect(EFFECT_KEYBOARD_START);
                    pushEffect(@intCast(s));
                    pushEffect(rd8(e + KB_PD));
                    pushEffectStr(e + KB_EVENT);
                    const keys = e + KB_KEYS;
                    pushEffect(@intCast(listLen(keys)));
                    for (0..listLen(keys)) |k| pushEffectStr(listPtr(keys) + k * STR_SIZE);
                }
            },
            SUB_TAG_PORT_LISTEN => {
                const cb = rdUsize(e + PORT_LISTEN_CB);
                const ident = buildNameIdent(e + PORT_LISTEN_NAME);
                if (findSubSlot(SUB_PORT, ident)) |found| {
                    hostDealloc(ident);
                    subAddCallback(found, cb);
                } else {
                    const s = newSubSlot(SUB_PORT, @intCast(ident), cb);
                    pushEffect(EFFECT_PORT_START);
                    pushEffect(@intCast(s));
                    pushEffectStr(e + PORT_LISTEN_NAME);
                }
            },
            SUB_TAG_URL_CHANGED => {
                const cb = rdUsize(e + URL_CHANGED_CB);
                if (findSubSlot(SUB_URL, URL_IDENT)) |found| {
                    subAddCallback(found, cb);
                } else {
                    const s = newSubSlot(SUB_URL, URL_IDENT, cb);
                    pushEffect(EFFECT_URL_START);
                    pushEffect(@intCast(s));
                }
            },
            else => {},
        }
    }
    for (0..SUBS_CAP) |s| {
        const kind = sf(s, 0);
        if (kind != SUB_FREE and sf(s, 3) == 0) {
            pushEffect(EFFECT_SUB_STOP);
            pushEffect(@intCast(s));
            if (kind == SUB_KEYBOARD or kind == SUB_PORT) hostDealloc(sf(s, 1));
            cbListClear(s);
            hostDealloc(sf(s, 2));
            sfSet(s, 0, SUB_FREE);
        }
    }
    abi.roc_drop_subs(subs);
}

fn msgScratch(n: usize) [*]u32 {
    return @ptrFromInt(allocOrTrap(if (n == 0) 4 else n * 4, 4));
}

/// Apply collected messages in order, then render and re-sync subs once.
fn finishMsgs(msgs: [*]u32, n: usize) u32 {
    for (0..n) |i| applyMsg(msgs[i]);
    hostDealloc(@intFromPtr(msgs));
    if (n == 0) return 0;
    renderCurrent();
    syncSubs();
    return 1;
}

/// A slot that is gone or repurposed makes a late fire a no-op.
inline fn subIs(id: usize, kind: u32) bool {
    return id < SUBS_CAP and sf(id, 0) == kind;
}

export fn dispatch_sub(id: usize, now_ms: f64) u32 {
    if (!subIs(id, SUB_EVERY)) return 0;
    // A call consumes its args, not the callable's own reference.
    const blob: usize = sf(id, 2);
    const n = cbListLen(blob);
    const msgs = msgScratch(n);
    for (0..n) |i| {
        const args: i64 = @intFromFloat(now_ms);
        msgs[i] = @intCast(callCallable(cbAt(blob, i), @ptrCast(&args)));
    }
    return finishMsgs(msgs, n);
}

export fn dispatch_sub_key(id: usize, key_ptr: usize, key_len: usize, code_ptr: usize, code_len: usize, flags: u32) u32 {
    const key = strFromParts(key_ptr, key_len);
    const code = strFromParts(code_ptr, code_len);
    if (!subIs(id, SUB_KEYBOARD)) {
        abi.roc_drop_str(key);
        abi.roc_drop_str(code);
        return 0;
    }
    const blob: usize = sf(id, 2);
    const n = cbListLen(blob);
    const msgs = msgScratch(n);
    for (0..n) |i| {
        // Each call consumes the strings. Add a reference per extra callback.
        if (i + 1 < n) {
            strIncref(key);
            strIncref(code);
        }
        const args = keyEventArgs(key, code, flags);
        msgs[i] = @intCast(callCallable(cbAt(blob, i), @ptrCast(&args)));
    }
    if (n == 0) {
        abi.roc_drop_str(key);
        abi.roc_drop_str(code);
    }
    return finishMsgs(msgs, n);
}

export fn dispatch_sub_value(id: usize, val_ptr: usize, val_len: usize) u32 {
    const value = strFromParts(val_ptr, val_len);
    if (!(subIs(id, SUB_PORT) or subIs(id, SUB_URL))) {
        abi.roc_drop_str(value);
        return 0;
    }
    const blob: usize = sf(id, 2);
    const n = cbListLen(blob);
    const msgs = msgScratch(n);
    for (0..n) |i| {
        if (i + 1 < n) strIncref(value);
        msgs[i] = @intCast(callCallable(cbAt(blob, i), @ptrCast(&value)));
    }
    if (n == 0) abi.roc_drop_str(value);
    return finishMsgs(msgs, n);
}

export fn effects_ptr() usize {
    return EFFECTS.ptr;
}
export fn effects_len() usize {
    return EFFECTS.len;
}

/// Free one (ptr, len) copy the queue owns. Returns the next word index.
fn freeEffectCopy(i: usize) usize {
    const ptr: usize = rd32(EFFECTS.ptr + i * 4);
    if (ptr != 0) hostDealloc(ptr);
    return i + 2;
}

/// Clear the effect queue and free its copies. JS calls this after decoding.
export fn effects_clear() void {
    const n = EFFECTS.len;
    const w = EFFECTS.ptr;
    var i: usize = 0;
    while (i < n) {
        const kind = rd32(w + i * 4);
        i += 1;
        switch (kind) {
            EFFECT_HTTP => {
                i += 1; // callback
                i = freeEffectCopy(i); // method
                i = freeEffectCopy(i); // url
                i = freeEffectCopy(i); // body
                i += 2; // timeout
                const n_headers: usize = rd32(w + i * 4);
                i += 1;
                for (0..n_headers) |_| {
                    i = freeEffectCopy(i);
                    i = freeEffectCopy(i);
                }
            },
            EFFECT_AFTER, EFFECT_SUB_START => i += 2,
            EFFECT_SUB_STOP, EFFECT_URL_START => i += 1,
            EFFECT_KEYBOARD_START => {
                i += 2; // id, prevent_default
                i = freeEffectCopy(i); // event name
                const n_keys: usize = rd32(w + i * 4);
                i += 1;
                for (0..n_keys) |_| i = freeEffectCopy(i);
            },
            EFFECT_PORT_SEND => {
                i = freeEffectCopy(i);
                i = freeEffectCopy(i);
            },
            EFFECT_PORT_START => {
                i += 1;
                i = freeEffectCopy(i);
            },
            EFFECT_DEBOUNCE => {
                i += 2;
                i = freeEffectCopy(i);
            },
            EFFECT_HTTP_FILE => {
                i += 1;
                i = freeEffectCopy(i);
                i = freeEffectCopy(i);
                i += 7; // file id, start, len, timeout
                const n_headers: usize = rd32(w + i * 4);
                i += 1;
                for (0..n_headers) |_| {
                    i = freeEffectCopy(i);
                    i = freeEffectCopy(i);
                }
            },
            EFFECT_CRYPTO_DIGEST => {
                i += 1;
                i = freeEffectCopy(i);
                i = freeEffectCopy(i);
            },
            EFFECT_CRYPTO_DIGEST_FILE => {
                i += 1;
                i = freeEffectCopy(i);
                i += 5;
            },
            // Navigate, PushUrl, ReplaceUrl, ShowModal, CloseModal, TimeCancel
            else => i = freeEffectCopy(i),
        }
    }
    EFFECTS.len = 0;
}

/// Run `update` with an owned Box(Msg) and queue its effects, without rendering.
fn applyMsg(msg_box: usize) void {
    incref(MODEL);
    const ret = abi.roc_update(@ptrFromInt(MODEL), @ptrFromInt(msg_box));
    abi.roc_drop_model(@ptrFromInt(MODEL));
    MODEL = @intFromPtr(ret._0);
    runCmds(ret._1);
    abi.roc_drop_cmds(ret._1);
}

fn runUpdate(msg_box: usize) u32 {
    applyMsg(msg_box);
    renderCurrent();
    syncSubs();
    return 1;
}

/// Initialise the app with the flags string JS wrote via js_alloc, then render.
export fn start(flags_ptr: usize, flags_len: usize) void {
    writeStackCanary();
    const ret = abi.roc_init(strFromParts(flags_ptr, flags_len));
    MODEL = @intFromPtr(ret._0);
    runCmds(ret._1);
    abi.roc_drop_cmds(ret._1);
    renderCurrent();
    syncSubs();
}

/// Dispatch the Box(Msg) the host emitted in an OP_MSG_EVENT. The tree keeps its reference.
export fn dispatch(msg_box: usize) u32 {
    incref(msg_box);
    return runUpdate(msg_box);
}

/// Call a boxed callable with an args buffer, returning the produced Box(Msg).
fn callCallable(callable: usize, args: ?[*]const u8) usize {
    const payload: *const abi.RocErasedCallablePayload = @ptrFromInt(callable);
    var msg_box: usize = 0;
    var ret_desc: ?*const anyopaque = null;
    payload.callable_fn_ptr(&ROC_HOST, @ptrCast(&msg_box), args, @ptrFromInt(callable + abi.roc_erased_callable_capture_offset), null, &ret_desc);
    return msg_box;
}

export fn dispatch_value(callable: usize, val_ptr: usize, val_len: usize) u32 {
    const value = strFromParts(val_ptr, val_len);
    return runUpdate(callCallable(callable, @ptrCast(&value)));
}

/// One extra reference to a strFromParts string. Small strings need none.
fn strIncref(s: RocStr) void {
    if (!s.isSmallStr()) incref(@intFromPtr(s.bytes));
}

/// KeyEvent flags: 1 ctrl, 2 shift, 4 alt, 8 meta, 16 repeat, 32 is_composing.
fn keyEventArgs(key: RocStr, code: RocStr, flags: u32) KeyArgs {
    return .{
        .key = key,
        .code = code,
        .ctrl = flags & 1 != 0,
        .shift = flags & 2 != 0,
        .alt = flags & 4 != 0,
        .meta = flags & 8 != 0,
        .repeat = flags & 16 != 0,
        .is_composing = flags & 32 != 0,
    };
}

export fn dispatch_key(callable: usize, key_ptr: usize, key_len: usize, code_ptr: usize, code_len: usize, flags: u32) u32 {
    const args = keyEventArgs(strFromParts(key_ptr, key_len), strFromParts(code_ptr, code_len), flags);
    return runUpdate(callCallable(callable, @ptrCast(&args)));
}

export fn dispatch_pointer(callable: usize, client_x: f64, client_y: f64, page_x: f64, page_y: f64, offset_x: f64, offset_y: f64, button: u32, buttons: u32, flags: u32) u32 {
    const args = PointerArgs{
        .client_x = client_x,
        .client_y = client_y,
        .offset_x = offset_x,
        .offset_y = offset_y,
        .page_x = page_x,
        .page_y = page_y,
        .alt = flags & 4 != 0,
        .button = @truncate(button),
        .buttons = @truncate(buttons),
        .ctrl = flags & 1 != 0,
        .meta = flags & 8 != 0,
        .shift = flags & 2 != 0,
    };
    return runUpdate(callCallable(callable, @ptrCast(&args)));
}

export fn dispatch_file(callable: usize, id: u32, name_ptr: usize, name_len: usize, mime_ptr: usize, mime_len: usize, size: f64) u32 {
    const args = FileArgs{
        .size = @intFromFloat(size),
        .mime = strFromParts(mime_ptr, mime_len),
        .name = strFromParts(name_ptr, name_len),
        .id = id,
    };
    return runUpdate(callCallable(callable, @ptrCast(&args)));
}

/// A List(U8) over a js_alloc block. Capacity uses the shifted encoding.
fn bytesFromParts(ptr: usize, len: usize) BytesList {
    return .{ .elements_ptr = @ptrFromInt(ptr), .length = len, .capacity_or_alloc_ptr = len << 1 };
}

/// One-shot digest reply. Empty bytes signal failure.
export fn dispatch_bytes(callable: usize, ptr: usize, len: usize) u32 {
    const args = bytesFromParts(ptr, len);
    const changed = runUpdate(callCallable(callable, @ptrCast(&args)));
    abi.roc_drop_bytes_callback(@ptrFromInt(callable));
    return changed;
}

/// Release a timer callback JS holds without dispatching it.
export fn drop_timer_cb(callable: usize) void {
    abi.roc_drop_timer_callback(@ptrFromInt(callable));
}

/// Response headers from JS's packed buffer: count, then (len, bytes) for name and value.
fn headersFromPacked(ptr: usize) abi.RocList(HeaderPair) {
    const empty = abi.RocList(HeaderPair){ .elements_ptr = null, .length = 0, .capacity_or_alloc_ptr = 0 };
    if (ptr == 0) return empty;
    const count: usize = rd32(ptr);
    if (count == 0) {
        hostDealloc(ptr - 4);
        return empty;
    }
    const block = allocOrTrap(4 + count * HEADER_STRIDE, 4);
    wrUsize(block, 1);
    const elements: [*]HeaderPair = @ptrFromInt(block + 4);
    var at = ptr + 4;
    for (0..count) |i| {
        const name_len: usize = rd32(at);
        const name = strCopied(at + 4, name_len);
        at += 4 + name_len;
        const value_len: usize = rd32(at);
        const value = strCopied(at + 4, value_len);
        at += 4 + value_len;
        elements[i] = .{ .name = name, .value = value };
    }
    hostDealloc(ptr - 4);
    return .{ .elements_ptr = elements, .length = count, .capacity_or_alloc_ptr = count << 1 };
}

/// HTTP reply. Status 0 = never completed, 1 = timed out.
export fn dispatch_http(callable: usize, status: u32, body_ptr: usize, body_len: usize, headers_ptr: usize) u32 {
    const args = HttpArgs{
        .body = bytesFromParts(body_ptr, body_len),
        .headers = headersFromPacked(headers_ptr),
        .status = @truncate(status),
    };
    const changed = runUpdate(callCallable(callable, @ptrCast(&args)));
    abi.roc_drop_http_callback(@ptrFromInt(callable));
    return changed;
}

/// Timer fire. `one_shot` 1 releases the reference JS held.
export fn dispatch_timer(callable: usize, now_ms: f64, one_shot: u32) u32 {
    const args: i64 = @intFromFloat(now_ms);
    const changed = runUpdate(callCallable(callable, @ptrCast(&args)));
    if (one_shot != 0) abi.roc_drop_timer_callback(@ptrFromInt(callable));
    return changed;
}

// ---------------------------------------------------------------------------
// Console log queue of (ptr, len, level) triples, drained by JS.
// ---------------------------------------------------------------------------

const LOG_LEVEL_LOG: u32 = 0;
const LOG_LEVEL_DBG: u32 = 1;

fn logPushCopy(ptr: usize, len: usize, level: u32) void {
    const copy = allocOrTrap(len, 1);
    copyBytes(copy, ptr, len);
    LOG.push(LOG_INITIAL, @intCast(copy));
    LOG.push(LOG_INITIAL, @intCast(len));
    LOG.push(LOG_INITIAL, level);
}

export fn log_ptr() usize {
    return LOG.ptr;
}
export fn log_len() usize {
    return LOG.len;
}
export fn log_clear() void {
    var i: usize = 0;
    while (i + 2 < LOG.len) : (i += 3) {
        const ptr: usize = rd32(LOG.ptr + i * 4);
        if (ptr != 0) hostDealloc(ptr);
    }
    LOG.len = 0;
}

export fn cmd_ptr() usize {
    return CMDS.ptr;
}
export fn cmd_len() usize {
    return CMDS.len;
}
