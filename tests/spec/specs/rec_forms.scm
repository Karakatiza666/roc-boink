; Recursive snippets with writes on the engine (docs/STATEFUL_RECURSION_DESIGN.md G3, G4): a node
; three levels deep reads a field outside the part (`selected`), so a write of it must refresh every
; level; two snippets render each other with one and two env entries a level. The law holds.
; A component with a bind in a node writes a label relative to the node (here the root node).
(test "recursion: an outer read at every level, two snippets that render each other"
  (setup
    (app "tests/spec/rec_forms/app.roc")
    (hosts web blitz))
  (steps
    (expect-count (css "#outer li") 4)
    (expect-count (css "#outer li.selected") 0)
    (click (css "#outer li[data-id='1'] > span > button"))
    (expect-text (css "#outer li[data-id='1'] > button") "root!")
    (expect-law)
    (click (css "#outer li[data-id='4'] > button"))
    (expect-count (css "#outer li.selected") 1)
    (expect-attr (css "#outer li[data-id='4']") class "selected")
    (expect-law)
    (click (css "#outer li[data-id='1'] > button"))
    (expect-count (css "#outer li[data-id='4'].selected") 0)
    (expect-count (css "#outer li[data-id='1'].selected") 1)
    (expect-law)
    (expect-count (css "#mutual [data-n='r0']") 0)
    (expect-count (css "#mutual [data-n='r00000']") 1)
    (click (css "#mutual [data-n='r00000']"))
    (expect-count (css "#mutual [data-n='r000000']") 0)
    (expect-law)))
