; The editable label (MC-S11): a click opens the edit, Return commits it once, Escape drops
; it, the focus leaving commits it, a locked one opens none, and a changed draft that goes with
; its label is offered on the recovery sheet.
(test "Controls: editable text"
  (setup
    (app "examples/macos/controls/app.roc" macos))
  (steps
    (click (label "Title"))
    (fill (label "Title") "Roadmap")
    (expect-value (label "Title") "Roadmap")
    (expect-visible (text "Title is Plan"))
    (press "Enter")
    (expect-visible (text "Title is Roadmap"))
    (click (label "Title"))
    (fill (label "Title") "Dropped")
    (press "Escape")
    (expect-value (label "Title") "Roadmap")
    (expect-visible (text "Title is Roadmap"))
    (click (label "Title"))
    (fill (label "Title") "Left")
    (focus (role textbox :name "Code"))
    (expect-visible (text "Title is Left"))
    (click (label "Locked"))
    (expect-value (label "Locked") "Fixed")
    (click (label "Title"))
    (fill (label "Title") "Unsaved")
    (click (role button :name "Toggle the title"))
    (expect-absent (label "Title"))
    (only macos (expect-visible (label "The text that you were editing is no longer in the window.")))
    (only macos (click (label "Discard")))
    (expect-visible (text "Title is Left"))
    (expect-law)))
