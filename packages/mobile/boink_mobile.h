/*
 * boink_mobile.h: the mobile wire, version 1 (experiments/skip-cross-compile PLAN.md P1;
 * DESIGN-mobile-vocabulary.md 3). The Android host (C and JNI, Kotlin constants made from
 * this file) and the iOS host (Swift, through a Clang module) include it beside
 * boink_engine.h. It declares no engine entry and no new op. boink_engine.h stays the
 * contract of the record bytes and of the turn; this file is the contract of the words in
 * the records.
 *
 * Frozen: tests/mobile/wire.lock has the SHA-256 of this file, of the declarations of
 * boink_engine.h and of tests/mobile/wire-v1.json. After a change of one of them, refresh
 * the lock in place (`python3 -I tests/mobile/parity.py freeze --update`) and the corpus
 * (`zig build mobile-parity -Dmobile-parity-update`); the version number stays.
 * The version is in the corpus header and in the build manifest, never in an op.
 *
 * Constants: BOINK_MOBILE_<GROUP>_<NAME> is one word of a group. The test
 * tests/mobile/header_test.zig reads this file with translate-c and compares each group
 * with the same group of tests/mobile/wire-v1.json.
 */
#ifndef BOINK_MOBILE_H
#define BOINK_MOBILE_H

#include "boink_engine.h"

#define BOINK_MOBILE_WIRE_VERSION 1u

/* --- Records --------------------------------------------------------------- */

/*
 * A record is ten uint32_t and one uint64_t in native byte order (little-endian on both
 * Android ABIs and on iOS): code, a, b, c, d, s1_off, s1_len, s2_off, s2_len, pad (0), then
 * block at byte 40. Node handle 0 is the root; BOINK_NONE is no handle. A block handle is
 * 64 bits: the slot index in the low 32 bits, the slot's generation (21 bits) above it.
 * Keep it whole (Kotlin Long, Swift UInt64): the low word alone is a stale handle. CLONE,
 * SUB, UNSUB, LEAVE, REVIVE and LAZY have their block in `block`. A string is a UTF-8 byte
 * range of the arena, not NUL-terminated, and the empty string is offset 0, length 0. Unused
 * fields are 0.
 */
#define BOINK_MOBILE_RECORD_SIZE 48u
#define BOINK_MOBILE_RECORD_ALIGN 8u

/* --- Subscriptions --------------------------------------------------------- */

/*
 * The SUB kinds a mobile host gets, in the s1 and s2 strings of a SUB record: `every`
 * (the period in milliseconds), `media`, `title`, `port` (the router's `boink.nav`),
 * `leave` (a leave guard, s1 its level; the engine counts it, the host never fires it),
 * `range` (the rows in view of a lazy list) and `storage` (s2 is `AREA\tKEY`). The
 * Android host never fires `storage`: its store has no second writer.
 */

/* --- Conformance corpus (tests/mobile/parity/<case>/) ------------------------ */

/*
 * turns.bin: the batches of one step list, as the Linux recording sink read them before
 * each clear (zig build mobile-parity). All numbers are little-endian uint32_t, except the
 * uint64_t block of a record.
 *
 *   "BMOB"  wire version  turn count
 *   then for each turn (an empty batch is a turn too):
 *     record count N  arena length L  N * 48 record bytes  L arena bytes
 *
 * intents.txt: one line per event, in order. The first word is the number of turns before
 * the event: the batch of an entry is the turn with that index.
 *
 *   T step "LINE"                  a line of the step list (tests/android/<case>.steps)
 *   T start "FLAGS"                boink_engine_start
 *   T dispatch BLOCK INDEX "DATA" -> R   boink_engine_dispatch; R 0 is a stale drop
 *   T fire BLOCK INDEX "DATA" -> R       boink_engine_fire
 *   T timer ID NOW_MS -> R              boink_engine_timer
 *   T left BLOCK -> R                   boink_engine_left
 *   T reply ID STATUS "BODY"            boink_engine_http_done
 *   T range BLOCK SLOT START END VIEW   boink_engine_lazy_range (a lazy list, WN8)
 *   T pin BLOCK SLOT ROW                boink_engine_lazy_pin (a lazy list, WN8)
 *
 * A quoted value is bytes: \" and \\ are the quote and the backslash, \xNN is byte NN, and
 * each other byte is a byte of 0x20 to 0x7e.
 *
 * state.jsonl: one JSON object per turn, the mirror after the turn: "turn", "tree" (each
 * node as [handle, block, kind, tag or text, {attribute: value or true}, children]),
 * "listeners" ([block, index, event, handle] of each mounted HANDLER), "subs", "timers",
 * "leaving", and "lazy" when a lazy list is mounted (see Lazy lists below). An applier replays turns.bin, makes the same state after each turn, and makes
 * the same dispatch for each step (DESIGN-android-host.md 4).
 */
