app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click_with, on_file_with, text, text_of]
import core.View
import core.Ctx
import core.Http

# The Joy upload example (niclas-ahden/joy) on the block host. The
# picked file stays in the browser: `digest_file!` hashes it with Web Crypto
# and `Http.post(..).file_body(..)` sends it to POST /upload. `digest!` hashes bytes from the model.
# `save_copy!` saves the picked file again and `save_file!` saves bytes from the model
# (the browser's download of a `blob:` URL).
Model : { file : [NoFile, Picked(Html.FileInfo)], hash : Str, upload : Str, text_hash : Str, saved : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { file: NoFile, hash: "", upload: "", text_hash: "", saved: "" }

hex_or : List(U8), Str -> Str
hex_or = |h, failed| if (h.is_empty()) failed else Ctx.to_hex(h)

saved_text : Try([Saved(Str), Dismissed], Ctx.FileErr) -> Str
saved_text = |r|
	match r {
		Ok(Saved(name)) => "saved ${name}"
		Ok(Dismissed) => "save dismissed"
		Err(_) => "save failed"
	}

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el(
				"input",
				[
					attr("id", "file"),
					attr("type", "file"),
					on_file_with(
						|info, m, ctx| {
							ctx.digest_file!(Sha256, info.id, |h| |m2| { ..m2, hash: hex_or(h, "hashing failed") })
							{ ..m, file: Picked(info), hash: "hashing...", upload: "" }
						},
					),
				],
				[],
			),
			el(
				"p",
				[attr("id", "picked")],
				[
					text_of(
						|m|
							match m.file {
								Picked(info) => "picked: ${info.name} (${info.size.to_str()} bytes, ${info.mime})"
								NoFile => "picked: no file yet"
							},
					),
				],
			),
			el("p", [attr("id", "hash")], [text_of(|m| "sha256: ${m.hash}")]),
			el(
				"button",
				[
					attr("id", "upload"),
					on_click_with(
						|m, ctx|
							match m.file {
								Picked(info) => {
									ctx.run!(
										Http.post("/upload").file_body(info.id).header("x-file-name", info.name).task(
											Http.response,
											|r| |m2|
												match r {
													Ok(resp) => { ..m2, upload: "upload status ${resp.status.to_str()}" }
													Err(_) => { ..m2, upload: "upload failed" }
												},
										),
									)
									{ ..m, upload: "uploading..." }
								}
								NoFile => m
							},
					),
				],
				[text("Upload")],
			),
			el("p", [attr("id", "status")], [text_of(|m| m.upload)]),
			el(
				"button",
				[
					attr("id", "hash-text"),
					on_click_with(
						|m, ctx| {
							ctx.digest!(Sha256, "abc".to_utf8(), |h| |m2| { ..m2, text_hash: hex_or(h, "failed") })
							m
						},
					),
				],
				[text("Hash abc")],
			),
			el("p", [attr("id", "text-hash")], [text_of(|m| "abc: ${m.text_hash}")]),
			el(
				"button",
				[
					attr("id", "save-copy"),
					on_click_with(
						|m, ctx|
							match m.file {
								Picked(info) => {
									ctx.save_copy!(info.id, "copy of ${info.name}", |r| |m2| { ..m2, saved: saved_text(r) })
									m
								}
								NoFile => m
							},
					),
				],
				[text("Save a copy")],
			),
			el(
				"button",
				[
					attr("id", "save-hashes"),
					on_click_with(
						|m, ctx| {
							ctx.save_file!("hashes.txt", "${m.hash}\n${m.text_hash}\n".to_utf8(), |r| |m2| { ..m2, saved: saved_text(r) })
							m
						},
					),
				],
				[text("Save the hashes")],
			),
			el("p", [attr("id", "saved")], [text_of(|m| m.saved)]),
		],
	)

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
