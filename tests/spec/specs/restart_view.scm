; KT6: a trap in the view (tests/spec/restart.roc: `bad` makes the count's hole crash) ends
; the instance as one in a handler does; the new one mounts from `init!`.
(test "Restart: a trap in the view mounts a fresh instance from init"
  (setup
    (app "tests/spec/restart.roc")
    (hosts web))
  (steps
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (click (css "#bad"))
    (expect-text (css "#count") "0")
    (only web (host expect restarts 1))
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (expect-law)))
