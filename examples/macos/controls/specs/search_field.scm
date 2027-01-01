; A `search-field`: the model follows the text, and `submit` is the field's own.
(test "Controls: search field"
  (setup
    (app "examples/macos/controls/app.roc" macos))
  (steps
    (expect-attr (role searchbox :name "Search") "placeholder" "Search")
    (fill (role searchbox :name "Search") "roc")
    (expect-value (role searchbox :name "Search") "roc")
    (expect-visible (text "Query is roc, searched 0 times"))
    (submit (role searchbox :name "Search"))
    (expect-visible (text "Query is roc, searched 1 times"))
    ; The clear button leaves the empty text.
    (fill (role searchbox :name "Search") "")
    (expect-visible (text "Query is , searched 1 times"))
    (expect-law)))
