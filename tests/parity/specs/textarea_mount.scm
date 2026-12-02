; DF2 (docs/BOINK_CONSOLIDATE.md): a bound textarea shows the model's value from its first
; layout, at the start, in an `{#if}` and in an `{#each}` that mount later, and after that as any
; field: typing writes the model, a model write shows in the field. `expect-visible` lays the page
; out first on both hosts (on Blitz a textarea's editor is made at its first layout, which is
; what the value must reach).
(test "DF2 a bound textarea's value at its first layout"
  (setup
    (app "tests/parity/textarea/app.roc")
    (hosts web blitz))
  (steps
    (expect-visible (css "#note"))
    (expect-value (css "#note") "hello\nworld")
    (expect-value (css "#row-a") "one")
    (click (css "#open"))
    (expect-visible (css "#late"))
    (expect-value (css "#late") "hello\nworld")
    (click (css "#add"))
    (expect-visible (css "#row-b"))
    (expect-value (css "#row-b") "two")
    (fill (css "#late") "bye")
    (expect-text (css "#text") "bye")
    (expect-value (css "#note") "bye")
    (fill (css "#row-b") "two!")
    (expect-value (css "#row-b") "two!")
    (click (css "#reset"))
    (expect-value (css "#note") "reset")
    (expect-value (css "#late") "reset")
    (expect-value (css "#row-a") "one")))
