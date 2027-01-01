; A replay where the recording has an update that wakes the task in `when!`, and the tape does not
; hold it (tests/spec/tape_send.roc). The click on #wake is not on the tape, so the replay has to
; wake the task when the tape stands at its send.
(test "Tape: a task in when! sends at its place with no update to wake it"
  (setup
    (app "tests/spec/tape_send.roc")
    (hosts web))
  (steps
    (expect-text (css "#line") "open")
    (only web (host tape record))
    (only web (host tape advance "10" "16"))
    (press (css "canvas") "d")
    (only web (host tape advance "20" "16"))
    (expect-text (css "#sent") "sent 0")
    (click (css "#wake"))
    (expect-text (css "#sent") "sent 1")
    (only web (host tape advance "10" "16"))
    (only web (host expect tape-turns "40"))
    (only web (host tape save "tape_wake"))
    (only web (host tape play "tape_wake" "16"))
    (only web (host expect tape-turns "40"))
    (expect-text (css "#sent") "sent 1")))
