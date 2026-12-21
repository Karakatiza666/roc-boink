; Io task handlers (examples/search_l3/app.roc; was tests/e2e/search_test.roc): `on_input_latest`,
; `on_submit_run`, `on_click_run`, `on_click_latest` and a task node. A handler's pending
; write shows before its task ends; a newer search cancels the older one in its request;
; closing a panel cancels its tasks (the request is aborted, the defer still applies); a
; task error is reported. The sleeps are on the test clock: the panel's clock task node
; ticks once per `advance 100` (each tick's next sleep starts when the task resumes). The
; requests are real (serve.mjs: /search takes 600 ms for "a" and 60 ms for "ap", /signup
; 400 ms, /after/1500), so their checks are bounded `until`s, and a canceled task shows as
; a running count that dropped (`(host expect running N)`, `app.tasks()`) before its
; request could have ended, so it cannot write later.
(test "Search: Io task handlers write pending states, cancel older tasks and report errors"
  (setup
    (app "examples/search_l3/app.roc")
    (hosts web))
  (steps
    (expect-text (css "#ticks") "0")
    (advance 100)
    (expect-text (css "#ticks") "1")
    (advance 100)
    (expect-text (css "#ticks") "2")
    ; The panel: a slow load beside the clock; closing the panel cancels both.
    (click (css "#load"))
    (expect-text (css "#busy") "busy")
    (only web (host expect running 2))
    (click (css "#toggle"))
    (until 2000 (expect-text (css "#busy") "idle"))
    (only web (host expect running 0))
    (advance 300)
    (expect-text (css "#ticks") "2")
    (expect-text (css "#loaded") "")
    ; Opening it again mounts a new task node: the clock runs again.
    (click (css "#toggle"))
    (advance 100)
    (expect-text (css "#ticks") "3")
    (click (css "#toggle"))
    (only web (host expect running 0))
    ; Search as you type: "ap" answers first; the "a" task was canceled in its request.
    (fill (css "#query") "a")
    (expect-text (css "#hits") "searching...")
    (fill (css "#query") "ap")
    (until 5000 (expect-text (css "#hits") "apple\napricot\ngrape\npapaya"))
    (only web (host expect running 0))
    (expect-text (css "#searches") "1")
    (fill (css "#query") "boom")
    (until 5000 (expect-text (css "#hits") "error: 500"))
    ; A form: the submit writes "sending" at once, the reply the result.
    (fill (css "#name") "ann")
    (click (css "#send"))
    (expect-text (css "#signup-status") "sending ann")
    (until 5000 (expect-text (css "#signup-status") "welcome ann"))
    (fill (css "#name") "taken")
    (click (css "#send"))
    (until 5000 (expect-text (css "#signup-status") "refused: 409"))
    ; A task that ends with an error (a 404 is `Failed("The server answered 404")`) is reported.
    (click (css "#broken"))
    (until 5000 (expect-task-error "task: Failed(\"The server answered 404\")"))
    ; Tasks in `each` items write their own item; removing an item cancels its task.
    (click (css "#rows .check" :nth 1))
    (click (css "#rows .check" :nth 2))
    (expect-text (css "#rows li" :nth 0) "a:idlecheckremove")
    (expect-text (css "#rows li" :nth 1) "b:checkingcheckremove")
    (expect-text (css "#rows li" :nth 2) "c:checkingcheckremove")
    (click (css "#rows .remove" :nth 1))
    (advance 400)
    (expect-count (css "#rows li") 2)
    (expect-text (css "#rows li" :nth 0) "a:idlecheckremove")
    (expect-text (css "#rows li" :nth 1) "c:okcheckremove")
    ; `on_click_latest`: each click restarts the task, so only the last one writes.
    (click (css "#count"))
    (click (css "#count"))
    (click (css "#count"))
    (expect-text (css "#latest") "waiting")
    (advance 300)
    (expect-text (css "#latest") "click 3")
    (only web (host expect running 0))
    (expect-no-task-errors)
    (expect-law)))
