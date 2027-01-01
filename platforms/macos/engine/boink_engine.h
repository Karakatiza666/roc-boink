/*
 * boink_engine.h: the C ABI of libboink_engine.a, the Zig engine adapter of the macOS
 * platform (docs/TEMPLATE_TARGETS.md 3.5, T13; platforms/macos/engine/). The Swift
 * host (platforms/macos/host/) imports it as the module BoinkEngine of
 * module.modulemap beside it. platforms/macos/engine/ops.zig and root.zig are the source;
 * this header has the same layout and codes.
 *
 * Threads: every entry is for the main thread. A mutating entry (start, dispatch,
 * fire, timer, render, deinit) called while the engine runs (from a host callback)
 * is fatal.
 *
 * Turn: call one mutating entry, then read the op buffer (boink_engine_ops,
 * boink_engine_arena), apply every record in order, then boink_engine_ops_clear.
 */
#ifndef BOINK_ENGINE_H
#define BOINK_ENGINE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* No handle, no index. */
#define BOINK_NONE 0xFFFFFFFFu
/* The timer id of the task scheduler's wake (a TIMER record, M9). */
#define BOINK_TASK_TIMER 0xFFFFFu

/*
 * One record. 48 bytes, align 8. s1 and s2 are byte ranges (offset, length) in the
 * arena of the same batch (boink_engine_arena); UTF-8, not NUL-terminated.
 *
 * Block handles are 64 bits: the slot index in the low 32 bits, the
 * slot's generation (21 bits) above it. A record that names a block (CLONE, SUB, UNSUB,
 * LEAVE, REVIVE, LAZY) has it in `block`; every other record has block = 0. Pass the
 * handle back as it is: never cut it to 32 bits.
 *
 * Node handles: 0 is the root container (the window's content). A block is one
 * mounted template; its nodes are base + proto index, so a CLONE of a template with
 * n protos makes the handles base .. base + n - 1.
 *
 * TEMPLATE a=template, b=n protos, c=n handlers, d=n slots. Then, in this order:
 *          b PROTO records (each followed by its c ATTRDEF records), c HANDLER
 *          records, d SLOT records. Sent once, before the first CLONE of the template.
 * PROTO    a=kind (BOINK_PROTO_*), b=parent proto (BOINK_NONE: top level), c=n attributes,
 *          s1=tag (element), text (static text) or kind (subscription), s2=subscription argument
 * ATTRDEF  a=code (BOINK_ATTR_*), b=attribute index in the proto, s1=name, s2=static value
 * HANDLER  a=proto of the node, b=handler index, c=mode bits, s1=event name
 * SLOT     a=anchor proto, b=slot kind (BOINK_SLOT_*), c=child template (an item or a
 *          part; each branch of a switch is a template of its own), d=1 for a list
 * CLONE    a=template, b=base handle, c=before handle (BOINK_NONE: at the end of the
 *          root; else the new top-level nodes go before that node, in its parent),
 *          block=block handle
 * TEXT     a=node, s2=value
 * ATTR     a=node, b=attribute index, s1=name, s2=value. PROP and STYLE the same
 * BOOL     a=node, b=attribute index, c=0 or 1, s1=name
 * SUB      a=node (zero size), block=block handle, c=subscription index, s1=kind, s2=argument
 * UNSUB    block=block handle, c=subscription index
 * MOVE     a=first, b=last, c=before: the top-level node range a..b (siblings) goes
 *          before node c
 * REMOVE   a=first, b=last: the sibling range a..b and every node under it go
 * INTRO   a=first, b=last, d=base handle: a block mounted by a refresh plays its intros
 *          (the nodes first..last, the elements with data-boink-t or data-boink-in)
 * LEAVE    block=block handle, b=first, c=last, d=base handle: the block was removed and has
 *          an outro (data-boink-t or data-boink-out). Its nodes stay, with no REMOVE,
 *          until the host calls boink_engine_left(block) (at once when it has nothing to
 *          play); that call makes the REMOVE of first..last
 * REVIVE   a=first, b=last, block=block handle, d=base handle: leaving block `block` is
 *          mounted again, its nodes in place (a MOVE may come before): the outro turns into
 *          the intro from where it is. A later boink_engine_left(block) does nothing
 * FLIP     a=anchor node: a keyed each whose item root has data-boink-animate will insert,
 *          remove or move items in this batch. Keep the places of the marked nodes before
 *          the anchor now; play their moves after the batch's layout
 * LAZY    block=block handle, b=slot index in the block's template, c=anchor node (its parent is the
 *          `list`), d=len; s1="START END PIN SHIFT RANGE INITIAL OVERSCAN STRIPE" (decimal): a lazy
 *          each (WN, `{#each ... lazy}`) was refreshed. The table has `len` rows. The mounted rows
 *          (the `row` children of the list, in order) are the places START to END (exclusive,
 *          clamped to len), and the pinned row (the place PIN, BOINK_NONE: none) when it is out of
 *          them: before the first when PIN < START, after the last when PIN >= END. SHIFT: how many
 *          places the first row in view moved in this write (signed): the host keeps that row where
 *          it is on the screen (scroll anchoring). RANGE: the index of the SUB record of kind
 *          "range" of the block's template (BOINK_NONE: no handler): fire it with the rows in
 *          view, "FIRST END LEN PINNED" ("-" for no pin). The host then calls
 *          boink_engine_lazy_range with the places it wants mounted, boink_engine_lazy_pin with the row
 *          that holds the focus, and boink_engine_lazy_find for scroll_to!.
 * TIMER    a=timer id, b=ms (low 32 bits), c=ms (high 32 bits): call
 *          boink_engine_timer(id, now) after that delay
 * TIMER_CANCEL a=timer id: the timer is canceled (or replaced by a new one with its key)
 *          The id BOINK_TASK_TIMER is the task scheduler's wake (M9): the host treats it as
 *          any timer; its boink_engine_timer call runs the tasks that are due
 *
 * A new node starts with its static attributes set, every hole attribute unset, and
 * every boolean false: the mount writes only the hole values that are not "" or false.
 * Before a node's first write, and between the CLONE and the end of the batch, the
 * applier makes no view (C1).
 *
 * Events (C5): there is no ON record. The handlers of a block are the HANDLER records
 * of its template, on the nodes base + proto. An event on node h of the block of a
 * CLONE (base b, block handle `block`) with event name e goes to
 * boink_engine_dispatch(block, k, data, len), where k is the index of the HANDLER record
 * with proto h - base and event e. A subscription goes to boink_engine_fire with the
 * block and index of its SUB record.
 *
 * Lists (C2): a list row is a CLONE of the child template of a SLOT with d=1. The row
 * is the handle range base .. base + n protos - 1 of that template. In a table list
 * (packages/macos `list` with TABLE ROW) the row has one top-level element, the node
 * base + 0. A part inside a row (show, switch) is a CLONE of its own, before an anchor
 * inside the row's range. A MOVE or REMOVE of a row gives its first and last top-level
 * nodes, both in its range. A write to a node of a row that is not in sight goes to
 * the applier's value array for that handle, not to a view (C2, T14).
 *
 * Lazy lists (`Mac.each_lazy`): the LAZY record gives the table's row count; the `row`
 * children are the places that are mounted. A row sends `focusin` and `focusout` (the
 * focused row stays mounted).
 */
