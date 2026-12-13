; F3: the web host's answers to the `boink-*` directives of core Http (tests/spec/fetch_directives.roc)
; with the browser's own fetch against platforms/web/www/serve.mjs, where /moved is a 302 to
; /echo-url. Follow gives the final URL (`boink-url`); Error is a network error; Manual is an
; opaque response (status 4 from the host, status 0 in Roc). /echo-url counts the `boink-`
; headers it got (none: rule H6), keeps a repeated request header (a pair list, joined by the
; server), and a `boink-init` that names a method does not replace the request's (the fetch
; options are spread first). Web only: the native hosts' directives have their wire tests
; (hostio/net_tests.rs, tests/dvui/net/net_test.zig).
; F10, the transfers of the add-on stream.js (`Http.open!`): /ndjson (four lines 40 ms apart)
; read event by event comes as more than one chunk, and `collect!` of it has every line and
; reports all 32 bytes; 256 KiB to /count (over XHR) report their upload progress up to the
; whole body; a `body_stream` goes out with fetch's `duplex: "half"`. serve.mjs speaks HTTP/1.1,
; where Chromium refuses a request stream (it needs HTTP/2) with a network error at the request:
; that is the answer here (without `duplex` the fetch call itself throws, another message). The
; echo of a request stream is checked natively (hostio/net_tests.rs, `net_http_transfers`).
(test "http directives: redirect modes, final URL, repeated headers, no directive sent"
  (setup
    (app "tests/spec/fetch_directives.roc")
    (hosts web))
  (steps
    (expect-text (css "#state") "nothing yet")
    (click (css "#follow"))
    (until 5000 (expect-text (css "#state") "200 [/echo-url] (GET /echo-url boink:0 x-rep:)"))
    (click (css "#error"))
    (until 5000 (expect-text (css "#state") "network error"))
    (click (css "#manual"))
    (until 5000 (expect-text (css "#state") "0 [] ()"))
    (click (css "#headers"))
    (until 5000 (expect-text (css "#state") "200 [/echo-url] (GET /echo-url boink:0 x-rep:a, b)"))
    (click (css "#init"))
    (until 5000 (expect-text (css "#state") "200 [/echo-url] (GET /echo-url boink:0 x-rep:)"))
    (click (css "#lines"))
    (until 5000 (expect-text (css "#state") "200 {\"n\":1} {\"n\":2} {\"n\":3} {\"n\":4} chunks>1"))
    (click (css "#collect"))
    (until 5000 (expect-text (css "#state") "{\"n\":1} {\"n\":2} {\"n\":3} {\"n\":4} (32 bytes)"))
    (click (css "#upload"))
    (until 5000 (expect-text (css "#state") "got 262144, sent 262144/262144"))
    (click (css "#duplex"))
    (until 5000 (expect-text (css "#state") "network error: Failed to fetch"))))
