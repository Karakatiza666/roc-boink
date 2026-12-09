; RL2: task nodes in the rows of lists whose lens hides items (b and d), one golden on the
; web, Blitz and macOS (tests/spec/Hidden.roc). Each row of four lists starts a task that
; writes its item at once and again at 1000 ms: +1 (`Lens.filtered` in an `each`), +10 (in an
; `each_eq`), +100 (a hand-written lens that writes back by position) and +1000 (by key). The
; first text is the stored model in model order. Native mounts task nodes and starts none:
; it refuses the spec with one line (NT1, hidden_tasks.native.verdict).
(test "Hidden items: a task start leaves the stored list in its order"
  (setup
    (app "tests/spec/hidden_tasks.roc")
    (app "tests/spec/hidden_tasks_macos.roc" macos)
    (seed 1)
    (hosts native web blitz macos))
  (steps
    (expect-text (css "text" :nth 0) "a1111 b0 c1111 d0 /0")
    (advance 1000)
    (expect-text (css "text" :nth 0) "a2222 b0 c2222 d0 /0")
    (expect-law)
    ; b and d mount with every item visible; their tasks start, then go with their rows.
    (click (role button :name "All"))
    (expect-text (css "text" :nth 0) "a2222 b1111 c2222 d1111 /0")
    (click (role button :name "Rotate"))
    (expect-text (css "text" :nth 0) "b1111 c2222 d1111 a2222 /0")
    (advance 500)
    (click (role button :name "Only done"))
    (expect-text (css "text" :nth 0) "b1111 c2222 d1111 a2222 /0")
    ; d's rows mount again and start their tasks while b is hidden.
    (click (role button :name "Mark d"))
    (expect-text (css "text" :nth 0) "b1111 c2222 d2222 a2222 /0")
    (advance 1000)
    (expect-text (css "text" :nth 0) "b1111 c2222 d3333 a2222 /0")
    (expect-law)
    (click (role button :name "All"))
    (expect-text (css "text" :nth 1) "b2222")
    (expect-text (css "text" :nth 0) "b2222 c2222 d3333 a2222 /0")
    (expect-law)))
