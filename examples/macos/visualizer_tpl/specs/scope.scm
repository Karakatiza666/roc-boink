; Upstream's scope.scm (roc-native-macos examples/visualizer/tests/specs): the wave and the
; marker, moved on by their sources' steps, then the plot hidden, which takes the surface off
; the frame clock. Upstream checks the laid-out window (`expect-dump` with sizes) and pixels
; (`expect-probe`); here the checks are the surfaces on the frame clock and the last frame's
; scene in scene units (`expect-scene`, the same on the Linux test host and the Mac). A
; display-paced surface draws only at a frame of the controlled clock: none before the first.
(test "Visualizer: scope"
  (setup
    (app "examples/macos/visualizer_tpl/app.roc" macos))
  (steps
    (expect-visible (role button :name "Hide plot"))
    (only macos
      (expect-surfaces 1 1 0)
      (expect-scene (css "surface") "")
      (frame 100)
      (expect-surfaces 1 1 100)
      (expect-scene (css "surface") "(stroke green 3.0 0.0,80.0 80.0,37.6 160.0,20.0 240.0,37.6 320.0,80.0 400.0,122.4 480.0,140.0 560.0,122.4 640.0,80.0) (save) (transform 1.000 0.000 0.000 1.000 0.000 0.000) (fill adaptive:ffaa00:ffaa00 0.0,68.0 12.0,80.0 0.0,92.0 -12.0,80.0 0.0,68.0 close) (restore)")
      (screenshot "visualizer_tpl-scope.png")
      (step-source "synthetic.wave" 2)
      (step-source "synthetic.level" 2)
      (expect-scene (css "surface") "(stroke green 3.0 0.0,80.0 80.0,37.6 160.0,20.0 240.0,37.6 320.0,80.0 400.0,122.4 480.0,140.0 560.0,122.4 640.0,80.0) (save) (transform 1.000 0.000 0.000 1.000 0.000 0.000) (fill adaptive:ffaa00:ffaa00 0.0,68.0 12.0,80.0 0.0,92.0 -12.0,80.0 0.0,68.0 close) (restore)")
      (frame 100)
      (expect-scene (css "surface") "(stroke green 3.0 0.0,20.0 80.0,37.6 160.0,80.0 240.0,122.4 320.0,140.0 400.0,122.4 480.0,80.0 560.0,37.6 640.0,20.0) (save) (transform 1.000 0.000 0.000 1.000 160.000 0.000) (fill adaptive:ffaa00:ffaa00 0.0,68.0 12.0,80.0 0.0,92.0 -12.0,80.0 0.0,68.0 close) (restore)"))
    (click (role button :name "Hide plot"))
    (expect-visible (role button :name "Show plot"))
    (expect-count (css "surface") 0)
    (only macos
      (expect-surfaces 0 0 200)
      (frame 100)
      (expect-surfaces 0 0 300))
    (click (role button :name "Show plot"))
    (only macos
      (expect-surfaces 1 1 300)
      (expect-scene (css "surface") "")
      (frame 50)
      (expect-scene (css "surface") "(stroke green 3.0 0.0,20.0 80.0,37.6 160.0,80.0 240.0,122.4 320.0,140.0 400.0,122.4 480.0,80.0 560.0,37.6 640.0,20.0) (save) (transform 1.000 0.000 0.000 1.000 160.000 0.000) (fill adaptive:ffaa00:ffaa00 0.0,68.0 12.0,80.0 0.0,92.0 -12.0,80.0 0.0,68.0 close) (restore)"))
    (expect-law)))
