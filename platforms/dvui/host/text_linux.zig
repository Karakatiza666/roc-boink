//! The text engine of Linux for text.zig: fontconfig, FreeType, HarfBuzz and cairo through their
//! function APIs, loaded with `dlopen`, so this file needs no header of theirs. All calls of `run`
//! come one at a time (text.zig `draw_lock`).

const std = @import("std");
const dl = @import("dl.zig");
const text = @import("text.zig");
const sheet_mod = @import("text_sheet.zig");

const gpa = std.heap.c_allocator;
const Done = text.Done;
const Glyph = sheet_mod.Glyph;

// ---------------------------------------------------------------- the libraries

const Ptr = *anyopaque;
const CairoGlyph = extern struct { index: c_ulong, x: f64, y: f64 };
const TextExtents = extern struct { x_bearing: f64 = 0, y_bearing: f64 = 0, width: f64 = 0, height: f64 = 0, x_advance: f64 = 0, y_advance: f64 = 0 };
const FontExtents = extern struct { ascent: f64 = 0, descent: f64 = 0, height: f64 = 0, max_x_advance: f64 = 0, max_y_advance: f64 = 0 };
const FontSet = extern struct { nfont: c_int, sfont: c_int, fonts: [*]Ptr };
const HbInfo = extern struct { codepoint: u32, mask: u32, cluster: u32, var1: u32, var2: u32 };
const HbPos = extern struct { x_advance: i32, y_advance: i32, x_offset: i32, y_offset: i32, spare: u32 };
const HbFeature = extern struct { tag: u32, value: u32, start: c_uint, end: c_uint };

const Lib = struct {
    FcInitLoadConfigAndFonts: *const fn () callconv(.c) ?Ptr,
    FcPatternCreate: *const fn () callconv(.c) ?Ptr,
    FcPatternDestroy: *const fn (Ptr) callconv(.c) void,
    FcPatternAddString: *const fn (Ptr, [*:0]const u8, [*:0]const u8) callconv(.c) c_int,
    FcPatternAddInteger: *const fn (Ptr, [*:0]const u8, c_int) callconv(.c) c_int,
    FcConfigSubstitute: *const fn (Ptr, Ptr, c_int) callconv(.c) c_int,
    FcDefaultSubstitute: *const fn (Ptr) callconv(.c) void,
    FcFontSort: *const fn (Ptr, Ptr, c_int, ?*?Ptr, *c_int) callconv(.c) ?*FontSet,
    FcPatternGetString: *const fn (Ptr, [*:0]const u8, c_int, *[*:0]const u8) callconv(.c) c_int,
    FcPatternGetInteger: *const fn (Ptr, [*:0]const u8, c_int, *c_int) callconv(.c) c_int,
    FcPatternGetCharSet: *const fn (Ptr, [*:0]const u8, c_int, *Ptr) callconv(.c) c_int,
    FcCharSetHasChar: *const fn (Ptr, u32) callconv(.c) c_int,
    FcWeightFromOpenType: *const fn (c_int) callconv(.c) c_int,

    FT_Init_FreeType: *const fn (*?Ptr) callconv(.c) c_int,
    FT_New_Face: *const fn (Ptr, [*:0]const u8, c_long, *?Ptr) callconv(.c) c_int,
    FT_New_Memory_Face: *const fn (Ptr, [*]const u8, c_long, c_long, *?Ptr) callconv(.c) c_int,

    hb_blob_create_from_file: *const fn ([*:0]const u8) callconv(.c) Ptr,
    hb_blob_create: *const fn ([*]const u8, c_uint, c_int, ?Ptr, ?Ptr) callconv(.c) Ptr,
    hb_face_create: *const fn (Ptr, c_uint) callconv(.c) Ptr,
    hb_font_create: *const fn (Ptr) callconv(.c) Ptr,
    hb_font_set_scale: *const fn (Ptr, c_int, c_int) callconv(.c) void,
    hb_buffer_create: *const fn () callconv(.c) Ptr,
    hb_buffer_destroy: *const fn (Ptr) callconv(.c) void,
    hb_buffer_add_utf8: *const fn (Ptr, [*]const u8, c_int, c_uint, c_int) callconv(.c) void,
    hb_buffer_set_direction: *const fn (Ptr, c_int) callconv(.c) void,
    hb_buffer_guess_segment_properties: *const fn (Ptr) callconv(.c) void,
    hb_shape: *const fn (Ptr, Ptr, [*]const HbFeature, c_uint) callconv(.c) void,
    hb_buffer_get_glyph_infos: *const fn (Ptr, *c_uint) callconv(.c) [*]const HbInfo,
    hb_buffer_get_glyph_positions: *const fn (Ptr, *c_uint) callconv(.c) [*]const HbPos,

    cairo_ft_font_face_create_for_ft_face: *const fn (Ptr, c_int) callconv(.c) Ptr,
    cairo_image_surface_create: *const fn (c_int, c_int, c_int) callconv(.c) Ptr,
    cairo_image_surface_get_data: *const fn (Ptr) callconv(.c) ?[*]u8,
    cairo_image_surface_get_stride: *const fn (Ptr) callconv(.c) c_int,
    cairo_surface_status: *const fn (Ptr) callconv(.c) c_int,
    cairo_surface_flush: *const fn (Ptr) callconv(.c) void,
    cairo_surface_destroy: *const fn (Ptr) callconv(.c) void,
    cairo_create: *const fn (Ptr) callconv(.c) Ptr,
    cairo_destroy: *const fn (Ptr) callconv(.c) void,
    cairo_set_font_face: *const fn (Ptr, Ptr) callconv(.c) void,
    cairo_set_font_size: *const fn (Ptr, f64) callconv(.c) void,
    cairo_set_font_options: *const fn (Ptr, Ptr) callconv(.c) void,
    cairo_font_options_create: *const fn () callconv(.c) Ptr,
    cairo_font_options_set_antialias: *const fn (Ptr, c_int) callconv(.c) void,
    cairo_font_options_set_hint_style: *const fn (Ptr, c_int) callconv(.c) void,
    cairo_font_options_set_hint_metrics: *const fn (Ptr, c_int) callconv(.c) void,
    cairo_set_source_rgba: *const fn (Ptr, f64, f64, f64, f64) callconv(.c) void,
    cairo_glyph_extents: *const fn (Ptr, [*]const CairoGlyph, c_int, *TextExtents) callconv(.c) void,
    cairo_show_glyphs: *const fn (Ptr, [*]const CairoGlyph, c_int) callconv(.c) void,
    cairo_font_extents: *const fn (Ptr, *FontExtents) callconv(.c) void,
};

