; Controls over the canvas of a game on the Blitz host: a press beside them, on the layer with
; `pointer-events: none`, is on the canvas; one on the panel or on the button is not. The host's
; `drag` presses at a place of the element's box, whatever lies over it there.
(test "Hud: the pointer on a canvas and on the controls over it"
  (setup (app "tests/blitz/specs/hud.roc") (hosts blitz))
  (steps
    (only blitz
      (drag (css "#pic") 0.5 0.5 0.6 0.5)
      (expect-text (css "#seen") "game 1 panel 0 taps 0")
      (drag (css "#pic") 0.1 0.1 0.2 0.1)
      (expect-text (css "#seen") "game 1 panel 1 taps 0")
      (click (role button :name "Jump"))
      (expect-text (css "#seen") "game 1 panel 1 taps 1"))
    (expect-law)))
