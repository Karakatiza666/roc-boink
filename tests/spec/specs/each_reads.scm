; An item reads or writes a place that is not under its own item (docs/TEMPLATES_DESIGN.md 5.5,
; EL1): tests/spec/each_reads_tpl. The each watches the place at its path, so a write of it
; refreshes every item. `expect-law` after each write checks that no hole changed outside the
; write set the template states.
; cnt: each item shows the count of `cnt.keep_if(..)`. A title write calls only its own hole (1:
; the count reads `cnt.done`, not the titles); a `done` write calls the `done` hole and the count
; hole of each of the 3 items (6).
; ky: the key reads `ky.len()`: a drop in an item and an append change every key.
; sib, sw: another path of the root field of the list (`sib.filter`), and a write of the root.
; mf: `onclick|full` in an item writes the own list (mode 1). sl: `selected` in an inner each.
; cp: a component whose items read a prop that counts its list. pa: an each over
; `pa.keep_if(..)` in each item of `pa` (DS1 probes p9a and p9d).
(test "each reads: an item reads its own list and other places outside its item"
  (setup
    (app "tests/spec/each_reads_tpl/app.roc")
    (hosts web))
  (steps
    ; cnt
    (expect-text (css ".cn" :nth 2) "3")
    (click (css ".c2" :nth 0))
    (expect-calls 1)
    (expect-text (css ".ct" :nth 0) "t1x")
    (expect-law)
    (click (css ".c1" :nth 0))
    (expect-calls 6)
    (expect-text (css ".cn" :nth 2) "2")
    (expect-law)
    ; ky
    (click (css ".k6" :nth 0))
    (expect-count (css ".kt") 2)
    (expect-law)
    (click (css "#k4"))
    (expect-count (css ".kt") 3)
    (expect-law)
    ; sib
    (click (css "#s0"))
    (expect-text (css ".st" :nth 2) "g")
    (expect-law)
    (click (css ".s1" :nth 0))
    (expect-text (css ".st" :nth 1) "gx")
    (expect-law)
    (click (css ".s2" :nth 1))
    (expect-text (css ".st" :nth 0) "h")
    (expect-law)
    ; sw
    (click (css ".w2" :nth 0))
    (expect-text (css ".wt" :nth 2) "q")
    (expect-law)
    ; mf
    (click (css ".m1" :nth 0))
    (expect-law)
    ; sl
    (click (css "#l0"))
    (expect-law)
    (click (css ".l1" :nth 0))
    (expect-law)
    ; cp
    (click (css ".r1" :nth 0))
    (expect-text (css ".rp" :nth 2) "2")
    (expect-law)
    (click (css ".r6" :nth 1))
    (expect-count (css ".rp") 2)
    (expect-law)
    ; pa
    (click (css "#pf"))
    (expect-law)
    (click (css ".p1" :nth 0))
    (expect-count (css "#pa u") 6)
    (expect-law)
    ; pd
    (click (css ".p2" :nth 1))
    (expect-law)
    (click (css "#pf"))
    (expect-count (css "#pa u") 9)
    (expect-law)))
