; State list identity and the per-turn bars of the frame loop (perf-010 T5, T6; BOINK_SPECS 6.25)
; on tests/spec/frame_state (State.roc): the world keeps a list of 1000 numbers and sets one in
; place at each turn. The web check host and the DVUI spec host find the heap parts of the model
; after each turn (its box, and each allocation that a word of it points to, but the command
; list): in a steady loop none moves and each has one holder. Every host with a frame loop counts
; the allocations, bytes and largest request of a turn. After #hold the step keeps a second
; holder of the list: each turn copies it (a new pointer, two holders, a request of 8000 bytes
; and more). No GPU is used.
(test "frame state: a state list kept in place, then held twice and copied each turn"
  (setup
    (app "tests/spec/frame_state/app.roc")
    (app "tests/spec/frame_state/app_dvui.roc" dvui)
    (hosts web dvui blitz))
  (steps
    (only dvui (host sim))
    (advance 16)
    (only web (wait 10))
    (advance 16)
    (only web (wait 10))
    (advance 16)
    (only web (wait 10))
    (only web dvui blitz (host frame-stats reset))
    (advance 16)
    (only web (wait 10))
    (advance 16)
    (only web (wait 10))
    (advance 16)
    (only web (wait 10))
    ; a steady turn: two small allocations of the turn's input (the model's list is set in place)
    (only web dvui blitz
      (host expect frame-stats turns 3)
      (host expect frame-stats moved 0)
      (host expect frame-stats shared 0)
      (host expect frame-stats allocs max 2))
    (only web (host expect frame-stats bytes max 140) (host expect frame-stats largest max 72))
    (only dvui (host expect frame-stats bytes max 184) (host expect frame-stats largest max 128))
    (only blitz (host expect frame-stats bytes max 184) (host expect frame-stats largest max 156))
    (only web dvui
      (host expect state-lists watched 2)
      (host expect state-lists turns 3)
      (host expect state-lists moved 0)
      (host expect state-lists shared 0))
    (click (css "#show"))
    (expect-text (css "#shown") "turned")
    (click (css "#hold"))
    (advance 16)
    (only web (wait 10))
    (advance 16)
    (only web (wait 10))
    (only web dvui blitz (host frame-stats reset))
    (advance 16)
    (only web (wait 10))
    (advance 16)
    (only web (wait 10))
    (advance 16)
    (only web (wait 10))
    ; each turn copies the 1000 numbers: one request of 8008 bytes
    (only web dvui blitz
      (host expect frame-stats turns 3)
      (host expect frame-stats largest 8008))
    (only web dvui
      (host expect state-lists watched 3)
      (host expect state-lists moved 3)
      (host expect state-lists shared 3))
    (expect-law)))
