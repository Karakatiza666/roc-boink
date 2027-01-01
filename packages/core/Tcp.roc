import Io

## TCP and TLS connections, over the `Io` kinds 210 to 213. Every call runs in a task and takes
## its `io`. The host moves the bytes on a thread per connection, so the app never waits on the UI
## thread. A host that has no sockets answers `NotHere` with the reason.
##
## | Kind | Call | `num` | `text` | `bytes` |
## |---|---|---|---|---|
## | 210 | connect | port | `HOST\tTLS\tTIMEOUT_MS` (TLS `0` or `1`; no timeout: empty) | the mark of `boink build` |
## | 211 | read | connection | `line` for a line, else empty | |
## | 212 | write | connection | | the bytes |
## | 213 | close | connection | | |
Tcp :: [].{

	## An open connection. The scope that opened it owns it: it closes when that scope ends, also
	## after an error or the end of the stream, or at `close!`.
	Conn :: { id : U64 }

	## `NotGranted` the app or this `Io` may not use TCP, or this endpoint (core `Grant`),
	## `NotHere` this host has no TCP (the reason), `Refused` no connection (the name, the
	## network or the peer), `Timeout` the connect took too long, `Tls` the certificate or the
	## handshake failed, `Closed` the connection broke or was closed, `Failed` anything else.
	Err : [NotGranted, NotHere(Str), Refused(Str), Timeout, Tls(Str), Closed, Failed(Str), Canceled]

	## `Err`, or `Eof`: the other side ended the stream.
	ReadErr : [Eof, NotGranted, NotHere(Str), Refused(Str), Timeout, Tls(Str), Closed, Failed(Str), Canceled]

	## Connect to `host` (a name or an address) and `port`. With `tls`, the certificate and the
	## host name are checked against the system roots. `timeout_ms` limits the connect and the
	## handshake (default 30 s).
	connect! : Io(s), { host : Str, port : U16, tls ?: Bool, timeout_ms ?: U64 } => Try(Tcp.Conn, Tcp.Err)
	connect! = |io, to| {
		request = connect_text(to.host, to.?tls ?? Bool.False, to.?timeout_ms)
		a = io.op!(210, to.port.to_u64(), request, connect_mark.to_utf8())
		ok(a)?
		Ok({ id: a.num })
	}

	## The next bytes of the stream, never empty. The host stops reading ahead at 1 MiB, so a
	## fast sender waits while the app does not read.
	read! : Tcp.Conn, Io(s) => Try(List(U8), Tcp.ReadErr)
	read! = |conn, io| {
		a = io.op!(211, conn.id, "", [])
		read_ok(a)?
		Ok(a.body)
	}

	## The next line without its `\n` or `\r\n` (invalid UTF-8 replaced). At the end of the
	## stream, the text after the last line end is the last line. A line over 1 MiB is `Failed`,
	## and `read!` still gets its bytes.
	read_line! : Tcp.Conn, Io(s) => Try(Str, Tcp.ReadErr)
	read_line! = |conn, io| {
		a = io.op!(211, conn.id, "line", [])
		read_ok(a)?
		Ok(Str.from_utf8_lossy(a.body))
	}

	## Send `bytes`. Waits while 1 MiB is already queued.
	write! : Tcp.Conn, Io(s), List(U8) => Try({}, Tcp.Err)
	write! = |conn, io, bytes| ok(io.op!(212, conn.id, "", bytes))

	## Send what is queued, then close. A read that waits ends with `Closed`.
	close! : Tcp.Conn, Io(s) => {}
	close! = |conn, io| {
		_ = io.op!(213, conn.id, "", [])
		{}
	}
}

# The mark that `boink build` finds in a program that connects (zig/boink/src/grants.zig): at
# least 24 bytes, so that it is not a small string. The host ignores it.
connect_mark : Str
connect_mark = "boink:core.Tcp.connect!.mark"

connect_text : Str, Bool, Try(U64, [MissingField]) -> Str
connect_text = |host, tls, timeout_ms| {
	tls_flag = if (tls) "1" else "0"
	timeout = match timeout_ms {
		Ok(ms) => ms.to_str()
		Err(MissingField) => ""
	}
	"${host}\t${tls_flag}\t${timeout}"
}

ok : Io.Answer -> Try({}, Tcp.Err)
ok = |a|
	match a.status {
		200 => Ok({})
		2 => Err(Canceled)
		# A refusal of `Io.restrict` or of the grants.
		3 if a.text.starts_with("denied:") or a.text.starts_with("not granted:") => Err(NotGranted)
		# Status 0 is the answer of a host that does not know the kind.
		0 | 3 => Err(NotHere(a.text))
		4 => Err(Closed)
		6 => Err(class_error(a.text))
		_ => Err(Failed(a.text))
	}

read_ok : Io.Answer -> Try({}, Tcp.ReadErr)
read_ok = |a|
	if a.status == 7 {
		Err(Eof)
	} else {
		ok(a).map_err(
			|e| match e {
				NotGranted => NotGranted
				NotHere(why) => NotHere(why)
				Refused(why) => Refused(why)
				Timeout => Timeout
				Tls(why) => Tls(why)
				Closed => Closed
				Failed(why) => Failed(why)
				Canceled => Canceled
			},
		)
	}

# The `class\treason` text of a failure (hostlib/net/tcp.zig).
class_error : Str -> Tcp.Err
class_error = |text| {
	{ before, after } = text.split_first("\t") ?? { before: "failed", after: text }
	match before {
		"refused" => Refused(after)
		"timeout" => Timeout
		"tls" => Tls(after)
		"closed" => Closed
		_ => Failed(after)
	}
}

# ------------------------------------------------------------ expects

answered : U16, Str -> Io.Answer
answered = |status, text| { status, num: 0, text, body: [] }

expect connect_text("example.com", Bool.True, Ok(5000)) == "example.com\t1\t5000"
expect connect_text("127.0.0.1", Bool.False, Err(MissingField)) == "127.0.0.1\t0\t"
expect connect_mark.to_utf8().len() >= 24

expect [200, 2, 4].map(|s| ok(answered(s, ""))) == [Ok({}), Err(Canceled), Err(Closed)]
expect ok(answered(3, "TCP: not on iOS yet")) == Err(NotHere("TCP: not on iOS yet"))
expect ok(answered(3, "denied: 210")) == Err(NotGranted) and ok(answered(3, "not granted: Grant.tcp")) == Err(NotGranted)
expect ok(answered(6, "refused\tConnectionRefused")) == Err(Refused("ConnectionRefused")) and ok(answered(6, "timeout\tTimeout")) == Err(Timeout)
expect ok(answered(6, "tls\tCertificateIssuerNotFound")) == Err(Tls("CertificateIssuerNotFound")) and ok(answered(6, "failed\tOutOfMemory")) == Err(Failed("OutOfMemory"))
expect read_ok(answered(7, "")) == Err(Eof) and read_ok(answered(6, "closed\tx")) == Err(Closed) and read_ok(answered(200, "")) == Ok({})
