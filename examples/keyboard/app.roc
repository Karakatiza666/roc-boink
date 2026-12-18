app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, keyboard, on_click, on_key, on_key_down, show, text, text_of]
import core.View
import core.Ctx

# The Joy keyboard example (niclas-ahden/joy) on the block host.
# Three document key subscriptions live in `show` branches: "Stop listening"
# hides them, so their blocks and listeners go away.
Model : { last_key : Str, keys_seen : U64, escapes : U64, input_key : Str, submits : U64, listening : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { last_key: "", keys_seen: 0, escapes: 0, input_key: "", submits: 0, listening: True }

describe : Html.KeyEvent -> Str
describe = |e| {
	flag = |on, name| if (on) " ${name}" else ""
	"${e.key} (${e.code})${flag(e.mods.primary, "primary")}${flag(e.mods.shift, "shift")}${flag(e.mods.alt, "alt")}${flag(e.mods.secondary, "secondary")}${flag(e.repeat, "repeat")}"
}

listening : View(Model) -> View(Model)
listening = |sub| show(|m| m.listening, sub)

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("p", [attr("id", "last-key")], [text_of(|m| "Last key: ${m.last_key}")]),
			el("p", [attr("id", "keys-seen")], [text_of(|m| "Keys seen: ${m.keys_seen.to_str()}")]),
			el("p", [attr("id", "escapes")], [text_of(|m| "Escapes: ${m.escapes.to_str()}")]),
			el("p", [attr("id", "input-key")], [text_of(|m| "Input key: ${m.input_key}")]),
			el("p", [attr("id", "submits")], [text_of(|m| "Submits: ${m.submits.to_str()}")]),
			el("input", [attr("id", "typing"), attr("placeholder", "Type here"), on_key(|e, m| { ..m, input_key: e.key })], []),
			el("input", [attr("id", "submitting"), attr("placeholder", "Enter submits"), on_key(|e, m| if (e.key == "Enter") { ..m, submits: m.submits + 1 } else m)], []),
			el("button", [attr("id", "listen"), on_click(|m| { ..m, listening: !m.listening })], [text_of(|m| if (m.listening) "Stop listening" else "Listen")]),
			listening(on_key_down(|e, m| { ..m, last_key: describe(e) })),
			listening(on_key_down(|_, m| { ..m, keys_seen: m.keys_seen + 1 })),
			listening(keyboard("keydown", ["Escape"], True, |_, m| { ..m, escapes: m.escapes + 1 })),
		],
	)

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
