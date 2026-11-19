# TLS for long-lived `wss://` connections: options without a std fork

Question (user): can we get the TLS features the WebSocket IO thread needs, without the Zig 0.17
`std.crypto.tls.Client` bugs, as a Zig package instead of a vendored, patched copy of the std file?

**Answer: yes, two ways, both built and tested on Zig 0.17.0.** Recommendation: **(B) our own small
package `tls-records`** (about 310 lines). std's `tls.Client.init` does the handshake and the certificate
checks. The package then takes over the record layer. Fallback: **(A) ianic/tls.zig**. It works, but in a few
hours I found two silent data-corruption bugs in it (see A.4).

Everything below was run in `.tmp/tls-eval/` of this worktree (not committed):

| Path | What |
|---|---|
| `.tmp/tls-eval/tls-records/` | prototype package B (`src/root.zig`, `build.zig`, `build.zig.zon`) |
| `.tmp/tls-eval/ianic-tls.zig/` | clone of github.com/ianic/tls.zig at `bd22bcb` (2026-10-03) |
| `.tmp/tls-eval/work/driver.zig` | test driver: one IO thread per connection (poll on the socket and an eventfd, a write queue), with both backends behind the same loop |
| `.tmp/tls-eval/work/echo.sh`, `echo_server.py` | 20,000-message echo against a Python `ssl` server (spike 4 payloads, from 3 to 20,005 bytes per message) |
| `.tmp/tls-eval/work/keyupdate.sh` | `openssl s_server` sends `K` (KeyUpdate, update_requested) and `k` (update_not_requested). With the `tls12` argument it sends `r` (TLS 1.2 renegotiation, HelloRequest) instead |
| `.tmp/tls-eval/work/ianic_probe.zig` | reproduces bug A.4.1 |
| `.tmp/tls-eval/work/certs/` | a local test CA plus ECDSA and RSA `localhost` certificates. Every local test **verifies** the chain and the host name; none uses `no_verification` |

## 1. Results at a glance

| | (A) ianic/tls.zig | (B) tls-records + std handshake | std 0.17 `tls.Client` (control, spike 4) |
|---|---|---|---|
| Builds on 0.17.0 | yes (88/89 unit tests pass, 1 skipped) | yes (4/4 unit tests) | — |
| Echo, 20,000 msgs, TLS 1.3 (AES-256-GCM) | ok 20,000, bad 0, 190 MB/s | ok 20,000, bad 0, 184–198 MB/s | ok (IO-thread design) |
| Echo, 20,000 msgs, TLS 1.2 (ECDHE-RSA-AES256-GCM) | ok 20,000, 180 MB/s | ok 20,000, 187–191 MB/s | — |
| TLS 1.2 ChaCha20 / AES-128-GCM (2,000 msgs) | ok / ok | ok / ok | — |
| TLS 1.2 with an **ECDSA** server certificate | ok | **handshake fails** (std offers only ECDHE_RSA suites for 1.2) | fails |
| `openssl s_server` `K` then `k`, three TLS 1.3 suites | **pass** | **pass** | **fails** (`bad_record_mac`) |
| Client-initiated KeyUpdate | no public API (only automatic, at the sequence limit) | `queueKeyUpdate()`, pass | no |
| TLS 1.2 renegotiation request (`r`) | **4 NUL bytes injected into the app stream** (A.4.2) | ignored (RFC 5246 7.4.1.1), pass | connection error |
| TSan, IO thread + producer, 3,000 msgs | 0 warnings | 0 warnings | race in `eof` (two-thread design) |
| System bundle, SNI: example.com (1.3), tls-v1-2.badssl.com:1012 (1.2), echo.websocket.org upgrade → `101` | all ok | all ok | — |
| ecc256.badssl.com (TLS 1.2 + ECDSA) | ok | fails (std limit) | fails |
| wrong.host / expired / self-signed .badssl.com | all rejected | all rejected | — |
| ALPN | yes (`alpn_protocols`, got `http/1.1`) | **no** (std sends no ALPN; not needed for HTTP/1.1 upgrades) | no |
| Non-blocking handshake | yes (sans-IO `nonblock.Client.run`) | no: blocking `Client.init` on the IO thread | no |
| Library code (non-blank, non-comment, excluding tests) | 5,641 lines (1,050 of them RSA/CBC) | **314 lines** (409 with comments), plus 145 test lines | — |
| License, activity | MIT, one maintainer, 174 stars, 43 forks; updated for 0.17 within days of its release; 60 commits in 2026 | ours | — |

