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
import core.TestHost

# Upload queue. The status is the program: a row uploads
# while its status is `Running` (a task inside `show` inside `each`), and a
# 5-line `slots!` task promotes `Queued` to `Running` while fewer than 3 run.
# Cancel all, retry and remove are plain writes; the row tasks follow them
# at once. No keys, no ids in writes, no polling, no guards.
Status : [Queued, Running, Done, Failed(Str), Canceled]

Item : { url : Str, name : Str, size : U64, sent : U64, status : Status }

Model : { api : Str, items : List(Item), next : U64 }

## The first argument is the upload server's base URL (tests point it at a
## local server).
init! : Str, Ctx(Model) => Model
init! = |args, _ctx| init(arg_or(args, "https://up.example.com"))

init : Str -> Model
init = |api| { api, items: [], next: 0 }

## The first command-line argument, or `default`.
arg_or : Str, Str -> Str
arg_or = |args, default|
	match args.split_on("\n") {
		[first, ..] if first != "" => first
		_ => default
	}

part : U64
part = 262_144

## Fill the free slots, oldest first, as long as the model allows it.
slots! : Io(Model) => Try({}, [Canceled])
slots! = |io| {
	while Bool.True {
		io.when!(|m| if (m.items.count_if(|it| it.status == Running) < 3 and m.items.any(|it| it.status == Queued)) Ok({}) else Err(Full))?
		io.write!(|m| { ..m, items: start_first(m.items) })
	}
}

start_first : List(Item) -> List(Item)
start_first = |items|
	match items.find_first_index(|it| it.status == Queued) {
		Ok(i) => items.update(i, |it| { ..it, status: Running }) ?? items
		Err(_) => items
	}

## One row's upload. Its `Io` is the row: writes need no id, a removed row's
## task is gone with it, and a status change (cancel, the task's own
## `Failed`) ends it. The defer frees the slot even if this task crashes.
upload! : Io(Item) => Try({}, [Canceled])
upload! = |io| {
	io.defer!(|it| if (it.status == Running) { ..it, status: Failed("stopped") } else it)
	item = io.read!(|it| it)
	parts = (item.size + part - 1) // part
	var $i = 0.U64
	while $i < parts {
		res = io.request!({ url: "${item.url}?part=${$i.to_str()}", method: "PUT", body: List.repeat(0, part) })
		match res {
			Ok(r) if r.status < 300 => {
				sent = (($i + 1) * part).min(item.size)
				io.write!(|it| { ..it, sent })
				$i = $i + 1
			}
			Ok(r) => {
				io.write!(|it| { ..it, status: Failed("HTTP ${r.status.to_str()}") })
				return Ok({})
			}
			Err(Canceled) => return Err(Canceled)
			Err(e) => {
				io.write!(|it| { ..it, status: Failed(Str.inspect(e)) })
				return Ok({})
			}
		}
	}
	io.write!(|it| { ..it, status: Done })
	Ok({})
}

add! : Model, Ctx(Model) => Model
add! = |m, _ctx| {
	n = m.next.to_str()
	{ ..m, next: m.next + 1, items: m.items.append({ url: "${m.api}/f${n}", name: "file ${n}", size: 1_000_000, sent: 0, status: Queued }) }
}

cancel_all! : Model, Ctx(Model) => Model
cancel_all! = |m, _ctx| cancel_all(m)

cancel_all : Model -> Model
cancel_all = |m| { ..m, items: m.items.map(|it| if (it.status == Queued or it.status == Running) { ..it, status: Canceled } else it) }

clear! : Model, Ctx(Model) => Model
clear! = |m, _ctx| { ..m, items: m.items.drop_if(|it| it.status == Done or it.status == Canceled) }

line : Item -> Str
line = |it| {
	pct = if (it.size == 0) 100 else it.sent * 100 // it.size
	"${it.name} ${pct.to_str()}% ${Str.inspect(it.status)}"
}

row : View(Item)
row =
	Dvui.row(
		[Dvui.class("item"), Dvui.gap(8)],
		[
			Dvui.text_of(line),
			Dvui.button(
				[
					Dvui.on_click(
						|it|
							match it.status {
								Failed(_) | Canceled => { ..it, status: Queued, sent: 0 }
								_ => it
							},
					),
				],
				[Dvui.text("Retry")],
			),
			Dvui.show(|it| it.status == Running, Dvui.task("upload", upload!)),
		],
	)

items_lens : Lens(Model, List(Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Uploads"), Dvui.size(480, 400)],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					Dvui.task("slots", slots!),
					Dvui.row(
						[Dvui.gap(8)],
						[
							Dvui.button([Dvui.id("add"), Dvui.on_click_with(add!)], [Dvui.text("Add file")]),
							Dvui.button([Dvui.id("cancel"), Dvui.on_click_with(cancel_all!)], [Dvui.text("Cancel all")]),
							Dvui.button([Dvui.on_click_with(clear!)], [Dvui.text("Clear")]),
						],
					),
					Dvui.each(items_lens, |it| it.url, row),
				],
			),
		],
	)

# The status is the program: the rows that run are the ones `Running`, and
# "Cancel all" ends them by a write. The slots task runs for the app's life.
expect {
	item = |n, status| { url: "http://a.test/f${n}", name: "file ${n}", size: 10, sent: 0, status }
	m = { ..init("http://a.test"), items: [item("0", Running), item("1", Queued), item("2", Running), item("3", Done)] }
	h0 = TestHost.start(view, m)
	h1 = h0.write(|x| cancel_all(x))
	h0.tasks() == ["slots ", "upload ", "upload "] and h1.tasks() == ["slots "] and h1.lawful()
}