#define BOINK_MOBILE_CORPUS_MAGIC "BMOB"

/* --- Lazy lists (an extension of wire v1, WN8) --------------------------------- */

/*
 * A `list` whose only child is a lazy each (`{#each xs as x (x.id) lazy}`, `Mobile.each_lazy`)
 * mounts only the rows in view. The extension adds to v1, and a corpus without a lazy list
 * never has it, so an applier of the first v1 corpora reads them unchanged:
 *
 *   - the record LAZY (BOINK_OP_LAZY, boink_engine.h): the list has `len` items; the mounted
 *     `list` children are the places START to END and the pinned row. s1 is "START END PIN
 *     SHIFT RANGE INITIAL OVERSCAN STRIPE" in decimal (BOINK_NONE is 4294967295);
 *   - the SLOT kind BOINK_SLOT_LAZY (7) of the slot that holds the rows;
 *   - the entries boink_engine_lazy_range (the places the host wants mounted), _pin (the row
 *     that holds the focus) and _find (the place of a key), and the ask kind 6 of
 *     boink_engine_ask (`ctx.scroll_to!`).
 *
 * An applier that has no lazy list shows each LAZY record as a no-op: the rows it was given
 * are the rows in the batch. state.jsonl has "lazy": [[block, slot, len, start, end, pin,
 * shift, range, initial, overscan, stripe]] for each mounted lazy list, sorted.
 */

/* --- Tags (A1-SPEC.md 2.2) ------------------------------------------------- */

/*
 * Tag          local attributes (and id, width, height, aria-label, data-control, anchor)  events
 * column       spacing padding align(horizontal) palette fill radius    -
 * row          spacing padding align(vertical) palette fill radius      -
 * list         spacing padding palette                                  -
 * form         spacing padding align(horizontal) palette fill radius    submit
 * text         text-style color                                         -
 * button       variant enabled submit role [compose-ripple-color: Android]   click
 * text-field   value(PROP) placeholder enabled secure keyboard lines autofill  input
 * checkbox     title checked enabled                                    change
 * picker       choices value(PROP) enabled                              change
 * image        asset [ios-symbol: iOS] src placeholder                  -
 * progress     value max indeterminate                                  -
 * stack        -                                                        -
 * screen       present                                                  -
 * bar          size hidden                                              -
 * tabs         -                                                        -
 * tab          title selected                                           -
 * dialog       title                                                    close
 * scroll       spacing padding align(horizontal) palette fill radius    -
 * switch       title checked enabled                                    change
 * slider       value(PROP) min max step enabled                         input
 * gpu-surface  name                                                     -
 * overlay      padding palette                                          -
 * scroll: a column that scrolls. The host scrolls it for a scroll_to (ask kind 6), to a child element by its id
 *   (target k) or by its place among the element children (target i).
 * stack: the native stack of screens, made by the route scan. Each screen child is an open page; the last one is on top.
 * screen: one page of a stack; the native container ends its exit (data-boink-out="screen"). present opens it as a
 *   sheet or a cover (docs/MOBILE_NAVIGATION_DESIGN.md 4.6).
 * bar: the bar of its screen. It shows the title of the screen; its button children are the bar buttons. Not void.
 * image: src is the URL (http or https) of a remote image, drawn in place of asset; placeholder is an asset that
 *   shows while it loads. The host keeps the bytes in memory and on disk; a load that fails shows a broken-image mark.
 * tabs: the native tabs, made by the route scan. Each tab child is one tab; the host shows the selected one and a tab bar.
 * tab: one tab: its title, its icon (an image child) and its own stack child. A tap on another tab calls boink_engine_nav_tab.
 * gpu-surface: the GPU surface `name` of core GpuDevice.surface! (GPU14). The host gives its native surface and its size in
 *   device pixels to boink_engine_gpu_surface (Android: the ANativeWindow of an AndroidExternalSurface). Void.
 * overlay: the first child fills it and gives it its size when it has none of its own. Each other child lies on it, later ones
 *   on top, at its anchor inside padding. The overlay itself takes no finger: a finger beside its children is on the first child.
 * dialog: an alert while it is mounted: its title, the text of its text children (the message) and its button children (the
 *   actions, each with its role). Back and a tap outside send close. One dialog shows at a time: the last mounted one that is
 *   not in a covered, leaving or hidden screen; a Back goes to it before the stack, the sheets and the leave guards.
 * A text field caret or selection offset is counted in UTF-8 bytes; each host converts at its edge.
 * data-control: a virtual button of core Controls, a number 0 to 31. A finger or a pointer that goes down on the element or
 *   in it holds the button: BOINK_INPUT_VIRTUAL of boink_engine_input with the id of the pointer, y 1. It lets go (y 0) when
 *   the pointer goes up or the system cancels it, also outside the element. The innermost element with the attribute counts.
 *   Each finger holds its own button. A button still sends its click. The host starts no scroll from such an element.
 * Each element also takes pose (the pose text, below) and data-boink-t, -in, -out,
 * -animate and -play (the MobileAnim spec text, below).
 */
