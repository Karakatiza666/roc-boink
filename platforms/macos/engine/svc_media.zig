//! Media: `Io` kinds 160 to 179 of core `Media` (design 0010 web-apis 3.3, mac-services 3.13;
//! docs/gpu/DESIGN.md 5.3) on macOS and the Linux test host. AVFoundation does the work
//! (`host/Media.swift`, through `boink_host_media`); the engine keeps the captures and the
//! recordings, picks the file of each recording and photo, and makes the handle of the clip.
//!
//! A capture belongs to the innermost scope of the task that opened it, and so does a recording
//! that is not finished: the scheduler holds each id as a connection (`conn_ids.zig`), and the end
//! of the scope closes the capture or drops the recording (`release`). A call that waits (an
//! open, a level, a finish, a photo, a waveform, a sound) waits on the task's fiber for the
//! host's later answer (`boink_engine_media_done`); a cancel tells the host to stop (a sound
//! stops, an open that is still asking closes its capture).
//!
//! A test run (both spec runners) captures nothing: the engine records each request for
//! `expect-host` (`media open audio`, `media record 1 audio/mp4`, `media finish 1`, `media close
//! 1`, ...) and answers from a stub. A level comes 50 ms later on the fake clock, from the cycle
//! 0.2, 0.4, 0.6, 0.8. A recording and a photo are files in memory (`recording.m4a`,
//! `photo.jpg`). `host-answer "media-permission" "denied|granted"` answers the next open (the
//! permission stays, as macOS keeps it), and `host-answer "media-play"` the next sound (`:hold`
//! plays until a cancel, recorded as `media stop URL`).
//!
//! iOS and Android answer status 3 (`tasks.zig`), and so does the Android recording sink, whose
//! root declares `boink_no_media`.
const std = @import("std");
const hostio = @import("hostio");
const tasks = @import("tasks.zig");
const engine = @import("root.zig");
const spec_host = @import("spec_host.zig");
const svc_io = @import("svc_io.zig");
const svc_folders = @import("svc_folders.zig");
const conn_ids = @import("conn_ids.zig");
const sched_mod = @import("sched");

pub const on = svc_io.on and !@hasDecl(@import("root"), "boink_no_media");
const TRACE = @hasDecl(@import("root"), "boink_test_entries");
const Answer = tasks.Answer;
const answer = tasks.answer;
const answerBytes = tasks.answerBytes;
const gpa = engine.heap;
const store = &engine.store;

/// Swift (`Media.swift`): perform `kind` (160 to 169, or `CANCEL` or `DROP`) for call `id` with
/// `num` and `text` (borrowed for the call). The status of an answer now, with `out` valid until
/// the next call; or 0, and the answer comes later through `boink_engine_media_done`.
extern fn boink_host_media(id: u32, kind: u32, num: u64, text: [*]const u8, len: usize, out: *?[*]const u8, out_len: *usize) u32;
extern fn boink_host_now() i64;

/// The host's requests that are no kind of core `Media`. `CANCEL`: the engine waits no more for
/// call `num` (a sound stops; an open closes its capture). `DROP`: recording `num` ends with its
/// scope, and its file goes. Neither has an answer.
const CANCEL: u32 = 1;
const DROP: u32 = 2;

/// The bit of a recording's id in the scheduler's connection: a capture's id has none.
const RECORDING_BIT: u64 = 1 << 61;

/// The largest waveform (as on the web).
const MAX_BUCKETS = 65536;

fn oom() noreturn {
    tasks.guard.fatal("media: out of memory");
}

// ---------------------------------------------------------------- formats

/// A file type of a recording: the MIME hints of `record!` that choose it.
const Format = struct { hints: []const []const u8, ext: []const u8, mime: []const u8, camera: bool };

