; `expect-react`'s index passes and hole buckets on a template (docs/BOINK_SPECS.md 17, RT1b):
; tests/spec/react_tpl, whose rows show their index (`{i}`, a hole that reads `rows#`). A
; prepend calls the keys hole, mounts the new row and refreshes the index holes of the three
; rows that moved (three index passes); the buckets name each hole by its kind and read set.
; The web and desktop runners run templates of the html vocabulary.
(test "react ix: index passes and hole buckets of a template"
  (setup
    (app "tests/spec/react_tpl/app.roc")
    (hosts web desktop))
  (steps
    (expect-react "mount" :skip starts cancels ends running)
    (click (css "#prepend"))
    (expect-text (css "li" :nth 1) "1 a")
    (expect-react "prepend" :skip starts cancels ends running)))
