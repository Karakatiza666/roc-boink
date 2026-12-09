app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/blitz/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.Lens
import core.View
import html.Html exposing [attr, class, el, text, text_of]
import pf.Args
import pf.Task
import pf.WebSocket
import core.TestHost

# examples/dvui/ticker.roc with an html view (tests/dvui/sched/ticker.scm); the task
# logic is the DVUI example's, unchanged. View: lines -> label (joined by "\n"),
# text_input with on_submit -> input with on("submit").
# Ticker. Handlers only edit the model (the wanted symbols,
# on/off). Each exchange row owns its socket; inside one connection a `sync!`
# child follows the wanted symbols with `when!` and sends the difference, so
# connect and add/remove are one code path and no handle is kept in the model.
## `base`: the exchange's HTTP base URL; its socket is `<base>/ws` over ws(s).
Exchange : { name : Str, base : Str, on : Bool, status : Str, quotes : List((Str, Str)) }

Syms : { symbols : List(Str) }

Model : { exchanges : List(Exchange), shared : Syms, draft : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| init(Args.first_or(args, ""))

## With a base URL (tests: a local server), exchange `x` is at `<base>/x`.
init : Str -> Model
init = |base| {
	at = |name, public| if (base == "") public else "${base}/${name}"
	{
		exchanges: [
			exchange("binance", at("binance", "https://stream.binance.example")),
			exchange("kraken", at("kraken", "https://ws.kraken.example")),
			exchange("coinbase", at("coinbase", "https://feed.coinbase.example")),
		],
		shared: { symbols: ["BTC", "ETH"] },
		draft: "",
	}
}

## The WebSocket URL of an HTTP base URL: `https:` becomes `wss:`, `http:` `ws:`.
ws_base : Str -> Str
ws_base = |http|
	if http.starts_with("https://") {
		"wss://${http.drop_prefix("https://")}"
	} else {
		"ws://${http.drop_prefix("http://")}"
	}

exchange : Str, Str -> Exchange
exchange = |name, base| { name, base, on: True, status: "off", quotes: [] }

Part : Lens.Shared(Exchange, Syms)

parse_quote : Str -> Try((Str, Str), [Bad])
parse_quote = |line|
	match line.split_first("\t") {
		Ok({ before, after }) => Ok((before, after))
		Err(_) => Err(Bad)
	}

## A live update: always wins.
put : Exchange, (Str, Str) -> Exchange
put = |e, (sym, price)| {
	others = e.quotes.drop_if(|(s, _)| s == sym)
	{ ..e, quotes: others.append((sym, price)) }
}

## A snapshot value: only where no live update came first (the pump runs
## while the snapshot loads), and only for symbols still wanted.
fill : Part, List((Str, Str)) -> Part
fill = |p, got| {
	fresh = got.keep_if(|(s, _)| p.shared.symbols.contains(s) and !p.local.quotes.any(|(q, _)| q == s))
	{ ..p, local: fresh.fold(p.local, put) }
}

snapshot! : Io(a), Str, List(Str) => Try(List((Str, Str)), [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8])
snapshot! = |io, base, symbols| {
	body = io.get_text!("${base}/snapshot?s=${Str.join_with(symbols, ",")}")?
	Ok(body.split_on("\n").keep_oks(parse_quote))
}

## Reconnect loop. One scope per connection: the socket, `sync!` and the
## status badge end with it (the badge by `defer!`, also when the row is
## turned off and the task is canceled).
feed! : Io(Part) => Try({}, [Canceled])
feed! = |io| {
	me = io.focus(Lens.local({}))
	base = io.read!(|p| p.local.base)
	var $backoff = 500.U64
	while True {
		ended = Task.scope!(
			io,
			|s| {
				s.defer!(|p| { ..p, local: { ..p.local, status: "reconnecting" } })
				match WebSocket.connect!(s, { url: "${ws_base(base)}/ws" }) {
					Ok(opened) => {
						me.write!(|e| { ..e, status: "live", quotes: [] })
						_sync = Task.spawn!(s, |c| sync!(c, base, opened.conn))
						Ended(pump!(me, opened.conn))
					}
					Err(e) => NotOpened(e)
				}
			},
		)
		match ended {
			Ended(Canceled) | NotOpened(Canceled) => return Err(Canceled)
			Ended(_) => {
				$backoff = 500
			}
			NotOpened(_) => {}
		}
		io.sleep!($backoff)?
		$backoff = ($backoff * 2).min(30_000)
	}
}

## Follow the wanted symbols for the life of one connection: subscribe what
## was added, unsubscribe what was removed, fill the added ones from a
## snapshot. The first round (nothing subscribed yet) is the connect.
sync! : Io(Part), Str, WebSocket.Conn => Try({}, [Canceled])
sync! = |io, base, conn| {
	var $subscribed = []
	while True {
		have = $subscribed
		wanted = io.when!(|p| if (p.shared.symbols == have) Err(Same) else Ok(p.shared.symbols))?
		added = wanted.drop_if(|s| have.contains(s))
		for s in have.drop_if(|s| wanted.contains(s)) {
			_ = conn.send!(Text("unsub ${s}"))
		}
		for s in added {
			_ = conn.send!(Text("sub ${s}"))
		}
		$subscribed = wanted
		if !added.is_empty() {
			got = snapshot!(io, base, added) ?? []
			io.write!(|p| fill(p, got))
		}
	}
}

pump! : Io(Exchange), WebSocket.Conn => WebSocket.Error
pump! = |io, conn| {
	while True {
		match conn.receive!() {
			Ok((_, Text(line))) =>
				match parse_quote(line) {
					Ok(q) => io.write!(|e| put(e, q))
					Err(_) => {}
				}
			Ok((_, Binary(_))) => {}
			Err(err) => return err
		}
	}
}

add : Model -> Model
add = |m| {
	sym = m.draft.trim().with_ascii_uppercased()
	if sym == "" or m.shared.symbols.contains(sym) {
		m
	} else {
		{ ..m, draft: "", shared: { symbols: m.shared.symbols.append(sym) } }
	}
}

remove : Model, Str -> Model
remove = |m, sym| { ..m, shared: { symbols: m.shared.symbols.drop_if(|s| s == sym) }, exchanges: m.exchanges.map(|e| { ..e, quotes: e.quotes.drop_if(|(s, _)| s == sym) }) }

by_bytes : Str, Str -> [Before, Same, After]
by_bytes = |a, b| {
	(x, y) = (a.to_utf8(), b.to_utf8())
	var $i = 0
	while $i < x.len() and $i < y.len() {
		cx = x.get($i) ?? 0
		cy = y.get($i) ?? 0
		if cx != cy {
			return if (cx < cy) Before else After
		}
		$i = $i + 1
	}
	if (x.len() < y.len()) Before else if (x.len() > y.len()) After else Same
}

table : Model -> List(Str)
table = |m|
	m.shared.symbols
		.sort_with(by_bytes)
		.map(
			|sym| {
				cols = m.exchanges.map(
					|e|
						match e.quotes.find_first(|(s, _)| s == sym) {
							Ok((_, price)) => "${e.name} ${price}"
							Err(_) => "${e.name} -"
						},
				)
				"${sym}  ${Str.join_with(cols, "  ")}"
			},
		)

## The row writes only its own exchange: the on/off button and every write of the feed
## task (`me.write!`, the `defer!`, `sync!`'s `fill`) change `local`, so both are in
## `Html.scope("@local", ...)` (W6: in an item of an `each_with` under a pair scope,
## writes there, also a task node's, go only to the item's side). The root handlers write
## the shared symbols.
row : View(Part)
row =
	el(
		"div",
		[class("exchange")],
		[
			text_of(|p| "${p.local.name}: ${p.local.status}"),
			Html.scope("@local", el("button", [class("onoff"), Html.on_click(|p| { ..p, local: { ..p.local, on: !p.local.on } })], [text("on/off")])),
			Html.scope("@local", Html.show(|p| p.local.on, Html.task("feed", feed!))),
		],
	)

exchanges_lens : Lens(Model, List(Exchange))
exchanges_lens = Lens.new(|m| m.exchanges, |m, f| { ..m, exchanges: f(m.exchanges) })

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el(
				"div",
				[],
				[
					text_of(|m| "live: ${m.exchanges.count_if(|e| e.status == "live").to_str()}/3"),
					# Under a pair scope (W6): no fingerprint; the row's `@local` scopes write its side.
					Html.scope("exchanges|shared", Html.each_with(exchanges_lens, |e| e.name, Lens.shared({}), row)),
					el(
						"div",
						[],
						[
							el("input", [Html.prop_of("value", |m| m.draft), Html.on_input(|s, m| { ..m, draft: s }), Html.on_submit(|_, m| add(m))], []),
							el("button", [Html.on_click(add)], [text("Add")]),
						],
					),
					el("label", [], [text_of(|m| Str.join_with(table(m), "\n"))]),
					el("input", [attr("placeholder", "remove a symbol"), Html.on_submit(|sym, m| remove(m, sym.trim().with_ascii_uppercased()))], []),
				],
			),
		],
	)

# Each exchange row owns its feed task while it is on.
expect {
	h0 = TestHost.start(view, init("http://a.test"))
	h1 = h0.fire_on("button.onoff", 1, "click", "")
	h0.tasks() == ["feed ", "feed ", "feed "] and h1.tasks() == ["feed ", "feed "] and h1.lawful()
}