/// AVCaptureAudioFileOutput writes audio only, AVCaptureMovieFileOutput a camera with its sound
/// (a QuickTime movie only).
/// The first format of each kind is the default (the hint "").
const formats = [_]Format{
    .{ .hints = &.{ "", "audio/mp4", "audio/m4a", "audio/x-m4a", "audio/aac" }, .ext = "m4a", .mime = "audio/mp4", .camera = false },
    .{ .hints = &.{ "audio/wav", "audio/wave", "audio/x-wav" }, .ext = "wav", .mime = "audio/wav", .camera = false },
    .{ .hints = &.{ "audio/aiff", "audio/x-aiff" }, .ext = "aiff", .mime = "audio/aiff", .camera = false },
    .{ .hints = &.{ "", "video/quicktime" }, .ext = "mov", .mime = "video/quicktime", .camera = true },
};

fn formatOf(hint: []const u8, camera: bool) ?*const Format {
    for (&formats) |*f| {
        if (f.camera != camera) continue;
        for (f.hints) |h| if (std.mem.eql(u8, h, hint)) return f;
    }
    return null;
}

// ---------------------------------------------------------------- captures and recordings

const Capture = struct { id: u64, audio: bool, camera: bool, levels: u32 = 0 };
const Recording = struct { id: u64, format: *const Format, start_ms: i64 };

var captures: std.ArrayList(Capture) = .empty;
var recordings: std.ArrayList(Recording) = .empty;

fn findCapture(id: u64) ?*Capture {
    for (captures.items) |*c| if (c.id == id) return c;
    return null;
}

fn recordingIndex(id: u64) ?usize {
    for (recordings.items, 0..) |r, n| if (r.id == id) return n;
    return null;
}

/// The level that `audio.level` draws in a test run, which captures nothing: fixed while an
/// audio capture is open, 0 without one.
pub fn testLevel() f32 {
    for (captures.items) |c| if (c.audio) return 0.5;
    return 0;
}

fn gone(what: []const u8, id: u64) Answer {
    var buf: [48]u8 = undefined;
    return answer(4, 0, std.fmt.bufPrint(&buf, "{s} {d}", .{ what, id }) catch what);
}

/// A scope ended (`tasks.releaseConn`): its capture closes, or its recording that no `finish!`
/// took is dropped.
pub fn release(conn: u64) void {
    if (conn & RECORDING_BIT != 0) {
        const id = conn & ~RECORDING_BIT;
        const n = recordingIndex(id) orelse return;
        _ = recordings.swapRemove(n);
        record("media drop {d}", .{id});
        if (!TRACE) tellHost(DROP, id);
        return;
    }
    _ = closeCapture(conn);
}

/// Close capture `id`: false when it was closed before.
fn closeCapture(id: u64) bool {
    const n = for (captures.items, 0..) |c, k| {
        if (c.id == id) break k;
    } else return false;
    _ = captures.swapRemove(n);
    record("media close {d}", .{id});
    if (!TRACE) tellHost(164, id);
    return true;
}

// ---------------------------------------------------------------- the kinds

/// `Host.call!` of kinds 160 to 179, in a task.
pub fn call(i: *tasks.Info, kind: u32, num: u64, text: []const u8, _: []const u8) Answer {
    if (i.canceled) return answer(2, 0, "");
    return switch (kind) {
        160 => open(i, text),
        161 => level(i, num),
        162 => startRecording(i, num, text),
        163 => finish(i, num),
        164 => if (closeCapture(num)) answer(200, 0, "") else gone("capture", num),
        165 => photo(i, num),
        166 => waveform(i, num, text),
        167 => play(i, text),
        168 => permission(i, text),
        169 => devices(i),
        else => answer(3, 0, "media: kind kept for later, " ++ tasks.not_here),
    };
}