const State = struct {
    lib: Lib,
    config: Ptr,
    ft: Ptr,
    options: Ptr,
};

var state: ?State = null;
var missing = false;

fn load() ?State {
    var handles: [4]*anyopaque = undefined;
    const names = [4][*:0]const u8{ "libfontconfig.so.1", "libfreetype.so.6", "libharfbuzz.so.0", "libcairo.so.2" };
    for (names, &handles) |name, *h| h.* = dl.open(name) orelse return null;
    var lib: Lib = undefined;
    inline for (@typeInfo(Lib).@"struct".field_names) |name| {
        const prefix: usize = if (std.mem.startsWith(u8, name, "Fc")) 0 else if (std.mem.startsWith(u8, name, "FT_")) 1 else if (std.mem.startsWith(u8, name, "hb_")) 2 else 3;
        const symbol = dl.sym(handles[prefix], name ++ "") orelse return null;
        @field(lib, name) = @ptrCast(@alignCast(symbol));
    }
    var ft: ?Ptr = null;
    if (lib.FT_Init_FreeType(&ft) != 0) return null;
    const options = lib.cairo_font_options_create();
    lib.cairo_font_options_set_antialias(options, 2); // gray
    lib.cairo_font_options_set_hint_style(options, 1); // none
    lib.cairo_font_options_set_hint_metrics(options, 1); // off
    return .{ .lib = lib, .config = lib.FcInitLoadConfigAndFonts() orelse return null, .ft = ft.?, .options = options };
}

fn get() ?*State {
    if (state == null and !missing) {
        state = load();
        missing = state == null;
    }
    return if (state) |*s| s else null;
}