#define BOINK_MOBILE_TAG_COLUMN "column"
#define BOINK_MOBILE_TAG_ROW "row"
#define BOINK_MOBILE_TAG_LIST "list"
#define BOINK_MOBILE_TAG_FORM "form"
#define BOINK_MOBILE_TAG_TEXT "text"
#define BOINK_MOBILE_TAG_BUTTON "button"
#define BOINK_MOBILE_TAG_TEXT_FIELD "text-field"
#define BOINK_MOBILE_TAG_CHECKBOX "checkbox"
#define BOINK_MOBILE_TAG_PICKER "picker"
#define BOINK_MOBILE_TAG_IMAGE "image"
#define BOINK_MOBILE_TAG_PROGRESS "progress"
#define BOINK_MOBILE_TAG_STACK "stack"
#define BOINK_MOBILE_TAG_SCREEN "screen"
#define BOINK_MOBILE_TAG_BAR "bar"
#define BOINK_MOBILE_TAG_TABS "tabs"
#define BOINK_MOBILE_TAG_TAB "tab"
#define BOINK_MOBILE_TAG_DIALOG "dialog"
#define BOINK_MOBILE_TAG_SCROLL "scroll"
#define BOINK_MOBILE_TAG_SWITCH "switch"
#define BOINK_MOBILE_TAG_SLIDER "slider"
#define BOINK_MOBILE_TAG_GPU_SURFACE "gpu-surface"
#define BOINK_MOBILE_TAG_OVERLAY "overlay"

