; The work of a toggle deep in two snippets that render each other (the record beside this spec):
; its counts and the labels of its holes, `mut.kids[].kids[]...`, the node's place in the tree.
(test "recursion: the work of a toggle at depth"
  (setup
    (app "tests/spec/rec_forms/app.roc")
    (hosts web))
  (steps
    (click (css "#mutual [data-n='r00000']"))
    (expect-react "deep" :skip starts cancels ends running awaits settles)
    (expect-count (css "#mutual [data-n='r000000']") 0)))