pub fn available() bool {
    const names = [4][*:0]const u8{ "libfontconfig.so.1", "libfreetype.so.6", "libharfbuzz.so.0", "libcairo.so.2" };
    for (names) |name| if (dl.open(name) == null) return false;
    return true;
}

// ---------------------------------------------------------------- faces

/// One face of a font, shaped by HarfBuzz and drawn by cairo. It lives for the life of the process.
const Face = struct {
    cairo: Ptr,
    hb: Ptr,
    /// Its characters; null for a face of `font!`, which is asked through HarfBuzz.
    chars: ?Ptr,
};

/// The faces of fontconfig by "PATH\x00INDEX".
var faces: std.StringHashMapUnmanaged(*Face) = .empty;
/// The faces of `font!` by their family.
var given: std.StringHashMapUnmanaged(*Face) = .empty;
/// The candidates of a family list and weight, best first.
var lists: std.StringHashMapUnmanaged(List) = .empty;

const List = struct { set: *FontSet };

/// FT_LOAD_NO_HINTING and FT_LOAD_COLOR.
const load_flags = 2 | 1 << 20;

fn newFace(s: *State, ft_face: Ptr, blob: Ptr, index: c_uint, chars: ?Ptr) ?*Face {
    const f = gpa.create(Face) catch return null;
    f.* = .{ .cairo = s.lib.cairo_ft_font_face_create_for_ft_face(ft_face, load_flags), .hb = s.lib.hb_font_create(s.lib.hb_face_create(blob, index)), .chars = chars };
    return f;
}

fn faceOf(s: *State, pattern: Ptr) ?*Face {
    var path: [*:0]const u8 = undefined;
    var index: c_int = 0;
    if (s.lib.FcPatternGetString(pattern, "file", 0, &path) != 0) return null;
    _ = s.lib.FcPatternGetInteger(pattern, "index", 0, &index);
    const key = std.fmt.allocPrint(gpa, "{s}\x00{d}", .{ path, index }) catch return null;
    if (faces.get(key)) |f| {
        gpa.free(key);
        return f;
    }
    var ft_face: ?Ptr = null;
    if (s.lib.FT_New_Face(s.ft, path, index, &ft_face) != 0) return null;
    var chars: Ptr = undefined;
    const has_chars = s.lib.FcPatternGetCharSet(pattern, "charset", 0, &chars) == 0;
    const f = newFace(s, ft_face.?, s.lib.hb_blob_create_from_file(path), @intCast(index & 0xFFFF), if (has_chars) chars else null) orelse return null;
    faces.put(gpa, key, f) catch {};
    return f;
}

/// The fonts for `family` (a CSS list) at `weight`, sorted by how well they match.
fn listOf(s: *State, family: []const u8, weight: u32) ?List {
    const key = std.fmt.allocPrint(gpa, "{s}\x00{d}", .{ family, weight }) catch return null;
    if (lists.get(key)) |l| {
        gpa.free(key);
        return l;
    }
    const pattern = s.lib.FcPatternCreate() orelse return null;
    var names = std.mem.splitScalar(u8, family, ',');
    while (names.next()) |raw| {
        const name = gpa.dupeSentinel(u8, std.mem.trim(u8, raw, " \t\"'"), 0) catch return null;
        defer gpa.free(name);
        _ = s.lib.FcPatternAddString(pattern, "family", name);
    }
    _ = s.lib.FcPatternAddInteger(pattern, "weight", s.lib.FcWeightFromOpenType(@intCast(weight)));
    _ = s.lib.FcConfigSubstitute(s.config, pattern, 0);
    s.lib.FcDefaultSubstitute(pattern);
    var result: c_int = 0;
    const set = s.lib.FcFontSort(s.config, pattern, 0, null, &result) orelse return null;
    s.lib.FcPatternDestroy(pattern);
    lists.put(gpa, key, .{ .set = set }) catch {};
    return .{ .set = set };
}

fn covers(s: *State, face: *Face, chars: []const u21) bool {
    for (chars) |c| {
        if (isIgnorable(c)) continue;
        const chars_of = face.chars orelse continue;
        if (s.lib.FcCharSetHasChar(chars_of, c) == 0) return false;
    }
    return true;
}