#define BOINK_MOBILE_ATTR_ID "id"
#define BOINK_MOBILE_ATTR_WIDTH "width"
#define BOINK_MOBILE_ATTR_HEIGHT "height"
#define BOINK_MOBILE_ATTR_ARIA_LABEL "aria-label"
#define BOINK_MOBILE_ATTR_POSE "pose"
#define BOINK_MOBILE_ATTR_DATA_CONTROL "data-control"
#define BOINK_MOBILE_ATTR_ANCHOR "anchor"
#define BOINK_MOBILE_ATTR_SPACING "spacing"
#define BOINK_MOBILE_ATTR_PADDING "padding"
#define BOINK_MOBILE_ATTR_ALIGN "align"
#define BOINK_MOBILE_ATTR_PALETTE "palette"
#define BOINK_MOBILE_ATTR_TEXT_STYLE "text-style"
#define BOINK_MOBILE_ATTR_COLOR "color"
#define BOINK_MOBILE_ATTR_VARIANT "variant"
#define BOINK_MOBILE_ATTR_ENABLED "enabled"
#define BOINK_MOBILE_ATTR_SUBMIT "submit"
#define BOINK_MOBILE_ATTR_COMPOSE_RIPPLE_COLOR "compose-ripple-color"
#define BOINK_MOBILE_ATTR_VALUE "value"
#define BOINK_MOBILE_ATTR_PLACEHOLDER "placeholder"
#define BOINK_MOBILE_ATTR_TITLE "title"
#define BOINK_MOBILE_ATTR_CHECKED "checked"
#define BOINK_MOBILE_ATTR_CHOICES "choices"
#define BOINK_MOBILE_ATTR_ASSET "asset"
#define BOINK_MOBILE_ATTR_IOS_SYMBOL "ios-symbol"
#define BOINK_MOBILE_ATTR_MAX "max"
#define BOINK_MOBILE_ATTR_INDETERMINATE "indeterminate"
#define BOINK_MOBILE_ATTR_SIZE "size"
#define BOINK_MOBILE_ATTR_HIDDEN "hidden"
#define BOINK_MOBILE_ATTR_PRESENT "present"
#define BOINK_MOBILE_ATTR_SELECTED "selected"
#define BOINK_MOBILE_ATTR_SRC "src"
#define BOINK_MOBILE_ATTR_ROLE "role"
#define BOINK_MOBILE_ATTR_SECURE "secure"
#define BOINK_MOBILE_ATTR_KEYBOARD "keyboard"
#define BOINK_MOBILE_ATTR_LINES "lines"
#define BOINK_MOBILE_ATTR_AUTOFILL "autofill"
#define BOINK_MOBILE_ATTR_MIN "min"
#define BOINK_MOBILE_ATTR_STEP "step"
#define BOINK_MOBILE_ATTR_NAME "name"
#define BOINK_MOBILE_ATTR_FILL "fill"
#define BOINK_MOBILE_ATTR_RADIUS "radius"

/*
 * Events and their payload bytes: click and submit send no bytes; input sends the full
 * text, or the number of a slider (as many decimals as its step and min have); change sends
 * "true" or "false" (checkbox, switch) or the selected title (picker); close (dialog) sends
 * no bytes.
 */
#define BOINK_MOBILE_EVENT_CLICK "click"
#define BOINK_MOBILE_EVENT_INPUT "input"
#define BOINK_MOBILE_EVENT_CHANGE "change"
#define BOINK_MOBILE_EVENT_SUBMIT "submit"
#define BOINK_MOBILE_EVENT_CLOSE "close"

/* --- Words (DESIGN-mobile-vocabulary.md 3, wire rules) ------------------------ */

/*
 * Syntax: case-sensitive ASCII words. A number is base-10 digits with no sign, no
 * separator and no leading zero (0 is "0"), at most 4294967295. Absent is the default;
 * empty is not absent (submit=""). The same decoder reads a static ATTRDEF value and an
 * ATTR or PROP value.
 *
 * width, height: wrap | fill | fixed:N | min:N | max:N (logical units: 1 dp, 1 pt).
 * Default wrap.
 */
#define BOINK_MOBILE_LENGTH_WRAP "wrap"
#define BOINK_MOBILE_LENGTH_FILL "fill"
#define BOINK_MOBILE_LENGTH_FIXED "fixed:"
#define BOINK_MOBILE_LENGTH_MIN "min:"
#define BOINK_MOBILE_LENGTH_MAX "max:"

/* spacing: N. padding: "START TOP END BOTTOM", four N with one space. Default 0. */

/* align of column and form (cross axis). Default start. */
#define BOINK_MOBILE_HALIGN_START "start"
#define BOINK_MOBILE_HALIGN_CENTER "center"
#define BOINK_MOBILE_HALIGN_END "end"

/* align of row (cross axis). Default top. */
#define BOINK_MOBILE_VALIGN_TOP "top"
#define BOINK_MOBILE_VALIGN_CENTER "center"
#define BOINK_MOBILE_VALIGN_BOTTOM "bottom"

/* anchor: the place of a child of an overlay. Default top-start. No meaning in another parent. */
#define BOINK_MOBILE_ANCHOR_TOP_START "top-start"
#define BOINK_MOBILE_ANCHOR_TOP "top"
#define BOINK_MOBILE_ANCHOR_TOP_END "top-end"
#define BOINK_MOBILE_ANCHOR_START "start"
#define BOINK_MOBILE_ANCHOR_CENTER "center"
#define BOINK_MOBILE_ANCHOR_END "end"
#define BOINK_MOBILE_ANCHOR_BOTTOM_START "bottom-start"
#define BOINK_MOBILE_ANCHOR_BOTTOM "bottom"
#define BOINK_MOBILE_ANCHOR_BOTTOM_END "bottom-end"

