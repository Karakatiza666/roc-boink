; Upstream's shaders.scm on Core Graphics (`renderer cg`): the surface reports `fallback` for
; each shader test (its `shader` event, which the app shows beside the tests) and draws Echo's
; marks and trail. This host has no Metal renderer yet, so it always falls back. Back on
; Scope, no stage has a source: the surface reports `none`.
(test "Visualizer: shaders"
  (setup
    (app "examples/macos/visualizer_tpl/app.roc" macos))
  (steps
    (select-option (role radiogroup :name "" :nth 0) "Shaders")
    (expect-visible (text "Shaders: not on this renderer, so the marks and the trail alone"))
    (expect-value (role radiogroup :name "" :nth 1) "Warp")
    (expect-attr (css "surface") "shader-params" "shift 0.1")
    (only macos
      (frame 100)
      (expect-scene (css "surface") "(fill adaptive:ff0000:ff0000 20.0,20.0 40.0,20.0 40.0,40.0 20.0,40.0 close) (stroke orange 2.0 240.0,36.0 271.9,42.0 291.2,71.0 283.0,104.8 255.0,121.3 226.9,116.0 208.8,98.0 202.2,73.3 211.7,46.3 close)"))
    (select-option (role radiogroup :name "" :nth 1) "Invert")
    (expect-attr (css "surface") "shader-warp" "")
    (expect-attr (css "surface") "background" "adaptive:000000:000000")
    (expect-visible (text "Shaders: not on this renderer, so the marks and the trail alone"))
    (select-option (role radiogroup :name "" :nth 1) "Param")
    (expect-attr (css "surface") "shader-params" "level @synthetic.level:1:0")
    (select-option (role radiogroup :name "" :nth 1) "Broken")
    (expect-visible (text "Shaders: not on this renderer, so the marks and the trail alone"))
    (select-option (role radiogroup :name "" :nth 0) "Scope")
    (select-option (role radiogroup :name "" :nth 0) "Shaders")
    (expect-visible (text "Shaders: not on this renderer, so the marks and the trail alone"))
    (expect-law)))
