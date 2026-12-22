; K6: the DVUI host plays `play:` (tests/dvui/apps/play.roc; docs/KEYFRAMES_DESIGN.md 2).
; A loop begins with its node, also at the first mount, and ends with it. It is a layer of
; its own: an intro and an outro do not stop it. After the last pass of a finite one no play
; runs, so the window sleeps. Headless on the simulation's clock, in the walk on DVUI's
; frames, 100 ms each.
(test "DVUI scripts/play"
  (setup
    (app "tests/dvui/apps/play.roc" dvui)
    (seed 0)
    (hosts dvui dvui-walk))
  (steps
    (expect-count (css "#first") 1)
    (only dvui dvui-walk (host expect transitions 1))
    ;
    ; A loop and an intro: the alpha of the intro, the offset of the loop (400 ms, from dx 8).
    (click (css "#both_btn"))
    (only dvui dvui-walk
      (host expect tween "#both" "alpha=0 dx=8")
      (host expect transitions 3))
    (advance 100)
    (only dvui dvui-walk (host expect tween "#both" "alpha=0.5 dx=6"))
    (advance 100)
    (only dvui dvui-walk
      (host expect tween "#both" "alpha=1 dx=4")
      (host expect transitions 2))
    ; The second pass of the loop.
    (advance 300)
    (only dvui dvui-walk (host expect tween "#both" "alpha=1 dx=6"))
    ; The leaving node goes on with its loop, and the exit does not wait for it.
    (click (css "#both_btn"))
    (only dvui dvui-walk
      (host expect leaving 1)
      (host expect tween "#both" "alpha=1 dx=6"))
    (advance 100)
    (only dvui dvui-walk (host expect tween "#both" "alpha=0.5 dx=4"))
    (expect-law)
    (advance 100)
    (expect-count (css "#both") 0)
    (only dvui dvui-walk
      (host expect leaving 0)
      (host expect transitions 1))
    ;
    ; Three passes after a delay of 100 ms: in the delay the own state, then the own state
    ; at the end, and only the first label is left in the player.
    (click (css "#finite_btn"))
    (only dvui dvui-walk
      (host expect tween "#finite" "alpha=1")
      (host expect transitions 2))
    (advance 200)
    (only dvui dvui-walk (host expect tween "#finite" "alpha=0.5"))
    (advance 200)
    (only dvui dvui-walk (host expect tween "#finite" "alpha=0.5"))
    (advance 200)
    (only dvui dvui-walk (host expect tween "#finite" "alpha=0.5"))
    (advance 100)
    (only dvui dvui-walk
      (host expect tween "#finite" "alpha=1")
      (host expect transitions 1))
    (advance 100)
    (only dvui dvui-walk
      (host expect tween "#finite" "alpha=1")
      (host expect transitions 1))
    ;
    ; Reduced motion: the loop without `always` stops, the one with it plays.
    (only dvui dvui-walk (host motion reduce))
    (click (css "#calm_btn"))
    (only dvui dvui-walk
      (host expect tween "#first" "alpha=1")
      (host expect tween "#calm" "alpha=0")
      (host expect transitions 1))
    (advance 100)
    (only dvui dvui-walk
      (host expect tween "#calm" "alpha=0.5")
      ; Off again: the forever loop starts at pass 1.
      (host motion full))
    (only dvui dvui-walk (host expect transitions 2))
    (click (css "#calm_btn"))
    (expect-count (css "#calm") 0)
    (only dvui dvui-walk
      (host expect transitions 1)
      (host checks "<label> data-boink-play: a play of 0 ms is not played (\"tween duration=0 delay=0 easing=linear repeat=forever frames=0%25{alpha:0}\")"))
    (click (css "#zero_btn"))
    (only dvui dvui-walk (host expect transitions 1))
    (expect-law)))