The handshake took 55 to 126 ms on localhost in Debug builds (key generation for x25519/ML-KEM dominates), for both libraries.

## 2. (A) ianic/tls.zig

### A.1 What it is
It is a full TLS 1.2 and 1.3 client, plus a TLS 1.3 server, in about 5,600 lines of Zig. It has its own handshake, cipher and
record code. It uses std's `Certificate` / `Certificate.Bundle` for chain and host verification, so the
badssl rejections above come from the same std code that the std client uses. Other features: cipher-suite selection, ALPN,
client certificates, session resumption, key logging, kTLS (macOS only). It was reviewed for the build only:
`build.zig` declares one module and examples, with no `@cImport`, system commands or downloads.

### A.2 APIs that fit one IO thread
- `tls.nonblock.Client`: a sans-IO handshake. `run(recv_bytes, send_buf)` returns the bytes to send and the unused
  input, and `done()` and `cipher()` report the result. Ciphertext goes in and out of caller buffers.
- `tls.nonblock.Connection`: sans-IO records. `encrypt(cleartext, ciphertext_buf)` and
  `decrypt(ciphertext, cleartext_buf)`. A KeyUpdate(update_requested) that `decrypt` sees is answered by the
  **next `encrypt` that has application data**, sealed with the old key and then rotated. This is RFC-correct, but
  the answer waits for the next outgoing data (a WebSocket Ping/Pong keeps it timely).
- `tls.Connection` (blocking): one reader thread and one writer thread are supported (atomics).
  We do not need this.

### A.3 Tests
All the tests in section 1 pass, with one caveat: the TLS 1.2 renegotiation run. In that run, `from-server-2` arrived prefixed by
`\0\0\0\0`, so the scripted client never matched it, and `hello-2` and `hello-3` were never sent.

### A.4 Bugs found (both are silent data corruption; filed upstream as [tls.zig#63](https://github.com/ianic/tls.zig/issues/63) and [tls.zig#64](https://github.com/ianic/tls.zig/issues/64))
1. **`nonblock.Connection.decrypt` with a cleartext buffer smaller than the buffered records.** When the space
   left in `cleartext` is smaller than a record, `nextRecord` decrypts **in place into the caller's `[]const u8`
   ciphertext** (`@constCast(rec.buffer)`). It reports the whole record as consumed and keeps
   `cleartext_buf` pointing into that memory. On the next call it copies from that memory, which the caller has already reused.
   `ianic_probe.zig` reproduces it: two records (16,384 + 10,000 bytes), a 20,000-byte cleartext buffer, the
   caller reuses its buffer → **6,384 of 26,384 bytes wrong**, no error.
   *Workaround*: always pass `cleartext.len >= ciphertext.len`.
2. **Unknown post-handshake handshake messages are returned as application data.** In `nextRecord`
   (`connection.zig:243-266`), `.new_session_ticket` and `.key_update` are handled, and `else => {}` falls through to
   `return cleartext`. A TLS 1.2 HelloRequest (`00 00 00 00`) reaches the WebSocket frame parser as
   payload. The same would happen to any other post-handshake handshake message.

