# tls-records

A sans-IO TLS 1.2 / 1.3 **application-data record layer** for Zig 0.17, on top of the
handshake done by `std.crypto.tls.Client.init`.

std's `tls.Client.init` does the handshake, the certificate chain check, host name
verification and SNI. `split(&client)` then copies the negotiated keys out of the client
(and wipes them there) into two independent halves:

- `Decryptor`: ciphertext bytes in, plaintext out.
- `Encryptor`: plaintext in, ciphertext records out.

The std record layer (`client.reader` / `client.writer`) is never used. No allocation, no IO,
no global state: about 360 lines of code, one file (`src/root.zig`). It is not a fork of std: it
compiles against std as shipped and uses only its public declarations and fields.

Made for long-lived connections driven by one nonblocking IO thread (a WebSocket client that
`poll`s its socket), where the std client falls short.

## The std bugs it avoids (Zig 0.17.0, 0.17.1 and master of 2026-11-19)

| std `tls.Client` | tls-records |
|---|---|
| A TLS 1.3 KeyUpdate(update_requested) rotates the **write** key but no KeyUpdate is ever sent: the peer fails our next record with `bad_record_mac`. The reader also mutates writer state (a data race with a reader and a writer thread). | The decryptor rotates only the read key and reports `key_update_requested`; the encryptor sends KeyUpdate(update_not_requested) **sealed with the old key**, then switches (RFC 8446 4.6.3), even with no application data to send. |
| `flush` seals only what fits in one output slice and drops the rest of the buffered plaintext (a `write_buffer` above one record loses data silently). | `encrypt` never drops input: it returns how much it consumed. A short output buffer gives partial progress. |
| `eof` takes the client by value (copies the writer fields: a ThreadSanitizer race). | The halves share no mutable state. |
| A KeyUpdate on a TLS 1.2 connection reads an inactive union field (by code reading). | TLS 1.2 refuses every post-handshake handshake message except HelloRequest. |

It also avoids two silent-corruption bugs seen in a sans-IO alternative (ianic/tls.zig
`bd22bcb`): `decrypt` never writes into the caller's ciphertext and never consumes a record it
cannot output, and an unknown post-handshake message is an error, never application data.

## API

```zig
const tr = @import("tls_records");

pub fn split(client: *std.crypto.tls.Client) SplitError!Halves;
pub const Halves = struct {
    decryptor: Decryptor,
    encryptor: Encryptor,
    read_ahead: []const u8, // ciphertext the handshake read past its end: decrypt it first
};

pub const Decryptor = struct {
    /// Every complete record in `ciphertext` that fits in `out` (out.len >= min_plaintext_buffer_len).
    /// Partial records stay unconsumed; never writes to `ciphertext`.
    pub fn decrypt(d: *Decryptor, ciphertext: []const u8, out: []u8) Error!Decrypted;
    pub fn completeRecordLen(ciphertext: []const u8) ?usize;
    alert: ?std.crypto.tls.Alert, // set with error.TlsAlert
};
pub const Decrypted = struct {
    consumed: usize,
    plaintext: []u8,             // a prefix of `out`
    key_update_requested: bool,  // forward to Encryptor.queueKeyUpdate()
    close_notify: bool,          // the peer is done; later records are not consumed
};

pub const Encryptor = struct {
    /// What fits in `out`, records of at most 2^14 bytes; a pending KeyUpdate goes first,
    /// even with empty `plaintext`. The unconsumed tail is the caller's.
    pub fn encrypt(e: *Encryptor, plaintext: []const u8, out: []u8) Error!Encrypted; // {consumed, ciphertext}
    pub fn queueKeyUpdate(e: *Encryptor) void;       // answer a peer's request, or update our own key
    pub fn close(e: *Encryptor, out: []u8) Error![]u8; // close_notify
    pub fn fatalAlert(e: *Encryptor, d: std.crypto.tls.Alert.Description, out: []u8) Error![]u8;
    pub fn ciphertextLen(e: *const Encryptor, plaintext_len: usize) usize; // output size that takes everything
    pub fn overhead(e: *const Encryptor) usize;
    key_update_pending: bool,
    rekey_after: u64 = 1 << 24, // automatic KeyUpdate (RFC 8446 5.5, AES-GCM limit)
};

pub fn alertFor(err: Error) ?std.crypto.tls.Alert.Description; // the alert to send for an error
pub const max_plaintext_len, max_record_len, min_plaintext_buffer_len, min_ciphertext_buffer_len;
```

Errors (`Error`): `TlsBadRecordMac`, `TlsRecordOverflow`, `TlsDecodeError`,
`TlsUnexpectedMessage`, `TlsIllegalParameter`, `TlsSequenceOverflow`, `TlsAlert` (the peer's
alert is in `Decryptor.alert`) and `TlsClosed` close the half: every later call gives
`TlsClosed`. `BufferTooSmall` (an output buffer that cannot hold one record) is not fatal.

Behavior:

- **Alerts**: close_notify → `close_notify = true`. user_canceled is ignored (close_notify
  follows). TLS 1.2 warning alerts are ignored. Every other alert → `error.TlsAlert`.