/*
 * color, compose-ripple-color: a token, or "#rrggbb" (six lowercase hex digits, the same
 * in light and dark mode). The host resolves a token at render time through the active
 * palette. transparent is always fully clear and is not in a palette. A malformed color
 * is a debug report and on-surface in release.
 */
#define BOINK_MOBILE_COLOR_PRIMARY "primary"
#define BOINK_MOBILE_COLOR_ON_PRIMARY "on-primary"
#define BOINK_MOBILE_COLOR_SURFACE "surface"
#define BOINK_MOBILE_COLOR_ON_SURFACE "on-surface"
#define BOINK_MOBILE_COLOR_SECONDARY "secondary"
#define BOINK_MOBILE_COLOR_ERROR "error"
#define BOINK_MOBILE_COLOR_OUTLINE "outline"
#define BOINK_MOBILE_COLOR_TRANSPARENT "transparent"

/*
 * fill: a color as above, or "#rrggbbaa" (eight lowercase hex digits, aa 00 is clear). The background of the element under its
 * padding. An element with a fill takes the fingers on it: they do not reach what is under it. radius: N, the round corners of the
 * fill. Default 0.
 */

/*
 * palette: "TOKEN=VALUE" entries joined by ";", in the order primary, on-primary, surface,
 * on-surface, secondary, error, outline, each token at most once. VALUE is "#rrggbb" (the
 * same in both modes) or "#rrggbb/#rrggbb" (light, then dark). "" is no override. The
 * nearest ancestor palette wins for each token, then the host default below.
 *
 * Default palette (decision D4, frozen by P1): the Material 3 baseline scheme, the same
 * values as the defaults of Compose material3 lightColorScheme() and darkColorScheme().
 * A host shell can replace it at build time (dynamic color, a brand theme), but it must
 * give all seven tokens in both modes.
 *
 * token        light     dark      Material 3 tone
 * primary      #6750a4   #d0bcff   primary 40 / 80
 * on-primary   #ffffff   #381e72   primary 100 / 20
 * surface      #fef7ff   #141218   neutral 98 / 6
 * on-surface   #1d1b20   #e6e0e9   neutral 10 / 90
 * secondary    #625b71   #ccc2dc   secondary 40 / 80
 * error        #b3261e   #f2b8b5   error 40 / 80
 * outline      #79747e   #938f99   neutral variant 50 / 60
 */
#define BOINK_MOBILE_PALETTE_PRIMARY_LIGHT 0x6750a4u
#define BOINK_MOBILE_PALETTE_PRIMARY_DARK 0xd0bcffu
#define BOINK_MOBILE_PALETTE_ON_PRIMARY_LIGHT 0xffffffu
#define BOINK_MOBILE_PALETTE_ON_PRIMARY_DARK 0x381e72u
#define BOINK_MOBILE_PALETTE_SURFACE_LIGHT 0xfef7ffu
#define BOINK_MOBILE_PALETTE_SURFACE_DARK 0x141218u
#define BOINK_MOBILE_PALETTE_ON_SURFACE_LIGHT 0x1d1b20u
#define BOINK_MOBILE_PALETTE_ON_SURFACE_DARK 0xe6e0e9u
#define BOINK_MOBILE_PALETTE_SECONDARY_LIGHT 0x625b71u
#define BOINK_MOBILE_PALETTE_SECONDARY_DARK 0xccc2dcu
#define BOINK_MOBILE_PALETTE_ERROR_LIGHT 0xb3261eu
#define BOINK_MOBILE_PALETTE_ERROR_DARK 0xf2b8b5u
#define BOINK_MOBILE_PALETTE_OUTLINE_LIGHT 0x79747eu
#define BOINK_MOBILE_PALETTE_OUTLINE_DARK 0x938f99u

/*
 * text-style: Material displayLarge, headlineMedium, titleLarge, bodyLarge, bodyMedium,
 * labelLarge, labelSmall; SwiftUI largeTitle, title, title2, body, callout, headline,
 * caption. Default body-large. One scalable unit is 1 sp or 1 Dynamic Type point.
 */
