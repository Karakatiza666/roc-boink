//! tls-records: the TLS application-data record layer, sans-IO, on top of the
//! handshake done by `std.crypto.tls.Client.init`.
//!
//! `std.crypto.tls.Client.init` does the handshake and the certificate checks.
//! `split` then takes the negotiated keys out of the client and returns two
//! independent halves:
//!
//! - `Decryptor`: ciphertext bytes in, plaintext out. Handles alerts,
//!   close_notify, NewSessionTicket (skipped, even across records), TLS 1.3
//!   KeyUpdate and TLS 1.2 HelloRequest (ignored: no renegotiation).
//! - `Encryptor`: plaintext in, ciphertext records out. Answers a peer's
//!   KeyUpdate(update_requested) with KeyUpdate(update_not_requested) sealed
//!   with the old key, then switches to the new key (RFC 8446 4.6.3), and
//!   updates its own key before the AES-GCM record limit (RFC 8446 5.5).
//!
//! The halves share no mutable state. When the decryptor sees
//! KeyUpdate(update_requested) it reports it (`Decrypted.key_update_requested`);
//! the owner forwards that to the encryptor with `queueKeyUpdate`. On one IO
//! thread that is a plain function call; across threads it is one atomic flag
//! owned by the caller.
//!
//! No allocation, no IO, no global state. See README.md for the std fields this
//! depends on and how it breaks when they change.
const std = @import("std");
const tls = std.crypto.tls;
const mem = std.mem;

/// Largest plaintext of one record (2^14).
pub const max_plaintext_len = tls.max_ciphertext_inner_record_len;
/// Largest ciphertext record, including its 5-byte header (2^14 + 256 + 5).
pub const max_record_len = tls.max_ciphertext_record_len;
/// `Decryptor.decrypt` needs an output buffer of at least this many bytes.
pub const min_plaintext_buffer_len = tls.max_ciphertext_len;
/// An `Encryptor.encrypt` output buffer of this size always holds a full record.
pub const min_ciphertext_buffer_len = max_record_len;

pub const Version = enum { tls_1_2, tls_1_3 };

pub const Error = error{
    TlsBadRecordMac,
    TlsRecordOverflow,
    TlsDecodeError,
    TlsUnexpectedMessage,
    TlsIllegalParameter,
    TlsSequenceOverflow,
    /// The peer sent a fatal alert; it is in `Decryptor.alert`.
    TlsAlert,
    /// This half is closed: close_notify was sent or received, or an earlier
    /// call failed. Every error above closes the half.
    TlsClosed,
    /// The output buffer cannot hold one record. Not fatal: retry with a
    /// larger buffer (see `min_plaintext_buffer_len`, `min_ciphertext_buffer_len`).
    BufferTooSmall,
};

/// The alert to send to the peer for a record-layer error (RFC 8446 6.2), or
/// null when none should be sent.
pub fn alertFor(err: Error) ?tls.Alert.Description {
    return switch (err) {
        error.TlsBadRecordMac => .bad_record_mac,
        error.TlsRecordOverflow => .record_overflow,
        error.TlsDecodeError => .decode_error,
        error.TlsUnexpectedMessage => .unexpected_message,
        error.TlsIllegalParameter => .illegal_parameter,
        error.TlsSequenceOverflow => .internal_error,
        error.TlsAlert, error.TlsClosed, error.BufferTooSmall => null,
    };
}

pub const SplitError = error{
    /// The client already decrypted, buffered or wrote application data, so the
    /// record layer cannot be taken over at a record boundary.
    TlsClientNotPristine,
    TlsUnsupportedVersion,
};

pub const Halves = struct {
    decryptor: Decryptor,
    encryptor: Encryptor,
    /// Ciphertext the handshake read past its last message (a NewSessionTicket
    /// or early application data). It points into the client's `input`
    /// reader's buffer: copy it into your ciphertext buffer and decrypt it
    /// first, then `input.toss(read_ahead.len)` before reusing the reader.
    read_ahead: []const u8,
};

/// Takes the record layer over from a client that `std.crypto.tls.Client.init`
/// just returned, before any `client.reader` / `client.writer` use. The
/// client's key material is wiped; do not use the client afterwards (its
/// `input` and `output` remain yours).
///
/// `Client.init` writes and flushes its last handshake message before it
/// returns, so nothing of the handshake is left to send.
pub fn split(client: *tls.Client) SplitError!Halves {
    if (client.reader.bufferedLen() != 0 or client.writer.end != 0 or client.received_close_notify)
        return error.TlsClientNotPristine;
    const version: Version = switch (client.tls_version) {
        .tls_1_2 => .tls_1_2,
        .tls_1_3 => .tls_1_3,
        else => return error.TlsUnsupportedVersion,
    };
    const halves: Halves = .{
        .decryptor = .{ .cipher = client.application_cipher, .version = version, .seq = client.read_seq },
        .encryptor = .{ .cipher = client.application_cipher, .version = version, .seq = client.write_seq },
        .read_ahead = client.input.buffered(),
    };
    std.crypto.secureZero(u8, mem.asBytes(&client.application_cipher));
    return halves;
}

const handshake_key_update: u8 = @backingInt(tls.HandshakeType.key_update);
const handshake_new_session_ticket: u8 = @backingInt(tls.HandshakeType.new_session_ticket);
const handshake_hello_request: u8 = @backingInt(tls.HandshakeType.hello_request);

