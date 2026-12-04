; KT6: `restarts: 0` means no restart: the first trap calls onFatal. The shared page passes
; ?restarts=N to `mount` (platforms/web/www/index.html); a served page has no test clock.
(test "Restart: restarts 0 calls onFatal at the first trap"
  (setup
    (app "tests/spec/restart.roc")
    (page "/restart/?restarts=0")
    (hosts web))
  (steps
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (click (css "#crash"))
    (only web (host expect fatal "trap"))
    (only web (host expect restarts 0))
    (click (css "#inc"))
    (expect-text (css "#count") "1")))