/// Kind 160: `text` is `AUDIO\tCAMERA\tDEVICE`. 200: `num` the capture, `text` `WIDTH\tHEIGHT`.
fn open(i: *tasks.Info, text: []const u8) Answer {
    var fields = std.mem.splitScalar(u8, text, '\t');
    const audio = std.mem.eql(u8, fields.first(), "1");
    const camera_word = fields.next() orelse "none";
    const device = fields.next() orelse "";
    const camera = !std.mem.eql(u8, camera_word, "none");
    if (!audio and !camera) return answer(6, 0, "the request asks for no audio and no camera");

    var line: std.ArrayList(u8) = .empty;
    defer line.deinit(gpa);
    print(&line, "media open", .{});
    if (audio) print(&line, " audio", .{});
    if (camera) print(&line, " camera {s}", .{camera_word});
    if (device.len > 0) print(&line, " device {s}", .{device});
    if (TRACE) spec_host.record(line.items);

    var got = if (TRACE) stub.open(camera) else ask(i, 160, 0, text);
    defer got.deinit();
    if (got.status != 200) return answer(got.status, 0, got.bytes);
    if (got.num == 0 or got.num & RECORDING_BIT != 0) return answer(6, 0, "the host gave a bad capture id");
    captures.append(gpa, .{ .id = got.num, .audio = audio, .camera = camera }) catch oom();
    tasks.sched.addConn(conn_ids.join(.media, got.num));
    return answer(200, got.num, got.bytes);
}

/// Kind 161: the RMS of the audio of capture `num`, about 50 ms later.
fn level(i: *tasks.Info, num: u64) Answer {
    const c = findCapture(num) orelse return gone("capture", num);
    if (!c.audio) return answer(3, 0, "the capture has no audio");
    if (TRACE) {
        const cycle = [_][]const u8{ "0.2", "0.4", "0.6", "0.8" };
        const text = cycle[c.levels % cycle.len];
        c.levels += 1;
        if (!tasks.sched.sleepFor(50 * std.time.ns_per_ms)) return answer(2, 0, "");
        // The capture may have closed while the task slept.
        if (findCapture(num) == null) return gone("capture", num);
        return answer(200, 0, text);
    }
    var got = ask(i, 161, num, "");
    defer got.deinit();
    return answer(got.status, 0, got.bytes);
}

/// Kind 162: record capture `num` into a new app file of the format that the hint `mime` names.
fn startRecording(i: *tasks.Info, num: u64, mime: []const u8) Answer {
    const c = findCapture(num) orelse return gone("capture", num);
    const format = formatOf(mime, c.camera) orelse {
        const why = std.fmt.allocPrint(gpa, "the format {s} is not here", .{mime}) catch oom();
        defer gpa.free(why);
        return answer(3, 0, why);
    };
    record("media record {d} {s}", .{ num, format.mime });
    var got = if (TRACE) stub.newId(&stub.last_recording) else blk: {
        var buf: [1024]u8 = undefined;
        const path = newFilePath(&buf, "recording", format.ext) orelse return answer(6, 0, "no place for the app's files");
        break :blk ask(i, 162, num, path);
    };
    defer got.deinit();
    if (got.status != 200) return answer(got.status, 0, got.bytes);
    if (got.num == 0 or got.num & RECORDING_BIT != 0) return answer(6, 0, "the host gave a bad recording id");
    recordings.append(gpa, .{ .id = got.num, .format = format, .start_ms = boink_host_now() }) catch oom();
    tasks.sched.addConn(conn_ids.join(.media, got.num | RECORDING_BIT));
    return answer(200, got.num, "");
}

/// Kind 163: stop recording `num`. 200: `num` the clip's handle, `text` `MIME\tMS\tSIZE`. The
/// recording ends here whatever the answer, so its scope has nothing left to drop.
fn finish(i: *tasks.Info, num: u64) Answer {
    const n = recordingIndex(num) orelse return gone("recording", num);
    const r = recordings.swapRemove(n);
    record("media finish {d}", .{num});
    if (TRACE) {
        const ms = boink_host_now() - r.start_ms;
        const bytes = std.fmt.allocPrint(gpa, "a test recording of {d} ms", .{ms}) catch oom();
        defer gpa.free(bytes);
        const name = std.fmt.allocPrint(gpa, "recording.{s}", .{r.format.ext}) catch oom();
        defer gpa.free(name);
        return memoryClip(name, r.format.mime, @intCast(@max(ms, 0)), bytes);
    }
    var got = ask(i, 163, num, "");
    defer got.deinit();
    return diskClip(got, r.format.mime);
}