fn patternCovers(s: *State, pattern: Ptr, chars: []const u21) bool {
    var set: Ptr = undefined;
    if (s.lib.FcPatternGetCharSet(pattern, "charset", 0, &set) != 0) return false;
    for (chars) |c| if (!isIgnorable(c) and s.lib.FcCharSetHasChar(set, c) == 0) return false;
    return true;
}

/// The first face of the list that has every character of the cluster, else the first of the list.
fn pick(s: *State, list: List, chars: []const u21) ?*Face {
    const n: usize = @intCast(list.set.nfont);
    for (list.set.fonts[0..n]) |p| if (patternCovers(s, p, chars)) return faceOf(s, p);
    return if (n > 0) faceOf(s, list.set.fonts[0]) else null;
}

// ---------------------------------------------------------------- characters

/// Characters that a font need not have: joiners, selectors and tags.
fn isIgnorable(c: u21) bool {
    return c == 0x200C or c == 0x200D or (c >= 0xFE00 and c <= 0xFE0F) or (c >= 0xE0020 and c <= 0xE007F);
}

/// Characters that stay with the one before them.
fn extends(c: u21) bool {
    return isIgnorable(c) or switch (c) {
        0x0300...0x036F, 0x0483...0x0489, 0x0591...0x05C7, 0x0610...0x061A, 0x064B...0x065F, 0x0670, 0x06D6...0x06ED => true,
        0x0900...0x0903, 0x093A...0x093C, 0x093E...0x094F, 0x0951...0x0957, 0x0962, 0x0963, 0x0981...0x0983, 0x09BC, 0x09BE...0x09D7 => true,
        0x0E31, 0x0E34...0x0E3A, 0x0E47...0x0E4E, 0x1AB0...0x1AFF, 0x1DC0...0x1DFF, 0x20D0...0x20FF, 0x3099, 0x309A, 0xFE20...0xFE2F, 0x1F3FB...0x1F3FF => true,
        else => false,
    };
}

fn isRegional(c: u21) bool {
    return c >= 0x1F1E6 and c <= 0x1F1FF;
}

/// A cluster that is shown as an emoji in colour.
fn isEmoji(chars: []const u21) bool {
    for (chars) |c| if (c == 0xFE0F) return true;
    return switch (chars[0]) {
        0x231A, 0x231B, 0x23E9...0x23EC, 0x23F0, 0x23F3, 0x25FD, 0x25FE, 0x2614, 0x2615, 0x2648...0x2653, 0x26AA, 0x26AB, 0x26BD, 0x26BE, 0x2705, 0x274C, 0x2753...0x2755, 0x2B1B, 0x2B1C, 0x2B50, 0x2B55 => true,
        0x1F000...0x1FAFF => true,
        else => false,
    };
}

fn isRightToLeft(c: u21) bool {
    return switch (c) {
        0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFE, 0x10800...0x10FFF, 0x1E800...0x1EFFF => true,
        else => false,
    };
}

fn isLetter(c: u21) bool {
    return switch (c) {
        'A'...'Z', 'a'...'z' => true,
        0...0x40, 0x5B...0x60, 0x7B...0xBF, 0x2000...0x2BFF, 0x3000...0x303F => false,
        else => !extends(c),
    };
}

/// The first letter gives the direction of the whole text.
fn startsRightToLeft(chars: []const u21) bool {
    for (chars) |c| if (isLetter(c)) return isRightToLeft(c);
    return false;
}

// ---------------------------------------------------------------- shaping

/// A stretch of one face: its bytes in the text.
const Run = struct { face: *Face, from: usize, to: usize, rtl: bool, letters: bool };