typedef struct boink_op {
    uint32_t code;
    uint32_t a, b, c, d;
    uint32_t s1_off, s1_len;
    uint32_t s2_off, s2_len;
    uint32_t pad;   /* 0 */
    uint64_t block; /* the block handle (CLONE, SUB, UNSUB, LEAVE, REVIVE, LAZY), else 0 */
} boink_op;

enum {
    BOINK_OP_TEMPLATE = 1,
    BOINK_OP_PROTO = 2,
    BOINK_OP_ATTRDEF = 3,
    BOINK_OP_HANDLER = 4,
    BOINK_OP_SLOT = 5,
    BOINK_OP_CLONE = 6,
    BOINK_OP_TEXT = 7,
    BOINK_OP_ATTR = 8,
    BOINK_OP_PROP = 9,
    BOINK_OP_BOOL = 10,
    BOINK_OP_STYLE = 11,
    BOINK_OP_SUB = 12,
    BOINK_OP_UNSUB = 13,
    BOINK_OP_MOVE = 14,
    BOINK_OP_REMOVE = 15,
    BOINK_OP_INTRO = 16,
    BOINK_OP_LEAVE = 17,
    BOINK_OP_REVIVE = 18,
    BOINK_OP_FLIP = 19,
    BOINK_OP_LAZY = 20,
    BOINK_OP_TIMER = 32,
    BOINK_OP_TIMER_CANCEL = 33
};

/* PROTO kinds. */
enum {
    BOINK_PROTO_ELEMENT = 0,
    BOINK_PROTO_TEXT = 1,
    BOINK_PROTO_HOLE_TEXT = 2, /* a text node whose text is a hole (TEXT records) */
    BOINK_PROTO_ANCHOR = 3,    /* a slot: its children go before it; no view */
    BOINK_PROTO_SUB = 4        /* a subscription: zero size, no view */
};

/* ATTRDEF codes. */
enum {
    BOINK_ATTR_STATIC = 10,
    BOINK_ATTR_ATTR = 11,
    BOINK_ATTR_PROP = 12,
    BOINK_ATTR_BOOL = 13,
    BOINK_ATTR_STYLE = 14
};

/* SLOT kinds. */
enum {
    BOINK_SLOT_EACH = 0,
    BOINK_SLOT_SHOW = 1,
    BOINK_SLOT_SWITCH = 2,
    BOINK_SLOT_EACH_SEL = 4,
    BOINK_SLOT_EACH_DEPS = 5,
    BOINK_SLOT_GATE = 6,
    BOINK_SLOT_LAZY = 7, /* a lazy each (WN): the table of its list has a row for each place */
    BOINK_SLOT_DERIVE = 16, /* a derived value (K1, K2): an anchor with no view */
    BOINK_SLOT_AWAIT = 17   /* an await block (AW): an anchor with no view */
};

/* HANDLER mode bits. */
enum {
    BOINK_MODE_UP = 1,
    BOINK_MODE_QUIET = 2,
    BOINK_MODE_SHAPE = 4
};

/* Flag bits of boink_engine_start. */
enum { BOINK_START_CHECK = 1 }; /* the convention check (boink_engine_check_report) */

/* --- Entries the host calls ------------------------------------------------ */

/* roc_init with the flags string, roc_view, compile, mount the root. Once. */
void boink_engine_start(const uint8_t *flags, size_t flags_len, uint32_t start_flags);

/* Run handler `handler` of block `block` with the event data (UTF-8; for a text field
 * its value). 1: it ran (records in the buffer); 0: the block is gone (dropped). */
uint32_t boink_engine_dispatch(uint64_t block, uint32_t handler, const uint8_t *data, size_t len);

/* Run subscription `sub` of block `block` (a SUB record). 1 or 0 as dispatch. */
uint32_t boink_engine_fire(uint64_t block, uint32_t sub, const uint8_t *data, size_t len);

