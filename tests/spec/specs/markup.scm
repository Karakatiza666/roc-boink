; Void and raw text elements (docs/RECIPES.md, "XSS"): tests/spec/markup. Void and raw text go
; by the ASCII-lowercased tag, in HTML only. Each `expect-law` compares the page (the engine and
; the host's reader) with the static render (`View.render`) on every row of
; hostlib/test/markup.txt, its text static and from the model; no text makes an element; a raw
; `STYLE` is read as it is in each place where it is HTML. The Blitz driver also checks the law
; after every step.
(test "markup: void and raw text by the lowercased tag, in HTML only"
  (setup
    (app "tests/spec/markup/app.roc")
    (hosts web blitz))
  (steps
    (expect-law)
    ; `#one`, in HTML only, so that a `style` read raw in `svg` is not told here.
    (click (css "#show-one"))
    (expect-law)
    (expect-count (css "#one > *") 3)
    ; `#fx` next, its effects before any law with it on the page: a `style` in `svg` that the
    ; host reads raw is told by what the page shows, not by the law.
    (click (css "#show-fx"))
    (expect-absent (css "#fx-html > i"))
    (expect-absent (css "#fx-fo > i"))
    (expect-absent (css "#fx-mtext > i"))
    (expect-absent (css "#fx-svg > i"))
    (expect-law)
    (expect-count (css "#fx p") 4)
    (click (css "#show-rows"))
    (expect-law)
    (expect-count (css "#rows > .row") 28)
    (expect-count (css "#rows .void") 14)
    (expect-count (css "#rows .void:empty") 14)
    (expect-count (css "#rows b, #rows i") 0)
    ; The model writes `y` in every hole, then the row's text again.
    (click (css "#flip"))
    (expect-law)
    (expect-count (css "#rows .void:empty") 14)
    (expect-count (css "#rows b, #rows i") 0)
    (click (css "#flip"))
    (expect-law)
    (expect-count (css "#rows .void:empty") 14)
    (expect-count (css "#rows b, #rows i") 0)))
