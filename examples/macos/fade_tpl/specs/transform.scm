; The signs the ratios of fade.scm cannot see (step M16), read from the layer's `presentation()`
; on the Mac. The Linux test host has no layer geometry: it fails the first `m12` step with that
; reason (transform.linux.verdict).
; - rotation: `rotate(90)` turns clockwise on screen, as in CSS: `m12=1 m21=-1` at the start (the
;   terms of CSS `matrix(a b c d e f)` in a plane with y down), 45 degrees half way, none at
;   the end. A flipped sign (counterclockwise) reads `m12=-1 m21=1`;
; - FLIP: `rotate` moves c before a and b. A row plays from its old place: c moved up two rows,
;   so it starts below its new place (`fy=1`, on screen, y down); a and b moved down one row, so
;   they start above theirs (`fy=-1`). The offset is in multiples of the row's own delta, so the
;   sign is the direction, and it ends at 0.
(test "Fade: the rotation turns clockwise, a FLIP plays from the old place"
  (setup
    (app "examples/macos/fade_tpl/app.roc" macos))
  (steps
    (click (role button :name "turn"))
    (only macos
      (expect-anim (text "turned") "rotate=90 m12=1 m21=-1")
      (advance 100)
      (expect-anim (text "turned") "rotate=45 m12=0.71 m21=-0.71")
      (advance 100)
      (expect-anim (text "turned") "rotate=0 m12=0 m21=0"))
    (click (role button :name "rotate"))
    (only macos
      (expect-anim (text "c") "fy=1")
      (expect-anim (text "a") "fy=-1")
      (expect-anim (text "b") "fy=-1")
      (advance 100)
      (expect-anim (text "c") "fy=0.5")
      (expect-anim (text "a") "fy=-0.5")
      (advance 100)
      (expect-anim (text "c") "fy=0")
      (expect-anim (text "a") "fy=0"))
    (expect-law)))
