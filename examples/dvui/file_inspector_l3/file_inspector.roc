app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui exposing [button, column, each, label, on_click_with, row, show, text, text_of, window]
import core.View
import core.Lens
import core.Ctx

# The file inspector of examples/file_inspector_l3/app.roc (the web; examples/macos/file_inspector
# on macOS) in the DVUI vocabulary, for the spec of examples/file_inspector_l3/specs (ST1b). A
# file button (`Dvui.file_button`: the system's chooser) or a drop on it picks files as
# handles (`Dvui.on_picked`, `Ctx.FileInfo`): the app never holds their bytes. Inspect shows a file's SHA-256 (`Ctx.digest_file!`), the first line
# of its first 64 bytes (`Ctx.read_file_range!`) and its URL (`Ctx.file_url!`); Save Copy…
# saves a copy (`Ctx.save_copy!`); Clear drops every handle (`Ctx.release_file!`).
# A picked file and what Inspect found.
Row : { info : Ctx.FileInfo, inspected : Bool, sha : Str, starts : Str, url : Str, saved : Str }

Model : { rows : List(Row) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { rows: [] }

row_of : Ctx.FileInfo -> Row
row_of = |info| { info, inspected: Bool.False, sha: "", starts: "", url: "", saved: "" }

count : List(Row) -> Str
count = |rows| if (rows.len() == 1) "1 file" else "${rows.len().to_str()} files"

detail : Ctx.FileInfo -> Str
detail = |f| "${f.size.to_str()} bytes · ${if (f.mime == "") "unknown type" else f.mime}"

why : Ctx.FileErr -> Str
why = |e|
	match e {
		Gone => "the file is gone"
		Unreadable(t) => t
		TooLarge(n) => "too large (${n.to_str()} bytes)"
		BadUtf8 => "not UTF-8"
	}

# The text of an answer, or why it failed.
or_why : Try(Str, Ctx.FileErr) -> Str
or_why = |got|
	match got {
		Ok(t) => t
		Err(e) => why(e)
	}

saved_text : Try([Saved(Str), Dismissed], Ctx.FileErr) -> Str
saved_text = |r|
	match r {
		Ok(Saved(at)) => "Saved to ${at}"
		Ok(Dismissed) => "Not saved"
		Err(e) => "Save failed: ${why(e)}"
	}

# Inspect: the digest, the first line of the first 64 bytes and the URL, each as it comes.
inspect! : Row, Ctx(Row) => Row
inspect! = |r, ctx| {
	id = r.info.id
	ctx.digest_file!(Sha256, id, |h| |x| { ..x, sha: if (h.is_empty()) "digest failed" else Ctx.to_hex(h) })
	ctx.read_file_range!(id, 0, 64, |got| |x| { ..x, starts: or_why(got.map_ok(|b| Str.from_utf8_lossy(b).split_on("\n").first() ?? "")) })
	ctx.file_url!(id, |got| |x| { ..x, url: or_why(got) })
	{ ..r, inspected: Bool.True, saved: "" }
}

rows_lens : Lens(Model, List(Row))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

row_view : View(Row)
row_view =
	column(
		[Dvui.gap(4)],
		[
			row(
				[Dvui.gap(8)],
				[
					label([], [text_of(|r| r.info.name)]),
					label([], [text_of(|r| detail(r.info))]),
					button([on_click_with(inspect!)], [text("Inspect")]),
				],
			),
			show(
				|r| r.inspected,
				column(
					[Dvui.gap(4)],
					[
						label([Dvui.id("sha")], [text_of(|r| r.sha)]),
						label([Dvui.id("starts")], [text_of(|r| r.starts)]),
						label([Dvui.id("url")], [text_of(|r| r.url)]),
						button(
							[
								on_click_with(
									|r, ctx| {
										ctx.save_copy!(r.info.id, r.info.name, |got| |x| { ..x, saved: saved_text(got) })
										r
									},
								),
							],
							[text("Save Copy…")],
						),
						label([Dvui.id("saved")], [text_of(|r| r.saved)]),
					],
				),
			),
		],
	)

view : View(Model)
view =
	window(
		[Dvui.title("File inspector")],
		[
			column(
				[Dvui.gap(6)],
				[
					label([], [text("File inspector")]),
					row(
						[Dvui.gap(8)],
						[
							Dvui.file_button("Choose files…", [Dvui.a11y("Choose file"), Dvui.on_picked(|got, m| { rows: m.rows.concat(got.files.map(row_of)) })]),
							button(
								[
									on_click_with(
										|m, ctx| {
											for r in m.rows {
												ctx.release_file!(r.info.id)
											}
											{ rows: [] }
										},
									),
								],
								[text("Clear")],
							),
						],
					),
					label([Dvui.id("count")], [text_of(|m| count(m.rows))]),
					each(rows_lens, |r| r.info.id.to_str(), row_view),
				],
			),
		],
	)
