; Blitz patch 0071: progress and meter draw a track and a bar, where they showed their
; fallback text, and give assistive technology their value and bounds.
(test "Blitz queue/gauges"
  (setup
    (app "tests/blitz/queue/gauges.roc")
    (hosts blitz))
  (steps
    (size 220 240)
    (only blitz (host expect pixels "tests/blitz/queue/goldens/gauges.png" 32 1))
    (only blitz (host expect numeric "#part" "0.4" "0" "1"))
    (only blitz (host expect numeric "#busy" "none" "0" "1"))
    (only blitz (host expect numeric "#model" "1" "0" "4"))
    (only blitz (host expect numeric "#middle" "5" "0" "10"))
    (click (css "#step"))
    (only blitz (host expect numeric "#model" "2" "0" "4"))
    (only blitz (host expect pixels "tests/blitz/queue/goldens/gauges-stepped.png" 32 1))
    (expect-law)))
