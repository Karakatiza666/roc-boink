//! audio.decode.wasm, the decoders of hostlib/media, and audio.opus.wasm, the one of hostlib/opus, for the worker
//! platforms/web/www/audio.decode.js. No
//! export may have the name of a libc function, such as `read` or `close`.

const std = @import("std");
const media = @import("decode");
const Decoder = media.Decoder;

const gpa = std.heap.c_allocator;
/// The samples of one `decode_next`.
var out: [2 * 4096]i16 = undefined;
var failure: media.Error = error.Damaged;

/// Memory for the bytes of a file, null when there is none.
export fn bytes_new(len: usize) ?[*]u8 {
    return (gpa.alloc(u8, len) catch return null).ptr;
}

export fn bytes_free(bytes: [*]u8, len: usize) void {
    gpa.free(bytes[0..len]);
}

/// A decoder of the file at `bytes`, which must stay while the decoder lives. Null: see `error_status`.
export fn start(bytes: [*]const u8, len: usize) ?*Decoder {
    return keep(Decoder.open(bytes[0..len]));
}

/// A second decoder of the file of `d`.
export fn start_again(d: *const Decoder, bytes: [*]const u8, len: usize) ?*Decoder {
    return keep(d.again(bytes[0..len]));
}

fn keep(made: media.Error!Decoder) ?*Decoder {
    const d = made catch |e| {
        failure = e;
        return null;
    };
    const place = gpa.create(Decoder) catch {
        d.close();
        failure = error.OutOfMemory;
        return null;
    };
    place.* = d;
    return place;
}

export fn finish(d: *Decoder) void {
    d.close();
    gpa.destroy(d);
}

export fn channels(d: *const Decoder) u32 {
    return d.channels;
}

export fn rate(d: *const Decoder) u32 {
    return d.rate;
}

export fn frames(d: *const Decoder) u32 {
    return @intCast(d.frames);
}

export fn samples() [*]const i16 {
    return &out;
}

/// The next frames, at most 4096, into `samples`. Their number, or -1 for an error.
export fn decode_next(d: *const Decoder, most: u32) i32 {
    return @intCast(d.read(out[0 .. @min(most, 4096) * d.channels]) catch |e| {
        failure = e;
        return -1;
    });
}

export fn seek_to(d: *const Decoder, frame: u32) bool {
    d.seek(frame) catch |e| {
        failure = e;
        return false;
    };
    return true;
}

/// The status of the last error, as `Asset` has it: 8 for no memory, else 9.
export fn error_status() u32 {
    return if (failure == error.OutOfMemory) 8 else 9;
}

/// The text of the last error, up to a zero byte.
export fn error_text() [*]const u8 {
    text[media.message(failure).len] = 0;
    @memcpy(text[0..media.message(failure).len], media.message(failure));
    return &text;
}
var text: [128]u8 = undefined;
