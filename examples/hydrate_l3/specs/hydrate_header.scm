; A failing spec, kept for its golden (hydrate_header.verdict): the page's content-type is
; text/html, so a check of another value fails. It kills a header step that reads only
; whether the header is there (scripts/spec-web.sh, DP0).
(test "hydrate: a header with another value"
  (setup
    (page "/hydrate_l3/")
    (hosts web))
  (steps
    (expect-header "/hydrate_l3/" content-type "text/html")
    (expect-header "/hydrate_l3/" content-type "text/plain")))
