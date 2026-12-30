---
description: "Connect to a server over TCP or TLS with core.Tcp: read bytes or lines, write bytes, close."
---

`core.Tcp` opens a TCP connection, with or without TLS. Every call runs in a [task](/docs/boink/tasks) and takes its `io`. The host moves the bytes on a thread for each connection, so the UI never waits.

```roc
import core.Tcp

greet! = |io| {
	conn = Tcp.connect!(io, { host: "example.com", port: 7000, tls: Bool.True })?
	Tcp.write!(conn, io, "hello\n".to_utf8())?
	reply = Tcp.read_line!(conn, io)?
	io.write!(|m| { ..m, reply })
	Ok({})
}
```

## Calls

| Call | What it does |
|---|---|
| `Tcp.connect!(io, { host, port, tls, timeout_ms })` | Connects. `host` is a name or an address. `tls` is `Bool.False` if you do not give it. `timeout_ms` limits the connect and the TLS handshake (30 s if you do not give it) |
| `Tcp.read!(conn, io)` | Gives the next bytes of the stream, never an empty list |
| `Tcp.read_line!(conn, io)` | Gives the next line without `\n` or `\r\n`. At the end of the stream, the text after the last line end is the last line |
| `Tcp.write!(conn, io, bytes)` | Sends the bytes |
| `Tcp.close!(conn, io)` | Sends what is queued, then closes |

## Lifetime

A connection belongs to the scope that opened it. It closes when the scope ends: the task returns, it is canceled, or it fails. A connection that you keep in the model after its task ended is closed, and a call on it gives `Closed`. To keep a connection open, do all its work in one task. That task can wait for the model with `io.when!`, for example for the next message to send.

The host reads ahead at most 1 MiB. Then it stops, so a fast server waits while the app does not read. `write!` waits while 1 MiB is already queued.

## TLS

With `tls: Bool.True`, the host checks the certificate chain and the host name against the trusted roots of the system. It does not use the custom trust settings of a user or a company. A TLS connection that ends without `close_notify` is `Closed`, not the end of the stream, because data can be lost.

## Errors

| Error | Meaning |
|---|---|
| `Eof` | The server ended the stream (`read!` and `read_line!` only) |
| `NotGranted` | The app or this `Io` may not use TCP, or not this endpoint |
| `NotHere(reason)` | This host has no TCP |
| `Refused(reason)` | No connection: the name, the network or the server |
| `Timeout` | The connect took too long |
| `Tls(reason)` | The certificate or the handshake failed |
| `Closed` | The connection broke or was closed |
| `Failed(reason)` | Another error. A line over 1 MiB is one: `read!` still gets its bytes |
| `Canceled` | The task was canceled |

## Grants

An app that has [grants](/docs/boink/grants) must list the endpoints in `Grant.tcp`:

```roc
grants: [Grant.tcp({ endpoints: [Exact("example.com", 7000)] })],
```

## Platforms

| Platform | TCP and TLS |
|---|---|
| macOS | Yes |
| DVUI, Blitz, iOS, Android | No: `NotHere` |
| web | No: a browser has no raw sockets. `boink build` stops |
