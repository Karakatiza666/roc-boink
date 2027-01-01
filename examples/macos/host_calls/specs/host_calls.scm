; MC7: storage and picked files answer as the web does (runtime.js). A release and a digest of
; a handle that is not there answer 4; a `num` other than 0 is the session area; a canceled
; task's storage write and removal answer 2 and change nothing (the store keeps "r", and "a"
; is never written); B, which was not canceled, writes. Kinds 74 to 77: bytes round trip as base64
; text, a non-base64 value answers 6, clearing the area removes every key, durable is granted.
; Kind 81 with a range: the SHA-256 of "from" (4 bytes from byte 6), and of no bytes past the end.
(test "Host calls: the answers of the web"
  (setup
    (app "examples/macos/host_calls/app.roc" macos)
    (local-storage "r" "x")
    (file "hello.txt" "text/plain" "hello from a fixture\n"))
  (steps
    (click (role button :name "Probe"))
    (expect-visible (text "release 4 digest 4 session 200 local 7"))
    (click (role button :name "Start A"))
    (advance 50)
    (click (role button :name "Start B"))
    (advance 100)
    (expect-visible (text "b finished"))
    (expect-storage "b" "written")
    (expect-no-storage "a")
    (expect-storage "r" "x")
    (click (role button :name "Bytes"))
    (expect-visible (text "set 200 back 1,2,3,250 text AQID+g== bad 6 missing 7 durable 1 cleared 200 after 7"))
    (expect-no-storage "r")
    (expect-no-storage "bin")
    (files (role button :name "Pick") "hello.txt")
    (click (role button :name "Part"))
    (expect-visible (text "part 75857a45899985be4c4d941e90b6b396d6c92a4c7437aaf0bf102089fe21379d past e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"))
    (expect-law)))
