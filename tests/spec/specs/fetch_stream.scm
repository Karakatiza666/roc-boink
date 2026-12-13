; F5: a stream (`Io` kinds 29 and 30) read from a stub: the head after `:after` ms, a chunk
; `:every` ms after the one before, then the end (tests/spec/fetch_stub.roc). Native only: the web
; runtime has no stream reads, and the web runner refuses a stub with `:chunks` (`Step.refusal`).
(test "Stubs: stream chunks"
  (setup
    (app "tests/spec/fetch_stub.roc")
    (hosts native))
  (steps
    (stub-http "feed" :url "/stream" :status 200 :after 50 :chunks ("one" "two" "three") :every 20)
    (click (css "#stream"))
    (expect-request :url "/stream" :method "GET")
    (expect-text (css "#chunks") "")
    (advance 50)
    (expect-text (css "#chunks") "")
    (advance 20)
    (expect-text (css "#chunks") "one")
    (advance 20)
    (expect-text (css "#chunks") "one|two")
    (advance 20)
    (expect-text (css "#chunks") "one|two|three")
    (advance 20)
    (expect-text (css "#log") "stream end")
    (expect-law)))
