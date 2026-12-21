; A failing spec, kept for its golden (hydrate_lacks.verdict): the page has "Hello, Ada!",
; so expect-body-lacks of it fails. It kills a lacks step that passes whatever the body
; holds (scripts/spec-web.sh, DP0); hydrate.scm's lacks steps kill one that checks "has".
(test "hydrate: the body has what lacks says it does not"
  (setup
    (page "/hydrate_l3/")
    (hosts web))
  (steps
    (expect-body-has "/hydrate_l3/" "Hello, Ada!")
    (expect-body-lacks "/hydrate_l3/" "Hello, Ada!")))
