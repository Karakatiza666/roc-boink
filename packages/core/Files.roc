import Io

## Folders, remembered files and app files, over the `Io` kinds 183 to 185 and 190 to 198.
## A file or a folder is a handle: the `U32` id of a picked file (`Io.FileInfo.id`), so the
## calls of `Io` for picked files (`read_file!`, `save_copy!`, `release_file!`) work on it.
## Every call runs in a task and takes its `io`. A host that does not have a call answers
## `NotHere` with the reason. With `grants`, every call needs `Grant.files`.
##
## The path of `file_in!`, `write_in!` and the other calls in a folder is relative to the
## folder, with `/` between the names. A path that could leave the folder is `Denied`.
##
## The requests of the host:
##
## | Kind | Call | `num` | `text` | `bytes` | Answer |
## |---|---|---|---|---|---|
## | 183 | reveal | handle | | | |
## | 184 | preview | handle | | | |
## | 185 | open | handle | | | |
## | 190 | pick a folder | | | | `num` the folder |
## | 191 | list | folder | | | `body` the entries: `KIND\tSIZE\tMODIFIED_MS\tNAME` and a NUL for each, `KIND` `file` or `folder` |
## | 192 | open in a folder | folder | `file\tPATH` or `folder\tPATH` | | `num` the new handle |
## | 193 | write in a folder | folder | the path | the bytes | |
## | 194 | change a folder | folder | `delete\tPATH` or `make\tPATH` | | |
## | 195 | remember | handle | | the mark of `boink build` | `text` the token |
## | 196 | recall | | the token | | `num` the handle, `text` `MOVED\tNAME`, `MOVED` 0 or 1; status 7 for an unknown token |
## | 197 | forget | | the token | | |
## | 198 | make an app file | | the name | the bytes | `num` the file |
Files :: [].{

	## A folder that the app has access to.
	Folder :: { id : U32 }

	## A file or a folder in a folder. `size` is in bytes, `modified_ms` in ms since the epoch.
	Entry : { name : Str, kind : [File, Folder], size : U64, modified_ms : I64 }

	## `Gone` the handle was released, or the file is not there, `Denied` the path leaves the
	## folder or the system refuses (the reason), `NotGranted` the app or this `Io` may not use
	## files, `NotHere` this host does not have the call (the reason), `Dismissed` the user
	## closed the panel, `Failed` anything else (the reason).
	Err : [Canceled, Gone, Denied(Str), Failed(Str), NotGranted, NotHere(Str), Dismissed]

	## The data of a `<boink:paste>` event: files (as `Ctx.picked` gives them), a text, or a
	## text over 1 MiB.
	Pasted : [Files({ files : List(Io.FileInfo), refused : U64 }), Text(Str), TooLarge]

	## The handle `handle` as a folder: the `id` of a folder that a `folder` file button gave, or
	## of `recall!`. The calls on it fail when the handle is not a folder.
	folder : U32 -> Files.Folder
	folder = |handle| { id: handle }

	## The handle of `dir`, for `remember!`, `reveal!` and `Io.release_file!`.
	id : Files.Folder -> U32
	id = |dir| dir.id

	## Ask the user for a folder.
	pick_folder! : Io(s) => Try(Files.Folder, Files.Err)
	pick_folder! = |io| new_handle(io.op!(190, 0, "", [])).map_ok(Files.folder)

	## The files and folders in `dir`, not in its subfolders.
	list! : Io(s), Files.Folder => Try(List(Files.Entry), Files.Err)
	list! = |io, dir| {
		a = io.op!(191, dir.id.to_u64(), "", [])
		ok(a)?
		Ok(entries(a.body))
	}

	## A new handle of the file at `path` in `dir`.
	file_in! : Io(s), Files.Folder, Str => Try(U32, Files.Err)
	file_in! = |io, dir, path| {
		request = path_request("file", path)?
		new_handle(io.op!(192, dir.id.to_u64(), request, []))
	}

	## The folder at `path` in `dir`.
	folder_in! : Io(s), Files.Folder, Str => Try(Files.Folder, Files.Err)
	folder_in! = |io, dir, path| {
		request = path_request("folder", path)?
		new_handle(io.op!(192, dir.id.to_u64(), request, [])).map_ok(Files.folder)
	}

	## Write the file at `path` in `dir`, new or in place of the old one. The write is atomic:
	## a failure or a cancel keeps the old file.
	write_in! : Io(s), Files.Folder, Str, List(U8) => Try({}, Files.Err)
	write_in! = |io, dir, path, bytes| {
		check_path(path)?
		ok(io.op!(193, dir.id.to_u64(), path, bytes))
	}

	## Delete the file or the folder at `path` in `dir`.
	delete_in! : Io(s), Files.Folder, Str => Try({}, Files.Err)
	delete_in! = |io, dir, path| {
		request = path_request("delete", path)?
		ok(io.op!(194, dir.id.to_u64(), request, []))
	}

	## Make the folder at `path` in `dir`.
	make_folder_in! : Io(s), Files.Folder, Str => Try({}, Files.Err)
	make_folder_in! = |io, dir, path| {
		request = path_request("make", path)?
		ok(io.op!(194, dir.id.to_u64(), request, []))
	}

	## Keep access to the file or folder `file` over launches. Gives a token to store (for
	## example with `Stored`), which `recall!` turns into a handle.
	remember! : Io(s), U32 => Try(Str, Files.Err)
	remember! = |io, file| {
		a = io.op!(195, file.to_u64(), "", remember_mark.to_utf8())
		ok(a)?
		Ok(a.text)
	}

	## A new handle of the file or folder that `token` stands for. `moved` is true when it was
	## moved or renamed. `Forgotten` when the host does not know the token (any more).
	recall! : Io(s), Str => Try({ id : U32, name : Str, moved : Bool }, [Forgotten, Canceled, Gone, Denied(Str), Failed(Str), NotGranted, NotHere(Str), Dismissed])
	recall! = |io, token| recalled(io.op!(196, 0, token, []))

	## Drop the access that `token` stands for.
	forget! : Io(s), Str => {}
	forget! = |io, token| {
		_ = io.op!(197, 0, token, [])
		{}
	}

	## A new file of the app (in its caches) with the content `bytes`, as a handle: to drag
	## out, to copy or to preview. `name` is a file name, not a path.
	make! : Io(s), Str, List(U8) => Try(U32, Files.Err)
	make! = |io, name, bytes| {
		check_name(name)?
		new_handle(io.op!(198, 0, name, bytes))
	}

	## Show the file or folder `file` in the file manager.
	reveal! : Io(s), U32 => Try({}, Files.Err)
	reveal! = |io, file| ok(io.op!(183, file.to_u64(), "", []))

	## Show a preview of the file `file` (Quick Look on macOS).
	preview! : Io(s), U32 => Try({}, Files.Err)
	preview! = |io, file| ok(io.op!(184, file.to_u64(), "", []))

	## Open the file `file` in its default app.
	open! : Io(s), U32 => Try({}, Files.Err)
	open! = |io, file| ok(io.op!(185, file.to_u64(), "", []))

	## Read the data of a paste event: a first line `text`, `files` or `too-large`, then the
	## text, or the lines of a `files` event.
	pasted : Str -> Files.Pasted
	pasted = |event| {
		# The mark goes in front and comes off again: the text is built at run time, so the
		# compiler keeps the mark in every program that reads a paste.
		data = Str.join_with([pasted_mark, event], "\n").drop_prefix("${pasted_mark}\n")
		{ before, after } = data.split_first("\n") ?? { before: data, after: "" }
		match before {
			"text" => Text(after)
			"too-large" => TooLarge
			_ => Files(Io.picked(after))
		}
	}
}

