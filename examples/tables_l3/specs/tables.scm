; Markup the HTML parser changes, on examples/tables_l3/app.roc (docs 11.9; was
; tests/e2e/tables_test.roc): rows directly in a table get one tbody, also rows that an each
; adds, moves and removes; rows after a thead; options of a select; a div in a p. The render
; law holds after each update. A div in a p is not valid HTML: the live DOM is the view, the
; law holds, and the debug check names the nesting in one line, once for each place. A row is
; checked by its first cell under its class: `tr.zero:nth-child(2) > td:nth-child(1)` is the
; first data row of #t (its header row is the first child of the tbody). Web only: the
; tbody, the thead's place and the debug check are the browser's and the check host's.
(test "tables: rows in one implied tbody, a thead, options, a div in a p"
  (setup
    (app "examples/tables_l3/app.roc")
    (hosts web))
  (steps
    (expect-law)
    (expect-count (css "#t > tbody") 1)
    (expect-count (css "#t > tr") 0)
    (expect-count (css "#t > tbody > tr") 4)
    (expect-text (css "#t > tbody > tr:nth-child(1) > th:nth-child(1)") "id")
    (expect-text (css "#t > tbody > tr.zero:nth-child(2) > td:nth-child(1)") "r0")
    (expect-text (css "#t > tbody > tr.zero:nth-child(3) > td:nth-child(1)") "r1")
    (expect-text (css "#t > tbody > tr.zero:nth-child(4) > td:nth-child(1)") "r2")
    (expect-text (css "#t th:nth-child(2)") "n of 3")
    (expect-count (css "#t2 > thead:first-child") 1)
    (expect-count (css "#t2 > tbody") 1)
    (expect-count (css "#t2 > tbody > tr") 3)
    (expect-text (css "#t2 > tbody > tr.zero:nth-child(1) > td:nth-child(1)") "r0")
    (expect-text (css "#t2 > tbody > tr.zero:nth-child(2) > td:nth-child(1)") "r1")
    (expect-text (css "#t2 > tbody > tr.zero:nth-child(3) > td:nth-child(1)") "r2")
    (expect-count (css "#sel > option") 3)
    (expect-attr (css "#sel > option:nth-child(1)") "value" "r0")
    (expect-attr (css "#sel > option:nth-child(2)") "value" "r1")
    (expect-attr (css "#sel > option:nth-child(3)") "value" "r2")
    ; An item write, then an add, a move and a remove of rows in the implied tbody.
    (click (css "#t tr:nth-child(3) .inc"))
    (expect-text (css "#t > tbody > tr.pos:nth-child(3) > td:nth-child(1)") "r1")
    (expect-count (css "#t > tbody > tr.pos") 1)
    (click (css "#add"))
    (expect-count (css "#t > tbody > tr") 5)
    (expect-text (css "#t > tbody > tr.zero:nth-child(2) > td:nth-child(1)") "r0")
    (expect-text (css "#t > tbody > tr.pos:nth-child(3) > td:nth-child(1)") "r1")
    (expect-text (css "#t > tbody > tr.zero:nth-child(4) > td:nth-child(1)") "r2")
    (expect-text (css "#t > tbody > tr.zero:nth-child(5) > td:nth-child(1)") "r3")
    (click (css "#reverse"))
    (expect-count (css "#t > tbody > tr") 5)
    (expect-text (css "#t > tbody > tr.zero:nth-child(2) > td:nth-child(1)") "r3")
    (expect-text (css "#t > tbody > tr.zero:nth-child(3) > td:nth-child(1)") "r2")
    (expect-text (css "#t > tbody > tr.pos:nth-child(4) > td:nth-child(1)") "r1")
    (expect-text (css "#t > tbody > tr.zero:nth-child(5) > td:nth-child(1)") "r0")
    (expect-count (css "#t2 > tbody > tr") 4)
    (expect-text (css "#t2 > tbody > tr.zero:nth-child(1) > td:nth-child(1)") "r3")
    (expect-text (css "#t2 > tbody > tr.zero:nth-child(2) > td:nth-child(1)") "r2")
    (expect-text (css "#t2 > tbody > tr.pos:nth-child(3) > td:nth-child(1)") "r1")
    (expect-text (css "#t2 > tbody > tr.zero:nth-child(4) > td:nth-child(1)") "r0")
    (click (css "#drop"))
    (expect-count (css "#t > tbody > tr") 4)
    (expect-text (css "#t > tbody > tr.zero:nth-child(2) > td:nth-child(1)") "r2")
    (expect-text (css "#t > tbody > tr.pos:nth-child(3) > td:nth-child(1)") "r1")
    (expect-text (css "#t > tbody > tr.zero:nth-child(4) > td:nth-child(1)") "r0")
    (expect-count (css "#sel > option") 3)
    (expect-attr (css "#sel > option:nth-child(1)") "value" "r2")
    (expect-attr (css "#sel > option:nth-child(2)") "value" "r1")
    (expect-attr (css "#sel > option:nth-child(3)") "value" "r0")
    (expect-text (css "#t th:nth-child(2)") "n of 3")
    (expect-law)
    ; A div in a p: the live DOM keeps the view (the div in the p, between its two texts), the
    ; render law holds, and the debug check names the nesting.
    (click (css "#nest"))
    (expect-count (css "#nested > *") 1)
    (expect-text (css "#nested") "p: 3 end")
    (expect-text (css "#nested > div") "3")
    (expect-promise "broken promise: html nesting: at div > div > p, the view has <div>, the HTML parser gives nothing. A server render of this view does not hydrate as it is: use valid HTML nesting")
    (expect-law)
    ; One line for each place, not one for each update.
    (click (css "#add"))
    (expect-law)))