/// TLS 1.3 per-record nonce, and TLS 1.2 ChaCha20-Poly1305: iv xor seq.
fn xorSeq(comptime n: usize, iv: [n]u8, seq: u64) [n]u8 {
    var out = iv;
    const s: [8]u8 = @bitCast(mem.nativeToBig(u64, seq));
    for (out[n - 8 ..], s) |*b, x| b.* ^= x;
    return out;
}

/// Next TLS 1.3 traffic secret, key and iv (RFC 8446 7.2).
fn updateTrafficKeys(comptime P: type, secret: *[P.Hash.digest_length]u8, key: *[P.AEAD.key_length]u8, iv: *[P.AEAD.nonce_length]u8) void {
    secret.* = tls.hkdfExpandLabel(P.Hkdf, secret.*, "traffic upd", "", P.Hash.digest_length);
    key.* = tls.hkdfExpandLabel(P.Hkdf, secret.*, "key", "", P.AEAD.key_length);
    iv.* = tls.hkdfExpandLabel(P.Hkdf, secret.*, "iv", "", P.AEAD.nonce_length);
}

// ---------------------------------------------------------------- Decryptor

pub const Decrypted = struct {
    /// Ciphertext bytes consumed (whole records only). Keep the rest and pass it
    /// again, with more bytes appended, on the next call.
    consumed: usize,
    /// Application data decrypted by this call (a prefix of the output buffer).
    plaintext: []u8,
    /// The peer sent KeyUpdate(update_requested): call
    /// `Encryptor.queueKeyUpdate` and send what the next `encrypt` returns.
    key_update_requested: bool = false,
    /// The peer sent close_notify: no more data will come. Records after it
    /// are not consumed.
    close_notify: bool = false,
};

