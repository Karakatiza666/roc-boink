; The source `audio.level` (design 0010, MV-SV32): the dot of the Level mode stands at
; 20 + 320 * level. The test host captures nothing, so the level is 0.5 while the engine holds
; an audio capture, and 0 without one. `Quiet` and another mode close the capture.
(test "Visualizer: level"
  (setup
    (app "examples/macos/visualizer/app.roc" macos))
  (steps
    (select-option (role radiogroup :name "" :nth 0) "Level")
    (only macos
      (frame 100)
      (expect-scene (css "surface") "(save) (transform 1.000 0.000 0.000 1.000 20.000 80.000) (fill adaptive:ffaa00:ffaa00 0.0,-12.0 12.0,0.0 0.0,12.0 -12.0,0.0 0.0,-12.0 close) (restore)"))
    (click (role button :name "Listen"))
    (expect-host "media open audio")
    (only macos
      (frame 100)
      (expect-scene (css "surface") "(save) (transform 1.000 0.000 0.000 1.000 180.000 80.000) (fill adaptive:ffaa00:ffaa00 0.0,-12.0 12.0,0.0 0.0,12.0 -12.0,0.0 0.0,-12.0 close) (restore)"))
    (click (role button :name "Quiet"))
    (expect-host "media close 1")
    (only macos
      (frame 100)
      (expect-scene (css "surface") "(save) (transform 1.000 0.000 0.000 1.000 20.000 80.000) (fill adaptive:ffaa00:ffaa00 0.0,-12.0 12.0,0.0 0.0,12.0 -12.0,0.0 0.0,-12.0 close) (restore)"))
    (click (role button :name "Listen"))
    (expect-host "media open audio")
    (select-option (role radiogroup :name "" :nth 0) "Scope")
    (expect-host "media close 2")
    (expect-law)))
