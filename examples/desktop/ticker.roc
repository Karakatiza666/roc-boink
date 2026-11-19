app [Model, init!, view] {
	pf: platform "../../platforms/desktop/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.Io
import core.Ctx
import core.Lens
import core.View
import dvui.Dvui
import pf.Task
import pf.WebSocket
import core.TestHost

# Ticker. Handlers only edit the model (the wanted symbols,
# on/off). Each exchange row owns its socket; inside one connection a `sync!`
# child follows the wanted symbols with `when!` and sends the difference, so
# connect and add/remove are one code path and no handle is kept in the model.
## `base`: the exchange's HTTP base URL; its socket is `<base>/ws` over ws(s).
Exchange : { name : Str, base : Str, on : Bool, status : Str, quotes : List((Str, Str)) }

Syms : { symbols : List(Str) }

Model : { exchanges : List(Exchange), shared : Syms, draft : Str }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| init(arg_or(args, ""))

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

## The first command-line argument, or `default`.
arg_or : Str, Str -> Str
arg_or = |args, default|
	match args.split_on("\n") {
		[first, ..] if first != "" => first
		_ => default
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
exchange = |name, base| { name, base, on: Bool.True, status: "off", quotes: [] }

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
	while Bool.True {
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
	while Bool.True {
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
	while Bool.True {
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

add! : Model, Ctx(Model) => Model
add! = |m, _ctx| {
	sym = m.draft.trim().with_ascii_uppercased()
	if sym == "" or m.shared.symbols.contains(sym) {
		m
	} else {
		{ ..m, draft: "", shared: { symbols: m.shared.symbols.append(sym) } }
	}
}

remove! : Model, Str, Ctx(Model) => Model
remove! = |m, sym, _ctx| { ..m, shared: { symbols: m.shared.symbols.drop_if(|s| s == sym) }, exchanges: m.exchanges.map(|e| { ..e, quotes: e.quotes.drop_if(|(s, _)| s == sym) }) }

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

row : View(Part)
row =
	Dvui.row(
		[Dvui.class("exchange"), Dvui.gap(8)],
		[
			Dvui.text_of(|p| "${p.local.name}: ${p.local.status}"),
			Dvui.button([Dvui.class("onoff"), Dvui.on_click(|p| { ..p, local: { ..p.local, on: !p.local.on } })], [Dvui.text("on/off")]),
			Dvui.show(|p| p.local.on, Dvui.task("feed", feed!)),
		],
	)

exchanges_lens : Lens(Model, List(Exchange))
exchanges_lens = Lens.new(|m| m.exchanges, |m, f| { ..m, exchanges: f(m.exchanges) })

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Ticker"), Dvui.size(560, 400)],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					Dvui.text_of(|m| "live: ${m.exchanges.count_if(|e| e.status == "live").to_str()}/3"),
					Dvui.each_with(exchanges_lens, |e| e.name, Lens.shared({}), row),
					Dvui.row(
						[Dvui.gap(8)],
						[
							Dvui.text_input([Dvui.value_of(|m| m.draft), Dvui.on_input(|s, m| { ..m, draft: s }), Dvui.on_submit_with(|_, m, ctx| add!(m, ctx))]),
							Dvui.button([Dvui.on_click_with(add!)], [Dvui.text("Add")]),
						],
					),
					lines(table),
					Dvui.text_input([Dvui.placeholder("remove a symbol"), Dvui.on_submit_with(|sym, m, ctx| remove!(m, sym.trim().with_ascii_uppercased(), ctx))]),
				],
			),
		],
	)

## A list of lines, one text.
lines : (s -> List(Str)) -> View(s)
lines = |f| Dvui.label([Dvui.wrap(Words)], [Dvui.text_of(|m| Str.join_with(f(m), "\n"))])

# Each exchange row owns its feed task while it is on.
expect {
	h0 = TestHost.start(view, init("http://a.test"))
	h1 = h0.fire_on("button.onoff", 1, "click", "")
	h0.tasks() == ["feed ", "feed ", "feed "] and h1.tasks() == ["feed ", "feed "] and h1.lawful()
}