/* The router's host (RT6, the port `boink.nav`; engine/nav.zig). The host keeps the history:
 * the app's commands (`Router.push!`, `replace!`, `go!`) move it and the app is told through
 * its `<boink:port name="boink.nav">` after the handler. boink_engine_nav_go: the host's own
 * Back (-1) and Forward (1), or n entries; 1 when the history moved (the app gets a `pop`), 0
 * past either end (a mutating entry). boink_engine_nav_push: a push of the host's own (a deep
 * link while the app runs). boink_engine_nav_replace: a replace of the host's own, for the first
 * entry of a stack that a new process restores (no guard holds it; the same URL changes nothing).
 * boink_engine_nav_link: the system opened the app with a link (`url` is the route): the app gets
 * `link\nURL` on the port, and its router answers (`Router.link`, `Router.reset!`).
 * boink_engine_nav_state: the index of the current entry and the
 * entry count (read only: the Go menu); boink_engine_nav_url: the current entry's URL, valid
 * until the next mutating entry. The start route is the flags' first line when it begins with
 * "/" (`URL\nINDEX\nREST`). boink_engine_nav_back: what a system Back does now (read only):
 * 0 at the first entry (the app leaves), 1 one entry back is free, 2 a leave guard holds it
 * (boink_engine_nav_go(-1) then gives the app the event `held`). A leave guard (`<boink:leave>`)
 * holds a push, a replace or a go that changes the URL at or above its level; the app answers
 * with `Router.proceed!` or `Router.stay!`. With tabs (a router whose root layout has `tabs`), each
 * tab has its own history and these entries act on the active tab; boink_engine_nav_back is 1 at the
 * first entry of a tab that is not the first (the Back selects the first tab).
 * boink_engine_nav_tab: the host's own selection of tab `k` (the tab bar); 1 when the active tab
 * changed (the app gets a `tab`), 0 for the active tab, a tab that does not exist or no tabs. */
uint32_t boink_engine_nav_go(int32_t n);
void boink_engine_nav_push(const uint8_t *url, size_t len);
void boink_engine_nav_replace(const uint8_t *url, size_t len);
void boink_engine_nav_link(const uint8_t *url, size_t len);
uint32_t boink_engine_nav_tab(uint32_t k);
void boink_engine_nav_state(uint32_t *at, uint32_t *count);
const uint8_t *boink_engine_nav_url(size_t *len);
uint32_t boink_engine_nav_back(void);

/* The close guard and the quit (design 0010 mac-shell 3.9, engine/lifecycle.zig; pure, read
 * only). A window's state is the flags BOINK_WIN_*. boink_engine_leave_guards: the mounted
 * `<boink:leave>` guards (outside the screens of a stack): while there is one, the main window
 * counts as edited. boink_engine_close_action: what a close request of a window does
 * (BOINK_CLOSE_*). boink_engine_quit_step: the next step of a quit for `n` windows in mount
 * order; for EVENT, ASK and WAIT `index` is the window. The host calls it before it answers
 * applicationShouldTerminate (DONE: terminate now, CANCEL: do not, else terminate later) and
 * after each turn that can change the answer, until it gives DONE or CANCEL; `index` of CANCEL
 * is the window that holds the quit.
 * boink_engine_keep_running (mac-shell 3.10): 1 when the app stays with no window in sight:
 * a window is HIDDEN, `status_items` is above 0, or `dock_icon` is 0.
 * boink_engine_quit_work: the worker jobs and services with `on_quit: Finish` that are not done
 * (mac-services 3.11). After DONE, the host waits until it is 0 before the app ends. */
#define BOINK_WIN_ONCLOSE 1u   /* the window has an `onclose` handler */
#define BOINK_WIN_EDITED 2u    /* its `edited` is true */
#define BOINK_WIN_MAIN 4u      /* the main window: the first `<window>`, else the implicit one */
#define BOINK_WIN_KEY 8u       /* the key window */
#define BOINK_WIN_ASKING 16u   /* a sheet, a dialog or a file panel is open on it */
#define BOINK_WIN_ASKED 32u    /* this quit sent it `close` or showed it the Discard sheet */
#define BOINK_WIN_DISCARDED 64u /* the user chose Discard on it in this quit */
#define BOINK_WIN_HIDDEN 128u   /* its `visible` is false (a window the user closed is not hidden) */
#define BOINK_CLOSE_CLOSE 0u   /* the window closes */
#define BOINK_CLOSE_EVENT 1u   /* send `close` with `close`; the window stays */
#define BOINK_CLOSE_ASK 2u     /* the sheet "Discard unsaved changes?": Discard closes, Cancel does nothing */
#define BOINK_QUIT_DONE 0u     /* nothing holds the quit */
#define BOINK_QUIT_EVENT 1u    /* show window `index`, make it key, send `close` with `quit` */
#define BOINK_QUIT_ASK 2u      /* show window `index`, make it key, show the Discard sheet */
#define BOINK_QUIT_WAIT 3u     /* window `index` has a sheet, a dialog or a panel open: wait */
#define BOINK_QUIT_CANCEL 4u   /* the quit stops */
uint32_t boink_engine_leave_guards(void);
uint32_t boink_engine_close_action(uint32_t window, uint32_t guards);
uint32_t boink_engine_quit_step(const uint32_t *windows, size_t n, uint32_t guards, uint32_t *index);
uint32_t boink_engine_keep_running(const uint32_t *windows, size_t n, uint32_t status_items, uint32_t dock_icon);
uint32_t boink_engine_quit_work(void);

/* What the app asked of the host in the turn that just ran; call until it returns 0 (read
 * only; main thread, outside the engine). 1, 2 or 3: a navigation (push, replace, pop) from
 * entry `from` to entry `to` (scroll positions are kept per entry), `text` the URL of entry `to`; 4: open `text` with the
 * system (a `Router.load!`, or a push to another origin); 5: `ctx.focus!`, `text` the
 * "first\nSELECTOR" or "last\nSELECTOR" (`#id` or `[invalid]`): the first (or last) matching view in key-view order becomes the first
 * responder; 6: `ctx.scroll_to!`, `text` "SELECTOR\nk KEY ALIGN" or "SELECTOR\ni INDEX ALIGN" (ALIGN
 * `start`, `center`, `end` or `nearest`): the first lazy list or tiles at or in the first element that
 * SELECTOR (`#id`) matches scrolls so that the row shows (boink_engine_lazy_find gives the place
 * of a key); 7: the active tab changed to tab `to` from tab `from` (equal when the router starts its
 * tabs: the entries so far are of that tab), `text` the URL of its top entry, and the entries of 1 to 3
 * are of that tab from now. `text` is valid until the next call. */