fn itemize(s: *State, list: List, emoji: List, own: ?*Face, utf8: []const u8, runs: *std.ArrayList(Run)) !void {
    var it = std.unicode.Utf8Iterator{ .bytes = utf8, .i = 0 };
    var cluster: std.ArrayList(u21) = .empty;
    defer cluster.deinit(gpa);
    while (it.i < utf8.len) {
        const from = it.i;
        cluster.clearRetainingCapacity();
        try cluster.append(gpa, it.nextCodepoint().?);
        while (it.i < utf8.len) {
            const at = it.i;
            const next = it.nextCodepoint().?;
            const joined = cluster.items[cluster.items.len - 1] == 0x200D;
            const flag = cluster.items.len == 1 and isRegional(cluster.items[0]) and isRegional(next);
            if (!(extends(next) or joined or flag)) {
                it.i = at;
                break;
            }
            try cluster.append(gpa, next);
        }
        const chars = cluster.items;
        var letters = false;
        var rtl = false;
        for (chars) |c| {
            letters = letters or isLetter(c);
            rtl = rtl or isRightToLeft(c);
        }
        // Spaces, digits and punctuation go on in the face before them, so a run is not cut.
        const stays = !letters and !isEmoji(chars) and runs.items.len > 0 and covers(s, runs.getLast().face, chars);
        const face = if (stays)
            runs.getLast().face
        else if (own != null and hasGlyphs(s, own.?, chars))
            own.?
        else if (isEmoji(chars))
            pick(s, emoji, chars) orelse return error.NoFont
        else
            pick(s, list, chars) orelse return error.NoFont;
        if (runs.items.len > 0) {
            const last = &runs.items[runs.items.len - 1];
            if (last.face == face and (!letters or !last.letters or last.rtl == rtl)) {
                last.to = it.i;
                if (letters) {
                    last.rtl = rtl;
                    last.letters = true;
                }
                continue;
            }
        }
        try runs.append(gpa, .{ .face = face, .from = from, .to = it.i, .rtl = rtl, .letters = letters });
    }
}

/// Whether a face of `font!` has every character.
fn hasGlyphs(s: *State, face: *Face, chars: []const u21) bool {
    const buffer = s.lib.hb_buffer_create();
    defer s.lib.hb_buffer_destroy(buffer);
    for (chars) |c| {
        if (isIgnorable(c)) continue;
        var bytes: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(c, &bytes) catch return false;
        s.lib.hb_buffer_add_utf8(buffer, &bytes, n, 0, n);
    }
    s.lib.hb_buffer_guess_segment_properties(buffer);
    s.lib.hb_shape(face.hb, buffer, &no_kerning, 0);
    var count: c_uint = 0;
    const infos = s.lib.hb_buffer_get_glyph_infos(buffer, &count);
    for (infos[0..count]) |i| if (i.codepoint == 0) return false;
    return true;
}

/// "kern" off.
const no_kerning = [1]HbFeature{.{ .tag = 0x6B65726E, .value = 0, .start = 0, .end = std.math.maxInt(c_uint) }};

const Placed = struct { face: *Face, from: usize, to: usize };

/// The glyphs of one line with the pen at 0, and the advance of the pen.
const Line = struct {
    glyphs: std.ArrayList(CairoGlyph) = .empty,
    parts: std.ArrayList(Placed) = .empty,
    advance: f64 = 0,

    fn deinit(l: *Line) void {
        l.glyphs.deinit(gpa);
        l.parts.deinit(gpa);
    }
};

fn shape(s: *State, list: List, emoji: List, own: ?*Face, px: u32, kerning: bool, utf8: []const u8, line: *Line) !void {
    var chars: std.ArrayList(u21) = .empty;
    defer chars.deinit(gpa);
    var it = std.unicode.Utf8Iterator{ .bytes = utf8, .i = 0 };
    while (it.nextCodepoint()) |c| try chars.append(gpa, c);
    const whole_rtl = startsRightToLeft(chars.items);

    var runs: std.ArrayList(Run) = .empty;
    defer runs.deinit(gpa);
    try itemize(s, list, emoji, own, utf8, &runs);
    if (whole_rtl) std.mem.reverse(Run, runs.items);

    const buffer_scale: c_int = @intCast(px * 64);
    for (runs.items) |one| {
        const buffer = s.lib.hb_buffer_create();
        defer s.lib.hb_buffer_destroy(buffer);
        const piece = utf8[one.from..one.to];
        s.lib.hb_buffer_add_utf8(buffer, piece.ptr, @intCast(piece.len), 0, @intCast(piece.len));
        const rtl = one.rtl or (whole_rtl and !one.letters);
        s.lib.hb_buffer_set_direction(buffer, if (rtl) 5 else 4);
        s.lib.hb_buffer_guess_segment_properties(buffer);
        s.lib.hb_font_set_scale(one.face.hb, buffer_scale, buffer_scale);
        s.lib.hb_shape(one.face.hb, buffer, &no_kerning, if (kerning) 0 else 1);
        var count: c_uint = 0;
        var positions: c_uint = 0;
        const infos = s.lib.hb_buffer_get_glyph_infos(buffer, &count);
        const at = s.lib.hb_buffer_get_glyph_positions(buffer, &positions);
        const first = line.glyphs.items.len;
        for (infos[0..count], at[0..count]) |info, p| {
            const dx: f64 = @floatFromInt(p.x_offset);
            const dy: f64 = @floatFromInt(p.y_offset);
            try line.glyphs.append(gpa, .{ .index = info.codepoint, .x = line.advance + dx / 64, .y = -dy / 64 });
            line.advance += @as(f64, @floatFromInt(p.x_advance)) / 64;
        }
        try line.parts.append(gpa, .{ .face = one.face, .from = first, .to = line.glyphs.items.len });
    }
}