pub const Decryptor = struct {
    cipher: tls.ApplicationCipher,
    version: Version,
    /// Sequence number of the next record.
    seq: u64,
    closed: bool = false,
    /// Set when `decrypt` returns `error.TlsAlert`.
    alert: ?tls.Alert = null,
    // A handshake message that spans records (TLS 1.3 NewSessionTicket):
    // the header bytes seen so far, and how many body bytes are left to skip.
    hs_header: [4]u8 = undefined,
    hs_header_len: u8 = 0,
    hs_skip: u32 = 0,

    /// Length of the first record in `ciphertext` if it is complete, else null.
    pub fn completeRecordLen(ciphertext: []const u8) ?usize {
        if (ciphertext.len < tls.record_header_len) return null;
        const len = tls.record_header_len + @as(usize, mem.readInt(u16, ciphertext[3..5], .big));
        return if (ciphertext.len >= len) len else null;
    }

    /// Decrypts every complete record in `ciphertext` that fits in `out`.
    /// `out.len` must be at least `min_plaintext_buffer_len`. Partial records
    /// are left unconsumed; call again with more bytes appended. A record whose
    /// plaintext might not fit in what is left of `out` is left unconsumed too:
    /// take `plaintext` out of `out` and call again.
    ///
    /// Never writes to `ciphertext`; decrypts straight into `out`.
    pub fn decrypt(d: *Decryptor, ciphertext: []const u8, out: []u8) Error!Decrypted {
        if (d.closed) return error.TlsClosed;
        if (out.len < min_plaintext_buffer_len) return error.BufferTooSmall;
        var res: Decrypted = .{ .consumed = 0, .plaintext = out[0..0] };
        var n: usize = 0;
        while (true) {
            const rest = ciphertext[res.consumed..];
            if (rest.len < tls.record_header_len) break;
            const record_len = mem.readInt(u16, rest[3..5], .big);
            if (record_len > tls.max_ciphertext_len) return d.fail(error.TlsRecordOverflow);
            const total = tls.record_header_len + @as(usize, record_len);
            if (rest.len < total) break;
            if (out.len - n < record_len) break; // no room: the caller drains `plaintext` first
            const ct, const body = try d.open(rest[0..total], out[n..]);
            res.consumed += total;
            switch (ct) {
                .application_data => {
                    // RFC 8446 5.1: handshake messages must not be interleaved with other records.
                    if (d.handshakeInProgress()) return d.fail(error.TlsUnexpectedMessage);
                    n += body.len;
                },
                .alert => {
                    if (d.handshakeInProgress()) return d.fail(error.TlsUnexpectedMessage);
                    if (body.len != 2) return d.fail(error.TlsDecodeError);
                    const alert: tls.Alert = .{
                        .level = @fromBackingInt(body[0]),
                        .description = @fromBackingInt(body[1]),
                    };
                    if (alert.description == .close_notify) {
                        d.closed = true;
                        res.close_notify = true;
                        break;
                    }
                    // user_canceled is followed by close_notify (RFC 8446 6.1). TLS 1.2
                    // warning alerts (no_renegotiation, ...) are not fatal (RFC 5246 7.2.2).
                    // TLS 1.3 treats every other alert as fatal, whatever its level.
                    if (alert.description == .user_canceled) continue;
                    if (d.version == .tls_1_2 and alert.level == .warning) continue;
                    d.alert = alert;
                    return d.fail(error.TlsAlert);
                },
                .handshake => {
                    // RFC 8446 5.1: no zero-length handshake fragments.
                    if (body.len == 0) return d.fail(error.TlsUnexpectedMessage);
                    try d.handshake(body, &res);
                },
                else => return d.fail(error.TlsUnexpectedMessage),
            }
        }
        res.plaintext = out[0..n];
        return res;
    }

    fn fail(d: *Decryptor, err: Error) Error {
        d.closed = true;
        return err;
    }

    fn handshakeInProgress(d: *const Decryptor) bool {
        return d.hs_header_len != 0 or d.hs_skip != 0;
    }

    /// Opens one complete record into `out`; returns the inner content type and the body.
    fn open(d: *Decryptor, record: []const u8, out: []u8) Error!struct { tls.ContentType, []u8 } {
        const header = record[0..tls.record_header_len];
        const payload = record[tls.record_header_len..];
        const outer: tls.ContentType = @fromBackingInt(header[0]);
        const result: struct { tls.ContentType, []u8 } = switch (d.cipher) {
            inline else => |*p| r: {
                const P = @TypeOf(p.*);
                switch (d.version) {
                    .tls_1_3 => {
                        if (outer != .application_data) return d.fail(error.TlsUnexpectedMessage);
                        const pv = &p.tls_1_3;
                        if (payload.len < P.AEAD.tag_length + 1) return d.fail(error.TlsDecodeError);
                        const clen = payload.len - P.AEAD.tag_length;
                        // RFC 8446 5.4: TLSInnerPlaintext is at most 2^14 + 1 bytes.
                        if (clen > max_plaintext_len + 1) return d.fail(error.TlsRecordOverflow);
                        const plain = out[0..clen];
                        P.AEAD.decrypt(plain, payload[0..clen], payload[clen..][0..P.AEAD.tag_length].*, header, xorSeq(P.AEAD.nonce_length, pv.server_iv, d.seq), pv.server_key) catch
                            return d.fail(error.TlsBadRecordMac);
                        // Strip the zero padding; the last non-zero byte is the content type.
                        var end = plain.len;
                        while (end > 0 and plain[end - 1] == 0) end -= 1;
                        if (end == 0) return d.fail(error.TlsUnexpectedMessage);
                        break :r .{ @fromBackingInt(plain[end - 1]), plain[0 .. end - 1] };
                    },
                    .tls_1_2 => {
                        const pv = &p.tls_1_2;
                        if (payload.len < P.record_iv_length + P.mac_length) return d.fail(error.TlsDecodeError);
                        const mlen = payload.len - P.record_iv_length - P.mac_length;
                        if (mlen > max_plaintext_len) return d.fail(error.TlsRecordOverflow);
                        var ad: [13]u8 = undefined;
                        mem.writeInt(u64, ad[0..8], d.seq, .big);
                        ad[8..11].* = header[0..3].*;
                        mem.writeInt(u16, ad[11..13], @intCast(mlen), .big);
                        // AES-GCM (RFC 5288): nonce = salt(4) ++ explicit(8) from the record.
                        // ChaCha20-Poly1305 (RFC 7905): nonce = iv(12) xor seq.
                        const nonce: [P.AEAD.nonce_length]u8 = if (P.record_iv_length == 0)
                            xorSeq(P.AEAD.nonce_length, pv.server_write_IV, d.seq)
                        else
                            pv.server_write_IV ++ payload[0..P.record_iv_length].*;
                        const plain = out[0..mlen];
                        const c = payload[P.record_iv_length..][0..mlen];
                        P.AEAD.decrypt(plain, c, payload[P.record_iv_length + mlen ..][0..P.mac_length].*, &ad, nonce, pv.server_write_key) catch
                            return d.fail(error.TlsBadRecordMac);
                        break :r .{ outer, plain };
                    },
                }
            },
        };
        d.seq = std.math.add(u64, d.seq, 1) catch return d.fail(error.TlsSequenceOverflow);
        return result;
    }

    /// Post-handshake messages in one handshake record. A message may span
    /// records (only a NewSessionTicket can: it is skipped, never buffered).
    fn handshake(d: *Decryptor, body: []const u8, res: *Decrypted) Error!void {
        var i: usize = 0;
        while (i < body.len) {
            if (d.hs_skip != 0) {
                const k: u32 = @intCast(@min(d.hs_skip, body.len - i));
                d.hs_skip -= k;
                i += k;
                continue;
            }
            const k = @min(4 - d.hs_header_len, body.len - i);
            @memcpy(d.hs_header[d.hs_header_len..][0..k], body[i..][0..k]);
            d.hs_header_len += @intCast(k);
            i += k;
            if (d.hs_header_len < 4) break; // the rest comes in the next record
            d.hs_header_len = 0;
            const ty = d.hs_header[0];
            const len = mem.readInt(u24, d.hs_header[1..4], .big);
            switch (d.version) {
                .tls_1_2 => {
                    // RFC 5246 7.4.1.1: a client that does not renegotiate MAY ignore
                    // HelloRequest. Anything else would be a renegotiation.
                    if (ty == handshake_hello_request and len == 0) continue;
                    return d.fail(error.TlsUnexpectedMessage);
                },
                .tls_1_3 => switch (ty) {
                    handshake_new_session_ticket => d.hs_skip = len, // no resumption
                    handshake_key_update => {
                        // RFC 8446 5.1: KeyUpdate must end its record (the key changes after it).
                        if (len != 1 or body.len - i != 1) return d.fail(error.TlsDecodeError);
                        switch (body[i]) {
                            0 => {},
                            1 => res.key_update_requested = true,
                            else => return d.fail(error.TlsIllegalParameter),
                        }
                        i += 1;
                        switch (d.cipher) {
                            inline else => |*p| {
                                const pv = &p.tls_1_3;
                                updateTrafficKeys(@TypeOf(p.*), &pv.server_secret, &pv.server_key, &pv.server_iv);
                            },
                        }
                        d.seq = 0;
                    },
                    else => return d.fail(error.TlsUnexpectedMessage),
                },
            }
        }
    }
};

// ---------------------------------------------------------------- Encryptor