uint32_t boink_engine_ask(uint32_t *from, uint32_t *to, const uint8_t **text, size_t *len);

/* A lazy each (a LAZY record): mount the places [start, end) of slot `slot` of block `block`, as a
 * window move (no intro, outro or FLIP); `view` is the place of the first row in view (the anchor
 * of scroll anchoring). No Roc update runs and no model is written. A mutating entry. */
void boink_engine_lazy_range(uint64_t block, uint32_t slot, uint32_t start, uint32_t end, uint32_t view);

/* The row that holds the focus in the lazy each: `row` is the block handle of the row (or of a block
 * in it; the `block` of its nodes), BOINK_NONE when none does. The pinned row stays mounted while it
 * is scrolled out. A mutating entry. */
void boink_engine_lazy_pin(uint64_t block, uint32_t slot, uint64_t row);

/* The place of the row with key `key` in the list the lazy each shows, or BOINK_NONE (O(n)). Read
 * only for the host, but an entry of the engine: call it outside the engine, on the main thread. */
uint32_t boink_engine_lazy_find(uint64_t block, uint32_t slot, const uint8_t *key, size_t key_len);

/* Timer `id` (a TIMER record) is due; `now_ms`: ms since the Unix epoch. 1: its reply
 * ran; 0: canceled, already run, or its block is gone. */
uint32_t boink_engine_timer(uint32_t id, int64_t now_ms);

/* The outro of leaving block `block` (a LEAVE record) ended. 1: its nodes go (a REMOVE
 * record in the buffer) and the block is freed; 0: no such leaving block (it revived, was
 * freed with a block around it, or is live): nothing happens. */
uint32_t boink_engine_left(uint64_t block);

/* 1 when block handle `block` is mounted. */
uint32_t boink_engine_live(uint64_t block);
/* Mounted blocks. */
uint32_t boink_engine_live_blocks(void);

/* The op buffer: `*len` records, valid until boink_engine_ops_clear or the next
 * mutating entry. */
const boink_op *boink_engine_ops(size_t *len);
/* The arena of the records' strings. */
const uint8_t *boink_engine_arena(size_t *len);
void boink_engine_ops_clear(void);

/* The static render of the model (View.render), for scripted runs and the replay
 * law; valid until the next call. */
const uint8_t *boink_engine_render(size_t *len);

/* The broken promises the convention check reported since the last call (lines);
 * `*len` 0 when none. */
const uint8_t *boink_engine_check_report(size_t *len);

/* An HTTP answer (M12, the task layer of Http.send!): request `id` that the engine gave
 * boink_host_http_start. Call it on the main thread, outside the engine, once per request that
 * was not canceled. status 0: a network error, `head` is the message; 1: a timeout (the
 * engine times a request out itself, on the scheduler's clock, and calls
 * boink_host_http_cancel); else the HTTP status, `head` the response headers as lines
 * "name\tvalue\n", and the body (UTF-8 is not required). An answer for a request that is not
 * waited for any more is dropped. The tasks run before it returns. */
void boink_engine_http_done(uint32_t id, uint16_t status, const uint8_t *head, size_t head_len,
                            const uint8_t *body, size_t body_len);

/* Worker answers are waiting (M18, the Worker module): call it on the main thread, outside the
 * engine, after boink_host_work_wake (any number of times: one call delivers every answer
 * waiting). The tasks run before it returns. */
void boink_engine_work_done(void);

/* A GPU surface element (`gpu-surface`; core GpuDevice.surface!): call it on the main thread,
 * outside the engine. `what` 0: the element `name` is laid out with `native` (an ANativeWindow
 * on Android, a CAMetalLayer on macOS and iOS; NULL: no window) at `w` x `h` device pixels; 1: its new
 * size; 2: it goes, and the call returns when the GPU thread has let go of `native` (then
 * release it). 0 again with NULL and size 0: the system took the window and the element stays. The
 * call returns when the GPU thread has let go of the old window. The surface keeps its handle and
 * its picture, and the frame loop stops. 0 again with another window: the surface goes on there, and
 * the call does not wait. */
void boink_engine_gpu_surface(const uint8_t *name, size_t name_len, void *native, uint32_t w, uint32_t h,
                              uint32_t what);

/* The frame loop of `main.game` (core Frame; macOS, iOS, Android). All on the main thread, outside the
 * engine. state: bit 0 the app has a game, bit 1 the display link runs, bit 2 the game draws on a
 * surface (without one the whole window is its surface for the input). Ask after each turn.
 * vsync: a display refresh, as a turn of its own (apply its batch); `now_ns` on the clock of
 * boink_host_frame_now, `present_ns` the refresh the step draws for, `scale` the pixels of a
 * point. visible: the window is on screen (1), or occluded or minimized (0). An arrival turn
 * runs inside boink_engine_work_done. Android: the host runs vsync from Choreographer. */
uint32_t boink_engine_frame_state(void);
void boink_engine_frame_vsync(uint64_t now_ns, uint64_t present_ns, float scale);
void boink_engine_frame_visible(uint32_t visible);

/* The parts that a host gives to the engine for the devices, files, sounds, saves, text and GPU of
 * core Controls, Asset, Audio, Saves, TextRaster and GpuDevice. A part that is NULL is not there: its
 * calls answer 3 and core Facts does not name it. The functions with no other note are called on the
 * main thread, maybe inside an entry, so they must not call the engine. */

