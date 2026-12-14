; Request data in the SSR example's page (DP2; .tmp/design/ssr-review.md S1): a name with
; `"`, `'`, `&`, `<` and `>` reaches the page in a text hole and in an attribute (#hello's
; title), and the flags element always carries the server's `</script><!--`. The raw
; response is checked, not only the DOM: the client sets attributes again after adoption,
; so only the body shows the server's attribute escape (`&quot;`).
(test "ssr: request data is escaped in the page"
  (setup
    (page "/items/2?name=%22%27%26%3Cimg%20src%3Dx%20onerror%3Dwindow.pwned%3D1%3E")
    (hosts web))
  (steps
    (expect-body-has "/items/2?name=%22%27%26%3Cimg%20src%3Dx%20onerror%3Dwindow.pwned%3D1%3E" "<h1 id=\"hello\" title=\"&quot;'&amp;&lt;img src=x onerror=window.pwned=1&gt;\">Hello, \"'&amp;&lt;img src=x onerror=window.pwned=1&gt;!</h1>")
    (expect-body-lacks "/items/2?name=%22%27%26%3Cimg%20src%3Dx%20onerror%3Dwindow.pwned%3D1%3E" "<img")
    ; The flags element: a JSON string whose every `<` is \u003c, so it holds no
    ; `</script` and no `<!--` and ends where the server ended it (the flags are the URL, the
    ; history index and the server's note, one a line).
    (expect-body-has "/items/2?name=%22%27%26%3Cimg%20src%3Dx%20onerror%3Dwindow.pwned%3D1%3E" "<script type=\"application/json\" id=\"boink-flags\">\"/items/2?name=%22%27%26%3Cimg%20src%3Dx%20onerror%3Dwindow.pwned%3D1%3E\\n0\\nRendered")
    (expect-body-has "/items/2?name=%22%27%26%3Cimg%20src%3Dx%20onerror%3Dwindow.pwned%3D1%3E" "\\u003c/script>\\u003c!--\"</script>")
    (expect-body-lacks "/items/2?name=%22%27%26%3Cimg%20src%3Dx%20onerror%3Dwindow.pwned%3D1%3E" "</script><!--")
    ; The flags element is before `#app`: an element of the view with its id comes after it, so
    ; `getElementById` gives the flags.
    (expect-body-has "/items/2" "</head><body><script type=\"application/json\" id=\"boink-flags\">")
    ; The browser: adopted, the decoded name as text and attribute, no element made of it.
    (expect-adopted)
    (expect-text (css "#hello") "Hello, \"'&<img src=x onerror=window.pwned=1>!")
    (expect-attr (css "#hello") title "\"'&<img src=x onerror=window.pwned=1>")
    (expect-count (css "img") 0)
    (expect-count (css "#items li") 2)))
