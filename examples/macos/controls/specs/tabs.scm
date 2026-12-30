; `<tabs>` with `bind:value`: the model and the selected page follow each other, and only the
; selected page is in sight.
(test "Controls: tabs"
  (setup
    (app "examples/macos/controls/app.roc" macos))
  (steps
    (expect-visible (role tablist :name "Sections"))
    (expect-visible (text "General settings"))
    (expect-absent (text "Privacy settings"))
    (select-option (role tablist :name "Sections") "Privacy")
    (expect-visible (text "Page is Privacy"))
    (expect-visible (text "Privacy settings"))
    (expect-absent (text "General settings"))
    (select-option (role tablist :name "Sections") "General")
    (click (role button :name "Show privacy"))
    (expect-visible (text "Privacy settings"))
    (expect-law)))
