; F3: the web host's answers to the `boink-*` directives of core Http (tests/spec/fetch_directives.roc)
; with the browser's own fetch against platforms/web/www/serve.mjs, where /moved is a 302 to
; /echo-url. Follow gives the final URL (`boink-url`); Error is a network error; Manual is an
; opaque response (status 4 from the host, status 0 in Roc). /echo-url counts the `boink-`
; headers it got (none: rule H6), keeps a repeated request header (a pair list, joined by the
; server), and a `boink-init` that names a method does not replace the request's (the fetch
; options are spread first). Web only: the native hosts' directives have their wire tests
; (hostio/net_tests.rs, tests/dvui/net/net_test.zig).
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
    (until 5000 (expect-text (css "#state") "200 [/echo-url] (GET /echo-url boink:0 x-rep:)"))))
