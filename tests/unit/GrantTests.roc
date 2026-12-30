## Checks of `Grant.guard` through the core calls that send each kind (`Http`, `Os`, `Process`,
## `Media`, `Clipboard`, picked files), so the guard reads the text that the calls really send.
## The pure parts are expects in `packages/core/Grant.roc` (`roc test`). The calls are effects,
## which an expect cannot run: `main!` runs them on an `Io` whose host is the guard around a
## function (`roc --specialize=yes tests/unit/GrantTests.roc`), and exits 1 with the names of the
## checks that fail.
app [main!] {
	core: "../../packages/core/main.roc",
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
}

import pf.Stdout
import core.Clipboard
import core.Grant
import core.Http
import core.Io
import core.Media
import core.Os
import core.Process

main! = |_args| {
	results = [
		("refusal", refusal!({})),
		("http", http!({})),
		("websocket", websocket!({})),
		("env", env!({})),
		("open", open!({})),
		("processes", processes!({})),
		("media", media!({})),
		("clipboard", clipboard!({})),
		("files", files!({})),
		("js", js!({})),
		("free", free!({})),
	]
	failed = results.keep_if(|(_, passed)| !passed).map(|(name, _)| name)
	if failed.is_empty() {
		Stdout.line!("${results.len().to_str()} checks passed")?
		Ok({})
	} else {
		Stdout.line!("failed: ${Str.join_with(failed, ", ")}")?
		Err(Exit(1))
	}
}

# The host: every operation that reaches it answers 200, the text "host" and the bytes "host".
# A refused operation never reaches it, so its answer is the guard's status 3.
host : U32, U64, Str, List(U8) -> Io.Answer
host = |_, _, _, _| { status: 200, num: 0, text: "host", body: "host".to_utf8() }

# An `Io` whose host calls go through the guard of `grants`.
granted : List(Grant) -> Io({})
granted = |grants|
	Io.new({
		call!: Grant.guard(grants, |kind, num, text, bytes| host(kind, num, text, bytes)),
		write!: |_, _| {},
		model!: |{}| ({}, []),
		start!: |_, _| {},
	})

refusal! : {} => Bool
refusal! = |{}| {
	refused = granted([]).op!(1, 0, "GET https://a.com/", [])
	refused == { status: 3, num: 0, text: "not granted: Grant.http", body: "boink:core.Grant.sealed.mark".to_utf8() }
}

http! : {} => Bool
http! = |{}| {
	io = granted([Grant.http({ origins: ["https://api.example.com", "http://localhost:8080"] })])
	get! = |url| Http.get(url).send!(io, Http.as_text)
	get!("https://api.example.com/items?page=2") == Ok("host")
		and get!("http://localhost:8080/") == Ok("host")
		and get!("/relative") == Ok("host")
		and get!("https://evil.example.com/") == Err(HttpErr(Network("not granted: Grant.http")))
		and get!("http://api.example.com/") == Err(HttpErr(Network("not granted: Grant.http")))
		and Http.post("https://api.example.com/up").open!(io).is_ok()
		and Http.post("https://other.com/up").open!(io).is_err()
}

# Kind 20 of the platform `WebSocket` modules: the URL, a line break, the protocols.
websocket! : {} => Bool
websocket! = |{}| {
	io = granted([Grant.http({ origins: ["https://chat.example.com"] })])
	io.op!(20, 0, "wss://chat.example.com/socket\nchat", []).status == 200 and io.op!(20, 0, "ws://chat.example.com/socket\n", []).status == 3
}

env! : {} => Bool
env! = |{}| {
	io = granted([Grant.env({ names: ["HOME"] })])
	Os.env!(io, "HOME") == Ok("host") and Os.env!(io, "PATH") == Err(NotSet)
}

open! : {} => Bool
open! = |{}| {
	urls = granted([Grant.open_urls({ schemes: ["https"] })])
	both = granted([Grant.open_urls({ schemes: ["https"] }), Grant.open_files])
	Os.open!(urls, "https://example.com") == Ok({})
		and Os.open!(urls, "tel:123") == Err(OpenFailed("not granted: Grant.open_urls"))
		and Os.open!(urls, "/tmp/notes.txt") == Err(OpenFailed("not granted: Grant.open_files"))
		and Os.open!(both, "/tmp/notes.txt") == Ok({})
}

processes! : {} => Bool
processes! = |{}| {
	io = granted([Grant.processes({ programs: ["/usr/bin/git"] })])
	Process.run!(io, { program: "/usr/bin/git", args: ["log"], cwd: "/tmp" }).is_ok()
		and Process.run!(io, { program: "git", args: ["log"] }) == Err(ProcessIo("not granted: Grant.processes"))
		and Process.spawn!(io, { program: "/bin/sh", args: [] }).is_err()
}

media! : {} => Bool
media! = |{}| {
	io = granted([Grant.microphone])
	Media.open!(io, Media.microphone).is_ok()
		and Media.open!(io, Media.camera) == Err(NotHere("not granted: Grant.camera"))
		and Media.open!(granted([]), Media.microphone) == Err(NotHere("not granted: Grant.microphone"))
		and Media.permission!(granted([]), Camera) == Unknown
}

clipboard! : {} => Bool
clipboard! = |{}|
	Clipboard.text!(granted([Grant.clipboard])) == Ok("host")
		and Clipboard.text!(granted([])) == Err(NotHere("not granted: Grant.clipboard"))
		and Clipboard.set_text!(granted([]), "x") == Err(NotHere("not granted: Grant.clipboard"))

files! : {} => Bool
files! = |{}|
	granted([Grant.files]).read_file!(3) == Ok("host".to_utf8())
		and granted([]).read_file!(3) == Err(Unreadable("not granted: Grant.files"))
		and granted([]).save_file!("a.txt", []) == Err(Unreadable("not granted: Grant.files"))

js! : {} => Bool
js! = |{}| {
	call = "boink:core.Js\tmaps.open\n{}"
	granted([Grant.js]).op!(230, 0, call, []).status == 200 and granted([]).op!(230, 0, call, []).text == "not granted: Grant.js"
}

# Time, random bytes, digests and storage need no grant.
free! : {} => Bool
free! = |{}| {
	io = granted([])
	io.random_bytes!(4) == "host".to_utf8() and io.digest!(Sha256, []) == "host".to_utf8() and io.sleep!(1) == Ok({}) and io.op!(71, 0, "k", []).status == 200
}