/// Kind 165: a JPEG of the picture of capture `num`, as `finish` answers.
fn photo(i: *tasks.Info, num: u64) Answer {
    const c = findCapture(num) orelse return gone("capture", num);
    if (!c.camera) return answer(3, 0, "the capture has no camera");
    record("media photo {d}", .{num});
    if (TRACE) return memoryClip("photo.jpg", "image/jpeg", 0, "a test photo");
    var buf: [1024]u8 = undefined;
    const path = newFilePath(&buf, "photo", "jpg") orelse return answer(6, 0, "no place for the app's files");
    var got = ask(i, 165, num, path);
    defer got.deinit();
    return diskClip(got, "image/jpeg");
}

/// A clip of a test run: a picked file in memory.
fn memoryClip(name: []const u8, mime: []const u8, ms: u64, bytes: []const u8) Answer {
    const id = store.addBytes(name, mime, bytes);
    return clipAnswer(id, mime, ms, bytes.len);
}

/// The host's answer of 163 or 165, `MS\tSIZE\tPATH`, as a handle of the file at PATH.
fn diskClip(got: Got, mime: []const u8) Answer {
    if (got.status != 200) return answer(got.status, 0, got.bytes);
    var fields = std.mem.splitScalar(u8, got.bytes, '\t');
    const ms = std.fmt.parseInt(u64, fields.first(), 10) catch return answer(6, 0, "the host gave a bad clip");
    const size = std.fmt.parseInt(u64, fields.next() orelse "", 10) catch return answer(6, 0, "the host gave a bad clip");
    const path = fields.rest();
    if (path.len == 0) return answer(6, 0, "the host gave a bad clip");
    const id = store.addPath(path, std.fs.path.basename(path), mime, size);
    return clipAnswer(id, mime, ms, size);
}

fn clipAnswer(id: u32, mime: []const u8, ms: u64, size: u64) Answer {
    if (id == 0) return answer(6, 0, "too many files are open: release one");
    const text = std.fmt.allocPrint(gpa, "{s}\t{d}\t{d}", .{ mime, ms, size }) catch oom();
    defer gpa.free(text);
    return answer(200, id, text);
}

/// `<app files>/NAME-MS-N.EXT` in `buf`, with its folder made; null when there is no folder.
fn newFilePath(buf: []u8, name: []const u8, ext: []const u8) ?[]const u8 {
    const dir = svc_folders.appFilesDir() orelse return null;
    const dir_z = std.fmt.bufPrintSentinel(buf, "{s}", .{dir}, 0) catch return null;
    if (hostio.pool.mkdirAll(dir_z) != null) return null;
    file_serial += 1;
    return std.fmt.bufPrint(buf, "{s}/{s}-{d}-{d}.{s}", .{ dir, name, boink_host_now(), file_serial, ext }) catch null;
}
var file_serial: u32 = 0;

/// Kind 166: the peak of each of `text` buckets of the picked audio file `num`, a byte each.
fn waveform(i: *tasks.Info, num: u64, text: []const u8) Answer {
    const file = store.find(num) orelse return gone("file", num);
    const buckets = @min(std.fmt.parseInt(u64, text, 10) catch 0, MAX_BUCKETS);
    record("media waveform {s} {d}", .{ file.name, buckets });
    if (file.bytes) |bytes| return if (TRACE) stub.peaks(bytes, buckets) else answer(6, 0, "not audio: the file is not on this disk");
    if (TRACE) return answer(6, 0, "not audio: the test host reads no audio file");
    // Owned: the handle may go while the host reads.
    const path = gpa.dupe(u8, file.path) catch oom();
    defer gpa.free(path);
    var got = ask(i, 166, buckets, path);
    defer got.deinit();
    if (got.status != 200) return answer(got.status, 0, got.bytes);
    return answerBytes(200, 0, "", got.bytes);
}

