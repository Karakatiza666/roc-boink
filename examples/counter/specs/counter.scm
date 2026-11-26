; The counter (examples/counter.roc): two clicks up, one down. Each click
; calls the one hole and writes one text node; the render law holds.
(test "Counter: two clicks up, one down"
  (setup (app "examples/counter.roc"))
  (steps
    (expect-text (css "div") "+0-")
    (click (role button :name "+"))
    (expect-calls 1)
    (expect-writes 1)
    (click (role button :name "+"))
    (expect-text (css "div") "+2-")
    (click (role button :name "-"))
    (expect-text (css "div") "+1-")
    (expect-writes 1)
    (expect-count (role button :name "-") 1)
    (expect-law)))
