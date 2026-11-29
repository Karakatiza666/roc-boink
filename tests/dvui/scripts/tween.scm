; Converted from tests/dvui/scripts/tween.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). E8c: the DVUI host plays dvui.Tween specs
; (tests/dvui/apps/tween.roc). Headless (dvui-test-engine) the plays run on the simulation's
; clock; in the walk (dvui-test-walk) on DVUI's frames, 100 ms each: `advance` moves both. A
; play begins at the first tick after the step that started it. One part per kind, revival
; once.  fade both ways (Dvui.in_out), 200 ms, linear: in from alpha 0.
(test "DVUI scripts/tween"
  (setup
    (app "tests/dvui/apps/tween.roc" dvui)
    (seed 0)
    (hosts dvui dvui-walk))
  (steps
    (click (css "#fade_btn"))
    (expect-count (css "#box") 1)
    (only dvui dvui-walk
      (host expect tween "#box" "alpha=0")
      (host expect transitions 1))
    (advance 100)
    (only dvui dvui-walk (host expect tween "#box" "alpha=0.5"))
    (advance 100)
    (only dvui dvui-walk
      (host expect tween "#box" "alpha=1")
      (host expect transitions 0))
    ; The outro: the node stays, leaving (drawn, not in the render law), from its own state.
    (click (css "#fade_btn"))
    (expect-count (css "#box") 1)
    (only dvui dvui-walk
      (host expect leaving 1)
      (host expect tween "#box" "alpha=1"))
    (advance 100)
    (only dvui dvui-walk (host expect tween "#box" "alpha=0.5"))
    (expect-law)
    (advance 100)
    (expect-count (css "#box") 0)
    (only dvui dvui-walk
      (host expect leaving 0)
      (host expect transitions 0))
    ;
    ; Revival: shown again half way out, the same node comes back from where it is.
    (click (css "#fade_btn"))
    (advance 200)
    (click (css "#fade_btn"))
    (advance 100)
    (only dvui dvui-walk
      (host expect tween "#box" "alpha=0.5")
      (host mark "#box"))
    (click (css "#fade_btn"))
    (only dvui dvui-walk
      (host expect leaving 0)
      (host expect kept "#box")
      (host expect tween "#box" "alpha=0.5"))
    (advance 100)
    (only dvui dvui-walk
      (host expect tween "#box" "alpha=1")
      (host expect transitions 0))
    ;
    ; fly in: 200 ms, outCubic, y 20; at 100 ms dy = 20 * (1 - outCubic(0.5)) = 2.5.
    (click (css "#fly_btn"))
    (only dvui dvui-walk (host expect tween "#fly" "alpha=0 dy=20"))
    (advance 100)
    (only dvui dvui-walk (host expect tween "#fly" "alpha=0.875 dy=2.5 dx=0"))
    (advance 100)
    (only dvui dvui-walk (host expect tween "#fly" "alpha=1 dy=0"))
    ; An intro only: it goes at once.
    (click (css "#fly_btn"))
    (expect-count (css "#fly") 0)
    (only dvui dvui-walk (host expect leaving 0))
    ;
    ; slide in: the height from 0, linear.
    (click (css "#slide_btn"))
    (only dvui dvui-walk (host expect tween "#slide" "height=0 width=1"))
    (advance 100)
    (only dvui dvui-walk (host expect tween "#slide" "height=0.5"))
    (advance 100)
    (only dvui dvui-walk (host expect tween "#slide" "height=1"))
    ;
    ; custom: 26 samples of dx = 8 u, linear between them.
    (click (css "#custom_btn"))
    (only dvui dvui-walk (host expect tween "#custom" "dx=8"))
    (advance 100)
    (only dvui dvui-walk (host expect tween "#custom" "dx=4"))
    (advance 100)
    (only dvui dvui-walk
      (host expect tween "#custom" "dx=0")
      (host expect transitions 0))
    ;
    ; A global intro inside a part that mounts with its parent plays when the parent comes.
    (click (css "#outer_btn"))
    (only dvui dvui-walk (host expect tween "#inner" "alpha=0"))
    (advance 100)
    (only dvui dvui-walk (host expect tween "#inner" "alpha=0.5"))
    (advance 100)
    (only dvui dvui-walk
      (host expect transitions 0)
      ;
      ; Reduced motion: no play, a leave at once; a spec with `always` still plays.
      (host motion reduce))
    (click (css "#fade_btn"))
    (only dvui dvui-walk
      (host expect transitions 0)
      (host expect leaving 0))
    (expect-count (css "#box") 0)
    (click (css "#fade_btn"))
    (expect-count (css "#box") 1)
    (only dvui dvui-walk
      (host expect tween "#box" "alpha=1")
      (host expect transitions 0))
    (click (css "#always_btn"))
    (only dvui dvui-walk (host expect tween "#always" "alpha=0"))
    (advance 200)
    (only dvui dvui-walk (host expect tween "#always" "alpha=1"))
    (click (css "#always_btn"))
    (only dvui dvui-walk (host expect leaving 1))
    (advance 100)
    (only dvui dvui-walk (host expect tween "#always" "alpha=0.5"))
    (advance 100)
    (expect-count (css "#always") 0)
    (only dvui dvui-walk
      (host motion full)
      ;
      ; A spec that does not play: a check line when its template first mounts; no play.
      (host checks "<label> data-boink-in: no frames=, it does not play (\"tween duration=200\")"))
    (click (css "#bad_btn"))
    (expect-count (css "#bad") 1)
    (only dvui dvui-walk (host expect transitions 0))
    (expect-law)))
