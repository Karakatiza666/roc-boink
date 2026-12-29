app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	input: "../../.tmp/rocconstein/packages/input/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.Io
import core.Lens
import core.Saves
import core.View
import html.Html exposing [attr, el, on_click_run, on_click_with, text, text_of]
import input.Binding
import input.Bindings
import input.Mapper
import input.Rebind

# The game of game_rebind_web.mjs: a rebinding form for one key, whose saved text is a save. No
# GPU is used. #show copies the numbers into the page.
Act := [Jump].{
	index : Act -> U64
	index = |_| 0
}

Game : { mapper : Mapper(Act), keys : Bindings(Act), list : Encoder, jumps : U64, stored : Str }

Model : { game : Game, shown : Str }

fresh : Bindings(Act)
fresh = Bindings.new([("jump", Jump)], [{ name: "play", modal: False, bindings: [Binding.on(Jump, Key(Space)).pressed()] }])

main = App.{ init!, view, game: Frame.loop({ surface: "", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out) }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| {
	ctx.latest!("load", load!)
	{ game: { mapper: Mapper.new({}), keys: fresh, list: Encoder.new({}), jumps: 0, stored: "loading" }, shown: "" }
}

# The saved bindings, on the bindings of the game.
load! : Io(Model) => Try({}, [Canceled])
load! = |io| {
	found = match Saves.read!(io, "keys") {
		Ok(bytes) => Str.from_utf8(bytes) ?? ""
		Err(_) => ""
	}
	io.write!(|m| { ..m, game: { ..m.game, keys: Rebind.from_text(m.game.keys, found), stored: if (found == "") "nothing" else "loaded" } })
	Ok({})
}

save! : Io(Model) => Try({}, [Canceled])
save! = |io| {
	bindings = io.read!(|m| m.game.keys)
	done = match Saves.write!(io, "keys", Str.to_utf8(Rebind.to_text(bindings))) {
		Ok({}) => "saved"
		Err(e) => Saves.message(e)
	}
	io.write!(|m| { ..m, game: { ..m.game, stored: done } })
	Ok({})
}

step : Game, Frame.Input -> Game
step = |g, i|
	match i.turn {
		Arrival(_) => g
		Vsync => {
			e = g.mapper.eval(g.keys, i.controls, i.gap_ns)
			jumps = g.jumps + (if (e.first.pressed(Jump)) 1 else 0)
			heard = e.mapper.heard()
			keys = if (g.mapper.listening() and heard != Unbound) Rebind.rebind(g.keys, "play", Jump, 0, heard) else g.keys
			{ ..g, mapper: e.mapper, keys, jumps, list: g.list.reset() }
		}
	}

out : Game -> Frame.Out
out = |g| { commands: g.list.bytes(), changed: 0, run: Continue, on_arrival: Bool.False }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "rebind"), on_click_with(|m, _| { ..m, game: { ..m.game, mapper: Mapper.listen(m.game.mapper, AnyDevice) } })], [text("rebind")]),
			el("button", [attr("id", "save"), on_click_run(|m| m, save!)], [text("save")]),
			el("button", [attr("id", "show"), on_click_with(|m, _| { ..m, shown: line(m.game) })], [text("show")]),
			el("p", [attr("id", "shown")], [text_of(|m| m.shown)]),
		],
	)

line : Game -> Str
line = |g| "${g.jumps.to_str()} ${g.stored} [${Rebind.to_text(g.keys)}]"