pub const Encrypted = struct {
    /// Plaintext bytes consumed. Call again with the rest when this is short.
    consumed: usize,
    /// Ciphertext records to send (a prefix of the output buffer).
    ciphertext: []u8,
};

pub const Encryptor = struct {
    cipher: tls.ApplicationCipher,
    version: Version,
    /// Sequence number of the next record.
    seq: u64,
    closed: bool = false,
    /// A KeyUpdate(update_not_requested) goes out before the next record (TLS 1.3).
    key_update_pending: bool = false,
    /// TLS 1.3: update our own key after this many records under one key
    /// (RFC 8446 5.5: AES-GCM must rekey before 2^24.5 full-size records).
    rekey_after: u64 = 1 << 24,

    /// Schedules KeyUpdate(update_not_requested) before the next record. Call it
    /// when `Decrypted.key_update_requested` is set, or to update our own key;
    /// repeated calls before the next `encrypt` send one update (RFC 8446
    /// 4.6.3). No-op on TLS 1.2.
    pub fn queueKeyUpdate(e: *Encryptor) void {
        if (e.version == .tls_1_3) e.key_update_pending = true;
    }

    /// Upper bound of the ciphertext for `plaintext_len` bytes, including a
    /// pending KeyUpdate: an output buffer this large takes everything in one call.
    pub fn ciphertextLen(e: *const Encryptor, plaintext_len: usize) usize {
        const records = std.math.divCeil(usize, plaintext_len, max_plaintext_len) catch unreachable;
        var total = records * e.overhead() + plaintext_len;
        if (e.key_update_pending or (e.version == .tls_1_3 and e.seq +| records >= e.rekey_after)) total += e.overhead() + 5;
        return total;
    }

    /// Record overhead: header, explicit nonce or content type, tag.
    pub fn overhead(e: *const Encryptor) usize {
        return switch (e.cipher) {
            inline else => |_, tag| blk: {
                const P = @FieldType(tls.ApplicationCipher, @tagName(tag));
                break :blk switch (e.version) {
                    .tls_1_3 => tls.record_header_len + 1 + P.AEAD.tag_length,
                    .tls_1_2 => tls.record_header_len + P.record_iv_length + P.mac_length,
                };
            },
        };
    }

    /// Encrypts as much of `plaintext` as fits in `out` (records of at most
    /// 2^14 bytes; no empty records). Sends a pending KeyUpdate first, even
    /// when `plaintext` is empty, so an IO thread can answer a KeyUpdate
    /// without application data. Never drops input: whatever is not consumed
    /// is the caller's to pass again. `error.BufferTooSmall` when there was
    /// something to do and `out` could not hold any of it.
    pub fn encrypt(e: *Encryptor, plaintext: []const u8, out: []u8) Error!Encrypted {
        if (e.closed) return error.TlsClosed;
        var o: usize = 0;
        var n: usize = 0;
        while (true) {
            if (e.version == .tls_1_3 and e.seq >= e.rekey_after) e.key_update_pending = true;
            if (e.key_update_pending) {
                const msg = [_]u8{ handshake_key_update, 0, 0, 1, 0 }; // update_not_requested
                if (out.len - o < e.overhead() + msg.len) break;
                o += try e.seal(.handshake, &msg, out[o..]);
                e.rotate(); // after sealing with the old key
            }
            if (n == plaintext.len) break;
            const room = out.len - o;
            if (room <= e.overhead()) break;
            const chunk = @min(plaintext.len - n, max_plaintext_len, room - e.overhead());
            o += try e.seal(.application_data, plaintext[n..][0..chunk], out[o..]);
            n += chunk;
        }
        if (o == 0 and (plaintext.len != 0 or e.key_update_pending)) return error.BufferTooSmall;
        return .{ .consumed = n, .ciphertext = out[0..o] };
    }

    /// The close_notify alert record. Further `encrypt` calls fail with `TlsClosed`.
    pub fn close(e: *Encryptor, out: []u8) Error![]u8 {
        return e.sendAlert(.warning, .close_notify, out);
    }

    /// A fatal alert record (for example `alertFor(err)` after a decrypt error).
    /// Further `encrypt` calls fail with `TlsClosed`.
    pub fn fatalAlert(e: *Encryptor, description: tls.Alert.Description, out: []u8) Error![]u8 {
        return e.sendAlert(.fatal, description, out);
    }

    fn sendAlert(e: *Encryptor, level: tls.Alert.Level, description: tls.Alert.Description, out: []u8) Error![]u8 {
        if (e.closed) return error.TlsClosed;
        if (out.len < e.overhead() + 2) return error.BufferTooSmall;
        const len = try e.seal(.alert, &.{ @backingInt(level), @backingInt(description) }, out);
        e.closed = true;
        return out[0..len];
    }

    fn rotate(e: *Encryptor) void {
        switch (e.cipher) {
            inline else => |*p| {
                const pv = &p.tls_1_3;
                updateTrafficKeys(@TypeOf(p.*), &pv.client_secret, &pv.client_key, &pv.client_iv);
            },
        }
        e.seq = 0;
        e.key_update_pending = false;
    }

    /// Seals one record (`bytes.len <= max_plaintext_len`) into `out`, which
    /// the caller sized; returns its length.
    fn seal(e: *Encryptor, ct: tls.ContentType, bytes: []const u8, out: []u8) Error!usize {
        std.debug.assert(bytes.len <= max_plaintext_len);
        if (e.seq == std.math.maxInt(u64)) {
            e.closed = true;
            return error.TlsSequenceOverflow;
        }
        var buf: [max_plaintext_len + 1]u8 = undefined;
        const len = switch (e.cipher) {
            inline else => |*p| r: {
                const P = @TypeOf(p.*);
                switch (e.version) {
                    .tls_1_3 => {
                        const pv = &p.tls_1_3;
                        const clen = bytes.len + 1;
                        const total = tls.record_header_len + clen + P.AEAD.tag_length;
                        std.debug.assert(out.len >= total);
                        @memcpy(buf[0..bytes.len], bytes);
                        buf[bytes.len] = @backingInt(ct);
                        const header = out[0..tls.record_header_len];
                        header.* = .{ @backingInt(tls.ContentType.application_data), 0x03, 0x03, 0, 0 };
                        mem.writeInt(u16, header[3..5], @intCast(clen + P.AEAD.tag_length), .big);
                        P.AEAD.encrypt(out[5..][0..clen], out[5 + clen ..][0..P.AEAD.tag_length], buf[0..clen], header, xorSeq(P.AEAD.nonce_length, pv.client_iv, e.seq), pv.client_key);
                        break :r total;
                    },
                    .tls_1_2 => {
                        const pv = &p.tls_1_2;
                        const total = tls.record_header_len + P.record_iv_length + bytes.len + P.mac_length;
                        std.debug.assert(out.len >= total);
                        @memcpy(buf[0..bytes.len], bytes);
                        const header = out[0..tls.record_header_len];
                        header.* = .{ @backingInt(ct), 0x03, 0x03, 0, 0 };
                        mem.writeInt(u16, header[3..5], @intCast(P.record_iv_length + bytes.len + P.mac_length), .big);
                        var ad: [13]u8 = undefined;
                        mem.writeInt(u64, ad[0..8], e.seq, .big);
                        ad[8..11].* = header[0..3].*;
                        mem.writeInt(u16, ad[11..13], @intCast(bytes.len), .big);
                        // The same nonce construction as std: (iv ++ salt) xor seq, so the
                        // explicit part (AES-GCM) is unique per record; ChaCha20 has none.
                        const nonce = xorSeq(P.AEAD.nonce_length, pv.client_write_IV ++ pv.client_salt, e.seq);
                        out[5..][0..P.record_iv_length].* = nonce[P.fixed_iv_length..].*;
                        const c = out[5 + P.record_iv_length ..][0..bytes.len];
                        P.AEAD.encrypt(c, out[5 + P.record_iv_length + bytes.len ..][0..P.mac_length], buf[0..bytes.len], &ad, nonce, pv.client_write_key);
                        break :r total;
                    },
                }
            },
        };
        e.seq += 1;
        return len;
    }
};