#define BOINK_MOBILE_STYLE_DISPLAY_LARGE "display-large"
#define BOINK_MOBILE_STYLE_HEADLINE_MEDIUM "headline-medium"
#define BOINK_MOBILE_STYLE_TITLE_LARGE "title-large"
#define BOINK_MOBILE_STYLE_BODY_LARGE "body-large"
#define BOINK_MOBILE_STYLE_BODY_MEDIUM "body-medium"
#define BOINK_MOBILE_STYLE_LABEL_LARGE "label-large"
#define BOINK_MOBILE_STYLE_LABEL_SMALL "label-small"

/* variant of button. Default filled (DESIGN-mobile-vocabulary.md 1: filled controls). */
#define BOINK_MOBILE_VARIANT_FILLED "filled"
#define BOINK_MOBILE_VARIANT_TONAL "tonal"
#define BOINK_MOBILE_VARIANT_OUTLINED "outlined"
#define BOINK_MOBILE_VARIANT_TEXT "text"
#define BOINK_MOBILE_VARIANT_ELEVATED "elevated"

/*
 * size of bar. Default small. Android draws small as TopAppBar and large as LargeTopAppBar;
 * iOS uses toolbarTitleDisplayMode inline and large.
 */
#define BOINK_MOBILE_BARSIZE_SMALL "small"
#define BOINK_MOBILE_BARSIZE_LARGE "large"

/*
 * present of screen. Default push. The host cuts the live screens before each screen that is not push (not the
 * first one): each part is a sheet or a cover with its own stack. sheet opens at the full height, half-sheet at
 * half the height (the user can drag it up), cover takes the window.
 */
#define BOINK_MOBILE_PRESENT_PUSH "push"
#define BOINK_MOBILE_PRESENT_SHEET "sheet"
#define BOINK_MOBILE_PRESENT_HALF_SHEET "half-sheet"
#define BOINK_MOBILE_PRESENT_COVER "cover"

/*
 * role of a button in a dialog. Default default. cancel is the action that keeps things as they were (Android: the
 * dismiss button; iOS: UIAlertAction.Style.cancel); destructive has the error color (iOS: .destructive). A button
 * that is not in a dialog ignores it.
 */
#define BOINK_MOBILE_ROLE_DEFAULT "default"
#define BOINK_MOBILE_ROLE_CANCEL "cancel"
#define BOINK_MOBILE_ROLE_DESTRUCTIVE "destructive"

/*
 * text-field: secure (presence: the static value "", or BOOL) hides the text. keyboard: a word of KEYBOARD
 * (default text). lines: a number, the rows of the field (0 and 1: one line; secure is always one line).
 * autofill: a word of AUTOFILL, what the system may fill in.
 */
#define BOINK_MOBILE_KEYBOARD_TEXT "text"
#define BOINK_MOBILE_KEYBOARD_NUMBER "number"
#define BOINK_MOBILE_KEYBOARD_DECIMAL "decimal"
#define BOINK_MOBILE_KEYBOARD_EMAIL "email"
#define BOINK_MOBILE_KEYBOARD_PHONE "phone"
#define BOINK_MOBILE_KEYBOARD_URL "url"
#define BOINK_MOBILE_AUTOFILL_USERNAME "username"
#define BOINK_MOBILE_AUTOFILL_PASSWORD "password"
#define BOINK_MOBILE_AUTOFILL_NEW_PASSWORD "new-password"
#define BOINK_MOBILE_AUTOFILL_ONE_TIME_CODE "one-time-code"
#define BOINK_MOBILE_AUTOFILL_EMAIL "email"
#define BOINK_MOBILE_AUTOFILL_NAME "name"
#define BOINK_MOBILE_AUTOFILL_PHONE "phone"

/*
 * slider: value, min (default 0), max (default 100) and step (default 1) are the text of an F64, as for
 * progress. The drawn value is value in [min, max], at a whole number of steps from min (the table
 * `slider` of wire-v1.json); a step of 0 or less moves freely. A max under min is min.
 */

/* enabled (default true), checked (default false): ATTR strings, not BOOL presence. */
#define BOINK_MOBILE_BOOL_TRUE "true"
#define BOINK_MOBILE_BOOL_FALSE "false"

/*
 * choices: the titles joined by "\n" ("" is no choice); a title has no CR or LF. The
 * picker's value and its change payload are a title, not an index. submit: presence (the
 * static value ""). title, placeholder, value, id, aria-label, asset: any UTF-8 text.
 */
