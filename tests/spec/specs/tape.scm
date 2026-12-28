; Record and play of a tape (core `Tape`) on tests/spec/tape.roc: 600 turns of a frame loop with
; no GPU, with keys and the pointer in the input. The tape plays on a new page at another frame
; rate with the same command lists. tests/spec/tape_replay.roc plays the same file in a native
; program (scripts/tape.sh).
(test "Tape: 600 turns are recorded and play with equal command lists"
  (setup
    (app "tests/spec/tape.roc")
    (hosts web))
  (steps
    (only web (host tape record))
    (only web (host tape advance "100" "16"))
    (pointer-move (css "canvas"))
    (only web (host tape advance "100" "33"))
    (press (css "canvas") "Space")
    (only web (host tape advance "100" "16"))
    (press (css "canvas") "d")
    (press (css "canvas") "Space")
    (only web (host tape advance "300" "7"))
    (only web (host expect tape-turns "600"))
    (click (css "#show"))
    (expect-text (css "#shown") "turns 600 taps 2")
    (only web (host tape save "tape"))
    (only web (host tape play "tape" "50"))
    (only web (host expect tape-turns "600"))
    (click (css "#show"))
    (expect-text (css "#shown") "turns 600 taps 2")))
