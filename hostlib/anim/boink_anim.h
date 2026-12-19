/*
 * The animation specs of the mobile hosts (docs/MOBILE_ANIMATION_DESIGN.md 6 and 7).
 * Both functions are pure: no heap, no state, any thread. They never stop the process, for any
 * input, and never write past `cap`. `boink_anim_parse` works in 160 KiB of the caller's stack.
 */
#ifndef BOINK_ANIM_H
#define BOINK_ANIM_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Values of `os`. */
#define BOINK_ANIM_OS_ANDROID 0
#define BOINK_ANIM_OS_IOS 1

/* Parse the spec text `text` (len bytes, the wire text of a MobileAnim, UTF-8, at most 64 KiB; it
 * need not end with a zero byte) for the OS `os`. A spec with `os android=... ios=...` gives the
 * part of `os`.
 *
 * Result:
 *   above 0   the count of floats written to `out`: 10 + 9 * n (see below)
 *   0         the spec has no part for this OS: the author's choice, play nothing, no log
 *   below 0   the spec does not play; pass the result to `boink_anim_reason` for the log line
 *
 * `out` can be null when `cap` is 0. Nothing is written when the result is not above 0. A `cap` of
 * 604 holds every spec; with less, a long spec gives the reason -30 (no room).
 *
 * The floats of `out`:
 *   index   value
 *   0       flags: 1 always, 2 global, 4 spring, 8 pose, 16 alternate (the sum of those that are set)
 *   1       duration in ms (a spring: its settle time, at most 10001)
 *   2       delay in ms
 *   3       stagger in ms (0 when the text has none)
 *   4       repeat count; 0 is "forever"; 1 when the text has no `repeat`
 *   5..8    x1, y1, x2, y2 of the cubic Bezier (linear is 0, 0, 1, 1), or with flag 4 set:
 *           mass, stiffness, damping, 0
 *   9       n, the count of frames, 2 to 66
 *   10 +    n times 9 floats, in order of t: t (0 to 1), opacity, dx, dy, mx, my, sx, sy, rotate
 *
 * A frame always has all 8 fields; a field that the text does not set is the own state (opacity 1,
 * dx dy mx my 0, sx sy 1, rotate 0). The frames at t = 0 and t = 1 are always there: the parser
 * adds the own state where the text has no frame. A pose has the frames 0 and 1 only. Limits of
 * the parser: 64 frames in the text, 600000 ms for a duration, a delay and a stagger, numbers
 * within 1e9, Bezier x1 and x2 from 0 to 1, repeat up to 1000000.
 *
 * `repeat` and `alternate` are read on `keyframes` and `pose` texts; a host that does not play
 * them for a kind logs one line and plays once.
 */
int32_t boink_anim_parse(const uint8_t *text, size_t len, uint32_t os, float *out, uint32_t cap);

/* The log text for a result of `boink_anim_parse` that is 0 or below: a fixed ASCII string with a
 * zero byte at its end, valid for ever, never null. 0 gives "" and a code that is not in the list
 * gives "an unknown reason". The codes:
 *
 *   code  text
 *   -1  an empty spec
 *   -2  an unknown kind (keyframes, pose, os)
 *   -3  a bad duration or delay
 *   -4  a bad stagger
 *   -5  a bad spring (spring(mass,stiffness,damping))
 *   -6  a spring takes a positive mass and stiffness and a damping of 0 or more
 *   -7  an unknown easing (linear or cubic-bezier(x1,y1,x2,y2))
 *   -8  no frames=
 *   -9  no frames
 *  -10  a frame without %
 *  -11  a bad frame time
 *  -12  a frame without {
 *  -13  a frame without }
 *  -14  a declaration without :
 *  -15  a bad number
 *  -16  a bad translate
 *  -17  a bad shift
 *  -18  a bad scale
 *  -19  a bad rotate
 *  -20  an unknown transform function (translate, shift, scale, rotate)
 *  -21  an unknown property (opacity, transform)
 *  -22  frames out of order
 *  -23  more than 64 frames
 *  -24  a spring plays between two states: frames 0% and 100% only
 *  -25  a pose has one frame, 100%
 *  -26  longer than 64 KB
 *  -27  a bad repeat (repeat=N or forever, alternate=1)
 *  -28  text that is not UTF-8
 *  -29  a % without two hex digits
 *  -30  the output list is too small
 *  -31  an unknown OS
 *  -32  no memory for the parse
 */
const char *boink_anim_reason(int32_t code);

#ifdef __cplusplus
}
#endif

#endif