/* The files of the app where they are not in a folder, as in an APK. Called on several threads at
 * once. open: the file at a path in the assets and its length, or NULL. read: exactly `n` bytes from
 * byte `at`, 0 for an error. The layout is that of hostlib/media/api.zig `Opener`. */
typedef struct boink_opener {
    void *ctx;
    void *(*open)(void *ctx, const uint8_t *path, size_t path_len, uint64_t *len);
    uint32_t (*read)(void *ctx, void *file, uint64_t at, uint8_t *out, size_t n);
    void (*close)(void *ctx, void *file);
} boink_opener;

/* The font of a text: `family` is a CSS list of families, `weight` 1 to 1000, `px` the pixels of
 * one em. */
typedef struct boink_font {
    const uint8_t *family;
    size_t family_len;
    uint32_t weight;
    uint32_t px;
} boink_font;

/* The text engine of the system. All four are called on one thread of the engine. They give 1, or 0
 * for a failure. add: the bytes of a font file get the name `family` for later calls. metrics: the
 * height of the font above and below the baseline in pixels, both positive. measure: the way of the
 * pen over the line `text`, with the kerning of its font. When `text` has a byte 1, it is a pair of
 * parts with that byte between them: the way over both as one line, less the same way without
 * kerning, both without ligatures. draw: the line with its pen at (`x`, `y`), y down, in white into `rgba`,
 * which is `w` x `h` pixels of premultiplied RGBA with no gap between rows, all 0. A character with
 * its own colours keeps them. */
typedef struct boink_text {
    uint32_t (*add)(const uint8_t *family, size_t family_len, const uint8_t *bytes, size_t len);
    uint32_t (*metrics)(const boink_font *font, float *ascent, float *descent);
    uint32_t (*measure)(const boink_font *font, const uint8_t *text, size_t len, float *advance);
    uint32_t (*draw)(const boink_font *font, const uint8_t *text, size_t len, float x, float y, uint8_t *rgba,
                     uint32_t w, uint32_t h);
} boink_text;

/* boink_host_parts.flags: the host gives gamepads (boink_engine_pads). */
#define BOINK_HOST_PADS 1u

/* media_api, gpu_api: the tables `boink_media_api` and `boink_gpu_api` of static libraries that the
 * app is linked with. NULL: macOS loads the shared libraries of the app, Android has weak references,
 * and on iOS the app has none. assets: the folder of the files of the app, or `opener`. saves: the folder of
 * the saves of this app, made at the first write. audio_open: before the first sound, to set up the
 * audio session. rumble: `pad` 0 to 3 is a gamepad and `device` its boink_pad.device, `pad` 4 is the
 * motor of the phone (`device` 0). `low` and `high` are 0 to 1, and a new rumble replaces the last one
 * of its pad. focus: 0 next, 1 previous, 2 up, 3 down, 4 left, 5 right, 6 press (core Controls.port). */
typedef struct boink_host_parts {
    uint32_t flags;
    const void *media_api;
    const void *gpu_api;
    const uint8_t *assets;
    size_t assets_len;
    const uint8_t *saves;
    size_t saves_len;
    const boink_opener *opener;
    const boink_text *text;
    void (*audio_open)(void);
    void (*rumble)(uint32_t pad, uint64_t device, float low, float high, uint32_t ms);
    void (*focus)(uint32_t action);
} boink_host_parts;

/* What `ask` of boink_engine_sockets gets for a connection of pf.WebSocket, on the main thread, inside of
 * an entry. The bytes are valid during the call. */
enum {
    /* `num` the longest message, `bytes` the URL, a newline, the protocols with commas, a newline, and
     * headers as `name\tvalue` lines. */
    BOINK_SOCKET_OPEN = 1,
    BOINK_SOCKET_TEXT = 2,
    BOINK_SOCKET_BINARY = 3,
    /* `num` the code, `bytes` the reason. The host tells BOINK_SOCKET_CLOSED when it is done. */
    BOINK_SOCKET_CLOSE = 4,
    /* The same, but the engine knows the connection no more. */
    BOINK_SOCKET_DROP = 5,
};

/* What happened to connection `id`: an entry, on the main thread, never inside of another one. */
enum {
    /* `bytes` the protocol that the server chose. */
    BOINK_SOCKET_OPENED = 1,
    /* It did not open. `bytes` says why. */
    BOINK_SOCKET_FAILED = 2,
    BOINK_SOCKET_GOT_TEXT = 3,
    BOINK_SOCKET_GOT_BINARY = 4,
    /* `num` the code, and 65536 more after a whole closing handshake. `bytes` the reason. */
    BOINK_SOCKET_CLOSED = 5,
    /* `num` bytes that were asked to be sent are gone. */
    BOINK_SOCKET_SENT = 6,
};
/* Before boink_engine_start, by a host with a client for pf.WebSocket. Only the glue of an app that opens a
 * WebSocket may name these two functions: the linker drops the connections from each other app. */
void boink_engine_sockets(void (*ask)(uint32_t id, uint32_t what, uint64_t num, const uint8_t *bytes, size_t len));
void boink_engine_socket(uint32_t id, uint32_t what, uint64_t num, const uint8_t *bytes, size_t len);

/* Before boink_engine_start, at most once. The engine copies all of it. */
void boink_engine_host(const boink_host_parts *parts);

/* An event of an input device for the frame loop (core Controls), on the main thread, also inside an
 * entry: it runs no Roc. `time_ns` is on the clock of boink_host_frame_now, BOINK_NO_TIME when the
 * event has none. Places are in one length unit of the window, y down. Numbers that `what` does not
 * name are 0. */
