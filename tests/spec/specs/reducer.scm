; Write inference (WI1, docs/WRITE_INFERENCE_DESIGN.md 7): tests/spec/reducer_tpl. A button
; writes `st = step(st, x)`: the set is the fields that some branch of `step` changes (10 of
; 12), so the 7 holes of `h`, `j` and `log` are not called: 23 calls, not the 28 of a write of
; all of `st`. The same action inline (`st.a = st.a + 1`) calls the 3 holes of `st.a`.
; `expect-law` after each action: no hole changed outside the set. The web runner only: the
; native host calls every hole after a write.
(test "write inference: a reducer on a record"
  (setup
    (app "tests/spec/reducer_tpl/app.roc")
    (hosts web))
  (steps
    (click (css "#inc"))
    (expect-calls 23)
    (expect-text (css "p" :nth 0) "2 2 2")
    (expect-law)
    (click (css "#dec"))
    (expect-calls 23)
    (expect-law)
    (click (css "#setg"))
    (expect-calls 23)
    (expect-law)
    (click (css "#toggle"))
    (expect-calls 23)
    (expect-law)
    (click (css "#push"))
    (expect-calls 23)
    (expect-law)
    (click (css "#reset"))
    (expect-calls 23)
    (expect-text (css "p" :nth 2) "0 0 0 0")
    (expect-law)
    (click (css "#swap"))
    (expect-calls 23)
    (expect-text (css "p" :nth 3) "6 6 5 5")
    (expect-law)
    (click (css "#tick"))
    (expect-calls 23)
    (expect-law)
    (click (css "#inc_inline"))
    (expect-calls 3)
    (expect-text (css "p" :nth 0) "3 3 3")
    (expect-law)
    (click (css "#all"))
    (expect-calls 28)
    (expect-text (css "p" :nth 5) "all all all")
    (expect-law)
    (click (css "#note"))
    (expect-calls 2)
    (expect-law)))