### A.5 Assessment
It is the most complete and best-tested pure-Zig TLS (the author's top-sites run: 6,270 of 6,280 domains), and
the maintainer tracks Zig releases quickly. Against it: 5.6k lines of security code from a single
maintainer, which we would have to audit and pin, and two corruption bugs in exactly the sans-IO path we would use. Both
have small fixes. It is a reasonable fallback if we ever need ALPN (`h2`), TLS 1.2 + ECDSA servers, client
certificates or a non-blocking handshake.

Other Zig TLS packages seen (GitHub search, 2026-11): `baskingspot/tls` (sans-IO TLS 1.3, 8★),
`zig-utils/zig-tls` (7★), `zoxy-io/zssl` (sans-IO TLS 1.3 over libcrypto, 2★), `lalinsky/ztls` (AWS-LC
based), `tardy-org/s2n-tls-zig` (build wrapper). All are young, with small user bases. None was evaluated further.

## 3. (B) `tls-records`: std handshake, our record layer

### B.1 Idea
`std.crypto.tls.Client.init` (the same code that `std.http.Client` uses for HTTPS) runs the handshake, the certificate chain check,
host verification and SNI. When it returns, every key it negotiated is in **public struct fields**:
`application_cipher` (per-suite `client_*` / `server_*` secrets, keys and IVs), `tls_version`, `read_seq`, `write_seq`,
plus any read-ahead ciphertext in `input.buffered()`. `tls_records.split(&client)` copies these into two
independent halves and wipes the client's copy. The std record layer, and with it all three of its bugs, is never used.

```zig
pub fn split(client: *std.crypto.tls.Client) SplitError!Halves  // { decryptor, encryptor }

pub const Decryptor = struct {
    /// Decrypts every complete record that fits in `out` (out.len >= min_plaintext_buffer_len).
    /// Never consumes a record it cannot output; partial records stay unconsumed.
    pub fn decrypt(d: *Decryptor, ciphertext: []const u8, out: []u8) Error!Decrypted;
    pub fn completeRecordLen(ciphertext: []const u8) ?usize;
    alert: ?tls.Alert,          // set with error.TlsAlert
};
pub const Decrypted = struct {
    consumed: usize, plaintext: []u8,
    key_update_requested: bool,  // forward to Encryptor.queueKeyUpdate()
    close_notify: bool,
};

pub const Encryptor = struct {
    /// Encrypts what fits (records <= 2^14). Emits a pending KeyUpdate first, even
    /// with empty `plaintext`. Never drops input: the unconsumed tail is the caller's.
    pub fn encrypt(e: *Encryptor, plaintext: []const u8, out: []u8) Error!Encrypted; // {consumed, ciphertext}
    pub fn queueKeyUpdate(e: *Encryptor) void;   // answer or own update (TLS 1.3)
    pub fn close(e: *Encryptor, out: []u8) Error![]u8;  // close_notify
    pub fn ciphertextLen(e: *const Encryptor, plaintext_len: usize) usize;
    key_update_pending: bool,
    rekey_after: u64 = 1 << 24, // automatic KeyUpdate (RFC 8446 5.5 limits for AES-GCM)
};
```

Behavior:
- TLS 1.3 KeyUpdate received: rotate the read key and reset `seq`. If update_requested, report it. The owner calls
  `queueKeyUpdate()`. The next `encrypt` seals KeyUpdate(update_not_requested) **with the old key**, then
  rotates (RFC 8446 4.6.3). Repeated requests produce one answer.
- The halves share **no mutable state**. The only coupling is the `key_update_requested` flag, which the caller
  forwards: a function call on one IO thread, or an atomic flag across two threads.
- `encrypt` never loses data: unlike std's `flush`, a short output buffer gives partial progress (unit test with a 100-byte output
  buffer). `decrypt` never consumes a record it cannot output (the A.4.1 scenario passes as a unit test).
- Alerts: close_notify → `close_notify = true`. Other alerts → `error.TlsAlert`, with the alert kept in `alert`.
  NewSessionTicket is ignored. A TLS 1.2 HelloRequest is ignored. Any other handshake message, a bad MAC, an overflow or bad padding
  is a fatal error, and the half refuses further use.