// ---------------------------------------------------------------- tests

const testing = std.testing;

/// A server-side view of the same keys: swaps the client/server halves so a
/// test can encrypt "server" records and decrypt "client" ones.
fn mirror(c: tls.ApplicationCipher, version: Version) tls.ApplicationCipher {
    var m = c;
    switch (m) {
        inline else => |*p| switch (version) {
            .tls_1_3 => {
                const pv = &p.tls_1_3;
                mem.swap(@TypeOf(pv.client_secret), &pv.client_secret, &pv.server_secret);
                mem.swap(@TypeOf(pv.client_key), &pv.client_key, &pv.server_key);
                mem.swap(@TypeOf(pv.client_iv), &pv.client_iv, &pv.server_iv);
            },
            .tls_1_2 => {
                const pv = &p.tls_1_2;
                mem.swap(@TypeOf(pv.client_write_key), &pv.client_write_key, &pv.server_write_key);
                mem.swap(@TypeOf(pv.client_write_IV), &pv.client_write_IV, &pv.server_write_IV);
            },
        },
    }
    return m;
}

fn testCipher(comptime tag: std.meta.Tag(tls.ApplicationCipher), version: Version) tls.ApplicationCipher {
    const P = @FieldType(tls.ApplicationCipher, @tagName(tag));
    var seed: [512]u8 = undefined;
    for (&seed, 0..) |*b, i| b.* = @truncate(i *% 31 +% 7);
    return switch (version) {
        .tls_1_3 => @unionInit(tls.ApplicationCipher, @tagName(tag), .{ .tls_1_3 = mem.bytesToValue(P.Tls_1_3, seed[0..@sizeOf(P.Tls_1_3)]) }),
        .tls_1_2 => @unionInit(tls.ApplicationCipher, @tagName(tag), .{ .tls_1_2 = mem.bytesToValue(P.Tls_1_2, seed[0..@sizeOf(P.Tls_1_2)]) }),
    };
}

/// A client pair (enc, dec) and the matching server pair, both at sequence 0.
const Pair = struct {
    client_enc: Encryptor,
    client_dec: Decryptor,
    server_enc: Encryptor,
    server_dec: Decryptor,

    fn init(c: tls.ApplicationCipher, version: Version) Pair {
        return .{
            .client_enc = .{ .cipher = c, .version = version, .seq = 0 },
            .client_dec = .{ .cipher = c, .version = version, .seq = 0 },
            .server_enc = .{ .cipher = mirror(c, version), .version = version, .seq = 0 },
            .server_dec = .{ .cipher = mirror(c, version), .version = version, .seq = 0 },
        };
    }
};

