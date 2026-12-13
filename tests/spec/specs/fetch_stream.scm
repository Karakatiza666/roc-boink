; F5, F10: a transfer (`Http.open!`, `Io` kinds 105 to 109) read from a stub: the head after
; `:after` ms, a chunk `:every` ms after the one before, then the end (tests/spec/fetch_stub.roc).
; The native runner answers the reads (wait kinds 205 and 206); the web runner's stub in the page
; (platforms/web/www/test-http.js) gives stream.js a body stream on the test clock.
(test "Stubs: stream chunks, cancel, collect!"
  (setup
    (app "tests/spec/fetch_stub.roc")
    (hosts web native))
  (steps
    ; The chunk "stop" cancels the transfer, so "never" is not read.
    (stub-http "stream" :url "/stream" :status 200 :after 50 :chunks ("one" "two" "stop" "never") :every 20)
    (click (css "#stream"))
    (expect-request :url "/stream" :method "GET")
    (expect-text (css "#chunks") "")
    (advance 50)
    (expect-text (css "#chunks") "")
    (expect-text (css "#log") "head 200")
    (advance 20)
    (expect-text (css "#chunks") "one")
    (advance 20)
    (expect-text (css "#chunks") "one|two")
    (advance 20)
    (expect-text (css "#chunks") "one|two|stop")
    (expect-text (css "#log") "head 200,stream end")
    (advance 20)
    (expect-text (css "#chunks") "one|two|stop")
    ; `collect!`: every chunk, the bytes received after each, then the whole text.
    (stub-http "feed" :url "/feed" :status 200 :chunks ("ab" "cde" "f") :every 10)
    (click (css "#collect"))
    (advance 10)
    (advance 10)
    (expect-text (css "#shown") "")
    (advance 10)
    (expect-text (css "#shown") "abcdef")
    (expect-text (css "#log") "head 200,stream end,got 2,got 5,got 6")
    (expect-law)))