- TLS 1.2: AES-GCM (explicit nonce, the same construction as std) and ChaCha20-Poly1305. TLS 1.3: all five std suites
  (AES-128/256-GCM, ChaCha20-Poly1305, AEGIS-128L/256).

### B.2 Tests
- Unit tests (offline): a round trip for every suite × version with a 40 KB message split across records and fed
  byte-partially; KeyUpdate in both directions; close_notify; tamper → `TlsBadRecordMac` and then `TlsClosed`; a 100-byte
  output buffer with a pending KeyUpdate; the A.4.1 reuse scenario.
- Wire: the section 1 table. 20,000 messages (200 MB each way) over TLS 1.3 and TLS 1.2. `openssl s_server`
  `K` + `k` with AES-128-GCM, AES-256-GCM and ChaCha20. Our own KeyUpdate was accepted by OpenSSL, and all four client lines
  arrived; with the std client, line 2 fails. TLS 1.2 renegotiation request ignored. close_notify sent and
  seen by OpenSSL. TSan clean. Real servers using the system bundle.

### B.3 What it depends on in std, and how it would break
| Dependency | pub? | If std changes it |
|---|---|---|
| `tls.Client.init`, `Options` (`host`, `ca.bundle`, `entropy`, `realtime_now`, buffers) | pub API | compile error |
| `Client` fields `application_cipher`, `tls_version`, `read_seq`, `write_seq`, `input`, `reader`, `writer`, `received_close_notify` | fields (Zig has no private fields) | rename/removal → compile error |
| `tls.ApplicationCipher` tags, `ApplicationCipherT` decls (`AEAD`, `Hash`, `Hkdf`, `record_iv_length`, `mac_length`, `fixed_iv_length`) and fields (`client_secret`…`server_iv`, `client_write_key`…`client_salt`) | pub | compile error. A new suite with the same shape is picked up by `inline else` |
| `tls.hkdfExpandLabel`, `ContentType`, `HandshakeType`, `Alert`, `close_notify_alert`, size constants | pub | compile error |
| *Semantics*: `read_seq`/`write_seq` at init are the next application sequence numbers; init leaves read-ahead ciphertext in `input` and decrypts nothing | not documented | **loud at run time**: wrong keys or sequence numbers fail the first record with `bad_record_mac` (AEAD). If init ever decrypts ahead into `reader`, `split` returns `TlsClientNotPristine` |

Silent breakage is practically impossible: every record is AEAD-authenticated, so any mismatch in a key, IV,
sequence number or nonce construction is a hard error on the first record in either direction, never wrong
plaintext. One CI smoke test (the Python echo plus `keyupdate.sh`, about 10 s) catches it on every Zig upgrade.
How likely is breakage? The `ApplicationCipherT` layout and those `Client` field names survived the 0.15
Reader/Writer rewrite of `Client` unchanged. I did not check the history before that. The likely churn is in `Client.init`'s `Options`
(std.Io), and that churn hits `std.http.Client` users the same way.

Limits B inherits from the std handshake (not from the package): no ALPN; TLS 1.2 only with ECDHE_RSA
(a TLS-1.2-only ECDSA server fails: ecc256.badssl.com); no client certificates; no session resumption; a blocking
handshake. The handshake runs on the connection's own IO thread before the poll loop, so blocking is fine there. Cancel
it by `shutdown(fd)` from the UI thread. Since HTTPS in the platform also uses the std handshake, a server
that B cannot reach is unreachable for `std.http.Client` too: one behavior, one handshake implementation in the binary.

## 4. (C) System OpenSSL/BoringSSL through C (brief, not built)
- **Benefit**: the most battle-tested stack. A memory-BIO (`BIO_s_mem`) setup is sans-IO and fits the poll loop exactly.
  It handles KeyUpdate, renegotiation, ALPN, every cipher and certificate type, the OS trust store
  (`SSL_CTX_set_default_verify_paths`) and host checks (`SSL_set1_host`).