// ---------------------------------------------------------------- drawing

const Canvas = struct {
    surface: Ptr,
    cr: Ptr,

    fn init(s: *State, w: u32, h: u32, px: u32) !Canvas {
        const surface = s.lib.cairo_image_surface_create(0, @intCast(w), @intCast(h)); // ARGB32
        if (s.lib.cairo_surface_status(surface) != 0) return error.OutOfMemory;
        const cr = s.lib.cairo_create(surface);
        s.lib.cairo_set_font_options(cr, s.options);
        s.lib.cairo_set_font_size(cr, @floatFromInt(px));
        s.lib.cairo_set_source_rgba(cr, 1, 1, 1, 1);
        return .{ .surface = surface, .cr = cr };
    }

    fn deinit(c: Canvas, s: *State) void {
        s.lib.cairo_destroy(c.cr);
        s.lib.cairo_surface_destroy(c.surface);
    }

    fn face(c: Canvas, s: *State, f: *Face, px: u32) void {
        s.lib.cairo_set_font_face(c.cr, f.cairo);
        s.lib.cairo_set_font_size(c.cr, @floatFromInt(px));
        s.lib.cairo_set_font_options(c.cr, s.options);
    }
};

const Ink = struct { left: f64, top: f64, right: f64, bottom: f64 };

/// The box of the ink, y down, or null with none.
fn inkOf(s: *State, measure: Canvas, px: u32, line: Line) ?Ink {
    var ink: ?Ink = null;
    for (line.parts.items) |part| {
        measure.face(s, part.face, px);
        for (line.glyphs.items[part.from..part.to]) |g| {
            var e: TextExtents = .{};
            s.lib.cairo_glyph_extents(measure.cr, &[1]CairoGlyph{g}, 1, &e);
            if (e.width <= 0 or e.height <= 0) continue;
            const left = g.x + e.x_bearing;
            const top = g.y + e.y_bearing;
            const one: Ink = .{ .left = left, .top = top, .right = left + e.width, .bottom = top + e.height };
            ink = if (ink) |a| .{ .left = @min(a.left, one.left), .top = @min(a.top, one.top), .right = @max(a.right, one.right), .bottom = @max(a.bottom, one.bottom) } else one;
        }
    }
    return ink;
}

const Request = @FieldType(text.Job, "raster");

