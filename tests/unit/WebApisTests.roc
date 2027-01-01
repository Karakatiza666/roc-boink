## Checks of the core calls for the browser and device APIs (`Clipboard`, `Media`, `Hmac`,
## the random bytes and digests of `Io`, `Http.file_part_body`). The pure ones are expects
## (`roc test`). The calls are effects, which an expect cannot run: `main!` runs them on an
## `Io` whose host is a function (`roc tests/unit/WebApisTests.roc`), and exits 1 with the
## names of the checks that fail.
app [main!] {
	core: "../../packages/core/main.roc",
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
}

import pf.Stdout
import core.Clipboard
import core.Hmac
import core.Http
import core.Io
import core.Media

main! = |_args| {
	results = [
		("clipboard_text", clipboard_text!({})),
		("clipboard_problems", clipboard_problems!({})),
		("clipboard_unknown", clipboard_unknown!({})),
		("clipboard_write", clipboard_write!({})),
		("open_statuses", open_statuses!({})),
		("open_stream", open_stream!({})),
		("open_request", open_request!({})),
		("clips", clips!({})),
		("record_refused", record_refused!({})),
		("level", level!({})),
		("permission", permission_states!({})),
		("devices", devices!({})),
		("uuid", uuid!({})),
		("random_bytes", random_bytes!({})),
		("digests", digests!({})),
		("hmac_pads", hmac_pads!({})),
		("hmac_long_key", hmac_long_key!({})),
		("hmac_block_128", hmac_block_128!({})),
		("restrict_groups", restrict_groups!({})),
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

# An `Io` whose host operations are `call`. It has no model and starts no tasks.
host : (U32, U64, Str, List(U8) -> Io.Answer) -> Io({})
host = |call|
	Io.new({
		call!: |kind, num, text, bytes| call(kind, num, text, bytes),
		write!: |_, _| {},
		model!: |{}| ({}, []),
		start!: |_, _| {},
	})

# A host that answers every operation the same way.
answering : U16, Str -> Io({})
answering = |status, text| host(|_, _, _, _| { status, num: 0, text, body: [] })

# A host that answers with the operation it got, as text in `body`.
echo_op : {} -> Io({})
echo_op = |{}| host(|kind, num, text, _| { status: 200, num, text: "", body: "${kind.to_str()}|${num.to_str()}|${text}".to_utf8() })

# A digest that gives back its input, but 3 bytes for an input of `long` bytes: the
# result of `sign!` then shows both pads and the key block.
fake_digest : U64 -> Io({})
fake_digest = |long| host(|_, _, _, bytes| { status: 200, num: 0, text: "", body: if (bytes.len() == long) [1, 2, 3] else bytes })

# ------------------------------------------------------------ clipboard
clipboard_text! : {} => Bool
clipboard_text! = |{}| {
	Clipboard.text!(answering(200, "hi")) == Ok("hi")
}

clipboard_problems! : {} => Bool
clipboard_problems! = |{}| {
	read! = |status| Clipboard.text!(answering(status, "why"))
	read!(7) == Err(Empty) and read!(5) == Err(Denied) and read!(3) == Err(NotHere("why")) and read!(2) == Err(Canceled)
}

# A host that does not know kind 40 is a `NotHere`, not an empty clipboard.
clipboard_unknown! : {} => Bool
clipboard_unknown! = |{}| {
	Clipboard.text!(answering(9, "unknown")) == Err(NotHere("unknown"))
}

clipboard_write! : {} => Bool
clipboard_write! = |{}| {
	write! = |status| Clipboard.set_text!(answering(status, "why"), "x")
	write!(200) == Ok({}) and write!(5) == Err(Denied) and write!(3) == Err(NotHere("why")) and write!(2) == Err(Canceled)
}

# ------------------------------------------------------------ media
# Every status of kind 160.
open_statuses! : {} => Bool
open_statuses! = |{}| {
	open! = |status| Media.open!(answering(status, "why"), Media.camera)
	open!(5) == Err(Denied) and open!(4) == Err(NoDevice) and open!(3) == Err(NotHere("why")) and open!(2) == Err(Canceled) and open!(6) == Err(Failed("why"))
}

# A stream: the id, its preview URL and the picture size.
open_stream! : {} => Bool
open_stream! = |{}| {
	io = host(|_, _, _, _| { status: 200, num: 7, text: "640\t480", body: [] })
	Media.open!(io, Media.camera) == Ok({ id: 7, url: "boink-media:7", width: 640, height: 480 })
}

# The request text: audio, the camera word and the device; the mark goes in the bytes.
open_request! : {} => Bool
open_request! = |{}| {
	io = host(|kind, _, text, bytes| { status: 6, num: 0, text: "${kind.to_str()} ${text} ${Str.from_utf8_lossy(bytes)}", body: [] })
	Media.open!(io, { audio: Bool.False, camera: Back, device: "d1" }) == Err(Failed("160 0\tback\td1 boink:core.Media")) and Media.open!(io, Media.microphone) == Err(Failed("160 1\tnone\t boink:core.Media"))
}

# A clip from kinds 163 and 165.
clips! : {} => Bool
clips! = |{}| {
	io = host(|_, _, _, _| { status: 200, num: 9, text: "audio/webm\t1200\t4000", body: [] })
	clip = { file: 9, mime: "audio/webm", ms: 1200, size: 4000 }
	Media.finish!(io, { id: 1 }) == Ok(clip) and Media.photo!(io, { id: 1, url: "", width: 0, height: 0 }) == Ok(clip)
}

record_refused! : {} => Bool
record_refused! = |{}| {
	Media.record!(answering(3, "no format"), { id: 1, url: "", width: 0, height: 0 }, "a/b") == Err(NotHere("no format"))
}

level! : {} => Bool
level! = |{}| {
	Media.level!(answering(200, "0.25"), { id: 1, url: "", width: 0, height: 0 }) == Ok(0.25)
}

permission_states! : {} => Bool
permission_states! = |{}| {
	permission! = |status, text| Media.permission!(answering(status, text), Camera)
	permission!(200, "granted") == Granted and permission!(200, "denied") == Denied and permission!(200, "prompt") == Ask and permission!(200, "unknown") == Unknown and permission!(3, "granted") == Unknown
}

# Lines of a kind that core does not know, and bad lines, are skipped.
devices! : {} => Bool
devices! = |{}| {
	io = host(|_, _, _, _| { status: 200, num: 0, text: "", body: "mic\ta\tBuilt-in\nscanner\tb\tX\nbad\nspeaker\tc\t\n".to_utf8() })
	Media.devices!(io) == Ok([{ kind: Mic, id: "a", label: "Built-in" }, { kind: Speaker, id: "c", label: "" }])
}

# ------------------------------------------------------------ random
# Version 4 and variant 10, from bytes of all ones and all zeros.
uuid! : {} => Bool
uuid! = |{}| {
	all = |byte| host(|_, num, _, _| { status: 200, num: 0, text: "", body: List.repeat(byte, num) })
	Io.uuid!(all(0xff)) == "ffffffff-ffff-4fff-bfff-ffffffffffff" and Io.uuid!(all(0)) == "00000000-0000-4000-8000-000000000000"
}

random_bytes! : {} => Bool
random_bytes! = |{}| {
	Str.from_utf8_lossy(Io.random_bytes!(echo_op({}), 32)) == "4|32|"
}

# ------------------------------------------------------------ digests and HMAC
digests! : {} => Bool
digests! = |{}| {
	a = Str.from_utf8_lossy(Io.digest!(echo_op({}), Sha256, []))
	b = Io.digest_file_range!(echo_op({}), Sha512, 7, 10, 20).map_ok(Str.from_utf8_lossy)
	a == "16|0|SHA-256" and b == Ok("81|7|SHA-512\t10\t20")
}

# The inner and outer pads of RFC 2104: opad, then the digest of ipad and the message.
hmac_pads! : {} => Bool
hmac_pads! = |{}| {
	key = [0x36, 0x5c]
	ipad = [0x00, 0x6a].concat(List.repeat(0x36, 62))
	opad = [0x6a, 0x00].concat(List.repeat(0x5c, 62))
	Hmac.sign!(fake_digest(0), Sha256, key, [9]) == opad.concat(ipad.append(9))
}

# A key over the block size is hashed first; a key of the block size is not.
hmac_long_key! : {} => Bool
hmac_long_key! = |{}| {
	long = Hmac.sign!(fake_digest(65), Sha256, List.repeat(0x5c, 65), [])
	block = Hmac.sign!(fake_digest(64), Sha256, List.repeat(0x5c, 64), [7])
	long.take_first(4) == [0x5d, 0x5e, 0x5f, 0x5c] and block.take_first(4) == [0, 0, 0, 0]
}

# SHA-384 and SHA-512 have a block of 128 bytes.
hmac_block_128! : {} => Bool
hmac_block_128! = |{}| {
	Hmac.sign!(fake_digest(0), Sha512, [], []).len() == 256 and Hmac.sign!(fake_digest(0), Sha384, List.repeat(1, 128), []).len() == 256
}

# ------------------------------------------------------------ restrict
# Media is in the `desktop` group, the waveform of a file in `files`; the permission
# state and random bytes are always allowed.
restrict_groups! : {} => Bool
restrict_groups! = |{}| {
	none = { net: Bool.False, stdio: Bool.False, files: Bool.False, storage: Bool.False, processes: Bool.False, desktop: Bool.False }
	denied! = |allow, kind| answering(200, "").restrict(allow).op!(kind, 0, "", []).status == 3
	desktop = { ..none, desktop: Bool.True }
	files = { ..none, files: Bool.True }
	denied!(none, 160) and denied!(none, 165) and denied!(none, 169) and denied!(none, 179) and !denied!(desktop, 160) and denied!(none, 180) and !denied!(desktop, 180) and !denied!(none, 168) and !denied!(none, 4) and denied!(desktop, 166) and !denied!(files, 166) and denied!(none, 40)
}

expect {
	whole = Media.info("2.5\t320\t240")
	empty = Media.info("")
	whole == { duration: 2.5, width: 320, height: 240 } and empty == { duration: 0, width: 0, height: 0 }
}

expect Hmac.same([1, 2], [1, 2]) and Hmac.same([], []) and !Hmac.same([1, 2], [1, 3]) and !Hmac.same([0, 2], [1, 2]) and !Hmac.same([1], [1, 0]) and !Hmac.same([1, 0], [1])

# ------------------------------------------------------------ file parts
expect Http.post("/u").file_part_body(7, 10, 20).to_op() == Ok((30_000, "POST /u\nboink-file\t7\t10\t20", []))

# The last body wins: a part replaces a whole file.
expect Http.post("/u").file_body(1).file_part_body(2, 0, 5).to_op() == Ok((30_000, "POST /u\nboink-file\t2\t0\t5", []))
