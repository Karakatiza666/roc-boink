; `{#match}` (JF5, docs/TEMPLATES_DESIGN.md) on the web, Blitz, DVUI and macOS runners, one
; golden: a case change mounts the case with its payload; a drop of an item and an append
; to the payload list; a case change in an act, after which a read of `title` gets the value
; at the act start (the note shows "Tasks"). Twins: tests/spec/match_tpl (web and Blitz),
; tests/boink/target_dvui_match (DVUI), tests/boink/target_macos_match (macOS).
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
    (expect-count (text "Tasks") 1)
    (expect-count (role button :name "x") 3)
    (click (role button :name "x" :nth 0))
    (expect-count (role button :name "x") 2)
    (click (role button :name "add"))
    (expect-count (role button :name "x") 3)
    (click (role button :name "fail"))
    (expect-count (text "gave up") 1)
    (expect-count (text "Tasks") 1)
    (expect-count (role button :name "x") 0)
    (expect-law)))
