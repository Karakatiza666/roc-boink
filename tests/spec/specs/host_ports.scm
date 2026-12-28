; Posts to the ports of the host in a frame loop (tests/spec/host_ports.roc), on Blitz: a post to a
; host port gives no mail. tests/e2e/ports_web.mjs checks the same in the web runtime.
(test "host ports: a post to a host port gives no mail"
  (setup
    (app "tests/spec/host_ports.roc")
    (hosts blitz))
  (steps
    (advance 16)
    (only blitz (await-work))
    (advance 16)
    (only blitz (await-work))
    (advance 16)
    (press (css "#show") "Enter")
    (expect-text (css "#other") "other 0")
    (expect-law)))
