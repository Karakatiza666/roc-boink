; A missing asset of the served SPA example (DP3): a path whose last segment has a "." is a
; file, and a file the server does not have is 404, not the page with 200 (a script tag or a
; fetch of a mistyped asset fails loudly, rather than getting HTML). The same holds under
; `_boink/`, which the server serves as files only.
(test "spa: a missing asset is 404"
  (setup
    (page "/")
    (hosts web))
  (steps
    (expect-status "/nope.js" 404)
    (expect-body-lacks "/nope.js" "<div id=\"app\">")
    (expect-status "/a/app.wasm" 404)
    (expect-status "/_boink/nope.js" 404)
    (expect-body-lacks "/_boink/nope" "<div id=\"app\">")
    (expect-status "/_boink/boot.js" 200)
    (expect-text (css "#path") "/")))