# Marks that `boink build` finds in the program (zig/boink/src/grants.zig), at least 24 bytes
# so that they are not small strings.
remember_mark : Str
remember_mark = "boink:core.Files.remember!.mark"

pasted_mark : Str
pasted_mark = "boink:core.Files.pasted.mark"

# The result of an answer's status.
ok : Io.Answer -> Try({}, Files.Err)
ok = |a|
	match a.status {
		200 => Ok({})
		2 => Err(Canceled)
		# A refusal of `Io.restrict` or of the grants.
		3 if a.text.starts_with("denied:") or a.text.starts_with("not granted:") => Err(NotGranted)
		# Status 0 is the answer of a host that does not know the kind.
		0 | 3 => Err(NotHere(a.text))
		4 => Err(Gone)
		5 => Err(Denied(a.text))
		7 => Err(Dismissed)
		_ => Err(Failed(a.text))
	}

# The handle in the `num` of an answer.
new_handle : Io.Answer -> Try(U32, Files.Err)
new_handle = |a| {
	ok(a)?
	Ok(a.num.to_u32_wrap())
}

recalled : Io.Answer -> Try({ id : U32, name : Str, moved : Bool }, [Forgotten, Canceled, Gone, Denied(Str), Failed(Str), NotGranted, NotHere(Str), Dismissed])
recalled = |a| {
	if a.status == 7 {
		return Err(Forgotten)
	}
	ok(a)?
	{ before, after } = a.text.split_first("\t") ?? { before: "0", after: a.text }
	Ok({ id: a.num.to_u32_wrap(), name: after, moved: before == "1" })
}

