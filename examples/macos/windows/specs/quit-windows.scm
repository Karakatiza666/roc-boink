; MS-W2 with MS-L1 (platforms/macos/engine/lifecycle.zig): a quit with two edited windows asks
; each one, the key window first, then the others in mount order. With "Save when quitting" both
; save, and the app ends; without it the first one keeps its text, and the quit stops there.
(test "Windows: a quit asks two edited windows, the key window first"
  (setup
    (app "examples/macos/windows/app.roc" macos))
  (steps
    (click (role button :name "New window"))
    (fill (label "Note 1 text") "One")
    (fill (label "Note") "Milk")
    (expect-attr (role window :name "Untitled") "edited" "true")
    (expect-attr (role window :name "Note 1") "edited" "true")
    (only macos
      (quit)
      (expect-quit canceled))
    (expect-visible (text "Note windows: 1. Quit order: note 1"))
    (check (role checkbox :name "Save when quitting"))
    (only macos
      (quit)
      (expect-quit done))
    (expect-visible (text "Note windows: 1. Quit order: note 1, note 1, main"))
    (expect-attr (role window :name "Note 1") "edited" "false")
    (expect-attr (role window :name "Untitled") "edited" "false")
    (expect-law)))
