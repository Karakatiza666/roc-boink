; The modal example (examples/modal_l3/app.roc; was tests/e2e/modal_test.roc): show_modal! opens
; the <dialog> as a real modal (only showModal makes it match :modal; the open attribute
; alone does not). close_modal! closes it, also when the update removed `open` first: the page
; is not inert after it (a click reaches #open), #open has the focus again, and the dialog
; opens again. Escape and a <form method="dialog"> close it with no handler of their own; the
; model follows the close event. `closed` counts the close events: one for each close, none for
; an open. On the web and Blitz runners with the same lines (DF6: Blitz patch 0064 gives Blitz
; the top layer, `:modal` and the dialog's form).
(test "modal: show_modal! opens a modal dialog, close_modal! closes it"
  (setup
    (app "examples/modal_l3/app.roc")
    (hosts web blitz))
  (steps
    (expect-absent (css "#prompt"))
    (click (css "#open"))
    (expect-visible (css "#prompt"))
    (expect-count (css "#confirm:modal") 1)
    (click (css "#yes"))
    (expect-absent (css "#prompt"))
    (expect-law)
    (click (css "#open"))
    (expect-visible (css "#prompt"))
    (expect-count (css "#confirm:modal") 1)
    (expect-text (css "#counts") "opened 2, confirmed 1, closed 1")
    (expect-law)
    (press "Escape")
    (expect-absent (css "#prompt"))
    (expect-text (css "#counts") "opened 2, confirmed 1, closed 2")
    (expect-law)
    (click (css "#open"))
    (expect-count (css "#confirm:modal") 1)
    (click (css "#keep"))
    (expect-absent (css "#prompt"))
    (expect-text (css "#counts") "opened 3, confirmed 1, closed 3")
    (expect-law)
    (click (css "#open"))
    (expect-count (css "#confirm:modal") 1)
    (click (css "#yes"))
    (expect-absent (css "#prompt"))
    (expect-count (css "#confirm:modal") 0)
    (expect-focused (css "#open"))
    (expect-text (css "#counts") "opened 4, confirmed 2, closed 4")
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