# A relative path that stays in its folder.
check_path : Str -> Try({}, Files.Err)
check_path = |path|
	if path == "" or path.starts_with("/") or path.contains("\u(0)") or path.split_on("/").contains("..") {
		Err(Denied("not a path in the folder: ${path}"))
	} else {
		Ok({})
	}

check_name : Str -> Try({}, Files.Err)
check_name = |name|
	if name == "." or name.contains("/") or check_path(name).is_err() {
		Err(Denied("not a file name: ${name}"))
	} else {
		Ok({})
	}

# The text of kind 192 and 194: what to do, a tab, the path.
path_request : Str, Str -> Try(Str, Files.Err)
path_request = |what, path| {
	check_path(path)?
	Ok("${what}\t${path}")
}

# The body of kind 191. A name can hold a tab or a line end, so each entry ends with a NUL and
# the name is the last field.
entries : List(U8) -> List(Files.Entry)
entries = |body|
	Str.from_utf8_lossy(body).split_on("\u(0)").keep_if(|record| record != "").map(entry)

entry : Str -> Files.Entry
entry = |record| {
	parts = record.split_on("\t")
	{
		kind: if (parts.get(0) == Ok("folder")) Folder else File,
		size: U64.from_str(parts.get(1) ?? "") ?? 0,
		modified_ms: I64.from_str(parts.get(2) ?? "") ?? 0,
		name: Str.join_with(parts.drop_first(3), "\t"),
	}
}

# ------------------------------------------------------------ expects

# `..` as a name of the path, a leading `/` and a NUL are refused; dots in a name are not.
expect ["", "..", "../a", "a/..", "a/../b", "/etc/passwd", "a\u(0)b"].all(|p| check_path(p) == Err(Denied("not a path in the folder: ${p}")))
expect ["a", "a/b.txt", "..a", "a..", "...", "a/...", ".hidden"].all(|p| check_path(p) == Ok({}))
expect ["", ".", "..", "a/b", "/a", "a\u(0)"].all(|n| check_name(n).is_err())
expect check_name("Report 2.pdf") == Ok({})
expect path_request("file", "a/b") == Ok("file\ta/b")
expect path_request("delete", "../b").is_err()

# The entries: a folder, a file whose name has a tab and a line end, an empty folder list.
expect {
	body = "folder\t0\t-5\tPhotos\u(0)file\t12\t1767000000000\ta\tb\nc\u(0)".to_utf8()
	entries(body) == [
		{ name: "Photos", kind: Folder, size: 0, modified_ms: -5 },
		{ name: "a\tb\nc", kind: File, size: 12, modified_ms: 1767000000000 },
	]
}
expect entries([]) == []

# Each form of a paste; a text keeps its line ends and tabs.
expect Files.pasted("text\na\n\tb\n") == Text("a\n\tb\n")
expect Files.pasted("text\n") == Text("")
expect Files.pasted("too-large") == TooLarge
expect Files.pasted("files\n2\n3\t10\timage/png\tPasted picture.png") == Files({ files: [{ id: 3, size: 10, mime: "image/png", name: "Pasted picture.png" }], refused: 2 })

# Every status.
expect {
	of = |status, t| ok({ status, num: 0, text: t, body: [] })
	of(200, "") == Ok({}) and of(2, "") == Err(Canceled) and of(3, "folders: not on this host") == Err(NotHere("folders: not on this host")) and of(3, "denied: 190") == Err(NotGranted) and of(3, "not granted: Grant.files") == Err(NotGranted) and of(0, "unknown") == Err(NotHere("unknown")) and of(4, "") == Err(Gone) and of(5, "no") == Err(Denied("no")) and of(6, "disk") == Err(Failed("disk")) and of(7, "") == Err(Dismissed) and of(8, "big") == Err(Failed("big"))
}

expect new_handle({ status: 200, num: 9, text: "", body: [] }) == Ok(9)
expect recalled({ status: 200, num: 4, text: "1\tnotes.txt", body: [] }) == Ok({ id: 4, name: "notes.txt", moved: Bool.True })
expect recalled({ status: 200, num: 4, text: "0\ta\tb", body: [] }) == Ok({ id: 4, name: "a\tb", moved: Bool.False })
expect recalled({ status: 7, num: 0, text: "", body: [] }) == Err(Forgotten)
expect recalled({ status: 4, num: 0, text: "", body: [] }) == Err(Gone)
expect Files.id(Files.folder(5)) == 5
expect remember_mark.count_utf8_bytes() >= 24 and pasted_mark.count_utf8_bytes() >= 24
