; Converted from tests/dvui/real/dashboard.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). examples/dvui/dashboard_l3/dashboard.roc on the real host (phase 12)
; against the local server (routes.json): five requests at once, each panel as it arrives (a
; 503, not a number, a 404), asia past its 5 s timeout (the request is aborted: the server
; counts it), then the total. Reload mid-round cancels the round with its request in flight
; (counted too); the exit cancels the last round (run.sh checks 3 aborts).
(test "DVUI real/dashboard"
  (setup
    (app "examples/dvui/dashboard_l3/dashboard.roc" dvui)
    (args "@BASE@/d")
    (hosts dvui))
  (steps
    (only dvui (host real))
    (until 3000 (expect-text (css "label") "@BASE@/d/eu: 12\n@BASE@/d/us: failed (Status(503))\n@BASE@/d/asia: ...\n@BASE@/d/africa: failed (not a number)\n@BASE@/d/oceania: failed (Status(404))"))
    (only dvui (host expect running 4))
    (expect-text (css "column") "Reload@BASE@/d/eu: 12\n@BASE@/d/us: failed (Status(503))\n@BASE@/d/asia: ...\n@BASE@/d/africa: failed (not a number)\n@BASE@/d/oceania: failed (Status(404))loading...")
    (until 8000 (expect-text (css "column") "Reload@BASE@/d/eu: 12\n@BASE@/d/us: failed (Status(503))\n@BASE@/d/asia: failed (timed out)\n@BASE@/d/africa: failed (not a number)\n@BASE@/d/oceania: failed (Status(404))total: 12 visits"))
    (only dvui (host expect running 0))
    ; Reload: a new round; its asia request is in flight when Reload comes again.
    (click (css "#reload"))
    (only dvui (until 3000 (host expect running 4)))
    (click (css "#reload"))
    (only dvui (until 3000 (host expect running 4)))
    (expect-text (css "label") "@BASE@/d/eu: 12\n@BASE@/d/us: failed (Status(503))\n@BASE@/d/asia: ...\n@BASE@/d/africa: failed (not a number)\n@BASE@/d/oceania: failed (Status(404))")))