#define BOINK_MOBILE_SEP_CHOICES "\n"
#define BOINK_MOBILE_SEP_PALETTE ";"

/*
 * progress: with indeterminate (presence: the static value "", or BOOL) a busy spinner. Without it a
 * bar of value / max. value (default 0) and max (default 100) are the text of an F64:
 * -D.DeD, or a text that is no number (nan, inf), which is not a wire error. The drawn part
 * is 0 to 1. It is 0 when max is 0 or less, when value is 0 or less, and when one of them is
 * not a finite number; it is 1 when value is over max (the table `progress` of wire-v1.json).
 */

/*
 * bar: size is a word of BARSIZE (ATTR string). hidden (presence: the static value "", or BOOL)
 * hides the bar of the screen.
 */

/*
 * tab: selected (presence: the static value "", or BOOL) marks the active tab.
 */

/*
 * Animation spec text (docs/MOBILE_ANIMATION_DESIGN.md 7): the value of data-boink-t, -in,
 * -out, -animate and -play, and of pose. `name=value` fields; a value is encoded as AnimSpec.encode
 * does (`%XX`); an unknown field is ignored. The parser is one C function for both hosts
 * (hostlib/anim/boink_anim.h).
 *
 *   keyframes duration=D delay=D easing=E [stagger=MS] [repeat=N|forever] [alternate=1] frames=F [always] [global]
 *   keyframes delay=D easing=spring(MASS,STIFFNESS,DAMPING) [stagger=MS] frames=F ...
 *   os android=SPEC ios=SPEC [always] [global]
 *   pose duration=D delay=D easing=E frames=100%25{...}
 *
 * E is linear, cubic-bezier(x1,y1,x2,y2) or spring(mass,stiffness,damping); a spring has no
 * duration (the play lasts its settling time) and only the frames 0% and 100%. F is
 * `T%25{DECLS}` for each frame, T 0 to 100; a declaration is opacity:N or transform:FN FN with
 * translate(dx,dy), shift(mx,my), scale(sx,sy), rotate(degrees), in this order. Only MobileAnim.flip
 * writes a shift; the hosts drop it outside animate: and log a line. A pose has one
 * frame, 100%, with opacity, translate, scale and rotate. stagger is written only when it is
 * not 0. os: each part is a spec of its own, encoded; the host plays the part of its OS; no
 * nesting. repeat (passes, a pass back counts one; not written for 1) and alternate (each second
 * pass plays back) are for data-boink-play: it starts with the node, also at the first mount, and
 * ends with it; no exit waits for it. The delay is once, before the first pass; in it and after the
 * last pass the node has its own state. The empty text of pose is no pose: the node goes back to its own state at once.
 */
#define BOINK_MOBILE_SPEC_KEYFRAMES "keyframes"
#define BOINK_MOBILE_SPEC_POSE "pose"
#define BOINK_MOBILE_SPEC_OS "os"
#define BOINK_MOBILE_SPEC_STAGGER "stagger"
#define BOINK_MOBILE_SPEC_REPEAT "repeat"
#define BOINK_MOBILE_SPEC_FOREVER "forever"
#define BOINK_MOBILE_SPEC_ALTERNATE "alternate"
#define BOINK_MOBILE_SPEC_ALWAYS "always"
#define BOINK_MOBILE_SPEC_GLOBAL "global"

/* The limits of a spec text: over one, the spec does not play. */
#define BOINK_MOBILE_ANIM_MAX_TEXT 65536u
#define BOINK_MOBILE_ANIM_MAX_FRAMES 64u
#define BOINK_MOBILE_ANIM_MAX_MS 600000u
/* The plays that one batch starts; a play over the limit goes to its end state at once. */
#define BOINK_MOBILE_ANIM_MAX_PLAYS 256u
/* The steps of a stagger in one record. */
#define BOINK_MOBILE_ANIM_MAX_STAGGER 20u

/* Motion: MobileAnim defaults; dx and dy in logical units. */
#define BOINK_MOBILE_ANIM_DURATION_MS 400u
#define BOINK_MOBILE_ANIM_DELAY_MS 0u
/* A pose: the default duration, in milliseconds. */
#define BOINK_MOBILE_ANIM_POSE_DURATION_MS 300u

#endif /* BOINK_MOBILE_H */
