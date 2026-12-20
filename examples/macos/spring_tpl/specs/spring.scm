; MAA4b (docs/ANIMATION_DESIGN.md 4.7): the spring timing. `Card` has `transition:fly` with
; `y: 20` and `timing: Spring({ damping: 15 })`: a `CASpringAnimation` from rest (mass 1,
; stiffness 100, damping 15; underdamped, ζ 0.75). `expect-anim` samples the spring under the
; fake clock at times inside its settling (100 and 500 ms), where a cubic curve of any duration
; could not be past its end: at 500 ms the card has overshot its place (`dy` below 0). The end
; is read well after the settling time (2000 ms), which the Mac takes from `settlingDuration`
; and the Linux test host from the same spring's displacement.
; - Toggle: the card flies in, one spring play.
; - Toggle: it flies back out; the node stays until the spring settles.
;   A turn goes on from the drawn value (AN13, defect D3): the card flies in, a toggle at 200 ms
;   (6 points left) sends it out from 6, a toggle at 100 ms into that outro (14.03) brings it back
;   from 14. The old rule `p0 = 1 - p` is right for a symmetric curve only; a spring is not one.
; - Under Reduce Motion (`motion reduce`): no play, the card comes and goes at once.
(test "spring"
  (setup
    (app "examples/macos/spring_tpl/app.roc" macos))
  (steps
    (expect-absent (text "Card"))
    (click (role button :name "Toggle"))
    (expect-visible (text "Card"))
    (only macos
      (expect-appkit springPlay 1 1)
      (expect-anim (text "Card") "dy=20")
      (advance 100)
      (expect-anim (text "Card") "dy=14.04")
      (advance 400)
      (expect-anim (text "Card") "dy=-0.55")
      (advance 1500)
      (expect-anim (text "Card") "dy=0"))
    (click (role button :name "Toggle"))
    (only macos
      (expect-appkit springPlay 1 1)
      (expect-leaving 1)
      (advance 100)
      (expect-anim (text "Card") "dy=5.96")
      (advance 1900)
      (expect-leaving 0))
    (expect-absent (text "Card"))
    (click (role button :name "Toggle"))
    (only macos
      (advance 200)
      (expect-anim (text "Card") "dy=6"))
    (click (role button :name "Toggle"))
    (only macos
      (expect-leaving 1)
      (expect-anim (text "Card") "dy=6")
      (advance 100)
      (expect-anim (text "Card") "dy=14.03"))
    (click (role button :name "Toggle"))
    (only macos
      (expect-leaving 0)
      (expect-anim (text "Card") "dy=14.03")
      (advance 100)
      (expect-anim (text "Card") "dy=5.99")
      (advance 2000)
      (expect-anim (text "Card") "dy=0"))
    (click (role button :name "Toggle"))
    (only macos (advance 2000) (expect-leaving 0))
    (expect-absent (text "Card"))
    (only macos (motion reduce))
    (click (role button :name "Toggle"))
    (expect-visible (text "Card"))
    (only macos
      (expect-appkit springPlay 0 0)
      (expect-anim (text "Card") "dy=0"))
    (click (role button :name "Toggle"))
    (only macos (expect-leaving 0))
    (expect-absent (text "Card"))
    (expect-law)))
