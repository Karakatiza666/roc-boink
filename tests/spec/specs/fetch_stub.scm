; F5: a stub answers `:after` virtual time, a stream's chunks come `:every` so often, and
; `expect-request` counts what the app sent (tests/spec/fetch_stub.roc). A task that waits for a
; stub keeps the writes it made before the wait (made once), and the answer arrives in the
; order of the times, not of the requests. Native only: the web runner has no HTTP stubs.
(test "Stubs: after, request order, retry, stream chunks, expect-request"
  (setup
    (app "tests/spec/fetch_stub.roc")
    (hosts native))
  (steps
    (expect-text (css "#starts") "0")
    ; Two searches: the first is slower, so the second answers first and the first answers last.
    (stub-http "a" :url "/s/a" :status 200 :body "A" :after 500)
    (stub-http "b" :url "/s/b" :status 200 :body "B" :after 100)
    (click (css "#a"))
    (click (css "#b"))
    (expect-text (css "#starts") "2")
    (expect-text (css "#shown") "")
    (expect-request :url "/s/a" :method "GET")
    (expect-request :url "/s/b" :method "GET" :count 1)
    (advance 99)
    (expect-text (css "#shown") "")
    (advance 1)
    (expect-text (css "#shown") "B")
    (advance 399)
    (expect-text (css "#shown") "B")
    (advance 1)
    (expect-text (css "#shown") "A")
    (expect-text (css "#log") "B,A")
    ; The writes before a wait are not made again when the task runs on.
    (expect-text (css "#starts") "2")
    (expect-request :url "/s/a" :method "GET" :count 1)
    ; A 503 that arrives late, then the retry: two requests, the second from the new stub.
    (stub-http "flaky-503" :url "/flaky" :status 503 :body "no" :after 100)
    (click (css "#flaky"))
    (expect-request :url "/flaky" :method "GET" :count 1)
    (stub-http "flaky-ok" :url "/flaky" :status 200 :body "fine")
    (advance 100)
    (expect-request :url "/flaky" :method "GET" :count 2)
    (expect-text (css "#shown") "fine")
    (expect-text (css "#log") "B,A,fine")
    ; The method, a header (the name in any case, the value exactly) and the body.
    (stub-http "users" :url "/api/users" :status 201 :body "")
    (click (css "#save"))
    (expect-text (css "#log") "B,A,fine,saved")
    (expect-request :url "/api/users" :method "POST" :header ("x-trace" "t1") :body "{\"name\":\"ann\"}")
    (expect-request :url "/api/users" :method "PUT" :count 0)
    (expect-request :url "/api/users" :method "POST" :header ("x-trace" "t2") :count 0)
    (expect-request :url "/api/users" :method "POST" :body "{}" :count 0)
    ; A stream: the head after 50 ms, then a chunk every 20 ms.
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
    (expect-text (css "#log") "B,A,fine,saved,stream end")
    (expect-law)))
