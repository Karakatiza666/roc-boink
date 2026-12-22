; The work of a toggle deep in a component that uses itself (docs/STATEFUL_RECURSION_DESIGN.md S3;
; the record beside this spec). The edge each of each level has the stored mark and keys that read
; that level's `node.kids`, so a toggle calls no keys hole of a level above. At depth 10 the labels
; are exact: the one hole of the node. At depth 30 (past the exact labels of this app, `boink
; explain`) a few holes of the levels near it share the last read bit.
(test "recursion: a toggle deep in a component calls no keys hole of the levels above"
  (setup
    (app "tests/spec/rec_tree/app.roc")
    (hosts web))
  (steps
    (click (css "#chain li[data-depth='10'] > button.t"))
    (expect-react "toggle10" :skip starts cancels ends running awaits settles)
    (expect-count (css "#chain li") 11)
    (click (css "#chain li[data-depth='10'] > button.t"))
    (click (css "#chain li[data-depth='30'] > button.t"))
    (expect-react "toggle30" :skip starts cancels ends running awaits settles)
    (expect-count (css "#chain li") 31)))
