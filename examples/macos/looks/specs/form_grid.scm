; Form grid: the rows and cells in their order, the words of the layout, a row that comes and
; goes, and a bound field in a cell. The alignment of the columns is AppKit's: no spec of the
; Linux test host, which has no layout, can read it.
(test "Looks: form grid"
  (setup
    (app "examples/macos/looks/app.roc" macos))
  (steps
    (expect-attr (css "#signup") "spacing" "12")
    (expect-attr (css "#signup") "padding" "8 8 8 8")
    (expect-visible (css "#name-row"))
    (expect-visible (css "#note-row"))
    (expect-absent (css "#nick-row"))
    (fill (css "#name") "Ada")
    (expect-attr (css "#name") "value" "Ada")
    (expect-attr (css "#field") "value" "Ada")
    (check (label "Lift the card"))
    (expect-visible (css "#nick-row"))
    (expect-attr (css "#nick") "width" "fill")
    (expect-attr (css "#name") "value" "Ada")
    (uncheck (label "Lift the card"))
    (expect-absent (css "#nick-row"))
    (expect-visible (css "#note-row"))
    (expect-law)))
