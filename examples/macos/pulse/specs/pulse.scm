; K5 (docs/KEYFRAMES_DESIGN.md 1.2, 2): `play:` on macOS, additive layer animations that Core
; Animation repeats, read on the fake clock.
; - `Loading` (fade, 800 ms, forever, alternate) plays from the first mount: at 1000 ms it is in
;   its pass back (0.75).
; - `Thrice` (fade, 100 ms, delay 20, repeat 3, alternate): the delay is once and has the own
;   state; at 310 ms after the delay the third pass is over. With `autoreverses` a repeat count of
;   Core Animation is a pass and its pass back, so the host gives 1.5: a count of 3 would still
;   play here (0.9).
; - Its `out:` does not wait for the loop.
; - Reduce Motion: `Loading` stops (its own state), `Always` goes on, a new `Thrice` does not
;   start. When it goes off, `Loading` starts again at its first pass.
(test "pulse"
  (setup
    (app "examples/macos/pulse/app.roc" macos))
  (steps
    (expect-visible (text "Loading"))
    (only macos
      (expect-anim (text "Loading") "opacity=0")
      (advance 200)
      (expect-anim (text "Loading") "opacity=0.25")
      (advance 800)
      (expect-anim (text "Loading") "opacity=0.75"))
    (click (role button :name "Toggle"))
    (expect-visible (text "Thrice"))
    (only macos
      (expect-appkit playStart 1 1)
      (expect-anim (text "Thrice") "opacity=1")
      (advance 30)
      (expect-anim (text "Thrice") "opacity=0.1")
      (advance 100)
      (expect-anim (text "Thrice") "opacity=0.9")
      (advance 200)
      (expect-anim (text "Thrice") "opacity=1"))
    (click (role button :name "Toggle"))
    (only macos
      (expect-leaving 1)
      (advance 200)
      (expect-leaving 0))
    (expect-absent (text "Thrice"))
    (only macos
      (motion reduce)
      (expect-anim (text "Loading") "opacity=1")
      (expect-anim (text "Always") "opacity=0.55"))
    (click (role button :name "Toggle"))
    (expect-visible (text "Thrice"))
    (only macos
      (expect-appkit playStart 0 0)
      (expect-anim (text "Thrice") "opacity=1"))
    (click (role button :name "Toggle"))
    (only macos (advance 200))
    (expect-absent (text "Thrice"))
    (only macos
      (motion no-preference)
      (expect-anim (text "Loading") "opacity=0")
      (advance 400)
      (expect-anim (text "Loading") "opacity=0.5"))
    (expect-law)))
