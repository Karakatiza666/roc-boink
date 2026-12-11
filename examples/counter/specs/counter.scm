; The counter (examples/counter/app.roc): two clicks up, one down. Each click
; calls the one hole and writes one text node; the render law holds.
; DVUI runs the same counter in its vocabulary (examples/counter/dvui.roc);
; `css "div"` matches its `row` (DVUI's CSS type aliases).
(test "Counter: two clicks up, one down"
  (setup
    (app "examples/counter/app.roc")
    (app "examples/counter/dvui.roc" dvui))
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
