; Converted from tests/dvui/scripts/gates.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). Equality gates (tests/dvui/apps/gates.roc, improve-A batch
; 1) through the engine. Hole calls count holes and keys holes, as TestHost's evals (the gate
; calls are not counted). The law is checked after every event, and the debug check verifies
; every gate skip.
(test "DVUI scripts/gates"
  (setup
    (app "tests/dvui/apps/gates.roc" dvui)
    (hosts dvui dvui-walk))
  (steps
    (only dvui dvui-walk (host expect texts "label.cell" "a" "b" "c"))
    (expect-text (css "#panel") "p 0")
    (only dvui dvui-walk (host mark "row.row"))
    ; A write outside the part and the list: only the window title; the gated focus and the
    ; gated each are equal to their old values (no keys call, no item visited).
    (click (css "#other"))
    (expect-calls 1)
    (expect-attr (css "window") "title" "other 1")
    ; A write to the part: the title and the part's hole.
    (click (css "#bump"))
    (expect-calls 2)
    (expect-text (css "#panel") "p 1")
    ; A write to one row that stays in place: the title, the keys, r1's id hole, then r1's own
    ; gated list of cells: its keys, and the hole of the new cell "z" (the kept cell is equal).
    (click (css "#edit"))
    (expect-calls 5)
    (only dvui dvui-walk (host expect texts "label.cell" "a" "b" "z" "c"))
    ; A write that moves rows: r2 and r1 are equal (not visited, r2 only moved); r0 changed and
    ; moved, so its gated list of cells is not gated: its keys, the kept cell "a" and the new "y".
    (click (css "#flip"))
    (expect-calls 6)
    (only dvui dvui-walk
      (host expect texts "label.id" "r2" "r1" "r0")
      (host expect texts "label.cell" "c" "b" "z" "a" "y")
      (host expect kept "row.row"))
    (expect-law)))
