; KT6: a trap outside a task ends the web instance; a fresh instance of the same module mounts
; from `init!` in the cleared root (tests/spec/restart.roc). Here the trap is in a handler: the
; count is back at its init value, and a click works on the new instance.
(test "Restart: a trap in a handler mounts a fresh instance from init"
  (setup
    (app "tests/spec/restart.roc")
    (hosts web))
  (steps
    (click (css "#inc"))
    (click (css "#inc"))
    (expect-text (css "#count") "2")
    (click (css "#crash"))
    (expect-text (css "#count") "0")
    (only web (host expect restarts 1))
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (only web (host expect fatal ""))
    (expect-law)))