test "round trip, KeyUpdate both ways, every cipher and version" {
    inline for (.{ .AES_128_GCM_SHA256, .AES_256_GCM_SHA384, .CHACHA20_POLY1305_SHA256, .AEGIS_256_SHA512, .AEGIS_128L_SHA256 }) |tag| {
        for ([_]Version{ .tls_1_3, .tls_1_2 }) |version| {
            if (version == .tls_1_2 and (tag == .AEGIS_256_SHA512 or tag == .AEGIS_128L_SHA256)) continue;
            const c = testCipher(tag, version);
            var client_enc: Encryptor = .{ .cipher = c, .version = version, .seq = 1 };
            // the "server" decrypts what the client encrypts, and vice versa
            var server_dec: Decryptor = .{ .cipher = mirror(c, version), .version = version, .seq = 1 };
            var server_enc: Encryptor = .{ .cipher = mirror(c, version), .version = version, .seq = 0 };
            var client_dec: Decryptor = .{ .cipher = c, .version = version, .seq = 0 };

            var big: [40000]u8 = undefined;
            for (&big, 0..) |*b, i| b.* = @truncate(i);
            var wire: [3 * max_record_len]u8 = undefined;
            var plain: [3 * max_record_len]u8 = undefined;

            const r1 = try client_enc.encrypt(&big, &wire);
            try testing.expectEqual(big.len, r1.consumed);
            try testing.expectEqual(client_enc.ciphertextLen(0) + r1.ciphertext.len, client_enc.ciphertextLen(big.len));
            // feed byte-split: first a partial record, then the rest
            const d0 = try server_dec.decrypt(r1.ciphertext[0..100], &plain);
            try testing.expectEqual(@as(usize, 0), d0.consumed);
            const d1 = try server_dec.decrypt(r1.ciphertext, &plain);
            try testing.expectEqual(r1.ciphertext.len, d1.consumed);
            try testing.expectEqualSlices(u8, &big, d1.plaintext);

            if (version == .tls_1_3) {
                // server: KeyUpdate(update_requested) with its old key, then rotates, then data
                const ku = [_]u8{ 24, 0, 0, 1, 1 };
                var o = try server_enc.seal(.handshake, &ku, &wire);
                server_enc.rotate();
                o += (try server_enc.encrypt("after", wire[o..])).ciphertext.len;
                const d2 = try client_dec.decrypt(wire[0..o], &plain);
                try testing.expect(d2.key_update_requested);
                try testing.expectEqualSlices(u8, "after", d2.plaintext);
                // client answers: KeyUpdate(not requested) under the old key, then new-key data
                client_enc.queueKeyUpdate();
                client_enc.queueKeyUpdate(); // repeated requests: one answer
                const r3 = try client_enc.encrypt("reply", &wire);
                try testing.expect(!client_enc.key_update_pending);
                const d3 = try server_dec.decrypt(r3.ciphertext, &plain);
                try testing.expect(!d3.key_update_requested);
                try testing.expectEqualSlices(u8, "reply", d3.plaintext);
            }

            // close_notify
            const cl = try client_enc.close(&wire);
            const d4 = try server_dec.decrypt(cl, &plain);
            try testing.expect(d4.close_notify);
            try testing.expectError(error.TlsClosed, client_enc.encrypt("x", &wire));
            try testing.expectError(error.TlsClosed, server_dec.decrypt(cl, &plain));
        }
    }
}

test "KeyUpdate answer with no application data" {
    var p: Pair = .init(testCipher(.AES_256_GCM_SHA384, .tls_1_3), .tls_1_3);
    var wire: [max_record_len]u8 = undefined;
    var plain: [min_plaintext_buffer_len]u8 = undefined;
    p.client_enc.queueKeyUpdate();
    const r = try p.client_enc.encrypt(&.{}, &wire);
    try testing.expectEqual(@as(usize, 0), r.consumed);
    try testing.expect(r.ciphertext.len > 0);
    const d = try p.server_dec.decrypt(r.ciphertext, &plain);
    try testing.expectEqual(r.ciphertext.len, d.consumed);
    try testing.expectEqual(@as(usize, 0), d.plaintext.len);
    // nothing pending: an empty encrypt is empty, not an error
    try testing.expectEqual(@as(usize, 0), (try p.client_enc.encrypt(&.{}, &wire)).ciphertext.len);
}

test "automatic KeyUpdate at rekey_after" {
    var p: Pair = .init(testCipher(.AES_128_GCM_SHA256, .tls_1_3), .tls_1_3);
    p.client_enc.rekey_after = 3;
    var wire: [16 * max_record_len]u8 = undefined;
    var plain: [16 * max_record_len]u8 = undefined;
    var msg: [10 * max_plaintext_len]u8 = undefined;
    for (&msg, 0..) |*b, i| b.* = @truncate(i *% 13);
    const r = try p.client_enc.encrypt(&msg, &wire);
    try testing.expectEqual(msg.len, r.consumed);
    try testing.expect(r.ciphertext.len <= p.client_enc.ciphertextLen(msg.len) + 3 * (p.client_enc.overhead() + 5));
    const d = try p.server_dec.decrypt(r.ciphertext, &plain);
    try testing.expectEqual(r.ciphertext.len, d.consumed);
    try testing.expectEqualSlices(u8, &msg, d.plaintext);
}

test "tampered record fails with bad_record_mac, then the half is closed" {
    var p: Pair = .init(testCipher(.AES_128_GCM_SHA256, .tls_1_3), .tls_1_3);
    var wire: [max_record_len]u8 = undefined;
    var plain: [max_record_len]u8 = undefined;
    const r = try p.client_enc.encrypt("hello", &wire);
    wire[7] ^= 1;
    const err = p.server_dec.decrypt(r.ciphertext, &plain);
    try testing.expectError(error.TlsBadRecordMac, err);
    try testing.expectEqual(tls.Alert.Description.bad_record_mac, alertFor(error.TlsBadRecordMac).?);
    try testing.expectError(error.TlsClosed, p.server_dec.decrypt(r.ciphertext, &plain));
}

