; Concurrent direct-style tasks and the waits of Await on examples/tasks_l3/app.roc (docs 5.3). Many
; tasks wait at the same time; each recursed before its waits and checks its frames after
; them, so a wrong stack copy gives a count below the depth. The sleeps are on the test clock
; (`advance`; a task's next sleep starts when it resumes, so two sleeps in a row take two
; advances); the request (/after/300) and the digests are real, in bounded `until`s.
; tests/e2e/tasks_l3_test.roc keeps the reads of the host's waiting tasks, saved stack bytes,
; dropped replies and the stack canary (`app.waiting()`, `app.saved()`, `app.dropped()`,
; `stack_canary_ok`) and the `now!` check against the real time, until RT1i.
(test "Tasks: concurrent waits, rows, a stack overflow, the waits of Await"
  (setup
    (app "examples/tasks_l3/app.roc")
    (hosts web)
    (file "notes.txt" "text/plain" "Joy streams these bytes straight from the browser. The wasm never copies them.\n"))
  (steps
    ; Two tasks wait at the same time: A sleeps (700 ms, then 30), B waits for a request
    ; (300 ms of real time, then sleeps 30). Other events run while they wait.
    (click (css "#deep-a"))
    (click (css "#deep-b"))
    (only web (host expect running 2))
    (click (css "#inc"))
    (click (css "#inc"))
    (expect-text (css "#inc") "count 2")
    ; B ends first. Each frame of its 201 levels is intact, and A still waits.
    (until 3000 (expect-text (css "#b") "b: 201/201 at 2"))
    (expect-text (css "#a") "a:")
    (only web (host expect running 1))
    (click (css "#inc"))
    (advance 700)
    (advance 30)
    (expect-text (css "#a") "a: 301/301 at 3")
    (only web (host expect running 0))
    ; 40 tasks with other depths and times (40 to 439 ms, then 30), with events while they wait.
    (click (css "#many"))
    (only web (host expect running 40))
    (click (css "#inc"))
    (advance 440)
    (advance 30)
    (expect-text (css "#many-done") "many: 40 done, 0 bad")
    (only web (host expect running 0))
    ; Tasks in rows: the rows move while they wait, and the row of one task goes (its task is
    ; canceled).
    (click (css "li:nth-child(1) .slow"))
    (click (css "li:nth-child(2) .fast"))
    (click (css "li:nth-child(3) .slow"))
    (only web (host expect running 3))
    (click (css "#reverse"))
    (click (css "#drop-r2"))
    (expect-count (css "li") 3)
    (expect-text (css "li:nth-child(1)") "r3fastslow")
    (expect-text (css "li:nth-child(2)") "r1fastslow")
    (expect-text (css "li:nth-child(3)") "r0fastslow")
    ; The task of the row that went still waits; its reply is dropped when it ends.
    (only web (host expect running 3))
    (advance 300)
    (advance 30)
    (expect-text (css "li:nth-child(2)") "r1 300 41/41fastslow")
    (advance 570)
    (advance 30)
    (expect-text (css "li:nth-child(1)") "r3fastslow")
    (expect-text (css "li:nth-child(3)") "r0 900 41/41fastslow")
    (only web (host expect running 0))
    ; A stack overflow in a task while task A waits: the canary check traps, the host gives
    ; the stack back, and A ends with intact frames; the task that overflowed writes nothing.
    (click (css "#deep-a"))
    (click (css "#boom"))
    (advance 10)
    (expect-task-error "task: RuntimeError: unreachable")
    (click (css "#inc"))
    (expect-text (css "#inc") "count 5")
    (advance 690)
    (advance 30)
    (expect-text (css "#a") "a: 301/301 at 5")
    (expect-text (css "#boom-out") "boom:")
    (only web (host expect running 0))
    ; The waits of Await: a digest of bytes, a digest of a picked file, the page's location (the
    ; runner starts every spec at "/").
    (click (css "#digest"))
    (until 3000 (expect-text (css "#digest-out") "digest: ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))
    (files (css "#file") "notes.txt")
    (click (css "#hash-file"))
    (until 3000 (expect-text (css "#file-hash") "file: 8c42a10b9677385bcd3ac511337917a9e2055f38cb54610727c38c5e90879995"))
    (click (css "#url"))
    (until 3000 (expect-text (css "#url-out") "url: /"))
    (only web (host expect running 0))
    (expect-no-task-errors)
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