/// Kind 167: play the sound at the URL `url` until its end. A cancel stops it.
fn play(i: *tasks.Info, url: []const u8) Answer {
    record("media play {s}", .{url});
    if (TRACE) {
        const staged = spec_host.take("media-play") orelse return answer(200, 0, "");
        if (!staged.hold) return answer(staged.status, 0, staged.text);
        while (tasks.sched.sleepFor(std.time.ns_per_hour)) {}
        record("media stop {s}", .{url});
        return answer(2, 0, "");
    }
    var got = ask(i, 167, 0, url);
    defer got.deinit();
    return answer(got.status, 0, got.bytes);
}

/// Kind 168: `granted`, `denied`, `prompt` or `unknown` for `microphone` or `camera`.
fn permission(i: *tasks.Info, name: []const u8) Answer {
    record("media permission {s}", .{name});
    if (TRACE) return answer(200, 0, stub.permissionWord(name));
    var got = ask(i, 168, 0, name);
    defer got.deinit();
    return answer(got.status, 0, got.bytes);
}

/// Kind 169: the lines `KIND\tID\tLABEL` of the microphones and cameras.
fn devices(i: *tasks.Info) Answer {
    record("media devices", .{});
    if (TRACE) return answerBytes(200, 0, "", "mic\ttest-mic\tTest microphone\ncamera\ttest-camera\tTest camera");
    var got = ask(i, 169, 0, "");
    defer got.deinit();
    if (got.status != 200) return answer(got.status, 0, got.bytes);
    return answerBytes(200, 0, "", got.bytes);
}

fn record(comptime f: []const u8, args: anytype) void {
    if (!TRACE) return;
    const line = std.fmt.allocPrint(gpa, f, args) catch oom();
    defer gpa.free(line);
    spec_host.record(line);
}

fn print(line: *std.ArrayList(u8), comptime format: []const u8, args: anytype) void {
    line.print(gpa, format, args) catch oom();
}

// ---------------------------------------------------------------- the host

/// An answer of the host; `bytes` (its text, or the body of 166 and 169) is owned.
const Got = struct {
    status: u16,
    num: u64 = 0,
    bytes: []u8 = &.{},

    fn deinit(g: *Got) void {
        gpa.free(g.bytes);
    }
};

const Ask = struct { id: u32, kind: u32, num: u64, text: []const u8, status: u32 = 0, out: ?[*]const u8 = null, out_len: usize = 0 };

fn askOnMain(ctx: *anyopaque) void {
    const a: *Ask = @ptrCast(@alignCast(ctx));
    a.status = boink_host_media(a.id, a.kind, a.num, a.text.ptr, a.text.len, &a.out, &a.out_len);
}

/// A request with no answer (`CANCEL`, `DROP`, the close of a capture), on the main stack.
fn tellHost(kind: u32, num: u64) void {
    serial += 1;
    var a: Ask = .{ .id = serial, .kind = kind, .num = num, .text = "" };
    tasks.sched.callOnMain(&askOnMain, &a);
}

const Wait = struct { id: u32, task: sched_mod.TaskId, seq: u32, done: bool = false, got: Got = .{ .status = 0 } };
var waits: std.ArrayList(Wait) = .empty;
var serial: u32 = 0;