test "small output buffer: partial progress, nothing dropped" {
    var p: Pair = .init(testCipher(.CHACHA20_POLY1305_SHA256, .tls_1_3), .tls_1_3);
    var msg: [1000]u8 = undefined;
    for (&msg, 0..) |*b, i| b.* = @truncate(i * 7);
    var wire: [100]u8 = undefined;
    var plain: [min_plaintext_buffer_len]u8 = undefined;
    var got: std.ArrayList(u8) = .empty;
    defer got.deinit(testing.allocator);
    var n: usize = 0;
    p.client_enc.queueKeyUpdate();
    while (n < msg.len) {
        const r = try p.client_enc.encrypt(msg[n..], &wire);
        n += r.consumed;
        const d = try p.server_dec.decrypt(r.ciphertext, &plain);
        try testing.expectEqual(r.ciphertext.len, d.consumed);
        try got.appendSlice(testing.allocator, d.plaintext);
    }
    try testing.expectEqualSlices(u8, &msg, got.items);
}

test "buffers too small: an error, not a stall, and not fatal" {
    var p: Pair = .init(testCipher(.AES_128_GCM_SHA256, .tls_1_3), .tls_1_3);
    var tiny: [20]u8 = undefined;
    try testing.expectError(error.BufferTooSmall, p.client_enc.encrypt("hello", &tiny));
    try testing.expectError(error.BufferTooSmall, p.client_enc.close(&tiny));
    var wire: [max_record_len]u8 = undefined;
    const r = try p.client_enc.encrypt("hello", &wire);
    try testing.expectError(error.BufferTooSmall, p.server_dec.decrypt(r.ciphertext, &tiny));
    var plain: [min_plaintext_buffer_len]u8 = undefined;
    try testing.expectEqualSlices(u8, "hello", (try p.server_dec.decrypt(r.ciphertext, &plain)).plaintext);
}

test "decrypt never consumes a record it cannot output, never writes the input" {
    var p: Pair = .init(testCipher(.AES_128_GCM_SHA256, .tls_1_3), .tls_1_3);
    var msg: [16384 + 10000]u8 = undefined;
    @memset(msg[0..16384], 'A');
    @memset(msg[16384..], 'B');
    var wire: [2 * max_record_len]u8 = undefined;
    const e = try p.server_enc.encrypt(&msg, &wire);
    var copy: [2 * max_record_len]u8 = undefined;
    @memcpy(copy[0..e.ciphertext.len], e.ciphertext);
    var out: [20000]u8 = undefined;
    var got: std.ArrayList(u8) = .empty;
    defer got.deinit(testing.allocator);
    var in: []u8 = wire[0..e.ciphertext.len];
    var first = true;
    while (in.len > 0) {
        const d = try p.client_dec.decrypt(in, &out);
        if (first) try testing.expectEqualSlices(u8, copy[0..in.len], in);
        first = false;
        try testing.expect(d.consumed > 0);
        try got.appendSlice(testing.allocator, d.plaintext);
        // the caller drops consumed bytes and reuses the space
        mem.copyForwards(u8, wire[0 .. in.len - d.consumed], in[d.consumed..]);
        @memset(wire[in.len - d.consumed .. in.len], 0xEE);
        in = wire[0 .. in.len - d.consumed];
    }
    try testing.expectEqualSlices(u8, &msg, got.items);
}

test "record overflow" {
    var p: Pair = .init(testCipher(.AES_128_GCM_SHA256, .tls_1_3), .tls_1_3);
    var plain: [min_plaintext_buffer_len]u8 = undefined;
    var rec: [tls.record_header_len]u8 = .{ 23, 3, 3, 0, 0 };
    mem.writeInt(u16, rec[3..5], tls.max_ciphertext_len + 1, .big);
    try testing.expectError(error.TlsRecordOverflow, p.client_dec.decrypt(&rec, &plain));
}

test "NewSessionTicket skipped, also across records; interleaving refused" {
    var p: Pair = .init(testCipher(.AES_128_GCM_SHA256, .tls_1_3), .tls_1_3);
    var wire: [4 * max_record_len]u8 = undefined;
    var plain: [4 * max_record_len]u8 = undefined;
    // two tickets in one record, then one ticket split over two records (header split too)
    var ticket: [300]u8 = undefined;
    @memset(&ticket, 0x5A);
    var hs: [3 * (4 + 300)]u8 = undefined;
    for (0..3) |i| {
        hs[i * 304 ..][0..4].* = .{ 4, 0, 1, 44 }; // new_session_ticket, 300 bytes
        hs[i * 304 + 4 ..][0..300].* = ticket;
    }
    var o = try p.server_enc.seal(.handshake, hs[0 .. 2 * 304], &wire);
    o += try p.server_enc.seal(.handshake, hs[2 * 304 ..][0..2], wire[o..]);
    o += try p.server_enc.seal(.handshake, hs[2 * 304 + 2 ..], wire[o..]);
    o += (try p.server_enc.encrypt("data", wire[o..])).ciphertext.len;
    const d = try p.client_dec.decrypt(wire[0..o], &plain);
    try testing.expectEqual(o, d.consumed);
    try testing.expectEqualSlices(u8, "data", d.plaintext);

    // application data in the middle of a handshake message
    o = try p.server_enc.seal(.handshake, hs[0..100], &wire);
    o += (try p.server_enc.encrypt("data", wire[o..])).ciphertext.len;
    try testing.expectError(error.TlsUnexpectedMessage, p.client_dec.decrypt(wire[0..o], &plain));
}

