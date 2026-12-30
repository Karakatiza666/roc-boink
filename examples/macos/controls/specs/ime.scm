; The input method rule of the text controls (MC-S9, docs/RECIPES.md "Form fields"): a preedit
; is no edit, so the model keeps its text and no shortcut hears a key; the commit is one `input`.
; A value the app writes during a composition is held: after a commit the field shows the
; committed text, after a cancel the held value. A cleared preedit and a commit in one pass are
; one commit. A field whose handler changes the text gets it at the commit only.
(test "Controls: input method"
  (setup
    (app "examples/macos/controls/app.roc" macos))
  (steps
    (fill (role textbox :name "Note") "ab")
    (focus (role textbox :name "Note"))
    (only macos (ime preedit "日" 3))
    (expect-value (role textbox :name "Note") "ab日")
    (expect-visible (text "Note is ab"))
    (press "Meta+k")
    (expect-visible (text "Marked 0 times"))
    (only macos (ime commit "日"))
    (expect-value (role textbox :name "Note") "ab日")
    (expect-visible (text "Note is ab日"))
    (press "Meta+k")
    (expect-visible (text "Marked 1 times"))
    ; A write during the composition, then its commit: the committed text, not parts of both.
    (only macos (ime preedit "x"))
    (click (role button :name "Write the note"))
    (expect-visible (text "Note is Held"))
    (expect-value (role textbox :name "Note") "ab日x")
    (only macos (ime commit "x"))
    (expect-value (role textbox :name "Note") "ab日x")
    (expect-visible (text "Note is ab日x"))
    ; A write during the composition, then a cancel: the held value.
    (only macos (ime preedit "z"))
    (click (role button :name "Write the note"))
    (expect-value (role textbox :name "Note") "ab日xz")
    (only macos (ime preedit ""))
    (expect-value (role textbox :name "Note") "Held")
    (expect-visible (text "Note is Held"))
    ; A cleared preedit and a commit in one pass.
    (only macos (ime preedit "q"))
    (only macos (ime clear-commit "Q"))
    (expect-value (role textbox :name "Note") "HeldQ")
    (expect-visible (text "Note is HeldQ"))
    ; The uppercase handler sees the commit, not the preedit.
    (focus (role textbox :name "Shout"))
    (only macos (ime preedit "ab"))
    (expect-value (role textbox :name "Shout") "ab")
    (expect-visible (text "Shout is"))
    (only macos (ime commit "ab"))
    (expect-value (role textbox :name "Shout") "AB")
    (expect-visible (text "Shout is AB"))
    ; A removed field with no preedit needs no recovery sheet: the model has each key.
    (fill (role textbox :name "Draft") "plan")
    (focus (role textbox :name "Draft"))
    (click (role button :name "Toggle the draft"))
    (expect-absent (role textbox :name "Draft"))
    (only macos (expect-absent (label "The text that you were editing is no longer in the window.")))
    ; With a preedit, a sheet offers the whole text of the field until it is discarded.
    (click (role button :name "Toggle the draft"))
    (focus (role textbox :name "Draft"))
    (only macos (ime preedit "に"))
    (click (role button :name "Toggle the draft"))
    (expect-absent (role textbox :name "Draft"))
    (only macos (expect-visible (label "The text that you were editing is no longer in the window.")))
    (only macos (click (label "Discard")))
    (only macos (expect-absent (label "The text that you were editing is no longer in the window.")))
    (expect-law)))
