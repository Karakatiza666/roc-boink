; An `{#await}` in a hydrated page, release flavor (DP5): adopted (app.hydration only, the
; release page keeps no server nodes), the greet task starts once and settles. A GET of
; `/api/greet` with this spec's own name reads the count: the page's one start plus this GET.
(test "ssr await release: adopted, the task starts once, its settle"
  (setup
    (page "/greet?name=AwaitRelease")
    (hosts web))
  (steps
    (expect-body-has "/greet?name=AwaitRelease" "<span id=\"greet-wait\">Greeting AwaitRelease</span>")
    (expect-adopted)
    (until 5000 (expect-text (css "#greet-ok") "Hi, AwaitRelease! (greeting 1)"))
    (expect-count (css "#greet-wait") 0)
    (wait 500)
    (expect-body-has "/api/greet?name=AwaitRelease" "(greeting 2)")))
