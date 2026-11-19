app [Model, init!, view] {
	pf: platform "../platforms/shpadoinkle/main.roc",
	core: "../packages/core/main.roc",
	html: "../packages/html/main.roc",
}

import html.Html exposing [attr, el, on_click_with, on_file_with, text, text_of]
import core.View
import core.Ctx

# The Joy upload example (reference/joy/examples/upload.roc) on the block host. The
# picked file stays in the browser: `digest_file!` hashes it with Web Crypto
# and `post_file!` sends it to POST /upload. `digest!` hashes bytes from the model.
Model : { file : [NoFile, Picked(Html.FileInfo)], hash : Str, upload : Str, text_hash : Str }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { file: NoFile, hash: "", upload: "", text_hash: "" }

hex_or : List(U8), Str -> Str
hex_or = |h, failed| if h.is_empty() failed else Ctx.to_hex(h)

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
									ctx.post_file!(
										"/upload",
										info.id,
										[{ name: "x-file-name", value: info.name }],
										|r| |m2|
											match r {
												Ok(resp) => { ..m2, upload: "upload status ${resp.status.to_str()}" }
												Err(_) => { ..m2, upload: "upload failed" }
											},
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
		],
	)
