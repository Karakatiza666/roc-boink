; Item labels and keys (docs/BOINK_WRITES.md 3.7, IL1): tests/spec/item_label_tpl. An item
; handler writes a title, and a stored each over the same list is keyed by it (`o.title`, the
; id and the title, a function of the whole item). The write keeps no item label, so the keys
; of that each are called. The writer is also in a nested each, in a snippet, and in a
; component; the keyed each is also in a snippet. `ku`: `update` of a title at the root.
; `expect-law` after each write checks that no hole and no key changed outside the write set
; the template states.
(test "item labels: a write of a field that a stored each reads in its key"
  (setup
    (app "tests/spec/item_label_tpl/app.roc")
    (hosts web))
  (steps
    ; ka
    (click (css ".ka" :nth 0))
    (expect-text (css ".kb" :nth 0) "Ax")
    (expect-law)
    ; ku
    (click (css "#ku"))
    (expect-text (css ".kb" :nth 1) "U")
    (expect-law)
    ; kj
    (click (css ".ja" :nth 0))
    (expect-law)
    ; kf
    (click (css ".fa" :nth 0))
    (expect-text (css ".fb" :nth 0) "Ax")
    (expect-law)
    ; kn
    (click (css ".na" :nth 0))
    (expect-text (css ".nb" :nth 0) "Ax")
    (expect-law)
    ; ks
    (click (css ".sa" :nth 0))
    (expect-text (css ".sb" :nth 0) "Ax")
    (expect-law)
    ; kw
    (click (css ".wa .w" :nth 0))
    (expect-text (css ".wb" :nth 0) "Ax")
    (expect-law)
    ; kc
    (click (css ".ca" :nth 0))
    (expect-text (css ".cb" :nth 0) "Ax")
    (expect-law)))