test "KeyUpdate that does not end its record, or with a bad value" {
    var wire: [max_record_len]u8 = undefined;
    var plain: [min_plaintext_buffer_len]u8 = undefined;
    {
        var p: Pair = .init(testCipher(.AES_128_GCM_SHA256, .tls_1_3), .tls_1_3);
        const o = try p.server_enc.seal(.handshake, &.{ 24, 0, 0, 1, 0, 4, 0, 0, 0 }, &wire);
        try testing.expectError(error.TlsDecodeError, p.client_dec.decrypt(wire[0..o], &plain));
    }
    {
        var p: Pair = .init(testCipher(.AES_128_GCM_SHA256, .tls_1_3), .tls_1_3);
        const o = try p.server_enc.seal(.handshake, &.{ 24, 0, 0, 1, 2 }, &wire);
        try testing.expectError(error.TlsIllegalParameter, p.client_dec.decrypt(wire[0..o], &plain));
    }
}

test "TLS 1.2: HelloRequest ignored, other handshake refused, KeyUpdate is a no-op" {
    var wire: [max_record_len]u8 = undefined;
    var plain: [min_plaintext_buffer_len]u8 = undefined;
    {
        var p: Pair = .init(testCipher(.AES_128_GCM_SHA256, .tls_1_2), .tls_1_2);
        var o = try p.server_enc.seal(.handshake, &.{ 0, 0, 0, 0 }, &wire);
        o += (try p.server_enc.encrypt("after", wire[o..])).ciphertext.len;
        const d = try p.client_dec.decrypt(wire[0..o], &plain);
        try testing.expectEqualSlices(u8, "after", d.plaintext);
        p.client_enc.queueKeyUpdate();
        try testing.expect(!p.client_enc.key_update_pending);
    }
    {
        var p: Pair = .init(testCipher(.CHACHA20_POLY1305_SHA256, .tls_1_2), .tls_1_2);
        const o = try p.server_enc.seal(.handshake, &.{ 1, 0, 0, 0 }, &wire);
        try testing.expectError(error.TlsUnexpectedMessage, p.client_dec.decrypt(wire[0..o], &plain));
    }
}

test "alerts: warning ignored (1.2), user_canceled ignored, fatal reported" {
    var wire: [2 * max_record_len]u8 = undefined;
    var plain: [min_plaintext_buffer_len]u8 = undefined;
    {
        var p: Pair = .init(testCipher(.AES_256_GCM_SHA384, .tls_1_2), .tls_1_2);
        var o = try p.server_enc.seal(.alert, &.{ 1, 100 }, &wire); // warning no_renegotiation
        o += (try p.server_enc.encrypt("x", wire[o..])).ciphertext.len;
        try testing.expectEqualSlices(u8, "x", (try p.client_dec.decrypt(wire[0..o], &plain)).plaintext);
    }
    {
        var p: Pair = .init(testCipher(.AES_256_GCM_SHA384, .tls_1_3), .tls_1_3);
        var o = try p.server_enc.seal(.alert, &.{ 1, 90 }, &wire); // user_canceled
        o += try p.server_enc.seal(.alert, &.{ 1, 100 }, wire[o..]); // warning level, but TLS 1.3: fatal
        try testing.expectError(error.TlsAlert, p.client_dec.decrypt(wire[0..o], &plain));
        try testing.expectEqual(@as(u8, 100), @backingInt(p.client_dec.alert.?.description));
    }
    {
        var p: Pair = .init(testCipher(.AES_256_GCM_SHA384, .tls_1_3), .tls_1_3);
        const a = try p.server_enc.fatalAlert(.handshake_failure, &wire);
        try testing.expectError(error.TlsClosed, p.server_enc.encrypt("x", &wire));
        try testing.expectError(error.TlsAlert, p.client_dec.decrypt(a, &plain));
        try testing.expectEqual(tls.Alert.Description.handshake_failure, p.client_dec.alert.?.description);
        try testing.expectEqual(tls.Alert.Level.fatal, p.client_dec.alert.?.level);
    }
}

test "records after close_notify are not consumed" {
    var p: Pair = .init(testCipher(.AES_128_GCM_SHA256, .tls_1_3), .tls_1_3);
    var wire: [2 * max_record_len]u8 = undefined;
    var plain: [min_plaintext_buffer_len]u8 = undefined;
    var o = (try p.server_enc.encrypt("last", &wire)).ciphertext.len;
    var extra = p.server_enc;
    const cl = (try p.server_enc.close(wire[o..])).len;
    o += cl;
    const tail = (try extra.encrypt("ignored", wire[o..])).ciphertext.len;
    const d = try p.client_dec.decrypt(wire[0 .. o + tail], &plain);
    try testing.expect(d.close_notify);
    try testing.expectEqual(o, d.consumed);
    try testing.expectEqualSlices(u8, "last", d.plaintext);
}

test "sequence overflow" {
    var p: Pair = .init(testCipher(.AES_128_GCM_SHA256, .tls_1_2), .tls_1_2);
    var wire: [max_record_len]u8 = undefined;
    p.client_enc.seq = std.math.maxInt(u64);
    try testing.expectError(error.TlsSequenceOverflow, p.client_enc.encrypt("x", &wire));
    try testing.expectError(error.TlsClosed, p.client_enc.encrypt("x", &wire));
}
