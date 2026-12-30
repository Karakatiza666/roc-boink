; The spec steps of the recording test host (docs/BOINK_SPECS.md 6.13): `host-answer`,
; `host-event` and `expect-host`, and the `folder` setup form, with no service behind them.
; `io KIND` answers any system kind.
(test "Host steps: staged answers, the request log and host events"
  (setup
    (app "tests/spec/host_steps.roc" macos)
    (folder "photos" ("a.png" "x") ("old/b.png" "y"))
    (folder "empty")
    (hosts macos))
  (steps
    (expect-host)
    ; With no staged answer the kind has no service, and the log stays empty.
    (click (role button :name "Ask"))
    (expect-text (css "text" :nth 0) "3 desktop services: not on macos yet")
    (expect-host)
    ; Answers of one name queue in order.
    (host-answer "io 181" "first")
    (host-answer "io 181" "denied" :status 5)
    (click (role button :name "Ask"))
    (expect-text (css "text" :nth 0) "200 first")
    (click (role button :name "Ask"))
    (expect-text (css "text" :nth 0) "5 denied")
    (expect-host "io 181 \"hello\"")
    (expect-host "io 181 \"hello\"")
    (expect-host)
    ; A held answer waits until its task is canceled.
    (host-answer "io 180" "" :hold)
    (host-answer "io 181" "after")
    (click (role button :name "Hold"))
    (only macos (host expect running 1))
    (click (role button :name "Ask"))
    (expect-text (css "text" :nth 0) "200 after")
    (only macos (host expect running 0))
    (expect-host "io 180 \"wait\"")
    (expect-host "io 181 \"hello\"")
    (expect-host)
    (host-event "media" "prefers-color-scheme dark")
    (expect-text (css "text" :nth 1) "dark")
    (host-event "quit" "")
    (expect-law)))
