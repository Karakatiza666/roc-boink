; An each in the items of another each (docs/TEMPLATES_DESIGN.md 5.5, EL1):
; tests/spec/each_reads_nest_tpl. An inner item reads or writes a place of the outer item or
; list; the inner each watches it. An outer each watches the list of an inner each that is
; not under its item (`oned.rows`, `oth`). `expect-law` after each write checks that no hole
; changed outside the write set the template states.
(test "each reads: an inner item reads or writes a place outside its own item"
  (setup
    (app "tests/spec/each_reads_nest_tpl/app.roc")
    (hosts web))
  (steps
    ; ni
    (click (css ".i2" :nth 0))
    (expect-text (css ".it" :nth 1) "q")
    (expect-law)
    (click (css ".i1" :nth 1))
    (expect-text (css ".it" :nth 3) "r")
    (expect-law)
    ; no
    (click (css ".o1" :nth 0))
    (expect-law)
    (click (css ".o6" :nth 0))
    (expect-text (css ".ot" :nth 0) "1 False")
    (expect-law)
    ; ne
    (click (css ".e1" :nth 1))
    (expect-law)
    ; nw
    (click (css ".w8" :nth 0))
    (expect-text (css ".wt" :nth 1) "q")
    (expect-law)
    ; nf
    (click (css ".f3" :nth 0))
    (expect-text (css ".ft" :nth 1) "q")
    (expect-law)
    ; one
    (click (css "#n3"))
    (expect-count (css ".nx") 0)
    (expect-law)
    ; nc
    (click (css ".c2" :nth 0))
    (expect-text (css ".cc" :nth 1) "1 q")
    (expect-law)
    ; ot
    (click (css ".h1" :nth 0))
    (expect-text (css ".hx" :nth 2) "i1#")
    (expect-law)))
