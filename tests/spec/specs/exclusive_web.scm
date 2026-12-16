; ST10, the web host of `io.exclusive!` (platforms/web/www/locks.js): the lock a task holds is a Web Lock
; of the origin, named under the app's storage prefix (the step `(host expect locks NAMES)` lists the
; held names without the prefix, and `unprefixed NAME` for one that has none). The other runners keep
; their locks in the host, so this spec has no run there (exclusive_hold.scm is the common one).
(test "exclusive!: the web lock is named under the app prefix"
  (setup
    (app "tests/spec/exclusive.roc")
    (seed 1)
    (hosts web))
  (steps
    (click (css "#hold"))
    (expect-text (css "#log") "holding")
    (only web (host expect locks "k"))
    (expect-law)))