fn drawGlyph(s: *State, r: Request, line: Line, g: *Glyph) !void {
    const canvas = try Canvas.init(s, g.w, g.h, r.px);
    defer canvas.deinit(s);
    for (line.parts.items) |part| {
        const n = part.to - part.from;
        if (n == 0) continue;
        const moved = try gpa.dupe(CairoGlyph, line.glyphs.items[part.from..part.to]);
        defer gpa.free(moved);
        for (moved) |*m| {
            m.x -= @floatFromInt(g.left);
            m.y += @floatFromInt(g.top);
        }
        canvas.face(s, part.face, r.px);
        s.lib.cairo_show_glyphs(canvas.cr, moved.ptr, @intCast(n));
    }
    s.lib.cairo_surface_flush(canvas.surface);
    const data = s.lib.cairo_image_surface_get_data(canvas.surface) orelse return error.OutOfMemory;
    const stride: usize = @intCast(s.lib.cairo_image_surface_get_stride(canvas.surface));
    const w: usize = g.w;
    const h: usize = g.h;
    if (r.colour) {
        g.pixels = try gpa.alloc(u8, 4 * w * h);
        for (0..h) |y| for (0..w) |x| {
            // Premultiplied BGRA to straight RGBA.
            const p = data[y * stride + 4 * x ..][0..4];
            const a: u32 = p[3];
            const out = g.pixels[4 * (y * w + x) ..][0..4];
            for ([_]usize{ 2, 1, 0 }, out[0..3]) |from, *c| c.* = if (a == 0) 0 else @intCast(@min(255, (@as(u32, p[from]) * 255 + a / 2) / a));
            out[3] = @intCast(a);
        };
        return;
    }
    const alpha = try gpa.alloc(u8, w * h);
    defer gpa.free(alpha);
    for (0..h) |y| for (0..w) |x| {
        alpha[y * w + x] = data[y * stride + 4 * x + 3];
    };
    g.pixels = try gpa.alloc(u8, w * h);
    try sheet_mod.field(gpa, alpha, w, h, @floatFromInt(@max(r.spread, 1)), g.pixels);
}

/// The advance of `utf8` with kerning, less its advance without it, so a ligature does not count.
fn kerningOf(s: *State, list: List, emoji: List, own: ?*Face, px: u32, utf8: []const u8) !f32 {
    if (!std.unicode.utf8ValidateSlice(utf8)) return 0;
    var advances: [2]f64 = undefined;
    for (&advances, [2]bool{ true, false }) |*advance, kerning| {
        var line: Line = .{};
        defer line.deinit();
        try shape(s, list, emoji, own, px, kerning, utf8, &line);
        advance.* = line.advance;
    }
    return @floatCast(advances[0] - advances[1]);
}

fn refused(why: []const u8) Done {
    return .{ .status = 9, .why = why };
}

fn raster(s: *State, r: Request) !Done {
    const list = listOf(s, r.family, r.weight) orelse return .{ .status = 8 };
    const emoji = listOf(s, "emoji", r.weight) orelse return .{ .status = 8 };
    var first_name = std.mem.splitScalar(u8, r.family, ',');
    const own = given.get(std.mem.trim(u8, first_name.first(), " \t\"'"));
    const measure = try Canvas.init(s, 1, 1, r.px);
    defer measure.deinit(s);

    const primary = own orelse if (list.set.nfont > 0) faceOf(s, list.set.fonts[0]) else null;
    var extents: FontExtents = .{};
    if (primary) |f| {
        measure.face(s, f, r.px);
        s.lib.cairo_font_extents(measure.cr, &extents);
    }

    var glyphs: std.ArrayList(Glyph) = .empty;
    defer {
        for (glyphs.items) |g| gpa.free(g.pixels);
        glyphs.deinit(gpa);
    }
    var area: u64 = 0;
    var texts = std.mem.splitScalar(u8, r.texts, 0);
    while (texts.next()) |utf8| {
        var line: Line = .{};
        defer line.deinit();
        if (std.unicode.utf8ValidateSlice(utf8)) try shape(s, list, emoji, own, r.px, true, utf8, &line);
        var g: Glyph = .{ .advance = @floatCast(line.advance) };
        if (inkOf(s, measure, r.px, line)) |ink| {
            const left = @floor(ink.left);
            const top = @ceil(-ink.top);
            const w = @ceil(ink.right) - left;
            const h = @ceil(ink.bottom) + top;
            if (w > 0 and h > 0) {
                const spread: f64 = @floatFromInt(r.spread);
                if (w + 2 * spread > sheet_mod.max_side or h + 2 * spread > sheet_mod.max_side) return refused("a glyph above 8192 pixels");
                g.w = @intFromFloat(w + 2 * spread);
                g.h = @intFromFloat(h + 2 * spread);
                g.left = @intFromFloat(left - spread);
                g.top = @intFromFloat(top + spread);
                area += @as(u64, g.w) * g.h;
                if (area > sheet_mod.max_pixels) return refused("a sheet of more than 2^24 pixels");
                try drawGlyph(s, r, line, &g);
            }
        }
        glyphs.append(gpa, g) catch |e| {
            gpa.free(g.pixels);
            return e;
        };
    }

    const order = try gpa.alloc(usize, glyphs.items.len);
    defer gpa.free(order);
    const size = sheet_mod.pack(glyphs.items, order);
    if (size[0] > sheet_mod.max_side or size[1] > sheet_mod.max_side or @as(u64, size[0]) * size[1] > sheet_mod.max_pixels) return refused("a sheet above the limits");
    const bytes: usize = if (r.colour) 4 else 1;
    const pixels = try gpa.alloc(u8, bytes * size[0] * size[1]);
    errdefer gpa.free(pixels);
    @memset(pixels, 0);
    for (glyphs.items) |g| {
        if (g.w == 0) continue;
        const row = bytes * g.w;
        for (0..g.h) |y| {
            const at = bytes * (size[0] * (g.y + y) + g.x);
            @memcpy(pixels[at..][0..row], g.pixels[row * y ..][0..row]);
        }
    }
    const sheet = try sheet_mod.wire(gpa, size, @floatCast(extents.ascent), @floatCast(extents.descent), glyphs.items);
    defer gpa.free(sheet);
    var kerns: std.ArrayList(u8) = .empty;
    defer kerns.deinit(gpa);
    var sides = std.mem.splitScalar(u8, r.pairs, 1);
    while (sides.next()) |left| {
        const right = sides.next() orelse break;
        const both = try std.mem.concat(gpa, u8, &.{ left, right });
        defer gpa.free(both);
        var word: [4]u8 = undefined;
        std.mem.writeInt(u32, &word, @bitCast(try kerningOf(s, list, emoji, own, r.px, both)), .little);
        try kerns.appendSlice(gpa, &word);
    }
    const wire = try std.mem.concat(gpa, u8, &.{ sheet, kerns.items });
    return .{ .sheet = wire, .pixels = pixels };
}

