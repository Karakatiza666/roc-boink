; Converted from tests/desktop/sched/awaits.txt (and its DVUI twin
; tests/dvui/sched/awaits.txt) by scripts/spec-from-txt.py sched (docs/BOINK_SPECS.md 6.10,
; SP4e). Await blocks (AW2, docs/BOINK_TASK_WRITES.md 4.3) on
; tests/desktop/sched/apps/awaits.roc (a port of the DVUI suite's): engine op 17 and
; `roc_settle`. The key changes 3 times: the tasks of "a" (with its `io.run!` child) and "b"
; are canceled, the task of "c" settles; the settle calls only the holes of the settled part
; (the trace's "settle (N hole calls)": 2, its count hole and the key hole of its nested
; await). A settle frees the pending block, which cancels the settling task (R7: its end
; writes nothing). A hidden await's task is canceled and never settles, also when it ignores
; the `Canceled` answer of its wait and ends `Ok` (TC3, the "late" await: the trace's
; "settle dropped (canceled)", and no engine check line of a settle that reached a block that
; went). The routes come first: the awaits start their tasks at the mount.
(test "Sched awaits"
  (setup
    (app "tests/desktop/sched/apps/awaits.roc")
    (app "tests/dvui/apps/awaits.roc" dvui)
    (hosts desktop dvui))
  (steps
    (only desktop dvui
      (host route GET "http://a.test/k/a" 200 "A" 2000)
      (host route GET "http://a.test/k/b" 200 "B" 2000)
      (host route GET "http://a.test/k/c" 200 "C" 300)
      (host route GET "http://a.test/child" 200 "" 5000)
      (host route GET "http://a.test/nested" 200 "N" 1000)
      (host route GET "http://a.test/side" 200 "S" 1500)
      (host route GET "http://a.test/late" 200 "L" 1000)
      (host sim))
    (expect-text (css "#loading") "Loading a")
    (advance 100)
    (click (css "#b"))
    (expect-text (css "#loading") "Loading b")
    (advance 100)
    (click (css "#c"))
    (expect-text (css "#loading") "Loading c")
    (advance 300)
    (expect-text (css "#got") "c:C n=0")
    (expect-text (css "#nested") "nested...")
    (advance 1000)
    (expect-text (css "#nested") "N")
    (only desktop dvui (host expect running 0))
    (click (css "#inc"))
    (expect-text (css "#got") "c:C n=1")
    (click (css "#toggle"))
    (expect-text (css "#side") "side...")
    (advance 100)
    (click (css "#toggle"))
    (advance 2000)
    (only desktop dvui (host expect running 0))
    (click (css "#toggle"))
    (advance 1500)
    (expect-text (css "#side") "S")
    (click (css "#late-toggle"))
    (expect-text (css "#late") "late...")
    (advance 100)
    (click (css "#late-toggle"))
    (advance 1000)
    (only desktop dvui (host expect running 0))
    (click (css "#late-toggle"))
    (expect-text (css "#late") "late...")
    (advance 1000)
    (expect-text (css "#late") "late")))
