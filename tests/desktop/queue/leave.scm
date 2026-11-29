; Converted from tests/desktop/queue/leave.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Desktop queue/leave"
  (setup
    (app "tests/desktop/queue/leave.roc")
    (hosts desktop))
  (steps
    (size 300 300)
    ; Step A4, the desktop half (docs/ANIMATION_DESIGN.md 8.3): leave.roc. The render law is
    ; checked after every step, so leaving nodes and the phase attributes stay out of it.
    (click (css "#a"))
    (expect-count (css "#pa") 1)
    (expect-css (css "#pa") opacity "0")
    (expect-attr (css "#pa") "data-enter" "")
    (advance 250)
    (expect-css (css "#pa") opacity "1")
    (expect-no-attr (css "#pa") "data-transition")
    ; The intro's transitionend reached #outer.
    (expect-text (css "#ends") "1")
    (expect-animating false)
    ; The leave: a 200 ms fade, and an infinite animation under it, which does not hold it.
    (click (css "#a"))
    (expect-count (css "#pa") 1)
    (expect-attr (css "#pa") "data-leave" "")
    (expect-attr (css "#pa") "inert" "")
    (expect-animating true)
    (advance 100)
    (expect-css (css "#pa") opacity "0.5")
    (expect-law)
    (advance 150)
    (expect-count (css "#pa") 0)
    (expect-count (css "#spin") 0)
    (expect-animating false)
    ; The leave's transitionend reached no handler: the leaving block is inert.
    (expect-text (css "#ends") "1")
    ; A paused animation holds the leave until the 10 s guard.
    (click (css "#b"))
    (expect-count (css "#pb") 1)
    (click (css "#b"))
    (expect-count (css "#pb") 1)
    (advance 1000)
    (expect-count (css "#pb") 1)
    (expect-animating true)
    (advance 8900)
    (expect-count (css "#pb") 1)
    (advance 200)
    (expect-count (css "#pb") 0)
    (expect-animating false)
    ; A part with no mark of its own: the element with a global spec plays its intro and its
    ; outro when the part mounts and goes.
    (click (css "#g"))
    (expect-count (css "#gin") 1)
    (expect-css (css "#gin") opacity "0")
    (advance 250)
    (expect-css (css "#gin") opacity "1")
    (expect-text (css "#ends") "2")
    (click (css "#g"))
    (expect-count (css "#gin") 1)
    (advance 100)
    (expect-css (css "#gin") opacity "0.5")
    (advance 150)
    (expect-count (css "#pg") 0)
    (expect-text (css "#ends") "2")
    (expect-animating false)
    (expect-law)))
