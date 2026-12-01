; A hole reads a name whole when the scan of free names does not see one of its reads
; (docs/TEMPLATES_DESIGN.md 5.5, LX2): tests/spec/read_sets_hidden_tpl. Each hole has a hidden read
; of `todos` beside `todos.count_if(|t| t.done)`: after a label in a `for` pattern, in an arm
; after another one on its line, in a multi-line string, in the other code of an attribute, in a
; constant, and of `model` beside `model.filter`. Web only: the check host applies the read sets.
(test "read sets: a hidden read; a title write"
  (setup
    (app "tests/spec/read_sets_hidden_tpl/app.roc")
    (hosts web))
  (steps
    (expect-text (css "#for") "01A,B")
    (expect-text (css "#arm") "0A,B")
    (expect-text (css "#line") "0# A,B")
    (expect-text (css "#model") "xA,B")
    (click (css "button" :nth 0))
    (expect-law)
    (expect-text (css "#for") "01Z,B")
    (expect-text (css "#arm") "0Z,B")
    (expect-text (css "#line") "0# Z,B")
    (expect-text (css "#codes[title='0 Z,B']") "a")
    (expect-text (css "#const[title='0 Z,B']") "a")
    (expect-text (css "#model") "xZ,B")))
