; An `{#await}` in a hydrated page, check flavor (DP5; .tmp/design/ssr.md decision Q4). The
; server renders the await's pending part; the browser adopts it with the rest of the page
; and starts the greet task once, after hydration. `/api/greet` answers after 500 ms and
; counts the greetings of each name (the name is this spec's own), so a GET of it here reads
; how many times the page started the task: its answer is the page's count plus one. The
; click comes after the settle: a write while the task waits breaks the model capture
; promise today (the pending task holds the whole model; DP5 finding, its own row).
(test "ssr await check: pending adopted, the task starts once, its settle"
  (setup
    (page "/greet?name=AwaitCheck")
    (hosts web))
  (steps
    (expect-body-has "/greet?name=AwaitCheck" "<span id=\"greet-wait\">Greeting AwaitCheck</span>")
    (expect-body-lacks "/greet?name=AwaitCheck" "greet-ok")
    (expect-hydrated)
    (expect-text (css "#greet-wait") "Greeting AwaitCheck")
    (expect-law)
    (until 5000 (expect-text (css "#greet-ok") "Hi, AwaitCheck! (greeting 1)"))
    (expect-count (css "#greet-wait") 0)
    (expect-adopted)
    (expect-law)
    (wait 500)
    (expect-body-has "/api/greet?name=AwaitCheck" "(greeting 2)")
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (expect-text (css "#greet-ok") "Hi, AwaitCheck! (greeting 1)")
    (expect-law)
    (wait 500)
    (expect-body-has "/api/greet?name=AwaitCheck" "(greeting 3)")))
