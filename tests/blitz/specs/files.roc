app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on, on_click_with, on_file_with, text, text_of]
import core.View
import core.Ctx
import core.Stored
import core.Codec

# The app of tests/blitz/specs/files.scm (ST1c, docs/BOINK_SPECS.md 6.13): local and
# session storage, and a picked file on the Blitz host (call kinds 70 to 73, 80 to 84). A
# file input reads, hashes and gives the URL of the file it gets; buttons read a range, save
# a copy and some bytes, store, list and forget a key, release the file and read it again.
# `init!` shows what the store held at the start.
Model : {
	file : U32,
	info : Str,
	text : Str,
	part : Str,
	hash : Str,
	url : Str,
	saved : Str,
	keys : Str,
	seeded : Str,
	picked : Str,
	session : Str,
	drops : U64,
}

main = App.{ init!, view }

seeded : Stored(Str)
seeded = Stored.local("seeded", Codec.text)

picked : Stored(Str)
picked = Stored.local("picked", Codec.text)

tab : Stored(Str)
tab = Stored.session("tab", Codec.text)

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.load!(seeded, |r| |m| { ..m, seeded: r ?? "none" })
	ctx.load!(picked, |r| |m| { ..m, picked: r ?? "none" })
	ctx.load!(tab, |r| |m| { ..m, session: r ?? "none" })
	{ file: 0, info: "no file", text: "", part: "", hash: "", url: "", saved: "", keys: "", seeded: "", picked: "", session: "", drops: 0 }
}

# What a read gave: the text, or why not.
read_text : Try(Str, Ctx.FileErr) -> Str
read_text = |r|
	match r {
		Ok(t) => t
		Err(Gone) => "gone"
		Err(Unreadable(why)) => "unreadable: ${why}"
		Err(TooLarge(n)) => "too large: ${n.to_str()}"
		Err(BadUtf8) => "not UTF-8"
	}

saved_text : Try([Saved(Str), Dismissed], Ctx.FileErr) -> Str
saved_text = |r|
	match r {
		Ok(Saved(name)) => "saved ${name}"
		Ok(Dismissed) => "save dismissed"
		Err(_) => "save failed"
	}

button : Str, (Model, Ctx(Model) => Model) -> View(Model)
button = |label, h!| el("button", [on_click_with(h!)], [text(label)])

line : Str, (Model -> Str) -> View(Model)
line = |id, f| el("p", [attr("id", id)], [text_of(f)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el(
				"input",
				[
					attr("type", "file"),
					attr("aria-label", "File"),
					on("drop", |_, m| { ..m, drops: m.drops + 1 }),
					on_file_with(
						|f, m, ctx| {
							ctx.read_file_text!(f.id, |r| |m2| { ..m2, text: read_text(r) })
							ctx.digest_file!(Sha256, f.id, |h| |m2| { ..m2, hash: Ctx.to_hex(h) })
							ctx.file_url!(f.id, |r| |m2| { ..m2, url: r ?? "no URL" })
							{ ..m, file: f.id, info: "${f.id.to_str()}: ${f.name} (${f.size.to_str()} bytes, ${f.mime})" }
						},
					),
				],
				[],
			),
			line("info", |m| m.info),
			line("text", |m| m.text),
			line("hash", |m| m.hash),
			line("url", |m| m.url),
			line("part", |m| m.part),
			line("saved", |m| m.saved),
			line("keys", |m| m.keys),
			line("seeded", |m| "seeded: ${m.seeded}"),
			line("picked", |m| "picked: ${m.picked}"),
			line("session", |m| "tab: ${m.session}"),
			line("dropped", |m| "drops ${m.drops.to_str()}"),
			button(
				"Range",
				|m, ctx| {
					ctx.read_file_range!(m.file, 6, 4, |r| |m2| { ..m2, part: read_text(r.map_ok(|b| Str.from_utf8_lossy(b))) })
					m
				},
			),
			button(
				"Save copy",
				|m, ctx| {
					ctx.save_copy!(m.file, "copy of hello.txt", |r| |m2| { ..m2, saved: saved_text(r) })
					m
				},
			),
			button(
				"Save note",
				|m, ctx| {
					ctx.save_file!("note.txt", "made here".to_utf8(), |r| |m2| { ..m2, saved: saved_text(r) })
					m
				},
			),
			button(
				"Store",
				|m, ctx| {
					ctx.store!(picked, "hello.txt", |_| |m2| m2)
					ctx.store!(tab, "3", |_| |m2| m2)
					m
				},
			),
			button(
				"Keys",
				|m, ctx| {
					ctx.stored_keys!(Local, |ks| |m2| { ..m2, keys: Str.join_with(ks ?? [], ",") })
					m
				},
			),
			button(
				"Forget",
				|m, ctx| {
					ctx.forget!(picked, |_| |m2| m2)
					m
				},
			),
			button(
				"Release",
				|m, ctx| {
					ctx.release_file!(m.file)
					m
				},
			),
			button(
				"Read",
				|m, ctx| {
					ctx.read_file_text!(m.file, |r| |m2| { ..m2, text: read_text(r) })
					m
				},
			),
		],
	)
