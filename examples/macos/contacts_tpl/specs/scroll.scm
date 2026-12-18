; WN5 on the Mac: `ctx.scroll_to!` with an index, and scroll anchoring. The steps with a layout are Mac
; only: the Linux test host has no table, so it keeps the rows it mounts and the status text of the
; first row in view is the Mac's. Row 501 at the top (Index 500, Start): the first row in view is the
; 501st. Row 4 if out of sight (Index 3, Nearest): the row is above the view, so it comes to the top;
; the same again moves nothing (the row is in sight). A contact added at the top is a write above the
; first row in view: the table keeps that row where it is on the screen (the LAZY record's shift), so
; the first row in view is the 502nd of 10001 and not the 501st. The Linux test host has no anchoring:
; its golden is scroll.linux.verdict, which ends at that step. The first step waits for the status
; text of the whole list: the host reports the rows in sight on the run loop pass after the first
; layout, and the runner passes the run loop after each step, so the text with the first row in view
; is there from step 2 on.
(test "contacts: scroll_to! with an index, nearest, and scroll anchoring on an insert above"
  (setup
    (app "examples/macos/contacts_tpl/app.roc" macos))
  (steps
    (expect-visible (text "10000 of 10000 contacts"))
    (expect-visible (text "From row 1 of 10000"))
    (only macos (click (role button :name "Row 501 at the top")))
    (only macos (expect-visible (text "From row 501 of 10000")))
    (only macos (click (role button :name "Row 4 if out of sight")))
    (only macos (expect-visible (text "From row 4 of 10000")))
    (only macos (click (role button :name "Row 4 if out of sight")))
    (only macos (expect-visible (text "From row 4 of 10000")))
    (only macos (click (role button :name "Row 501 at the top")))
    (only macos (expect-visible (text "From row 501 of 10000")))
    (only macos (click (role button :name "Add a contact at the top")))
    (only macos (expect-visible (text "From row 502 of 10001")))
    (expect-law)))
