; Converted from tests/desktop/sched/chat.txt (and its DVUI twin tests/dvui/sched/chat.txt) by
; scripts/spec-from-txt.py sched (docs/BOINK_SPECS.md 6.10, SP4e).
; tests/desktop/sched/apps/chat.roc (from examples/dvui/chat.roc) in the simulation host
; (phase 13): two sockets kept open by reconnect loops, the history over HTTPS at the same
; time, "x is typing" timers that a new event restarts (`io.latest!`), our own typing state,
; sends from handlers, the presence heartbeat in a scope with the connection, and reconnects
; with a growing backoff after the peer closes, the transport breaks or the server refuses.
; The scripted peer: `ws URL accept|refuse|fail ...` answer connects, `ws URL send`, `close`,
; `drop` act on the newest open connection, `expect sent` checks what the app sent.
(test "Sched chat"
  (setup
    (app "tests/desktop/sched/apps/chat.roc")
    (app "examples/dvui/chat.roc" dvui)
    (args "https://chat.test")
    (hosts desktop dvui))
  (steps
    (only desktop dvui
      (host ws "wss://chat.test/ws/chat" accept 50)
      (host ws "wss://chat.test/ws/presence" accept 80)
      (host route GET "https://chat.test/api/history?limit=50" 200 "alice\thello\nbob\tyo" 150)
      (host sim)
      (host expect conns 0))
    (expect-text (css "main" :nth 0) "connectingSend")
    (advance 100)
    ; Both sockets are open; the history is still loading.
    (only desktop dvui
      (host expect conns 2)
      (host ws "wss://chat.test/ws/chat" send "carol\tfirst"))
    (expect-text (css "label" :nth 0) "carol: first")
    (advance 50)
    ; The history goes before the live messages.
    (expect-text (css "label" :nth 0) "alice: hello\nbob: yo\ncarol: first")
    (expect-text (css "main" :nth 0) "readyalice: hello\nbob: yo\ncarol: firstSend")
    ; Presence: bob types; a new event 2 s later restarts his 3 s timer.
    (only desktop dvui (host ws "wss://chat.test/ws/presence" send "typing\tbob"))
    (expect-text (css "main" :nth 0) "readyalice: hello\nbob: yo\ncarol: firstbob is typing...Send")
    (advance 2000)
    (only desktop dvui
      (host ws "wss://chat.test/ws/presence" send "typing\tbob")
      (host ws "wss://chat.test/ws/presence" send "typing\tdave"))
    (expect-text (css "main" :nth 0) "readyalice: hello\nbob: yo\ncarol: firstbob, dave are typing...Send")
    (advance 2999)
    (expect-text (css "main" :nth 0) "readyalice: hello\nbob: yo\ncarol: firstbob, dave are typing...Send")
    (advance 1)
    (expect-text (css "main" :nth 0) "readyalice: hello\nbob: yo\ncarol: firstSend")
    ; Our typing: the first key tells the others; later keys do not until 2 s of quiet.
    (only desktop dvui
      (dispatch (css "input") input "he")
      (host expect sent "wss://chat.test/ws/presence" "typing\tme")
      (dispatch (css "input") input "hel")
      (host expect sent "wss://chat.test/ws/presence" none))
    (advance 2000)
    (only desktop dvui
      (dispatch (css "input") input "hell")
      (host expect sent "wss://chat.test/ws/presence" "typing\tme"))
    ; Send from the handler: no task, `send!` never waits.
    (click (css "button"))
    (only desktop dvui
      (host expect sent "wss://chat.test/ws/chat" "hell")
      (host expect sent "wss://chat.test/ws/chat" none))
    (expect-text (css "main" :nth 0) "readyalice: hello\nbob: yo\ncarol: firstSend")
    (only desktop dvui (host ws "wss://chat.test/ws/chat" send "me\thell"))
    (expect-text (css "label" :nth 0) "alice: hello\nbob: yo\ncarol: first\nme: hell")
    ; The heartbeat child sends every 20 s while the presence connection lives.
    (advance 20000)
    (only desktop dvui
      (host expect sent "wss://chat.test/ws/presence" "alive")
      ; The peer closes the chat socket: offline, a send is refused in the handler, and the
      ; loop reconnects after 0.5 s.
      (host ws "wss://chat.test/ws/chat" close 4000 "bye")
      (host expect conns 1)
      (dispatch (css "input") input "lost")
      (host expect sent "wss://chat.test/ws/presence" "typing\tme"))
    (click (css "button"))
    (expect-text (css "main" :nth 0) "offline: not sentalice: hello\nbob: yo\ncarol: first\nme: hellSend")
    (advance 549)
    (only desktop dvui (host expect conns 1))
    (advance 1)
    (only desktop dvui
      (host expect conns 2)
      (host ws "wss://chat.test/ws/chat" send "erin\tback"))
    (expect-text (css "label" :nth 0) "alice: hello\nbob: yo\ncarol: first\nme: hell\nerin: back")
    ; The presence transport breaks while bob types: the typing list is cleared with the
    ; link, the heartbeat stops with its scope. Two refusals: the backoff grows 0.5 s, 1 s,
    ; 2 s, then a connect is accepted and resets it.
    (only desktop dvui
      (host ws "wss://chat.test/ws/presence" send "typing\tbob")
      (host ws "wss://chat.test/ws/presence" refuse "HTTP 503")
      (host ws "wss://chat.test/ws/presence" refuse "HTTP 503")
      (host ws "wss://chat.test/ws/presence" accept 10)
      (host ws "wss://chat.test/ws/presence" drop)
      (host expect conns 1))
    (expect-text (css "label" :nth 0) "alice: hello\nbob: yo\ncarol: first\nme: hell\nerin: back")
    (advance 500)
    (advance 1000)
    (only desktop dvui (host expect conns 1))
    (advance 2009)
    (only desktop dvui (host expect conns 1))
    (advance 1)
    (only desktop dvui (host expect conns 2))
    ; No heartbeat from the old connection: the new one beats 20 s after it opened.
    (advance 19999)
    (only desktop dvui (host expect sent "wss://chat.test/ws/presence" none))
    (advance 1)
    (only desktop dvui
      (host expect sent "wss://chat.test/ws/presence" "alive")
      ; The three: both socket loops and the new heartbeat (the exit closes both sockets, 1001).
      (host expect running 3))))
