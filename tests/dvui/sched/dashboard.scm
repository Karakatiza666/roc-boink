; Converted from tests/blitz/sched/dashboard.txt (and its DVUI twin
; tests/dvui/sched/dashboard.txt) by scripts/spec-from-txt.py sched (docs/BOINK_SPECS.md 6.10,
; SP4e). tests/blitz/sched/apps/dashboard.roc (from examples/dvui/dashboard_l3/dashboard.roc, phase 11):
; Task.all! over five panels, each with its own Task.timeout!; every panel writes its part
; when it ends (partial results), the total comes when all have ended. HTTP is the script's
; routes; oceania has none (a network error).
(test "Sched dashboard"
  (setup
    (app "tests/blitz/sched/apps/dashboard.roc")
    (app "examples/dvui/dashboard_l3/dashboard.roc" dvui)
    (args "http://a.test")
    (hosts blitz dvui))
  (steps
    (only blitz dvui
      (host route GET "http://a.test/eu" 200 "12" 120)
      (host route GET "http://a.test/us" 503 "" 40)
      (host route GET "http://a.test/asia" 200 "30" 6000)
      (host route GET "http://a.test/africa" 200 "x" 10)
      (host sim))
    (expect-text (css "label" :nth 0) "http://a.test/eu: ...\nhttp://a.test/us: ...\nhttp://a.test/asia: ...\nhttp://a.test/africa: ...\nhttp://a.test/oceania: failed (HttpErr(Network(\"no route\")))")
    (advance 50)
    (advance 100)
    (expect-text (css "label" :nth 0) "http://a.test/eu: 12\nhttp://a.test/us: failed (Status(503))\nhttp://a.test/asia: ...\nhttp://a.test/africa: failed (not a number)\nhttp://a.test/oceania: failed (HttpErr(Network(\"no route\")))")
    (only blitz dvui (host expect running 4))
    ; asia times out at 5 s; then the total.
    (advance 4850)
    (expect-text (css "label" :nth 0) "http://a.test/eu: 12\nhttp://a.test/us: failed (Status(503))\nhttp://a.test/asia: failed (timed out)\nhttp://a.test/africa: failed (not a number)\nhttp://a.test/oceania: failed (HttpErr(Network(\"no route\")))")
    (only blitz dvui (host expect running 0))
    ; Reload cancels a running round with its requests and starts a new one.
    (click (css "#reload"))
    (advance 60)
    (click (css "#reload"))
    (advance 130)
    (only blitz dvui (host expect running 4))
    (advance 5000)
    (only blitz dvui (host expect running 0))))
