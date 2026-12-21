; H1 (RV5, docs/RENDER_VALUE_DESIGN.md 6): a page whose views are built from data (`{@render e}`)
; in a component (#card) and in a `{#match}` case (#doc-first). The server prints them with no marker
; and the browser adopts them as they are (the check flavor's `ssr_values_check` also holds that
; every server node is kept). A write that changes the `{#match}` case, then client navigations to
; other pages with other values (mounted from data in the browser), and back.
(test "ssr values: a view from data in a component and in a match case"
  (setup
    (page "/values")
    (hosts web))
  (steps
    (expect-status "/values" 200)
    (expect-body-has "/values" "<div id=\"card\"><article id=\"doc-card\"><h2>Doc card</h2><p>Text of card.</p></article></div>")
    (expect-body-has "/values" "<article id=\"doc-first\"><h2>Doc first</h2><p>Text of first.</p></article>")
    (expect-body-lacks "/values" "boink:derive")
    (expect-adopted)
    (expect-document-title "Values")
    (expect-count (css "#card article") 1)
    (expect-count (css "#doc-first") 1)
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (click (css "#hide"))
    (expect-count (css "#doc-first") 0)
    (expect-count (css "#hidden") 1)
    (expect-count (css "#card article") 1)
    (click (css "#to-gallery"))
    (expect-current-location "/gallery")
    (expect-document-title "Gallery")
    (expect-count (css "#doc-gallery h2") 1)
    (expect-text (css "#doc-gallery p") "Text of gallery.")
    (expect-count (css "#card") 0)
    (expect-text (css "#count") "1")
    (click (css "#to-values"))
    (expect-current-location "/values")
    (expect-count (css "#doc-card") 1)
    (expect-count (css "#doc-first") 1)
    (expect-text (css "#doc-first h2") "Doc first")))
