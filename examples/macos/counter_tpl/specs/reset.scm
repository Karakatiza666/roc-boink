; Upstream's reset.scm: Reset puts the count back to 0, whatever it was.
(test "reset"
  (setup
    (app "examples/macos/counter_tpl/app.roc" macos))
  (steps
    (click (role button :name "+"))
    (click (role button :name "+"))
    (expect-visible (text "2"))
    (click (role button :name "Reset"))
    (expect-visible (text "0"))
    (expect-no-attr (css "text") "color")
    (expect-writes 1)
    (expect-law)))
