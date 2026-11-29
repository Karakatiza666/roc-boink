; Converted from tests/desktop/queue/revive.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Desktop queue/revive"
  (setup
    (app "tests/desktop/queue/revive.roc")
    (hosts desktop))
  (steps
    (size 300 300)
    ; Step A5, the desktop half (docs/ANIMATION_DESIGN.md 8.4): revive.roc. A block's tasks stop
    ; when it starts to leave (the adapter's `onLeave`) and do not start again when it comes
    ; back; its task node is a subscription, so it starts again.
    (click (css "#toggle"))
    (advance 250)
    (wait 50)
    (expect-text (css "#count") "done 0, starts 1")
    (only desktop (host expect running 1))
    (click (css "#start"))
    (only desktop (host expect running 2))
    ; The leave: both tasks stop at once.
    (click (css "#toggle"))
    (expect-attr (css "#part") "data-leave" "")
    (only desktop (host expect running 0))
    (expect-subs 0)
    ; The part comes back while it leaves: the task node starts again, the handler's task not.
    (click (css "#toggle"))
    (expect-count (css "#part") 1)
    (expect-no-attr (css "#part") "data-leave")
    (expect-no-attr (css "#part") "inert")
    (wait 50)
    (only desktop (host expect running 1))
    (expect-subs 1)
    (expect-text (css "#count") "done 0, starts 2")
    (wait 400)
    (expect-text (css "#count") "done 0, starts 2")
    (only desktop (host expect running 1))
    (expect-animating false)
    (expect-law)
    ; A new task of the revived block runs to its end.
    (click (css "#start"))
    (wait 400)
    (expect-text (css "#count") "done 1, starts 2")
    (only desktop (host expect running 1))))
