; The service counters of the check hosts (perf-010 T4, BOINK_SPECS 6.25) on
; tests/spec/service_steady (Steady.roc): a service that sets one number of its 1000 in place at
; each message and answers the message itself, and the same service with a second holder of
; its list, which copies the 8000 bytes at each message. The counters are the steps since the
; reset and the most Roc allocations and requested bytes of one step, counted around the Roc
; call of the step (not the input list that the host makes). The web host counts them in the
; service's worker (`stat_allocs` of its instance, jobs.js `jobStats`); DVUI on the service's
; thread (hostlib/jobs `service_stats`).
(test "service counters: a steady service, then one that copies its list"
  (setup
    (app "tests/spec/service_steady/app.roc")
    (app "tests/spec/service_steady/app_dvui.roc" dvui)
    (seed 1)
    (hosts web dvui))
  (steps
    (click (css "#warm"))
    (only web (until 20000 (expect-text (css "#log") "warm: 4 4 4 4 4 4")))
    (only dvui
      (await-work)
      (expect-text (css "#log") "warm: 4 4 4 4 4 4"))
    (only web dvui (host service-stats reset))
    (click (css "#steady"))
    (only web (until 20000 (expect-text (css "#log") "warm: 4 4 4 4 4 4, steady: 4 4 4 4 4 4 4 4 4 4")))
    (only dvui
      (await-work)
      (expect-text (css "#log") "warm: 4 4 4 4 4 4, steady: 4 4 4 4 4 4 4 4 4 4"))
    ; no allocation in a step: the next step's function takes the block of the last one (core
    ; Worker `plain_of`, the box of that function is what the host holds) and the list is set in
    ; place. At --opt=speed and size only: a dev build of Roc makes a new block for the function at
    ; each step, so the DVUI drivers run this spec at speed (scripts/spec-driver.sh `opts_of`)
    (only web dvui
      (host expect service-stats steps 10)
      (host expect service-stats allocs 0)
      (host expect service-stats bytes 0))
    (only web dvui (host service-stats reset))
    (click (css "#held"))
    (only web (until 20000 (expect-text (css "#log") "warm: 4 4 4 4 4 4, steady: 4 4 4 4 4 4 4 4 4 4, held: 4 4 4 4 4 4 4 4 4 4")))
    (only dvui
      (await-work)
      (expect-text (css "#log") "warm: 4 4 4 4 4 4, steady: 4 4 4 4 4 4 4 4 4 4, held: 4 4 4 4 4 4 4 4 4 4"))
    ; the copy of the 1000 numbers at each step: 8008 bytes more
    (only web dvui (host expect service-stats steps 10))
    (only web (host expect service-stats bytes 8008))
    (only dvui (host expect service-stats bytes 8008))
    (expect-law)))
