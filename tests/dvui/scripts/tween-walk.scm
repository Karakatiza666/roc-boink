; Converted from tests/dvui/scripts/tween-walk.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). E8c in the DVUI walk only (dvui-test-walk): what the draw
; does with the values of tween.txt (the wrapper box moves the node by dy; alpha in the style
; facts), and the walk time with 100 playing items against the same 100 with no play.
(test "DVUI scripts/tween-walk"
  (setup
    (app "tests/dvui/apps/tween.roc" dvui)
    (seed 0)
    (hosts dvui-walk))
  (steps
    (click (css "#fly_btn"))
    (advance 100)
    (only dvui-walk
      (host expect tween "#fly" "alpha=0.875 dy=2.5")
      (host expect styles "tests/dvui/goldens/tween-fly.styles")
      (host expect rects "tests/dvui/goldens/tween-fly.rects"))
    (advance 100)
    (only dvui-walk
      (host expect transitions 0)
      (host expect rects "tests/dvui/goldens/tween-fly-end.rects")
      ;
      ; Walk time: 100 items with an intro (60 s), the plays against no plays (reduced motion);
      ; the fastest frame of each bench (the least noise from other load).
      (host motion reduce))
    (click (css "#fill"))
    (only dvui-walk
      (host expect transitions 0)
      (host bench 100)
      (host motion full))
    (click (css "#clear"))
    (click (css "#fill"))
    (only dvui-walk
      (host expect transitions 100)
      (host bench 100)
      (host expect walk_ratio "1.2"))
    (click (css "#clear"))))
