; tests/parity/anim/anim_timing.txt as a spec (docs/BOINK_SPECS.md 6.5, SP3e), on the web and
; Blitz runners with the same lines. Desktop work queue Q8c: `until` moves the animation
; clock with the loop's time, at most MS (on the web: with the real time, as the Blitz
; harness; frames of 16 ms while a frame callback is pending).
; A smooth scroll (a fragment link under `scroll-behavior: smooth`, 300 ms) runs on real
; time on both: the Blitz driver waits for its end after the step that started it, the
; web runner's `expect-scroll` waits for the offsets to hold, as a claim; a wheel step waits
; until the offsets rest.
(test "Parity anim_timing: until moves the clock; scroll offsets after a jump and a wheel"
  (setup
    (app "tests/parity/anim/anim_web.roc")
    (bare)
    (hosts web blitz))
  (steps
    (size 200 300)
    (advance 1100)
    (expect-text (css "#log") "a1 start, a1 end")
    (click (css "#go"))
    (until 3000 (expect-css (css "#t1") opacity "1"))
    (until 3000 (expect-text (css "#log") "a1 start, a1 end, run, t1 end"))
    (expect-animating false)
    (click (css "#jump"))
    (expect-animating false)
    ; 948: the end of the document (`#end` is under 948 + 300); `#log` is two lines high, so no font changes it.
    (expect-scroll 0 948)
    (wheel (css "#spacer") -100)
    (expect-animating false)
    (expect-scroll 0 848)
    ; Every event of the wrappers, with its event data (the property or animation name; Q8g).
    (expect-text (css "#all") "a1 animationstart fadein, a1 animationend fadein, t1 transitionrun opacity, t1 transitionstart opacity, t1 transitionend opacity")
    (expect-law)))
