; A deep link of the served SPA example (DP3): a GET of a path whose last segment has no "."
; gets index.html (status 200), and the client, booted from the absolute /boot.js, shows the
; path the browser opened (boot.js passes `location.pathname` as the flags).
(test "spa: a deep link mounts the app"
  (setup
    (page "/a/b")
    (hosts web))
  (steps
    (expect-status "/a/b" 200)
    (expect-header "/a/b" content-type "text/html; charset=utf-8")
    (expect-body-has "/a/b" "<div id=\"app\"></div>")
    (expect-status "/a/b/" 200)
    (expect-text (css "#path") "/a/b")
    (click (css "#inc"))
    (expect-text (css "#count") "1")))
