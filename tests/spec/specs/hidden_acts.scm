; RL2: item handlers in lists whose lens hides items (b and d), on every host that runs the
; core vocabulary, one golden (tests/spec/Hidden.roc; hidden_acts_macos.roc is its macOS
; twin). The first text is the stored model: every item in model order with its count, the
; selection and the shared note. Each write adds to its own item and moves none. A handler
; with a Ctx (also one that only starts a task) once took its item out of the list and put
; it back through the lens, which moved the hidden items or lost the item; the render law
; holds in such a model, so each check is of the stored list.
(test "Hidden items: an item handler writes its item in its place"
  (setup
    (app "tests/spec/hidden_acts.roc")
    (app "tests/spec/hidden_acts_macos.roc" macos)
    (seed 1)
    (hosts native web blitz macos))
  (steps
    (expect-text (css "text" :nth 0) "a0 b0 c0 d0 /0")
    (click (role button :name "pure" :nth 0))
    (expect-text (css "text" :nth 0) "a1 b0 c0 d0 /0")
    (click (role button :name "ctx" :nth 0))
    (expect-text (css "text" :nth 0) "a11 b0 c0 d0 /0")
    (click (role button :name "ctx" :nth 1))
    (expect-text (css "text" :nth 0) "a11 b0 c10 d0 /0")
    (click (role button :name "run" :nth 0))
    (advance 1)
    (expect-text (css "text" :nth 0) "a111 b0 c10 d0 /0")
    (click (role button :name "spawn" :nth 1))
    (advance 1)
    (expect-text (css "text" :nth 0) "a111 b0 c210 d0 /0")
    (click (role button :name "reply" :nth 0))
    (advance 1)
    (expect-text (css "text" :nth 0) "a511 b0 c210 d0 /0")
    (click (role button :name "eq" :nth 0))
    (expect-text (css "text" :nth 0) "a1511 b0 c210 d0 /0")
    (click (role button :name "sel" :nth 1))
    (expect-text (css "text" :nth 0) "a1511 b0 c2210 d0 /0")
    (click (role button :name "with" :nth 1))
    (expect-text (css "text" :nth 0) "a1511 b0 c5210 d0 /1")
    (click (role button :name "computed" :nth 1))
    (expect-text (css "text" :nth 0) "a1511 b0 c9210 d0 /1")
    (click (role button :name "place" :nth 0))
    (expect-text (css "text" :nth 0) "a6511 b0 c9210 d0 /1")
    (expect-law)
    (click (role button :name "key" :nth 1))
    (expect-text (css "text" :nth 0) "a6511 b0 c15210 d0 /1")
    (expect-text (css "text" :nth 1) "a6511")
    (expect-text (css "text" :nth 2) "c15210")
    (expect-law)
    (click (role button :name "All"))
    (expect-text (css "text" :nth 0) "a6511 b0 c15210 d0 /1")
    (expect-text (css "text" :nth 2) "b0")
    (expect-text (css "text" :nth 4) "d0")
    (expect-law)))