/// `font!`: the face of `bytes` gets the name `family`. The bytes live for the life of the process.
fn addFont(s: *State, family: []const u8, bytes: []const u8) !Done {
    const kept = try gpa.dupe(u8, bytes);
    var ft_face: ?Ptr = null;
    if (kept.len == 0 or s.lib.FT_New_Memory_Face(s.ft, kept.ptr, @intCast(kept.len), 0, &ft_face) != 0) {
        gpa.free(kept);
        return refused("font: not a font");
    }
    const blob = s.lib.hb_blob_create(kept.ptr, @intCast(kept.len), 1, null, null); // read only
    const face = newFace(s, ft_face.?, blob, 0, null) orelse return .{ .status = 8 };
    try given.put(gpa, try gpa.dupe(u8, family), face);
    return .{};
}

pub fn run(job: text.Job) Done {
    const s = get() orelse return .{ .status = 3, .why = "no text engine (FreeType, HarfBuzz and fontconfig)" };
    return (switch (job) {
        .font => |f| addFont(s, f.family, f.bytes),
        .raster => |r| raster(s, r),
    }) catch |e| switch (e) {
        error.NoFont => .{ .status = 3, .why = "no font" },
        else => .{ .status = 8, .why = "out of memory" },
    };
}

test "a sheet of the system's sans-serif, with a text of an other script" {
    if (!available()) return error.SkipZigTest;
    const job = text.Job.parse(0, "sans-serif", "400 32 0 white", "A\x01V\x01 \x01 ", "Hello\x00\u{645}\u{631}\u{62d}\u{628}\u{627}").?;
    var done = run(job);
    defer done.deinit();
    try std.testing.expectEqual(200, done.status);
    try std.testing.expect(done.pixels.len > 0);
    // 5 words, 7 for each of the 2 glyphs, 1 for each of the 2 pairs.
    try std.testing.expectEqual(4 * (5 + 7 * 2 + 2), done.sheet.len);
    const kern = done.sheet[done.sheet.len - 8 ..];
    try std.testing.expect(@as(f32, @bitCast(std.mem.readInt(u32, kern[0..4], .little))) < 0);
    try std.testing.expectEqual(0, std.mem.readInt(u32, kern[4..8], .little));
}
