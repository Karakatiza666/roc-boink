; Design 0010, MV-SV2: child processes, the environment and open in the macOS engine. The
; processes run for real (the IO pool), so `await-work` delivers their answers. A canceled
; `run!` ends at once and its child is killed. A test run opens nothing: the host records
; the request.
(test "Processes: run, spawn, write, kill, cancel; env and open"
  (setup
    (app "examples/macos/processes/app.roc" macos))
  (steps
    (click (role button :name "Run"))
    (only macos (await-work))
    (expect-visible (text "run 200 code 0 out hello world; missing 4 /no/such/program"))
    (click (role button :name "Spawn"))
    (only macos (await-work))
    (expect-visible (text "lines one,two code 3"))
    (click (role button :name "Echo"))
    (only macos (await-work))
    (expect-visible (text "wrote 200 read ping after close 3 code 0"))
    (click (role button :name "Kill"))
    (only macos (await-work))
    (expect-visible (text "killed 143"))
    (click (role button :name "Sleep"))
    (expect-visible (text "sleeping"))
    (only macos (host expect running 1))
    (click (role button :name "Stop"))
    (expect-visible (text "stopped"))
    (only macos (host expect running 0))
    (only macos (await-work))
    (expect-visible (text "stopped"))
    (host-answer "open" "")
    (host-answer "open" "denied" :status 6)
    (click (role button :name "System"))
    (expect-visible (text "unset 7 path 200 opened 200 refused 6 denied"))
    (expect-host "open https://example.com/docs")
    (expect-host "open /no/such/file")
    (expect-host)
    (expect-law)))
