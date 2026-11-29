; Converted from tests/desktop/m5/ui-table.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Desktop m5/ui-table"
  (setup
    (app "examples/widgets/desktop.roc")
    (args "1000")
    (hosts desktop))
  (steps
    (size 640 720)
    ; Milestone M5, packages/ui: `Ui.table` (examples/widgets, 1,000 people): sortable headers
    ; (`aria-sort`, again for descending), a resizable column (drag its separator, or its keys),
    ; and a culled body (`Html.each_window`; zebra rows keep their stripe while it scrolls).
    (expect-attr (css "#people") "role" "table")
    (expect-attr (css "#people") "aria-rowcount" "1001")
    (expect-count (css "#people-body [role=row]") 11)
    (expect-text (css "#people-body .ui-tr:nth-child(3)") "Ada 020Oslo")
    (expect-attr (css "#people [role=columnheader]" :nth 0) "aria-sort" "none")
    (click (css "#people-sort-1"))
    (expect-attr (css "#people [role=columnheader]" :nth 1) "aria-sort" "ascending")
    (expect-text (css "#people-body .ui-tr:nth-child(3)") "Ada 020Oslo")
    (expect-text (css "#people-body .ui-tr:nth-child(4)") "Chen 5020Oslo")
    (click (css "#people-sort-1"))
    (expect-attr (css "#people [role=columnheader]" :nth 1) "aria-sort" "descending")
    (expect-text (css "#people-body .ui-tr:nth-child(3)") "Fay 95769Pune")
    (click (css "#people-sort-0"))
    (expect-text (css "#people-body .ui-tr:nth-child(3)") "Ada 020Oslo")
    (expect-text (css "#people-body .ui-tr:nth-child(4)") "Ada 10448Baku")
    ; Resize the first column by a drag on its separator, then with its keys.
    (expect-rect (css "#people-body .ui-tr:nth-child(3) .ui-td" :nth 0) 9 345.5 180 19)
    (only desktop (drag (css "#people-resize-0") 0.5 0.5 -10 0.5))
    (expect-attr (css "#people-resize-0") "aria-valuenow" "117")
    (expect-rect (css "#people-body .ui-tr:nth-child(3) .ui-td" :nth 0) 9 345.5 117 19)
    (press "ArrowRight")
    (expect-attr (css "#people-resize-0") "aria-valuenow" "125")
    (only desktop (drag (css "#people-resize-1") 0.5 0.5 -10 0.5))
    (expect-attr (css "#people-resize-1") "aria-valuenow" "40")
    ; The body scrolls and culls (7 rows: the window starts at row 3, the second child after the
    ; top spacer, which counts as one element); stripes follow the row's index in the list: rows
    ; 3, 5 (children 2, 4) striped, row 4 (child 3) not; then the window starts at row 4.
    (wheel (css "#people-body") 196)
    (expect-text (css "#people-body .ui-tr:nth-child(2)") "Ada 12060Oslo")
    (expect-css (css "#people-body .ui-tr:nth-child(2)") background-color "rgb(242, 242, 244)")
    (expect-css (css "#people-body .ui-tr:nth-child(3)") background-color "rgba(0, 0, 0, 0)")
    (expect-css (css "#people-body .ui-tr:nth-child(4)") background-color "rgb(242, 242, 244)")
    (wheel (css "#people-body") 28)
    (expect-text (css "#people-body .ui-tr:nth-child(3)") "Ada 12866Kyiv")
    (expect-css (css "#people-body .ui-tr:nth-child(3)") background-color "rgba(0, 0, 0, 0)")
    (wheel (css "#people-body") 100000)
    (expect-count (css "#people-body [role=row]") 12)))
