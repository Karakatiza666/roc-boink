; The token field (MC-S11): `value` is a list of tokens, a change sends the whole list, a
; comma and Return make a token, and a token that is still typed when the field goes is offered
; on the recovery sheet.
(test "Controls: token field"
  (setup
    (app "examples/macos/controls/app.roc" macos))
  (steps
    (expect-value (role textbox :name "Tags") "roc")
    (fill (role textbox :name "Tags") "roc, macos , ,swift")
    (expect-visible (text "Tags: roc + macos + swift"))
    (expect-value (role textbox :name "Tags") "roc, macos, swift")
    (click (role button :name "Add a tag"))
    (expect-value (role textbox :name "Tags") "roc, macos, swift, new")
    ; The typed value of `onchange` is the list.
    (fill (role textbox :name "Labels") "a,b")
    (expect-visible (text "2 labels after 1 changes"))
    ; The same tokens again are no change.
    (fill (role textbox :name "Labels") "a, b")
    (expect-visible (text "2 labels after 1 changes"))
    ; Typed text is no token until a comma or Return.
    (focus (role textbox :name "Labels"))
    (only macos (ime commit "c"))
    (expect-visible (text "2 labels after 1 changes"))
    (only macos (ime commit ","))
    (expect-visible (text "3 labels after 2 changes"))
    (only macos (ime commit "d"))
    (press "Enter")
    (expect-visible (text "4 labels after 3 changes"))
    ; The focus leaving makes a token of the typed text.
    (only macos (ime commit "e"))
    (focus (role textbox :name "Tags"))
    (expect-visible (text "5 labels after 4 changes"))
    ; The field goes with a token still typed: the sheet offers it.
    (focus (role textbox :name "Labels"))
    (only macos (ime commit "half"))
    (click (role button :name "Toggle the labels"))
    (expect-absent (role textbox :name "Labels"))
    (only macos (expect-visible (label "The text that you were editing is no longer in the window.")))
    (only macos (click (label "Discard")))
    (expect-visible (text "5 labels after 4 changes"))
    (expect-law)))
