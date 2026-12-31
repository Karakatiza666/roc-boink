---
description: "Random bytes, UUIDs, SHA digests, HMAC and the upload of a large file in parts, on every platform."
---

`core.Io` gives random bytes from the secure source of the host, and the SHA digests of bytes and of picked files. `core.Hmac` signs a message with a key. `Http.file_part_body` sends one part of a picked file, so a large upload can go in parts.

## Random bytes and UUIDs

```roc
import core.Io

token! : Io(s) => Str
token! = |io| Io.to_hex(io.random_bytes!(32))
```

| Call | Result |
|---|---|
| `io.random_bytes!(n)` | `n` random bytes. `n` is at most 65536. A larger `n` gives no bytes |
| `io.uuid!()` | A random UUID of version 4, as `"1b4e28ba-2fa1-4d3b-a3f5-ef19b5a7633b"` |
| `Io.to_hex(bytes)` | The bytes as lowercase hex. Pure |
| `Ctx.random_bytes!(ctx, n, reply)` | The same bytes for a handler. `reply` gets them and gives the change of the model |

```boink Dice.boink
<script lang="roc">
import core.Ctx

Model : { roll : U8 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { roll: 0 }
</script>

<main>
	<button onclick={|_, ctx| Ctx.random_bytes!(ctx, 1, |b| |m| { ..m, roll: (b.first() ?? 0) % 6 + 1 })}>Roll</button>
	<p>{roll.to_str()}</p>
</main>
```

## Digests

| Call | Result |
|---|---|
| `io.digest!(alg, bytes)` | The hash of `bytes`. No bytes when the host cannot hash |
| `io.digest_file!(alg, file)` | The hash of the picked file `file`, or the error of the file |
| `io.digest_file_range!(alg, file, start, len)` | The hash of at most `len` bytes of the file from byte `start` |
| `Ctx.digest_file!`, `Ctx.digest_file_range!` | The same for a handler, with a `reply` |

`alg` is `Sha1`, `Sha256`, `Sha384` or `Sha512`. The host reads a picked file on a thread of its own, so a large file does not stop the window. The errors of a file are `Gone` (the handle is not valid), `Unreadable(why)`, `TooLarge(size)` and `Canceled`.

## HMAC

```roc
import core.Hmac
import core.Io

check! : Io(s), List(U8), List(U8), List(U8) => Bool
check! = |io, key, body, mac| Hmac.same(Hmac.sign!(io, Sha256, key, body), mac)
```

| Call | Result |
|---|---|
| `Hmac.sign!(io, alg, key, message)` | The HMAC of `message` with `key` (RFC 2104), from two digests of the host |
| `Hmac.same(a, b)` | `Bool.True` when the two lists are equal. For lists of the same length, the time does not depend on the place where they differ |

Compare a MAC with `Hmac.same`, not with `==`. A host that cannot hash gives no bytes, and two empty lists are equal. So check the length of a MAC before you trust it.

## Upload a file in parts

`Http.file_part_body(req, file, start, len)` makes at most `len` bytes of the picked file `file` from byte `start` the body of the request. The bytes stay in the host: the app never holds the file. `Http.file_body(req, file)` sends the whole file.

This task sends a picked file in parts of 1 MiB, each with the SHA-256 of its part:

```boink Upload.boink
<script lang="roc">
import core.Ctx
import core.Http
import core.Io

Model : { file : Io.FileInfo, note : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { file: { id: 0, name: "", size: 0, mime: "" }, note: "" }

part_len : U64
part_len = 1_048_576

# Sends the parts of `file` from byte `start` to the end, one request for each part.
send_from! : Io.FileInfo, U64, Io(Model) => Try({}, [Canceled])
send_from! = |file, start, io| {
	if start >= file.size {
		io.write!(|m| { ..m, note: "sent ${file.size.to_str()} bytes" })
		Ok({})
	} else {
		len = if file.size - start < part_len file.size - start else part_len
		hash = io.digest_file_range!(Sha256, file.id, start, len) ?? []
		req = Http.post("/upload?at=${start.to_str()}")
			.header("x-sha256", Io.to_hex(hash))
			.file_part_body(file.id, start, len)
		match req.send!(io, Http.as_text) {
			Ok(_) => send_from!(file, start + len, io)
			Err(Canceled) => Err(Canceled)
			Err(e) => {
				io.write!(|m| { ..m, note: Http.message(e) })
				Ok({})
			}
		}
	}
}
</script>

<main>
	<input type="file" onchange={|e| file = Ctx.picked(e).files.first() ?? file} />
	<button onclick={|_, ctx|
		picked = file
		ctx.run!(|io| send_from!(picked, 0, io))}>Upload</button>
	<p>{note}</p>
</main>
```

A part past the end of the file has fewer bytes, or none. To resume an upload, ask the server how many bytes it has and start from there.

## Where it works

| Platform | Random bytes | Digests | Parts of a file |
|---|---|---|---|
| Web | Yes, `crypto.getRandomValues` | Yes, `crypto.subtle`. It needs `https` or `localhost`: else a digest gives no bytes | Yes |
| Blitz | Yes | Yes | Yes. The host reads the part into memory, at most 256 MiB for one request |
| DVUI | Yes | Yes | Yes |
| macOS | Yes | Yes | Yes |
| iOS, Android | Yes | Yes | Yes |

`Io.restrict` does not limit the random bytes and the digests of bytes. The digest of a picked file is in the `files` group.
