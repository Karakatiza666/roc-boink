; Upstream's increment.scm (roc-native-macos examples/counter/tests/specs): each click is one
; engine turn: three up and one down leave 2. Upstream ends on an `expect-dump` of the laid-out
; window (sizes); the runner here dumps the tree on stderr (`dump`, structure only) and checks
; the number and its look by attribute.
(test "increment"
  (setup
    (app "examples/macos/counter_tpl/app.roc" macos))
  (steps
    (expect-visible (text "0"))
    (click (role button :name "+"))
    (click (role button :name "+"))
    (click (role button :name "+"))
    (click (role button :name "-"))
    (expect-visible (text "2"))
    (expect-absent (text "0"))
    (expect-attr (css "text") "text-style" "large-title")
    (expect-attr (css "text") "design" "monospaced-digits")
    (expect-count (css "button") 3)
    (only macos (dump))))
