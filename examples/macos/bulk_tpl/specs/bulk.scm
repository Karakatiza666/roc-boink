; Step M6: 1,000 rows mounted at once and a bulk change over 64 rows (500 removed in one
; batch, then 500 mounted). The table's rows follow the list (`expect-rows`), the rows are
; all mounted nodes (`expect-count`), and the table holds views for the rows in sight only
; (`expect-views`; the count is on the log, and the runner fails on AppKit's reentrancy
; warning).
(test "bulk"
  (setup
    (app "examples/macos/bulk_tpl/app.roc" macos))
  (steps
    (expect-visible (text "1000 rows"))
    (expect-count (css "row") 1000)
    (only macos (expect-rows (css "list") 1000))
    (only macos (expect-views (css "list") 1 40))
    (click (role button :name "Odd"))
    (expect-visible (text "500 rows"))
    (expect-count (css "row") 500)
    (only macos (expect-rows (css "list") 500))
    (only macos (expect-views (css "list") 1 40))
    (click (role button :name "All"))
    (expect-visible (text "1000 rows"))
    (expect-count (css "row") 1000)
    (only macos (expect-rows (css "list") 1000))
    (only macos (expect-views (css "list") 1 40))))