enum {
    /* `id` the key code of the system: a virtual key code on macOS, a KeyEvent code on Android, a HID
     * usage of page 7 on iOS. `x` 0 down, 1 a repeat, 2 up. `y` 1: a text field has the focus. */
    BOINK_INPUT_KEY = 0,
    /* The mouse, or the first finger, is at `x`, `y`. */
    BOINK_INPUT_POINTER = 1,
    /* It left the window, or its finger the screen. */
    BOINK_INPUT_POINTER_LEAVE = 2,
    /* The motion `x`, `y` of the mouse under the lock, in CSS pixels. */
    BOINK_INPUT_MOTION = 3,
    /* `id` 0 primary, 1 secondary, 2 middle, 3 back, 4 forward. `x` 1 down, 0 up. `y` 1: the press is
     * on the surface. */
    BOINK_INPUT_BUTTON = 4,
    /* Over the surface: `x`, `y` in CSS pixels (right and down are positive), `z`, `w` in notches. */
    BOINK_INPUT_WHEEL = 5,
    /* A pinch: `x` is log2 of the change of the scale. */
    BOINK_INPUT_ZOOM = 6,
    /* A finger on the surface: `id` below 2^24, `x`, `y` its place, `z` 0 down, 1 move, 2 up, 3 the
     * system took it. */
    BOINK_INPUT_TOUCH = 7,
    /* Pointer `id` presses the virtual button `x` (0 to 31) with `y` 1, and lets go with `y` 0. */
    BOINK_INPUT_VIRTUAL = 8,
    /* The pointer lock: `x` 1 on, 0 off. */
    BOINK_INPUT_LOCK = 9,
    /* The window has the focus (`x` 1) or not (0, which releases every key and button). */
    BOINK_INPUT_FOCUS = 10,
    /* Yaw `x` and pitch `y` of the phone in radians. */
    BOINK_INPUT_ROTATION = 11,
    /* `x`: the length units of one CSS pixel (1 at first). */
    BOINK_INPUT_UNIT = 12
};
#define BOINK_NO_TIME UINT64_MAX
void boink_engine_input(uint32_t what, uint64_t id, float x, float y, float z, float w, uint64_t time_ns);

/* The place of the element `gpu-surface` with this name in the window, in the units of the events, when it
 * is laid out, moves or scrolls. 1: it is the surface of the frame loop, so BOINK_INPUT_BUTTON, WHEEL and
 * TOUCH are about it. 0: it is another one. Main thread, no Roc runs. */
uint32_t boink_engine_surface_place(const uint8_t *name, size_t name_len, float x, float y, float w, float h);

/* A connected gamepad. `device`: this connection. `model`: a hash of vendor, product and name, so a
 * gamepad that comes back gets its slot again. `family`: 0 xbox, 1 playstation, 2 nintendo, 3 steam,
 * 4 other. `rumble`: 1 when it has motors. `buttons`: bits 0 to 21 of a gamepad in core Controls. The
 * sticks are -1 to 1, right and down are positive. The triggers are 0 to 1. */
typedef struct boink_pad {
    uint64_t device;
    uint64_t model;
    uint64_t time_ns;
    uint32_t family;
    uint32_t rumble;
    uint32_t buttons;
    float left[2];
    float right[2];
    float l2;
    float r2;
} boink_pad;

/* All connected gamepads as they are now (the first 16 count), before each boink_engine_frame_vsync.
 * The engine copies them, and keeps the last ones when the host gives none. Main thread, no Roc runs. */
void boink_engine_pads(const boink_pad *pads, uint32_t count);

/* What the keys show on this layout (core Controls.labels!), again when the layout changes: lines of
 * a key code of the system, as in BOINK_INPUT_KEY, in decimal, a tab and the label. Main thread, no
 * Roc runs. */
void boink_engine_key_labels(const uint8_t *text, size_t len);

/* The life of the app for its sounds and saves, on the main thread, also inside an entry: no Roc runs.
 * Without a sound, a file or a save so far it does nothing. FLUSH waits at most `ms` until the saves are on
 * the disk: call it before the system can end the app. 1: they are. The others give 1. */
enum {
    BOINK_APP_SHOWN = 0,
    BOINK_APP_HIDDEN = 1,
    /* The system takes the sound away (a phone call), and gives it back. */
    BOINK_APP_AUDIO_LOST = 2,
    BOINK_APP_AUDIO_BACK = 3,
    /* The system has another sound device, or started its audio service again. */
    BOINK_APP_AUDIO_DEVICE = 4,
    BOINK_APP_FLUSH = 5
};
uint32_t boink_engine_app(uint32_t what, uint32_t ms);

/* Storage (M11; core Ctx.load! and the rest): an entry of the app's local store (`area`
 * 0) or its session store (1), with no write back. Load the app's defaults dictionary with it
 * before boink_engine_start. The store outlives boink_engine_deinit. */
void boink_engine_storage_put(uint32_t area, const uint8_t *key, size_t key_len, const uint8_t *value,
                              size_t value_len);

/* ST9: the local store as the defaults suite holds it now, whole: for each entry of the
 * `boinkStorage` dictionary a u32 key length, the key, a u32 value length and the value (native
 * endian). The local area becomes it with no write back. Returns the number of keys whose value
 * differs from the store (added, changed, removed); boink_engine_storage_changed gives the
 * index'th of them (byte order; NULL past the end), valid until the next adopt. Another
 * process's write gives its keys; the process's own writes give 0. Main thread. */
uint32_t boink_engine_storage_adopt(const uint8_t *blob, size_t len);
const uint8_t *boink_engine_storage_changed(uint32_t index, size_t *len);

/* A file the user picked (M13: a file button's open panel, a drop on a drop zone): its path,
 * name, media type and size. The media type "inode/directory" makes a folder handle (core
 * `Files`). Gives its handle for the `files` event's payload, or 0 when the
 * engine keeps 64 picked files already (the payload counts it as refused). */
uint32_t boink_engine_file_add(const uint8_t *path, size_t path_len, const uint8_t *name, size_t name_len,
                               const uint8_t *mime, size_t mime_len, uint64_t size);

