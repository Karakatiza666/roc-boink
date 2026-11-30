; Upstream's bands.scm: the bars follow the series, the amber marker reads one element of it,
; and the red marker reads past the end of the series and stays in place; the stroke's width
; reads `synthetic.level`. The scene of the last frame after each step of the source.
(test "Visualizer: bands"
  (setup
    (app "examples/macos/visualizer_tpl/app.roc" macos))
  (steps
    (select-option (role radiogroup :name "" :nth 0) "Bands")
    (only macos
      (frame 100)
      (expect-surfaces 1 1 100)
      (expect-scene (css "surface") "(fill green 2.0,140.0 38.0,140.0 38.0,80.0 2.0,80.0 close 42.0,140.0 78.0,140.0 78.0,37.6 42.0,37.6 close 82.0,140.0 118.0,140.0 118.0,20.0 82.0,20.0 close 122.0,140.0 158.0,140.0 158.0,37.6 122.0,37.6 close 162.0,140.0 198.0,140.0 198.0,80.0 162.0,80.0 close 202.0,140.0 238.0,140.0 238.0,122.4 202.0,122.4 close 242.0,140.0 278.0,140.0 278.0,140.0 242.0,140.0 close 282.0,140.0 318.0,140.0 318.0,122.4 282.0,122.4 close 322.0,140.0 358.0,140.0 358.0,80.0 322.0,80.0 close) (save) (transform 1.000 0.000 0.000 1.000 100.000 20.000) (fill adaptive:ffaa00:ffaa00 0.0,-8.0 8.0,0.0 0.0,8.0 -8.0,0.0 0.0,-8.0 close) (restore) (save) (transform 1.000 0.000 0.000 1.000 380.000 80.000) (fill adaptive:ff0000:ff0000 -8.0,-8.0 8.0,-8.0 8.0,8.0 -8.0,8.0 close) (restore) (stroke orange 1.0 0.0,150.0 360.0,150.0)")
      (screenshot "visualizer_tpl-bands.png")
      (step-source "synthetic.wave" 2)
      (step-source "synthetic.level" 4)
      (frame 100)
      (expect-surfaces 1 1 200)
      (expect-scene (css "surface") "(fill green 2.0,140.0 38.0,140.0 38.0,20.0 2.0,20.0 close 42.0,140.0 78.0,140.0 78.0,37.6 42.0,37.6 close 82.0,140.0 118.0,140.0 118.0,80.0 82.0,80.0 close 122.0,140.0 158.0,140.0 158.0,122.4 122.0,122.4 close 162.0,140.0 198.0,140.0 198.0,140.0 162.0,140.0 close 202.0,140.0 238.0,140.0 238.0,122.4 202.0,122.4 close 242.0,140.0 278.0,140.0 278.0,80.0 242.0,80.0 close 282.0,140.0 318.0,140.0 318.0,37.6 282.0,37.6 close 322.0,140.0 358.0,140.0 358.0,20.0 322.0,20.0 close) (save) (transform 1.000 0.000 0.000 1.000 100.000 80.000) (fill adaptive:ffaa00:ffaa00 0.0,-8.0 8.0,0.0 0.0,8.0 -8.0,0.0 0.0,-8.0 close) (restore) (save) (transform 1.000 0.000 0.000 1.000 380.000 80.000) (fill adaptive:ff0000:ff0000 -8.0,-8.0 8.0,-8.0 8.0,8.0 -8.0,8.0 close) (restore) (stroke orange 9.0 0.0,150.0 360.0,150.0)"))
    (expect-law)))
