; Upstream's echo.scm: Echo's marks drawn over the fading frames before them (its trail, a
; Core Graphics bitmap on the Mac: the screenshots show it), the trail cleared by Clear
; trail (a new `reset`), and the caption over the picture in the overlay. Upstream checks
; pixels (`expect-probe`); here the checks are the scene of the last frame and the overlay's
; children.
(test "Visualizer: echo"
  (setup
    (app "examples/macos/visualizer_tpl/app.roc" macos))
  (steps
    (select-option (role radiogroup :name "" :nth 0) "Echo")
    (expect-absent (text "Echo, echo, fading slow: the old light under the new."))
    (only macos
      (frame 100)
      (expect-surfaces 1 1 100)
      (expect-scene (css "surface") "(fill adaptive:ff0000:ff0000 20.0,20.0 40.0,20.0 40.0,40.0 20.0,40.0 close) (stroke orange 2.0 240.0,36.0 271.9,42.0 291.2,71.0 283.0,104.8 255.0,121.3 226.9,116.0 208.8,98.0 202.2,73.3 211.7,46.3 close)")
      (step-source "synthetic.wave" 1)
      (frame 100)
      (expect-scene (css "surface") "(fill adaptive:ff0000:ff0000 20.0,20.0 40.0,20.0 40.0,40.0 20.0,40.0 close) (stroke orange 2.0 240.0,30.3 273.4,40.2 288.9,71.4 278.1,102.0 253.1,116.0 227.7,113.8 206.8,99.2 196.7,72.4 208.1,42.0 close)")
      (screenshot "visualizer_tpl-echo.png"))
    (click (role button :name "Clear trail"))
    (expect-attr (css "surface") "reset" "1")
    (expect-attr (css "surface") "trail" "trail 100 1 0 100 0")
    (check (label "Caption"))
    (expect-visible (text "Echo, echo, fading slow: the old light under the new."))
    (only macos
      (frame 100)
      (expect-surfaces 1 1 300)
      (screenshot "visualizer_tpl-echo-caption.png"))
    (uncheck (label "Caption"))
    (expect-absent (text "Echo, echo, fading slow: the old light under the new."))
    (expect-law)))
