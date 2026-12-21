; Converted from tests/dvui/real/uploads.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). examples/dvui/uploads_l3/uploads.roc on the real host (phase 12): 3
; slots by `when!`, 4 PUTs of 250,000 bytes per file (100 ms each at the server, 1 s for f3),
; f4 part 1 fails with 500; Cancel all cancels the running row in its request; Retry runs it
; again.
(test "DVUI real/uploads"
  (setup
    (app "examples/dvui/uploads_l3/uploads.roc" dvui)
    (args "@BASE@/u")
    (hosts dvui))
  (steps
    (only dvui
      (host real)
      (host expect running 1))
    (click (css "#add"))
    (click (css "#add"))
    (click (css "#add"))
    (click (css "#add"))
    (click (css "#add"))
    (only dvui
      (host expect texts "row.item" "file 0 0% RunningRetry" "file 1 0% RunningRetry" "file 2 0% RunningRetry" "file 3 0% QueuedRetry" "file 4 0% QueuedRetry")
      (until 5000 (host expect texts "row.item" "file 0 100% DoneRetry" "file 1 100% DoneRetry" "file 2 100% DoneRetry" "file 3 0% RunningRetry" "file 4 26% Failed(\"HTTP 500\")Retry")))
    (click (css "#cancel"))
    (only dvui
      (host expect texts "row.item" "file 0 100% DoneRetry" "file 1 100% DoneRetry" "file 2 100% DoneRetry" "file 3 0% CanceledRetry" "file 4 26% Failed(\"HTTP 500\")Retry")
      (until 2000 (host expect running 1)))
    (click (css "button" :nth 6))
    (only dvui
      (until 8000 (host expect texts "row.item" "file 0 100% DoneRetry" "file 1 100% DoneRetry" "file 2 100% DoneRetry" "file 3 100% DoneRetry" "file 4 26% Failed(\"HTTP 500\")Retry"))
      (until 2000 (host expect running 1)))))
