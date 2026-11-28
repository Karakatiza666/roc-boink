; Upstream's ranges.scm: sliders keep their value inside their range. One dragged past its low
; end stops there, one with a wide range takes a value far up it, and one dragged past its high
; end stops at the top (the progress bar under the level slider follows it). `slide` sets the
; NSSlider (which clamps) and sends the value it holds (the Linux test host clamps to `min` and
; `max` itself).
(test "Gallery: ranges"
  (setup
    (app "examples/macos/gallery_tpl/app.roc" macos))
  (steps
    (expect-value (role slider :name "" :nth 1) "-6")
    (expect-visible (text "-6"))
    (expect-value (role slider :name "" :nth 2) "200")
    (expect-visible (text "200"))
    (only macos (slide (role slider :name "" :nth 1) -13))
    (only macos (slide (role slider :name "" :nth 2) 750))
    (expect-text (text "-12") "-12")
    (expect-value (role slider :name "" :nth 1) "-12")
    (expect-value (role slider :name "" :nth 2) "750")
    (expect-visible (text "750"))
    (only macos (slide (role slider :name "" :nth 0) 130))
    (expect-value (role slider :name "" :nth 0) "100")
    (expect-attr (role progressbar :name "" :nth 0) "value" "100")
    (only macos (slide (role slider :name "" :nth 0) 25))
    (expect-visible (text "25"))
    (expect-attr (role progressbar :name "" :nth 0) "value" "25")
    (expect-law)))
