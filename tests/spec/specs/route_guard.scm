; The router's guard effect is a `<boink:effect do>` (EF3, docs/EFFECT_DESIGN.md 4, 8): it starts no
; task, so a routed app with no task of its own needs no JSPI. The page has none (`?nojspi`). The
; guard redirects at a navigation and when a write changes its answer (tests/spec/route_guard).
(test "route guard without JSPI: a navigation and a sign-out redirect to the login"
  (setup
    (app "tests/spec/route_guard/app.roc")
    (page "/route_guard/?nojspi")
    (hosts web))
  (steps
    (only web (host expect jspi "absent"))
    (expect-text (css "#page") "home")
    (click (css "#secret"))
    (expect-current-location "/route_guard/login")
    (expect-text (css "#page") "login")
    (click (css "#login"))
    (expect-text (css "#user") "ann")
    (click (css "#secret"))
    (expect-current-location "/route_guard/secret")
    (expect-text (css "#page") "secret")
    (click (css "#logout"))
    (expect-current-location "/route_guard/login")
    (expect-text (css "#page") "login")
    (expect-law)))
