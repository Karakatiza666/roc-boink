; `{#match}` (JF5, docs/TEMPLATES_DESIGN.md) on the web, Blitz, DVUI and macOS runners, one
; golden: a case change mounts the case with its payload; a drop of an item and an append
; to the payload list; a case change in an act, after which a read of `title` gets the value
; at the act start (the note shows "Tasks"). Twins: tests/spec/match_tpl (web and Blitz),
; tests/boink/target_dvui_match (DVUI), tests/boink/target_macos_match (macOS).
; The hole calls of each click (K2) are checked on macOS only, golden match.macos.verdict: the
; macOS twin has a text field for the title and a checkbox in each row, so its counts are
; not those of the web twin. The drop of a row is 2 calls, the count that
; tests/e2e/match_tpl_test.roc holds for examples/match_tpl on the web.
(test "match: a case change, payload writes and items"
  (setup
    (app "tests/spec/match_tpl/app.roc")
    (app "tests/boink/target_dvui_match/app.roc" dvui)
    (app "tests/boink/target_macos_match/app.roc" macos)
    (hosts web blitz dvui macos))
  (steps
    (expect-count (text "loading") 1)
    (expect-count (role button :name "x") 0)
    (click (role button :name "load"))
    (only macos (expect-calls 14))
    (expect-count (text "Tasks") 1)
    (expect-count (role button :name "x") 3)
    (click (role button :name "x" :nth 0))
    (only macos (expect-calls 2))
    (expect-count (role button :name "x") 2)
    (click (role button :name "add"))
    (only macos (expect-calls 9))
    (expect-count (role button :name "x") 3)
    (click (role button :name "fail"))
    (only macos (expect-calls 3))
    (expect-count (text "gave up") 1)
    (expect-count (text "Tasks") 1)
    (expect-count (role button :name "x") 0)
    (expect-law)))
