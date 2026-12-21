; Converted from tests/dvui/real/chat.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). examples/dvui/chat_l3/chat.roc on the real host (phase 13) against
; servers.py's scripted peer (ws_routes.json), over ws:// and wss:// (run.sh runs it with both
; bases): the history over HTTP(S) and two sockets at once, a peer's typing event and its 3 s
; timer, sends from handlers, the server closing the chat socket (4000) and the reconnect
; after 0.5 s. At the exit both sockets close with 1001 (run.sh asks the server).
(test "DVUI real/chat"
  (setup
    (app "examples/dvui/chat_l3/chat.roc" dvui)
    (args "@WSBASE@/c")
    (hosts dvui))
  (steps
    (only dvui (host real))
    (until 5000 (expect-text (css "label") "alice: hello\nbob: yo"))
    (only dvui (until 5000 (host expect conns 2)))
    (expect-text (css "column") "readyalice: hello\nbob: yoSend")
    ; Our first key tells the others; the peer answers that bob types.
    (fill (css "text_input") "hi")
    (until 2000 (expect-text (css "column") "readyalice: hello\nbob: yobob is typing...Send"))
    (click (css "button"))
    (until 2000 (expect-text (css "label") "alice: hello\nbob: yo\nme: hi"))
    ; The server closes the chat socket: the loop reconnects after 0.5 s.
    (fill (css "text_input") "/kick")
    (click (css "button"))
    (only dvui
      (until 400 (host expect conns 1))
      (until 3000 (host expect conns 2)))
    (fill (css "text_input") "back")
    (click (css "button"))
    (until 2000 (expect-text (css "label") "alice: hello\nbob: yo\nme: hi\nme: back"))
    ; bob's typing ends 3 s after his last event.
    (until 5000 (expect-text (css "column") "readyalice: hello\nbob: yo\nme: hi\nme: backSend"))
    (only dvui (host expect running 3))))
