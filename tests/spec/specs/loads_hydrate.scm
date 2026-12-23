; LD5 (docs/LOAD_DESIGN.md 7, server values): `init!` sets the entry of one key
; (tests/spec/loads_hydrate). The static render shows it, the page adopts the server's nodes and
; sends no request for it. A key that is not set renders its pending part and loads after the
; mount. Each body run counts itself in the local store (`n-u-` and the key), so the count of
; key 1 is absent until a reload of it.
(test "a load that init! sets: in the static render, and no request"
  (setup
    (page "/loads_hydrate/?hold")
    (hosts web))
  (steps
    (expect-body-has "/loads_hydrate/" "<p id=\"first\">Ann</p>")
    (expect-body-has "/loads_hydrate/" "<p id=\"second\">wait</p>")
    (only web (host release-boot))
    ; not `expect-hydrated`: the second part changes its nodes when its load ends
    (expect-adopted)
    (only web (host expect-repairs 0))
    (expect-text (css "#first") "Ann")
    (expect-text (css "#second") "user 2")
    (expect-storage "n-u-2" "1")
    (expect-no-storage "n-u-1")
    (click (css "#again"))
    (expect-text (css "#first") "user 1")
    (expect-storage "n-u-1" "1")
    (expect-storage "n-u-2" "1")
    (expect-law)))