- **Handshake messages after the handshake**: TLS 1.3 NewSessionTicket is skipped (no
  resumption), also when it spans records; KeyUpdate must end its record. TLS 1.2 HelloRequest
  is ignored (RFC 5246 7.4.1.1: no renegotiation). Anything else is
  `TlsUnexpectedMessage`; so is application data in the middle of a handshake message.
- **Limits checked**: record length (2^14 + 256), inner plaintext (2^14, + 1 content type in
  TLS 1.3), padding, sequence numbers (no wrap).
- **Suites**: TLS 1.3: AES-128/256-GCM, ChaCha20-Poly1305, AEGIS-128L/256 (all std's). TLS 1.2:
  AES-128/256-GCM and ChaCha20-Poly1305 (std's ECDHE_RSA suites).

### Usage: one IO thread

```zig
var sr = stream.reader(io, &sock_rbuf); // both >= std.crypto.tls.Client.min_buffer_len
var sw = stream.writer(io, &sock_wbuf);
var client = try std.crypto.tls.Client.init(&sr.interface, &sw.interface, .{
    .host = .{ .explicit = host },
    .ca = .{ .bundle = .{ .gpa = gpa, .io = io, .lock = &lock, .bundle = &bundle } },
    .read_buffer = &.{}, .write_buffer = &.{}, // the std record layer is not used
    .entropy = &entropy, .realtime_now = std.Io.Clock.real.now(io),
});
const h = try tr.split(&client);
var dec = h.decryptor;
var enc = h.encryptor;
@memcpy(in_buf[0..h.read_ahead.len], h.read_ahead); in_len = h.read_ahead.len;
// then nonblocking: poll(IN, OUT while ciphertext waits)
//   send:    const e = try enc.encrypt(pending_plaintext, &out_buf); write e.ciphertext; keep the unconsumed rest
//   receive: const d = try dec.decrypt(in_buf[0..in_len], &plain_buf); use d.plaintext; drop d.consumed bytes
//            if (d.key_update_requested) enc.queueKeyUpdate(); // the next encrypt(&.{}, ...) answers it
//   close:   write enc.close(&out_buf)
```

Buffers: ciphertext in ≥ 2 × `max_record_len`, plaintext out ≥ `min_plaintext_buffer_len`,
ciphertext out ≥ `max_record_len` (≈ 16.7 KiB each). `test/wire.zig` is a complete example.

Across two threads, give each half to its thread; the only thing to pass is the
`key_update_requested` flag (an atomic owned by the caller).

## Limits (all from std's handshake, not from this package)

- No ALPN (fine for HTTP/1.1 and WebSocket upgrades; no `h2`).
- TLS 1.2 only with ECDHE_RSA suites: a TLS-1.2-only server with an ECDSA certificate fails
  the handshake.
- No client certificates, no session resumption, no 0-RTT.
- The handshake blocks (run it on the connection's own thread; cancel it by `shutdown(fd)`).

A server this package cannot reach is unreachable for `std.http.Client` too.

## Fragility contract

tls-records reads std internals that are public but not documented as stable:

| Dependency | If std changes it |
|---|---|
| `tls.Client.init` and its `Options` | compile error |
| `Client` fields `application_cipher`, `tls_version`, `read_seq`, `write_seq`, `input`, `reader`, `writer`, `received_close_notify` | compile error |
| `tls.ApplicationCipher` tags; `ApplicationCipherT` decls (`AEAD`, `Hash`, `Hkdf`, `record_iv_length`, `mac_length`, `fixed_iv_length`) and fields (`client_secret` … `server_iv`, `client_write_key` … `client_salt`) | compile error (a new suite of the same shape is picked up by `inline else`) |
| `tls.hkdfExpandLabel`, `ContentType`, `HandshakeType`, `Alert`, the size constants | compile error |
| Semantics: at `init`'s return, `read_seq`/`write_seq` are the next application sequence numbers, and read-ahead ciphertext is in `input`, not decrypted | **loud at run time**: every record is AEAD-authenticated, so a wrong key, IV, nonce or sequence number fails the first record with `bad_record_mac` in one direction or the other. If `init` ever decrypts ahead, `split` returns `TlsClientNotPristine`. |

It cannot silently produce wrong plaintext. Run `zig build wire` on every Zig upgrade: it
catches the run-time cases in about 25 s.

## Tests

- `zig build test`: unit tests, offline (every suite × version round trip with byte-split
  input, KeyUpdate both ways and automatic, tickets across records, alerts, overflow, short
  buffers, tampering, sequence overflow).
- `zig build wire` (Linux, needs `python3` and `openssl`; local servers only, every process
  under `timeout`): certificates made on the fly (a CA, EC and RSA leaves; chains and host
  names verified), 2,000-message echo over TLS 1.3 and TLS 1.2 (AES-GCM and ChaCha20) against
  Python `ssl`; `openssl s_server -msg` sends KeyUpdate(update_requested) and
  KeyUpdate(update_not_requested) on three TLS 1.3 suites, and must receive both of our
  KeyUpdates (the answer and our own) and decrypt every line; a TLS 1.2 renegotiation request
  is ignored with no stray bytes. `-Dwire-messages=N` sets the echo length.

## License

UPL-1.0 (`LICENSE`).