/* The end of save `id` (boink_host_save), on the main thread, outside the engine: status 200
 * and the path it went to, 7 the user dismissed the panel, 6 it failed (`where` the reason).
 * The tasks run before it returns. */
void boink_engine_save_done(uint32_t id, uint16_t status, const uint8_t *where, size_t where_len);

/* The later answer of clipboard call `id` (boink_host_clipboard returned 0), on the main thread,
 * outside the engine, as a turn of its own: status 200 (a read: `text` the clipboard's text), 7
 * empty, 5 denied, 3 not here (`text` why). An answer for a call nobody waits for is dropped. */
void boink_engine_clipboard_done(uint32_t id, uint16_t status, const uint8_t *text, size_t text_len);

/* The later answer of desktop call `id` (boink_host_desktop returned 0), on the main thread,
 * outside the engine, as a turn of its own: status 200 done or granted (of 187: `text` the PDF),
 * 5 denied, 6 failed (`text` the reason), 7 (of 182) not asked, (of 186) the panel was closed. An answer for a call nobody waits for is dropped. */
void boink_engine_desktop_done(uint32_t id, uint16_t status, const uint8_t *text, size_t text_len);

/* The later answer of folder call `id` (boink_host_folder returned 0), on the main thread,
 * outside the engine, as a turn of its own: status 200 and the folder's path, 7 the user
 * dismissed the panel, 6 it failed (`text` the reason). */
void boink_engine_folder_done(uint32_t id, uint16_t status, const uint8_t *text, size_t text_len);

/* The later answer of media call `id` (boink_host_media returned 0), on the main thread, outside
 * the engine, as a turn of its own: the status of the kind (200, 2 canceled, 3 not here, 4 no such
 * capture or device, 5 denied, 6 failed), `num` the capture or recording id of 160 and 162, and
 * `data`: the text of the answer, or the bytes of 166 (a peak per bucket) and 169 (the device
 * lines). An answer for a call nobody waits for is dropped. */
void boink_engine_media_done(uint32_t id, uint16_t status, uint64_t num, const uint8_t *data, size_t data_len);

/* Dev mode (`boink dev`, engine/dev.zig): on only in a dev build of the app run with
 * BOINK_DEV_STATE set. boink_engine_dev_on gives 1 when it is on (after boink_engine_start).
 * Call boink_engine_dev_poll on the main thread, outside the engine, every 50 ms: 0 nothing,
 * 1 new markup was swapped in (apply the batch, as after any entry), 2 the app got SIGTERM or
 * the quit file <state>.quit is there: call boink_engine_dev_save with the window's frame
 * "X Y W H" (points, bottom-left origin; length 0 for none), then quit. boink_engine_dev_place
 * gives the frame the last build saved ("" none), for the window before it is shown.
 * boink_engine_dev_error gives the text of the file dev-error next to the state file, as the
 * last poll read it (`*len` 0: no error to show), valid until the next poll. Without dev mode
 * each one does nothing. */
uint32_t boink_engine_dev_on(void);
uint32_t boink_engine_dev_poll(void);
void boink_engine_dev_save(const uint8_t *where, size_t where_len);
const uint8_t *boink_engine_dev_place(size_t *len);
const uint8_t *boink_engine_dev_error(size_t *len);

/* The path of the picked file or folder handle `id` (not NUL-ended, valid until the handle
 * goes), or NULL when the handle is gone or has no path (a test run's file). For a drag out. */
const uint8_t *boink_engine_file_path(uint32_t id, size_t *len);

/* The app's grants (core App.grants). An app without them is refused nothing.
 * boink_engine_element_refused: 1 when element NAME (the schema's name) takes files and the
 * grants do not allow them: stop the app at its mount. boink_engine_redirect_allowed: 1 when a
 * redirect may go to URL (any thread). boink_engine_granted_origins: the granted HTTP origins,
 * a line SCHEME://HOST:PORT each, valid until the next start. */
uint32_t boink_engine_element_refused(const uint8_t *name, size_t len);
uint32_t boink_engine_redirect_allowed(const uint8_t *url, size_t len);
const uint8_t *boink_engine_granted_origins(size_t *len);

/* Unmount and drop every Roc value the engine holds. The last call. */
void boink_engine_deinit(void);

/* --- Host callbacks (the host defines them) --------------------------------- */

/* An engine failure, a Roc crash, a Zig panic, or no memory: log and end the app.
 * Never returns. */
_Noreturn void boink_host_fatal(const uint8_t *msg, size_t len);

/* A log line: level 0 Host.log! (and a task's log or crash line), 1 dbg, 2 a failed
 * expect. */
void boink_host_log(uint32_t level, const uint8_t *msg, size_t len);

/* The time in ms since the Unix epoch: the wall clock, or the fake clock of a step run.
 * The task scheduler's clock (sleeps, `io.now!`); called on the main thread, also from a
 * task's fiber. */
int64_t boink_host_now(void);

/* Start an HTTP request (Http.send!, kind 1). `req` is "METHOD URL" and then one line
 * "name\tvalue" per header (separated by \n); `body` the request body. Perform it off the
 * main thread and answer it on the main thread with boink_engine_http_done. Called on the
 * main thread, from a task's fiber. */
void boink_host_http_start(uint32_t id, const uint8_t *req, size_t req_len, const uint8_t *body, size_t body_len);

/* The request `id` is not wanted any more (its task was canceled, or its timeout ran out):
 * cancel the transfer and answer nothing. */
void boink_host_http_cancel(uint32_t id);

/* A worker thread has an answer (M18): call boink_engine_work_done soon, on the main thread,
 * as a turn of its own. Called on a worker thread, at most once until that call. */
void boink_host_work_wake(void);

/* The time of an arrival turn of the frame loop, ns on a monotonic clock (CACurrentMediaTime).
 * Called on the main thread, inside boink_engine_work_done. */
