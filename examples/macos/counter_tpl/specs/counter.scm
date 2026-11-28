; The counter of examples/counter/specs/counter.scm on the macOS template (examples/macos/
; counter_tpl): two clicks up, one down. Each click calls the one hole and writes one text
; node; the convention check passes. The macOS tree has no `div` (the `css` locator names an
; element: `text` is the number, `vstack` and `hstack` the stacks), so the number is its own
; element and the spec reads it with `css "text"`.
(test "Counter: two clicks up, one down"
  (setup
    (app "examples/macos/counter_tpl/app.roc" macos))
  (steps
    (expect-text (css "text") "0")
    (click (role button :name "+"))
    (expect-calls 1)
    (expect-writes 1)
    (click (role button :name "+"))
    (expect-text (css "text") "2")
    (click (role button :name "-"))
    (expect-text (css "text") "1")
    (expect-writes 1)
    (expect-count (role button :name "-") 1)
    (expect-law)))
