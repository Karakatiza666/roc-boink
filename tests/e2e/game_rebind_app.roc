app [Model, main] {
	core: "../../packages/core/main.roc",
	draw: "../../.tmp/rocconstein/packages/draw/main.roc",
	html: "../../packages/html/main.roc",
	input: "../../.tmp/rocconstein/packages/input/main.roc",
	pf: platform "../../platforms/web/main.roc",
	rb: "../../.tmp/rocconstein/packages/core/main.roc",
	rocco: "../../packages/rocco/main.roc",
	sound: "../../.tmp/rocconstein/packages/sound/main.roc",
	stage: "../../.tmp/rocconstein/packages/stage/main.roc",
	text: "../../.tmp/rocconstein/packages/text/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Io
import core.Lens
import core.Saves
import core.View
import html.Html exposing [attr, el, on_click_run, on_click_with, text, text_of]
import input.Actions
import input.Binding
import input.Bindings
import input.Rebind
import rb.Game
import rocco.Kit
import rocco.Show
import stage.Stage

# The game of game_rebind_web.mjs: a `Kit` game with a form that changes its one key, whose saved
# text is a save. #show copies the numbers into the page.
Act := [Jump].{
	index : Act -> U64
	index = |_| 0
}

# `asked`: the form waits for the new key.
World : { jumps : U64, asked : Bool }

Ev : []

Cue := [None].{
	index : Cue -> U64
	index = |_| 0
}

Model : { kit : Kit(World, Act, Ev, Cue), stored : Str, shown : Str }

kit : Lens(Model, Kit(World, Act, Ev, Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

spec : Kit.Spec(World, Act, Ev, Cue)
spec = {
	canvas: "board",
	picture: Stage.flat,
	keys: Bindings.new([("jump", Jump)], [{ name: "play", modal: False, bindings: [Binding.on(Jump, Key(Space)).pressed()] }]),
	game,
	start: |_| { jumps: 0, asked: False },
	show: |_, s| s,
	control,
}

control : Kit(World, Act, Ev, Cue), Actions(Act) -> Kit(World, Act, Ev, Cue)
control = |k, _| {
	w = k.world()
	heard = k.heard()
	if w.asked and heard != Unbound {
		k1 = { ..k, game: { ..k.game, user: { ..w, asked: False } } }
		k1.rebind(|b| Rebind.rebind(b, "play", Jump, 0, heard))
	} else {
		k
	}
}

game : Game.Spec(World, Actions(Act), Ev, Cue, x)
game = {
	step_ns: 16666667,
	max_steps: 5,
	events: 4,
	cues: { room: 4, window: 0 },
	stores: [],
	phases: [Game.run("jump", |g, c| if (c.input.pressed(Jump)) g.edit(|w| { ..w, jumps: w.jumps + 1 }) else g)],
	huds: [Game.hud("jumps", |w| w.jumps)],
	merge: Actions.merge,
}

loop : Frame.Loop(Model)
loop = Kit.loop(spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| {
	ctx.latest!("load", load!)
	{ kit: Kit.start!(ctx, spec, kit), stored: "loading", shown: "" }
}

# The saved keys, on the keys of the game.
load! : Io(Model) => Try({}, [Canceled])
load! = |io| {
	found = match Saves.read!(io, "keys") {
		Ok(bytes) => Str.from_utf8(bytes) ?? ""
		Err(_) => ""
	}
	io.focus(kit).write!(|k| k.rebind(|b| Rebind.from_text(b, found)))
	io.write!(|m| { ..m, stored: if (found == "") "nothing" else "loaded" })
	Ok({})
}

save! : Io(Model) => Try({}, [Canceled])
save! = |io| {
	k = io.focus(kit)
	bindings = k.read!(|x| x.keys())
	done = match Kit.save!(k, "keys", Str.to_utf8(Rebind.to_text(bindings))) {
		Ok({}) => "saved"
		Err(e) => Saves.message(e)
	}
	io.write!(|m| { ..m, stored: done })
	Ok({})
}

ask : Kit(World, Act, Ev, Cue) -> Kit(World, Act, Ev, Cue)
ask = |k| {
	listening = k.input(|m| m.listen(AnyDevice))
	{ ..listening, game: { ..listening.game, user: { ..listening.world(), asked: True } } }
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("tabindex", "0"), attr("style", "width: 320px; height: 180px; display: block")], []),
			el("button", [attr("id", "rebind"), on_click_with(|m, _| { ..m, kit: ask(m.kit) })], [text("rebind")]),
			el("button", [attr("id", "save"), on_click_run(|m| m, save!)], [text("save")]),
			el("button", [attr("id", "show"), on_click_with(|m, _| { ..m, shown: line(m) })], [text("show")]),
			el("p", [attr("id", "shown")], [text_of(|m| m.shown)]),
			el("p", [attr("id", "status")], [Html.scope("kit.status", text_of(|m| status(m.kit)))]),
		],
	)

line : Model -> Str
line = |m| "${m.kit.world().jumps.to_str()} ${m.stored} [${Rebind.to_text(m.kit.keys())}]"

status : Kit(w, a, ev, c) -> Str
status = |k|
	match k.status {
		Loading(_) => "loading"
		Ready => if (k.fault == "") "ready" else k.fault
		Failed(why) => "failed: ${why}"
	}