uint64_t boink_host_frame_now(void);

/* Storage (M11): keep `value` under `key` in the app's defaults dictionary (`present` 0:
 * remove the key). Called on the main thread for each change of the local store. */
void boink_host_storage_write(const uint8_t *key, size_t key_len, const uint8_t *value, size_t value_len,
                              uint32_t present);

/* A save (M13, Ctx.save_file!, save_copy!): show the save panel with the suggested name; write
 * `body`. A `path_len` > 0 is a copy of the picked file at `path`: macOS writes nothing and only
 * answers with the place the panel gave, and the engine copies (all borrowed for the call). Answer
 * with boink_engine_save_done on the main thread, as a turn of its own. Called on the main
 * thread, from a task's fiber. */
void boink_host_save(uint32_t id, const uint8_t *name, size_t name_len, const uint8_t *body, size_t body_len,
                     const uint8_t *path, size_t path_len);

/* A desktop request (design 0010): `kind` 45 opens `text` (a URL or a file path, borrowed for
 * the call) in its default app. 180 to 182 post, cancel and ask the permission of a notification
 * (the `text` of core `Notify`). 186 opens the print panel; 187 makes the PDF of the element with
 * the id `text`. 188 says `MODE\0TEXT` with the screen reader. Gives the status of the answer:
 * 200 done, 3 not here, 4 (of 187) no such element, 5 denied, 6 failed, 7 (of 182) not asked; or
 * 0 (180, 182, 186 and 187: the answer comes later), and then the host calls
 * boink_engine_desktop_done(id, ...). Called on the main thread, from a task, on the main stack.
 * macOS; a test build calls it only for a `notify-permission` answer `ask`. */
uint32_t boink_host_desktop(uint32_t id, uint32_t kind, const uint8_t *text, size_t len);

/* The formats of the user's region (core Region, kind 200): the lines of Region.of_text, their
 * length in *len, valid until the next call. Called on the main thread, from a task, on the main
 * stack. macOS; a test build reads its fixtures and never calls it. */
const uint8_t *boink_host_region(size_t *len);

/* The app asks for the pointer (Ctx.release_pointer!, say kind 13; Ctx.unlock_pointer!, say kind
 * 14): `what` 1 lets the pointer `id` go (a capture of `|capture` ends, no event), 2 ends the pointer
 * lock (`id` 0). Called on the main thread, inside the handler's turn: set the state only, and send
 * the `lock` event after the turn. */
void boink_host_pointer(uint32_t what, uint64_t id);

/* Folders (core Files): `op` 190 asks the user for a folder in a panel, 195 keeps the bookmark of
 * the path `text` (*out the token), 196 gives the path of the token `text` (*out `MOVED\tPATH`,
 * MOVED 0 or 1; 7 unknown, 4 gone), 197 drops the token `text` (borrowed for the call). Answer at
 * once with a status (200; *out and *out_len valid until the next call), or return 0 and answer
 * later with boink_engine_folder_done(id, ...). Called on the main thread, from a task, on the
 * main stack. A test build's engine never calls op 190. */
uint32_t boink_host_folder(uint32_t id, uint32_t op, const uint8_t *text, size_t text_len, const uint8_t **out,
                           size_t *out_len);

/* The clipboard (core Clipboard: kind 40 reads, Clipboard.text!; kind 41 writes, set_text!): `op` 0
 * reads the plain text, 1 writes `text` (borrowed for the call). Answer at once with a status: 200
 * (a read sets *out and *out_len to the text, valid until the next call), 7 empty, 5 denied, 3 not
 * here (*out the reason). Or return 0 and answer later with boink_engine_clipboard_done(id, ...).
 * Called on the main thread, from a task, on the main stack. A host that cannot answer at once
 * (Android, iOS) returns 0. */
uint32_t boink_host_clipboard(uint32_t id, uint32_t op, const uint8_t *text, size_t text_len, const uint8_t **out,
                              size_t *out_len);

/* Media (core Media, kinds 160 to 169 of docs/gpu/DESIGN.md 5.3; `text` borrowed for the call):
 *   160 open a capture, `text` AUDIO\tCAMERA\tDEVICE: num the capture id (below 2^61), data
 *       WIDTH\tHEIGHT (0\t0 for audio only); 5 denied, 4 no such device
 *   161 the next level of capture `num`, about 50 ms later: data the RMS, 0 to 1, as a decimal
 *   162 record capture `num` into the file at the path `text` (its extension the type): num the
 *       recording id (below 2^61); 6 a recording of the capture is under way
 *   163 finish recording `num`: data MS\tSIZE\tPATH
 *   164 close capture `num` (also at the end of its scope; no answer is read)
 *   165 a JPEG of capture `num` into the file at the path `text`: data MS\tSIZE\tPATH (MS 0)
 *   166 `num` peaks (0 to 255) of the audio file at the path `text`: data a byte each; 6 not audio
 *   167 play the sound at the URL `text` until its end: 200; 6 failed
 *   168 the permission of `text` (microphone, camera): 200 and granted, denied, prompt or unknown
 *   169 the devices: data lines KIND\tID\tLABEL (mic, camera)
 *   1   the engine waits no more for call `num`: a sound stops, an open closes its capture
 *   2   drop recording `num` (the end of its scope) and its file
 * An unknown capture or recording is 4 with data `capture N` or `recording N`. Answer at once with
 * a status (*out and *out_len the text, valid until the next call), or return 0 and answer later
 * with boink_engine_media_done(id, ...); 1, 2 and 164 return at once. Called on the main thread,
 * from a task, on the main stack. macOS; a test build's engine answers from a stub and never
 * calls it. */
uint32_t boink_host_media(uint32_t id, uint32_t kind, uint64_t num, const uint8_t *text, size_t len,
                          const uint8_t **out, size_t *out_len);

#ifdef __cplusplus
}
#endif

#endif
