; tests/parity/anim/anim_events.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and
; desktop runners with the same lines. Desktop work queue Q8, step A3: transition and
; animation events (Blitz patch 0037) reach the app's handlers through the router, as any DOM
; event. #a1's animationstart comes with the first resolve, its animationend after 1 s; #t1's
; transitionrun bubbles to #boxes; its transitionend comes when it completes, transitioncancel
; when it is reversed.
(test "Parity anim_events"
  (setup
    (app "tests/parity/anim/anim_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (advance 0)
    (expect-text (css "#log") "a1 start")
    (advance 1100)
    (expect-text (css "#log") "a1 start, a1 end")
    ; 1: the ended `forwards` animation of #a1 is still relevant (Web Animations 1 4.6.7: its
    ; fill is in effect; Q8e).
    (expect-animations (css "#boxes") 1 subtree)
    (click (css "#go"))
    (advance 0)
    (expect-text (css "#log") "a1 start, a1 end, run")
    (expect-animations (css "#t1") 1)
    ; 2: #t1 and the fill of #a1.
    (expect-animations (css "#boxes") 2 subtree)
    (expect-animations (css "#boxes") 0)
    (advance 1100)
    (expect-text (css "#log") "a1 start, a1 end, run, t1 end")
    (click (css "#go"))
    (advance 300)
    (click (css "#go"))
    (advance 0)
    (expect-text (css "#log") "a1 start, a1 end, run, t1 end, run, t1 cancel, run")
    ; Every event of the wrappers, with its event data (the property or animation name; Q8g).
    (expect-text (css "#all") "a1 animationstart fadein, a1 animationend fadein, t1 transitionrun opacity, t1 transitionstart opacity, t1 transitionend opacity, t1 transitionrun opacity, t1 transitionstart opacity, t1 transitioncancel opacity, t1 transitionrun opacity, t1 transitionstart opacity")
    (expect-law)))
