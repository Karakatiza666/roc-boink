; H1 (RV5), the check flavor: the page of the view from data, in a component and in a `{#match}` case,
; keeps every server node (`expect-hydrated`: no repair), the render law holds, and so it does after
; a client navigation to a page with another value.
(test "ssr values check: the server's nodes are kept, and the render law"
  (setup
    (page "/values")
    (hosts web))
  (steps
    (expect-hydrated)
    (expect-adopted)
    (expect-law)
    (click (css "#hide"))
    (expect-count (css "#hidden") 1)
    (click (css "#to-gallery"))
    (expect-count (css "#doc-gallery") 1)
    (click (css "#to-values"))
    (expect-count (css "#doc-first") 1)
    (expect-law)))
