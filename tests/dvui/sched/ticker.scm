; Converted from tests/desktop/sched/ticker.txt (and its DVUI twin
; tests/dvui/sched/ticker.txt) by scripts/spec-from-txt.py sched (docs/BOINK_SPECS.md 6.10,
; SP4e). tests/desktop/sched/apps/ticker.roc (from examples/dvui/ticker.roc) in the simulation
; host (phase 13): each exchange row owns its feed task while it is on; one `Task.scope!` per
; connection holds the socket, the `sync!` child (it follows the wanted symbols with `when!`
; and sends sub/unsub) and the status defer. A snapshot over HTTP fills only where no live
; update came first. Turning a row off cancels its feed: the scope's end closes the socket
; with 1001 and the defer shows "reconnecting". A peer close or a refused connect reconnects
; after 0.5 s.
(test "Sched ticker"
  (setup
    (app "tests/desktop/sched/apps/ticker.roc")
    (app "examples/dvui/ticker.roc" dvui)
    (args "http://t.test")
    (hosts desktop dvui))
  (steps
    (only desktop dvui
      (host ws "ws://t.test/binance/ws" accept 10)
      (host ws "ws://t.test/kraken/ws" accept 20)
      (host ws "ws://t.test/coinbase/ws" refuse "HTTP 503")
      (host ws "ws://t.test/coinbase/ws" accept 30)
      (host route GET "http://t.test/binance/snapshot?s=BTC,ETH" 200 "BTC\t100\nETH\t10" 40)
      (host route GET "http://t.test/kraken/snapshot?s=BTC,ETH" 200 "BTC\t101\nETH\t11" 40)
      (host route GET "http://t.test/coinbase/snapshot?s=BTC,ETH" 200 "BTC\t102\nETH\t12" 40)
      (host route GET "http://t.test/binance/snapshot?s=SOL" 200 "SOL\t1" 40)
      (host route GET "http://t.test/kraken/snapshot?s=SOL" 200 "SOL\t2" 40)
      (host route GET "http://t.test/coinbase/snapshot?s=SOL" 200 "SOL\t3" 40)
      (host route GET "http://t.test/kraken/snapshot?s=BTC,SOL" 200 "BTC\t201\nSOL\t22" 40)
      (host route GET "http://t.test/binance/snapshot?s=BTC,SOL" 200 "BTC\t300\nSOL\t30" 40)
      (host sim)
      (host expect running 3))
    (expect-count (css "div.exchange") 3)
    (expect-text (css "div.exchange" :nth 0) "binance: offon/off")
    (expect-text (css "div.exchange" :nth 1) "kraken: offon/off")
    (expect-text (css "div.exchange" :nth 2) "coinbase: reconnectingon/off")
    ; binance connects at 10 ms and subscribes; a live BTC update comes before its snapshot.
    (advance 10)
    (expect-count (css "div.exchange") 3)
    (expect-text (css "div.exchange" :nth 0) "binance: liveon/off")
    (expect-text (css "div.exchange" :nth 1) "kraken: offon/off")
    (expect-text (css "div.exchange" :nth 2) "coinbase: reconnectingon/off")
    (only desktop dvui
      (host expect sent "ws://t.test/binance/ws" "sub BTC")
      (host expect sent "ws://t.test/binance/ws" "sub ETH")
      (host expect sent "ws://t.test/binance/ws" none)
      (host ws "ws://t.test/binance/ws" send "BTC\t99"))
    (advance 10)
    (only desktop dvui
      (host expect sent "ws://t.test/kraken/ws" "sub BTC")
      (host expect sent "ws://t.test/kraken/ws" "sub ETH"))
    (advance 50)
    ; The snapshot did not overwrite the live BTC.
    (expect-text (css "label" :nth 0) "BTC  binance 99  kraken 101  coinbase -\nETH  binance 10  kraken 11  coinbase -")
    (expect-text (css "main" :nth 0) "live: 2/3binance: liveon/offkraken: liveon/offcoinbase: reconnectingon/offAddBTC  binance 99  kraken 101  coinbase -\nETH  binance 10  kraken 11  coinbase -")
    ; coinbase: refused at 0, the second connect (after 0.5 s) is accepted 30 ms later.
    (advance 459)
    (only desktop dvui (host expect sent "ws://t.test/coinbase/ws" none))
    (advance 1)
    (only desktop dvui
      (host expect sent "ws://t.test/coinbase/ws" "sub BTC")
      (host expect sent "ws://t.test/coinbase/ws" "sub ETH"))
    (advance 40)
    (expect-text (css "label" :nth 0) "BTC  binance 99  kraken 101  coinbase 102\nETH  binance 10  kraken 11  coinbase 12")
    (expect-count (css "div.exchange") 3)
    (expect-text (css "div.exchange" :nth 0) "binance: liveon/off")
    (expect-text (css "div.exchange" :nth 1) "kraken: liveon/off")
    (expect-text (css "div.exchange" :nth 2) "coinbase: liveon/off")
    ; Add a symbol: a handler edits the model; each sync! sends the difference.
    (only desktop dvui (dispatch (css "input" :nth 0) input "sol"))
    (click (css "button" :nth 3))
    (only desktop dvui
      (host expect sent "ws://t.test/binance/ws" "sub SOL")
      (host expect sent "ws://t.test/kraken/ws" "sub SOL")
      (host expect sent "ws://t.test/coinbase/ws" "sub SOL")
      (host ws "ws://t.test/kraken/ws" send "SOL\t2.5"))
    (advance 40)
    (expect-text (css "label" :nth 0) "BTC  binance 99  kraken 101  coinbase 102\nETH  binance 10  kraken 11  coinbase 12\nSOL  binance 1  kraken 2.5  coinbase 3")
    ; Remove one: unsubscribed everywhere.
    (only desktop dvui
      (dispatch (css "input" :nth 1) submit "eth")
      (host expect sent "ws://t.test/binance/ws" "unsub ETH")
      (host expect sent "ws://t.test/kraken/ws" "unsub ETH")
      (host expect sent "ws://t.test/coinbase/ws" "unsub ETH"))
    (expect-text (css "label" :nth 0) "BTC  binance 99  kraken 101  coinbase 102\nSOL  binance 1  kraken 2.5  coinbase 3")
    ; kraken off: its feed is canceled; the scope's end closes the socket (1001) and the
    ; defer marks the row.
    (click (css "button.onoff" :nth 1))
    (only desktop dvui
      (host expect sent "ws://t.test/kraken/ws" close 1001)
      (host expect sent "ws://t.test/kraken/ws" none)
      (host expect conns 2)
      (host expect running 4))
    (expect-count (css "div.exchange") 3)
    (expect-text (css "div.exchange" :nth 0) "binance: liveon/off")
    (expect-text (css "div.exchange" :nth 1) "kraken: reconnectingon/off")
    (expect-text (css "div.exchange" :nth 2) "coinbase: liveon/off")
    ; kraken on again: a new connection subscribes to what is wanted now.
    (click (css "button.onoff" :nth 1))
    (advance 20)
    (only desktop dvui
      (host expect sent "ws://t.test/kraken/ws" "sub BTC")
      (host expect sent "ws://t.test/kraken/ws" "sub SOL")
      (host expect sent "ws://t.test/kraken/ws" none))
    (advance 40)
    (expect-text (css "label" :nth 0) "BTC  binance 99  kraken 201  coinbase 102\nSOL  binance 1  kraken 22  coinbase 3")
    ; The peer closes binance: the scope ends (sync! canceled, defer), reconnect after 0.5 s.
    (only desktop dvui (host ws "ws://t.test/binance/ws" close 1000 "maintenance"))
    (expect-count (css "div.exchange") 3)
    (expect-text (css "div.exchange" :nth 0) "binance: reconnectingon/off")
    (expect-text (css "div.exchange" :nth 1) "kraken: liveon/off")
    (expect-text (css "div.exchange" :nth 2) "coinbase: liveon/off")
    (only desktop dvui
      (host expect conns 2)
      (host expect sent "ws://t.test/binance/ws" none))
    (advance 510)
    (only desktop dvui
      (host expect sent "ws://t.test/binance/ws" "sub BTC")
      (host expect sent "ws://t.test/binance/ws" "sub SOL"))
    (advance 40)
    (expect-text (css "label" :nth 0) "BTC  binance 300  kraken 201  coinbase 102\nSOL  binance 30  kraken 22  coinbase 3")
    (expect-count (css "div.exchange") 3)
    (expect-text (css "div.exchange" :nth 0) "binance: liveon/off")
    (expect-text (css "div.exchange" :nth 1) "kraken: liveon/off")
    (expect-text (css "div.exchange" :nth 2) "coinbase: liveon/off")
    (only desktop dvui
      (host expect conns 3)
      ; Each live feed: the feed and its sync! child.
      (host expect running 6))))