- **Cost**: a runtime dependency on `libssl.so.3`. It is present on this machine, but there are no headers, so we would declare
  about 20 `extern fn`s by hand. Several APIs are macros over `SSL_ctrl`, for example SNI. The host already links glibc, so dynamic linking
  is easy on Linux. macOS has no system OpenSSL and Windows would want SChannel: the desktop targets
  multiply. Static BoringSSL/OpenSSL with `zig build` (allyourcodebase) adds a large C build and a CVE-tracking duty.
  Two TLS stacks would then live in one binary (std for `std.http.Client`, OpenSSL for WebSockets) unless HTTP moves too.
- **Verdict**: not worth it now. Revisit only if we need TLS features that neither A nor B gives, for example
  client certificates against enterprise servers, or OCSP/CRL checks.

## 5. Recommendation

1. **Adopt B, `tls-records`**, as a small standalone Zig package. Suggested home: a sibling repo like
   `roc-websocket`, consumed through `build.zig.zon`. A path dependency also works. It is *not* a std fork: it is
   about 310 lines that use public std types and fields, it compiles against std as shipped, and when std changes, the result is
   compile errors or immediate MAC failures. It replaces the vendored `net/tls/Client.zig` of DESIGN 6.9. The
   "write buffer ≤ one record" rule goes away, and so do the TSan `eof` race and the KeyUpdate patch. Ship it with
   the four unit tests plus the wire smoke test (`echo.sh`, `keyupdate.sh`) in `zig build desktop-net` (DESIGN 8.3).
2. Keep **A as the documented fallback** for when we need ALPN `h2`, TLS 1.2 + ECDSA, client certificates or a
   non-blocking handshake. The IO-thread loop needs no change: same encrypt/decrypt shape (`driver.zig` runs both
   behind one loop). Before adopting it: pin a commit, apply or upstream the two fixes in A.4, and always pass
   `cleartext.len >= ciphertext.len`.
3. File the std bugs (Appendix A) so that `std.http.Client` users benefit, and so that `tls-records` could one
   day shrink to "split" only. Don't wait for the fixes.

## 6. The WebSocket IO thread with `tls-records`

```zig
const tr = @import("tls_records");

// 1. Connect and handshake (blocking, on this connection's IO thread).
var sr = stream.reader(io, &sock_rbuf);   // sock_rbuf.len >= tls.Client.min_buffer_len
var sw = stream.writer(io, &sock_wbuf);   // same
var client = try std.crypto.tls.Client.init(&sr.interface, &sw.interface, .{
    .host = .{ .explicit = host },
    .ca = .{ .bundle = .{ .gpa = gpa, .io = io, .lock = &ca_lock, .bundle = &ca_bundle } }, // shared, rescan once
    .read_buffer = &.{}, .write_buffer = &.{},   // the std record layer is not used
    .entropy = &entropy, .realtime_now = Io.Clock.real.now(io),
});
var halves = try tr.split(&client);
var dec = halves.decryptor;
var enc = halves.encryptor;
in_len = copy(in_buf, sr.interface.buffered());   // read-ahead ciphertext
// then: set O_NONBLOCK, TCP_NODELAY; send the HTTP upgrade through `enc` like any other bytes.

// 2. Poll loop: poll(sock: IN | (OUT if out_len > 0), eventfd: IN, timeout = keepalive tick)
//    eventfd → move queued frames from the shared queue to the local pending list
//    out empty and (pending frames or enc.key_update_pending):
//        const e = try enc.encrypt(frame[off..], &out_buf);  off += e.consumed; out = e.ciphertext;
//    POLLOUT → write(fd, out[out_off..]) (partial writes fine)
//    POLLIN  → in_len += read(fd, in_buf[in_len..]); then until consumed == 0:
//        const d = try dec.decrypt(in_buf[0..in_len], &plain_buf);   // plain_buf >= tr.min_plaintext_buffer_len
//        frame_parser.feed(d.plaintext);
//        if (d.key_update_requested) enc.queueKeyUpdate();   // answered on the next loop turn, even with no data
//        if (d.close_notify) → peer finished; finish the WebSocket close
//        drop d.consumed bytes from in_buf
//    error.TlsAlert → dec.alert has the reason; any error → close the socket, report to Roc
// 3. Close: after the WebSocket close handshake, write enc.close(&out_buf), then shutdown(fd).
// Plain ws:// uses the same loop with identity encrypt/decrypt (a `Transport` union { plain, tls }).
```

