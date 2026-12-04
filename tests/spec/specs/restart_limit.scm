; KT6: `restarts` (default 3) limits the restarts of a page load. Each restart shows count 0
; (the old page shows 1). The trap after the third restart ends the app: `onFatal` once with
; the trap, the page stays as it is, and later clicks do nothing.
(test "Restart: the trap after the last restart calls onFatal once and ends the app"
  (setup
    (app "tests/spec/restart.roc")
    (hosts web))
  (steps
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (click (css "#crash"))
    (expect-text (css "#count") "0")
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (click (css "#crash"))
    (expect-text (css "#count") "0")
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (click (css "#crash"))
    (expect-text (css "#count") "0")
    (only web (host expect restarts 3))
    (only web (host expect fatal ""))
    (expect-law)
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (click (css "#crash"))
    (only web (host expect fatal "trap"))
    (only web (host expect restarts 3))
    (click (css "#inc"))
    (click (css "#bad"))
    (expect-text (css "#count") "1")
    (only web (host expect fatal "trap"))))
