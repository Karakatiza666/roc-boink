; Converted from tests/dvui/scripts/tween_flip.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). E8e: FLIP on DVUI (tests/dvui/apps/tween_flip.roc): two
; keyed items 20 px high with `Dvui.animate_items(Tween.flip({ duration: 200, easing: Linear
; }))`. The headless host (dvui-test-engine) has no layout, so no place to move from: its
; lines check the list and that nothing plays; the `dvui` lines check the plays in the walk
; (dvui-test-walk, both layouts), on DVUI's frames of 100 ms.
(test "DVUI scripts/tween_flip"
  (setup
    (app "tests/dvui/apps/tween_flip.roc" dvui)
    (seed 0)
    (hosts dvui dvui-walk))
  (steps
    (expect-text (css "#items") "ab")
    ;
    ; Reverse: a goes down 20 px and b up 20 px; each is drawn at its old place first.
    (click (css "#reverse"))
    (expect-text (css "#items") "ba")
    (only dvui-walk
      (host expect tween ".a" "dy=-20 dx=0")
      (host expect tween ".b" "dy=20 dx=0")
      (host expect transitions 2))
    (advance 100)
    (only dvui-walk
      (host expect tween ".a" "dy=-10")
      (host expect tween ".b" "dy=10"))
    (advance 100)
    (only dvui dvui-walk
      (host expect tween ".a" "dy=0")
      (host expect tween ".b" "dy=0")
      (host expect transitions 0))
    ;
    ; A reverse in flight starts from where the item is drawn: a, 10 px below its place on
    ; the way up, goes down again by 10 px only.
    (click (css "#reverse"))
    (expect-text (css "#items") "ab")
    (advance 100)
    (only dvui-walk (host expect tween ".a" "dy=10"))
    (click (css "#reverse"))
    (expect-text (css "#items") "ba")
    (only dvui-walk (host expect tween ".a" "dy=-10"))
    (advance 100)
    (only dvui-walk (host expect tween ".a" "dy=-5"))
    (advance 100)
    (only dvui dvui-walk
      (host expect tween ".a" "dy=0")
      (host expect transitions 0)
      ;
      ; Reduced motion: the items move at once.
      (host motion reduce))
    (click (css "#reverse"))
    (expect-text (css "#items") "ab")
    (only dvui dvui-walk
      (host expect tween ".a" "dy=0")
      (host expect tween ".b" "dy=0")
      (host expect transitions 0)
      (host motion full))
    ;
    ; A leaving item stays in the flow (R5): b keeps its place while a fades out, then the
    ; list closes up at once.
    (click (css "#drop"))
    (only dvui dvui-walk
      (host expect leaving 1)
      (host expect tween ".b" "dy=0")
      (host expect tween ".a" "alpha=1"))
    (only dvui-walk (host expect transitions 1))
    (advance 100)
    (only dvui dvui-walk
      (host expect tween ".a" "alpha=0.5")
      (host expect tween ".b" "dy=0"))
    (advance 100)
    (expect-count (css ".a") 0)
    (only dvui dvui-walk
      (host expect leaving 0)
      (host expect tween ".b" "dy=0")
      (host expect transitions 0))
    (expect-law)))
