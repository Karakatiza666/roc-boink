; WebSockets (examples/sockets_l3/app.roc; was tests/e2e/sockets_l3_test.roc): connect, send and
; receive text and binary, the buffered amount, `receive_within!` timing out, what the
; browser cannot do (ping, a close code other than 1000 or 3000 to 4999), a server close,
; the message limit, a failed connect, `Io.restrict` without `net`; a connection owned by a
; task node that closes (1000, "scope ended") when its panel closes, a handler that sends on
; a stored connection, and a `Task.scope!` that closes its connection when it returns. The
; sockets are real (serve.mjs /ws/echo), so the checks are bounded `until`s (which move the
; test clock with the real time, so `receive_within!(100)` times out in them), and the
; server's log of opens and closes is GET /ws/log. The open sockets (`app.sockets()`) are
; not a spec check: tests/e2e/sockets_l3_test.roc keeps them.
(test "Sockets: the WebSocket interface, a panel's connection and a scoped one"
  (setup
    (app "examples/sockets_l3/app.roc")
    (hosts web))
  (steps
    (click (css "#echo"))
    (until 5000 (expect-text (css "#steps") "open|text hi|binary [1, 2, 3]|buffered 0|timed out|network not in a browser: ping|invalid close|closed 4001 bye clean Peer|closed 4001 bye clean Peer|closed 1009 message too big unclean Us|network connect failed|denied|done"))
    (until 2000 (expect-body-has "/ws/log" "\"open /ws/echo?who=echo\",\"server close /ws/echo?who=echo 4001 bye\",\"client close /ws/echo?who=echo 4001 bye\""))
    (expect-body-lacks "/ws/log" "who=denied")
    ; A connection for the life of a panel; a handler sends on it.
    (click (css "#toggle"))
    (until 5000 (expect-text (css "#panel-status") "open"))
    (expect-text (css "#link") "online")
    (click (css "#send"))
    (until 5000 (expect-text (css "#echoes") "ping 0"))
    (click (css "#send"))
    (until 5000 (expect-text (css "#echoes") "ping 0,ping 1"))
    ; Closing the panel cancels the task in its receive; the connection closes with it
    ; (1000, "scope ended"), and the defer marks the link offline.
    (click (css "#toggle"))
    (until 5000 (expect-text (css "#link") "offline"))
    (only web (until 5000 (host expect running 0)))
    (until 2000 (expect-body-has "/ws/log" "\"open /ws/echo?who=panel\",\"client close /ws/echo?who=panel 1000 scope ended\""))
    ; One `Task.scope!` per connection: it closes when the scope returns.
    (click (css "#scoped"))
    (until 5000 (expect-text (css "#scoped-out") "one"))
    (until 2000 (expect-body-has "/ws/log" "\"open /ws/echo?who=scoped\",\"client close /ws/echo?who=scoped 1000 scope ended\""))
    (only web (until 5000 (host expect running 0)))
    (expect-no-task-errors)
    (expect-law)))
