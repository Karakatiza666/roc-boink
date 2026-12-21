; A lazy `{#each}` on a served page (WN3, docs/GUIDE.md "Lazy lists"): the server renders the
; places [0, initial) (15 rows) with no spacer, and the runtime's first refresh mounts the same
; places, so hydration adopts the server's nodes and no row is mounted again. Then the range
; settles (the box shows the 15 rows: the same range, no write), and a scroll moves it. Web only.
(test "hydrate: the server's rows of a lazy each are adopted"
  (setup
    (page "/hydrate_lazy_l3/")
    (hosts web))
  (steps
    (expect-body-has "/hydrate_lazy_l3/" "<div class=\"row\">row 14</div>")
    (expect-body-lacks "/hydrate_lazy_l3/" "<div class=\"row\">row 15</div>")
    (expect-body-lacks "/hydrate_lazy_l3/" "boink-spacer")
    (expect-hydrated)
    (expect-adopted)
    (expect-count (css "#box .row") 15)
    (expect-range (css "#box") 0 15 100)
    (expect-text (css "#status") "0 to 15 of 100")
    (expect-law)
    (scroll (css "#box") 40 15)
    (expect-count (css "#box .row") 15)
    (expect-text (css "#box .row" :nth 0) "row 40")
    (expect-text (css "#status") "40 to 55 of 100")
    (expect-law)))
