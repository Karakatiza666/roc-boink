; Text wraps around a float. It ran under the floating box: the host was built without
; Blitz's feature `floats`.
(test "Blitz queue/floats"
  (setup
    (app "tests/blitz/queue/floats.roc")
    (hosts blitz))
  (steps
    (size 260 340)
    (only blitz (host expect pixels "tests/blitz/queue/goldens/floats.png" 32 1))
    (expect-law)))
