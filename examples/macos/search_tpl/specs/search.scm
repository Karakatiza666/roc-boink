; `{#await}` on the macOS platform (step M10, AW6 step 6.5b), the twin of the web search_tpl's
; browser test, on the fake clock. The pending part shows at the mount; the short form's words
; settle at 100 ms (an `{#each}` over the part value), the search of "a" at 300 ms (`then`).
; A write of `count` calls the settled part's hole. "slow" takes 2 s: "b" is a new key, so the
; pending part of "slow" goes and its task is canceled: it never settles (a settle that came
; would be a convention report, which `expect-law` reads). "fail" settles its `catch` part;
; Retry is a new key and the search finds it. `later` writes the query from a task: the
; await's task that starts in that write's refresh is owned by its pending part, so "b"
; cancels it.
(test "Search: pending, then, catch, a superseded search, the words"
  (setup
    (app "examples/macos/search_tpl/app.roc" macos))
  (steps
    (expect-visible (text "Searching a"))
    (expect-absent (text "got"))
    (advance 100)
    (expect-visible (text "got"))
    (expect-visible (text "words"))
    (expect-visible (text "Searching a"))
    (advance 200)
    (expect-absent (text "Searching a"))
    (expect-visible (text "a: found n=0"))
    (click (role button :name "inc"))
    (expect-calls 2)
    (expect-visible (text "a: found n=1"))
    (fill (css "text-field") "slow")
    (expect-visible (text "Searching slow"))
    (advance 1000)
    (fill (css "text-field") "b")
    (expect-visible (text "Searching b"))
    (advance 300)
    (expect-visible (text "b: found n=1"))
    (advance 2000)
    (expect-absent (text "slow: found n=1"))
    (expect-visible (text "b: found n=1"))
    (fill (css "text-field") "fail")
    (advance 300)
    (expect-visible (text "NotFound(\"fail\")"))
    (click (role button :name "Retry"))
    (expect-visible (text "Searching fail"))
    (advance 300)
    (expect-visible (text "fail: found n=1"))
    (expect-absent (role button :name "Retry"))
    (click (role button :name "later"))
    (advance 50)
    (expect-visible (text "Searching late"))
    (fill (css "text-field") "b")
    (advance 300)
    (expect-visible (text "b: found n=1"))
    (advance 300)
    (expect-visible (text "b: found n=1"))
    (expect-law)))