/// Ask the host for `kind`, and wait when it answers later. A canceled task stops waiting
/// (status 2) and tells the host; a capture or a recording that the host made for it then goes.
fn ask(i: *tasks.Info, kind: u32, num: u64, text: []const u8) Got {
    serial += 1;
    var a: Ask = .{ .id = serial, .kind = kind, .num = num, .text = text };
    // AVFoundation runs on the main stack, not the task's fiber.
    tasks.sched.callOnMain(&askOnMain, &a);
    if (a.status != 0) {
        const out: []const u8 = if (a.out) |p| p[0..a.out_len] else "";
        return .{ .status = @intCast(@min(a.status, std.math.maxInt(u16))), .bytes = gpa.dupe(u8, out) catch oom() };
    }
    // The host answers in a later turn, so the wait is in place before its answer.
    const seq = tasks.sched.beginWait() orelse {
        tellHost(CANCEL, a.id);
        return .{ .status = 2 };
    };
    const id = a.id;
    waits.append(gpa, .{ .id = id, .task = i.id, .seq = seq }) catch oom();
    const ok = tasks.sched.endWait();
    const n = for (waits.items, 0..) |w, k| {
        if (w.id == id) break k;
    } else tasks.guard.fatal("media: a wait without its entry");
    var w = waits.swapRemove(n);
    if (ok and w.done) return w.got;
    if (!w.done) {
        tellHost(CANCEL, id);
    } else if (w.got.status == 200) {
        // The answer came, but the task was canceled before it read it.
        if (kind == 160) tellHost(164, w.got.num);
        if (kind == 162) tellHost(DROP, w.got.num);
    }
    w.got.deinit();
    return .{ .status = 2 };
}

const Done = struct { id: u32, status: u16, num: u64, bytes: []const u8 };

fn doDone(ctx: *anyopaque) void {
    const d: *Done = @ptrCast(@alignCast(ctx));
    for (waits.items) |*w| if (w.id == d.id and !w.done) {
        w.done = true;
        w.got = .{ .status = d.status, .num = d.num, .bytes = gpa.dupe(u8, d.bytes) catch oom() };
        tasks.sched.wakeIf(w.task, w.seq);
        return;
    };
}

/// `boink_engine_media_done`: an entry of the main thread, then the tasks run. An answer for
/// a call that nobody waits for, or a second answer, is dropped.
pub fn hostDone(id: u32, status: u16, num: u64, bytes: []const u8) void {
    var d: Done = .{ .id = id, .status = status, .num = num, .bytes = bytes };
    engine.A.external("boink_engine_media_done", &doDone, &d);
}

// ---------------------------------------------------------------- the stub of test runs

const stub = struct {
    /// The ids of the last capture and recording: each counts from 1.
    var last_capture: u64 = 0;
    var last_recording: u64 = 0;

    const State = enum { prompt, granted, denied };
    var microphone: State = .prompt;
    var camera: State = .prompt;

    fn newId(last: *u64) Got {
        last.* += 1;
        return .{ .status = 200, .num = last.* };
    }

    /// The user answers the system's question: `host-answer "media-permission"`, else yes. A
    /// denied permission stays denied.
    fn open(with_camera: bool) Got {
        const state: *State = if (with_camera) &camera else &microphone;
        if (spec_host.take("media-permission")) |staged| {
            state.* = if (std.mem.eql(u8, staged.text, "denied")) .denied else .granted;
        } else if (state.* == .prompt) state.* = .granted;
        if (state.* == .denied) return .{ .status = 5 };
        var got = newId(&last_capture);
        got.bytes = gpa.dupe(u8, if (with_camera) "640\t480" else "0\t0") catch oom();
        return got;
    }

    fn permissionWord(name: []const u8) []const u8 {
        const state = if (std.mem.eql(u8, name, "microphone")) microphone else if (std.mem.eql(u8, name, "camera")) camera else return "unknown";
        return @tagName(state);
    }

    /// The peaks of a setup file: the largest byte of each bucket.
    fn peaks(bytes: []const u8, buckets: u64) Answer {
        const out = gpa.alloc(u8, buckets) catch oom();
        defer gpa.free(out);
        for (out, 0..) |*peak, b| {
            const first = b * bytes.len / buckets;
            const end = (b + 1) * bytes.len / buckets;
            peak.* = if (first < end) std.mem.max(u8, bytes[first..end]) else 0;
        }
        return answerBytes(200, 0, "", out);
    }
};