Buffers per connection: `in_buf` ≥ 2 × `tr.max_record_len` (≈ 33 KiB), `plain_buf` ≥ 16,640 B (64 KiB in the test),
`out_buf` ≥ `tr.max_record_len` (≈ 16.7 KiB). The two handshake socket buffers (2 × 16.6 KiB) can be freed after `split`.

---

## Appendix A: draft upstream issues for Zig std (not filed)

Zig's issue tracker is at codeberg.org/ziglang/zig (the project moved from GitHub in late 2025; check before
filing). One issue per bug. `Client.zig` is byte-identical in 0.17.0, 0.17.1 and master (2026-11-19).

### A1. `std.crypto.tls.Client`: KeyUpdate(update_requested) rotates the write key but never sends a KeyUpdate

**Zig version**: 0.17.0 (also 0.17.1 and master)

**Summary.** When the server sends a TLS 1.3 `KeyUpdate` with `request_update = update_requested`,
`readIndirect` (`lib/std/crypto/tls/Client.zig` ~1264-1303) derives the next *client* traffic secret, replaces
`client_key`/`client_iv` and sets `write_seq = 0`. It never sends the client's own `KeyUpdate`. The server still
expects records under the old client key, so the next record the client writes fails at the server with
`bad_record_mac`, and the connection is dead.

RFC 8446 4.6.3: "If the request_update field is set to 'update_requested', then the receiver MUST send a
KeyUpdate of its own with request_update set to 'update_not_requested' prior to sending its next Application Data
record." The sender's new key must be used only *after* that KeyUpdate, which is itself sealed with the old key.

**Repro.**
```
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout key.pem -out cert.pem -subj /CN=localhost -days 1
openssl s_server -accept 8443 -cert cert.pem -key key.pem -tls1_3
```
Client: `tls.Client.init` against `127.0.0.1:8443` (`.no_verification` is fine for the repro), write a line, read a
line. In the s_server console type `K` (KeyUpdate, update_requested), then a line. The client reads that line
fine. The client then writes a line: s_server prints `decryption failed or bad record mac`, and the client's next read
returns `error.TlsAlert` with `bad_record_mac`.

**Also.** Because the reader mutates writer state (`client_key`, `client_iv`, `write_seq`), a program that reads on
one thread and writes on another, which the separate `reader`/`writer` interfaces invite, has a data race on
the write key even after a fix that only adds the missing message.

**Suggested fix.** On update_requested, rotate only the read side and set a `key_update_pending` flag. In
`drain`/`flush`/`end`, before sealing the next record: if pending, seal `handshake(key_update,
update_not_requested)` with the current key, then rotate the write secret/key/iv, set `write_seq = 0`, and clear the flag.
Use an atomic flag if one-reader/one-writer concurrency is meant to be supported.

**Related, by code reading (not reproduced).** The `.key_update` branch accesses `p.tls_1_3` without checking
`c.tls_version`. On a TLS 1.2 connection the active field of the bare union is `tls_1_2`, so a TLS 1.2 server
that sends an encrypted handshake message of type 24 triggers "access of inactive union field" in safe builds
(and garbage keys in ReleaseFast). It should be `error.TlsUnexpectedMessage` on TLS 1.2.

