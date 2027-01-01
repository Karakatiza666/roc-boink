; A replay where a call that cannot wait (`WebSocket.send!`) comes before its place on the tape
; (tests/spec/tape_send.roc). The 50 turns of the recording run with no pause, so the task sends
; after the last one. In the replay it has time to send after the turn that asks for it.
(test "Tape: a send that comes too early gets its answer of the tape"
  (setup
    (app "tests/spec/tape_send.roc")
    (hosts web))
  (steps
    (expect-text (css "#line") "open")
    (only web (host tape record))
    (only web (host tape advance "10" "16"))
    (press (css "canvas") "Space")
    (only web (host tape advance "50" "16"))
    (expect-text (css "#sent") "sent 1")
    (only web (host tape advance "10" "16"))
    (only web (host expect tape-turns "70"))
    (only web (host tape save "tape_early"))
    (only web (host tape play "tape_early" "16"))
    (only web (host expect tape-turns "70"))
    (expect-text (css "#sent") "sent 1")))
