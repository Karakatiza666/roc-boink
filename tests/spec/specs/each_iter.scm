; Iterated eaches in the op list (docs/TEMPLATES_DESIGN.md 5.12a, IT2): tests/spec/each_iter_tpl.
; Each iterated each has a derive that makes its list; its keys, the class, the show and the text
; holes of an item read the item from that list, and the inner items read the outer item one
; level up. A write of a list mounts, changes and removes items; a write of `label` changes every
; inner item. `expect-law` after each write checks the page against the static render.
(test "each iter: the derives of iterated eaches"
  (setup
    (app "tests/spec/each_iter_tpl/app.roc")
    (hosts web))
  (steps
    (expect-text (css "#g") "1+p1-q1-2r2-")
    (expect-count (css ".many") 1)
    (click (css "#add"))
    (expect-law)
    (expect-text (css "#g") "1+p1-q1-2r2-3+a3-b3-")
    (expect-count (css ".many") 2)
    (click (css "#ren"))
    (expect-law)
    (expect-text (css "#g") "1z1-2r2-3+a3-b3-")
    (expect-count (css ".many") 1)
    (click (css "#hide"))
    (expect-law)
    (expect-text (css "#g") "1z1-3+a3-b3-")
    (click (css "#lbl"))
    (expect-law)
    (expect-text (css "#g") "1z1L3+a3Lb3L")))