### A2. `std.crypto.tls.Client.flush` drops buffered plaintext beyond one output slice

**Summary.** `flush` (`Client.zig` ~997-1004) calls `prepareCiphertextRecord` once with
`output.writableSliceGreedy(min_buffer_len)`, advances `output` by what fit, then sets `w.end = 0`. If
`w.buffered()` is larger than what fits in one output slice, which happens whenever the user's `write_buffer` is larger
than about one record (16 KiB), the rest is discarded without an error. `drain` handles the same case
correctly by returning `w.consume(total_clear)`.

**Repro.** `write_buffer` = `tls.Client.min_buffer_len` (16,645 bytes). `writer.writeAll(msg)` with a 16,627-byte
message, then `writer.flush()` and flush the socket writer. The peer receives only the first part. In our echo test the
client waits forever for the rest of message 338.

**Suggested fix.** Loop until all of `w.buffered()` is sealed, flushing `output` when its slice is full:
```zig
fn flush(w: *Writer) Writer.Error!void {
    const c: *Client = @alignCast(@fieldParentPtr("writer", w));
    while (w.end != 0) {
        const buf = try c.output.writableSliceGreedy(min_buffer_len);
        const p = prepareCiphertextRecord(c, buf, w.buffered(), .application_data);
        c.output.advance(p.ciphertext_end);
        _ = w.consume(p.cleartext_len);
    }
}
```
(and a test with `write_buffer.len > max_ciphertext_inner_record_len`).

### A3 (small). `tls.Client.eof` takes `Client` by value

`pub fn eof(c: Client) bool` copies the whole client (including the `writer` fields) just to read
`received_close_notify`. `readIndirect` calls it on the reader side. With a writer active on another thread,
ThreadSanitizer reports a data race on the copied writer fields. Fix: `pub fn eof(c: *const Client) bool`.

## Appendix B: issues for ianic/tls.zig (filed 2026-11-19)

Both re-verified on a fresh clone of `main` (still bd22bcb) with Zig 0.17.0 before filing. B2 also has a
sans-IO probe now (`.tmp/tls-eval/work/ianic_probe_b2.zig`).

### B1. `nonblock.Connection.decrypt` with a small cleartext buffer returns corrupt data

**Filed:** https://github.com/ianic/tls.zig/issues/63

When the space left in `cleartext` is smaller than the next record's payload, `nextRecord` decrypts in place into
the caller's `ciphertext` (typed `[]const u8`; `@constCast(rec.buffer)`). `decrypt` reports the record as consumed
(`ciphertext_pos`) and keeps `inner.cleartext_buf` pointing into that buffer. The caller drops consumed bytes and
reuses the buffer, so the next `decrypt` copies stale memory out as cleartext.
Repro (against `bd22bcb`): encrypt 16,384 + 10,000 bytes, then `decrypt(wire, out[0..20000])` → `ciphertext_pos = 26428`,
20,000 bytes out. Overwrite `wire`, then `decrypt(&.{}, &out)` → 6,384 bytes, all wrong.
Suggested fix: in `NonBlock.decrypt`, stop before a record whose payload does not fit in the remaining
cleartext space (leave it unconsumed), and never write into `ciphertext`.

### B2. Unknown post-handshake handshake messages are delivered as application data

**Filed:** https://github.com/ianic/tls.zig/issues/64

In `Connection.nextRecord`, the `.handshake` branch handles `new_session_ticket` and `key_update`. Its
`else => {}` falls through to `return cleartext`, so any other handshake message is returned as application data.
Repro: `openssl s_server -tls1_2 ...`, type `r` (renegotiate). The client reads `00 00 00 00` (HelloRequest) in
front of the next line. Suggested fix: on TLS 1.2, ignore HelloRequest (RFC 5246 7.4.1.1 allows that) or send a
`no_renegotiation` warning. Any other handshake type → `error.TlsUnexpectedMessage`.
