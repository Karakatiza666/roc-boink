; Converted from tests/dvui/real/ticker.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). examples/dvui/ticker_l3/ticker.roc on the real host (phase 13)
; against servers.py's scripted peers (ws_routes.json), over ws:// and wss://: three sockets
; and their snapshots at once; coinbase is refused twice (backoff 0.5 s, 1 s); live updates
; win over the snapshot; add and remove a symbol (sub/unsub from `sync!`); kraken off closes
; its socket with 1001 (run.sh asks the server) and on reconnects; binance's server closes on
; "sub KICK" (once) and the feed reconnects after 0.5 s.
(test "DVUI real/ticker"
  (setup
    (app "examples/dvui/ticker_l3/ticker.roc" dvui)
    (args "@WSBASE@/t")
    (hosts dvui))
  (steps
    (only dvui
      (host real)
      (until 5000 (host expect texts "row.exchange" "binance: liveon/off" "kraken: liveon/off" "coinbase: liveon/off")))
    (until 3000 (expect-text (css "label") "BTC  binance 105  kraken 106  coinbase 107\nETH  binance 10  kraken 10  coinbase 10"))
    (only dvui (host expect conns 3))
    (fill (css "text_input" :nth 0) "sol")
    (click (css "button" :nth 3))
    (until 3000 (expect-text (css "label") "BTC  binance 105  kraken 106  coinbase 107\nETH  binance 10  kraken 10  coinbase 10\nSOL  binance 2.5  kraken 1  coinbase 1"))
    (only dvui (host fire text_input submit "eth" @1))
    (expect-text (css "label") "BTC  binance 105  kraken 106  coinbase 107\nSOL  binance 2.5  kraken 1  coinbase 1")
    ; kraken off: the feed's scope ends, the socket closes (1001), the defer marks the row.
    (click (css "button.onoff" :nth 1))
    (only dvui
      (host expect texts "row.exchange" "binance: liveon/off" "kraken: reconnectingon/off" "coinbase: liveon/off")
      (until 1000 (host expect conns 2)))
    (click (css "button.onoff" :nth 1))
    (only dvui (until 3000 (host expect texts "row.exchange" "binance: liveon/off" "kraken: liveon/off" "coinbase: liveon/off")))
    (until 3000 (expect-text (css "label") "BTC  binance 105  kraken 106  coinbase 107\nSOL  binance 2.5  kraken 1  coinbase 1"))
    ; binance's server closes on "sub KICK": the feed reconnects and subscribes again.
    (fill (css "text_input" :nth 0) "kick")
    (click (css "button" :nth 3))
    (only dvui
      (until 1000 (host expect texts "row.exchange" "binance: reconnectingon/off" "kraken: liveon/off" "coinbase: liveon/off"))
      (until 3000 (host expect texts "row.exchange" "binance: liveon/off" "kraken: liveon/off" "coinbase: liveon/off")))
    (until 3000 (expect-text (css "label") "BTC  binance 105  kraken 106  coinbase 107\nKICK  binance -  kraken -  coinbase -\nSOL  binance 2.5  kraken 1  coinbase 1"))
    (only dvui
      (host expect conns 3)
      (host expect running 6))))
