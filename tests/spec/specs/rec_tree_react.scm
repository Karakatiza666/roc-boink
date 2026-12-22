; The work of a toggle deep in a component that uses itself (docs/STATEFUL_RECURSION_DESIGN.md S3;
; the record beside this spec): the hole of that node only, and no keys call, since the keys of each
; level's edge each read the paths of that level's node (`node.kids`), not all.
(test "recursion: a toggle at depth 30 of a component calls one hole and no keys"
  (setup
    (app "tests/spec/rec_tree/app.roc")
    (hosts web))
  (steps
    (click (css "#chain li[data-depth='30'] > button.t"))
    (expect-react "toggle30" :skip starts cancels ends running awaits settles)
    (expect-count (css "#chain li") 31)))
