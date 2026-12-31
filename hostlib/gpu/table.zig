//! The GPU handle table of a native host (docs/design/gpu-worker-design.md 6.3): one id space
//! for every handle kind, the owner of each handle, the pipeline cache, and the wire forms of the
//! kinds 120 to 131 (6.5, as `platforms/web/www/gpu.js` reads them), and the texture rules of kind 131 (6.4). No GPU library here: `gpu.zig`
//! keeps the objects in `Table(Obj)` and releases them through `Release`. One thread uses a table
//! (the GPU thread), so it has no lock.
const std = @import("std");

pub const Kind = enum(u8) { buffer, texture, sampler, surface, pipeline, render_pipeline, bind_group };

/// Who frees a handle (6.3). `task`: the end of the task scope `scope`. `surface`: the end of the
/// surface with this id. `app`: `free!` or the device.
pub const Owner = union(enum) {
    task: u64,
    app,
    surface: u32,
};

/// The owner on the wire: "task", "app" or "surface ID" (gpu.js `owner_text`). Another text is
/// `app`, as on the web; "surface" with a bad id is an error.
pub fn parseOwner(text: []const u8, scope: u64) error{BadOwner}!Owner {
    if (std.mem.eql(u8, text, "task")) return .{ .task = scope };
    if (std.mem.startsWith(u8, text, "surface ")) {
        const id = std.fmt.parseInt(u32, text["surface ".len..], 10) catch return error.BadOwner;
        return .{ .surface = id };
    }
    return .app;
}

/// One binding of a kernel layout (kind 121 `body`).
pub const Access = enum { read, read_write, surface };
pub const Binding = struct { slot: u32, access: Access, stride: u32 };

/// Kind 121 `body`: "ENTRY\nWORKGROUP\n" then "SLOT ACCESS STRIDE\n" per binding (ACCESS r, rw or s).
pub const Layout = struct {
    entry: []const u8,
    workgroup: u32,
    bindings: []Binding,

    pub fn deinit(l: *Layout, gpa: std.mem.Allocator) void {
        gpa.free(l.bindings);
    }
};

pub fn parseLayout(gpa: std.mem.Allocator, body: []const u8) error{ BadLayout, OutOfMemory }!Layout {
    var lines = std.mem.splitScalar(u8, body, '\n');
    const entry = lines.next() orelse return error.BadLayout;
    if (entry.len == 0) return error.BadLayout;
    const wg_text = lines.next() orelse return error.BadLayout;
    const wg = std.fmt.parseInt(u32, wg_text, 10) catch return error.BadLayout;
    var list: std.ArrayList(Binding) = .empty;
    errdefer list.deinit(gpa);
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        var parts = std.mem.splitScalar(u8, line, ' ');
        const slot = std.fmt.parseInt(u32, parts.next() orelse return error.BadLayout, 10) catch return error.BadLayout;
        const acc_text = parts.next() orelse return error.BadLayout;
        const access: Access = if (std.mem.eql(u8, acc_text, "r")) .read else if (std.mem.eql(u8, acc_text, "rw")) .read_write else if (std.mem.eql(u8, acc_text, "s")) .surface else return error.BadLayout;
        const stride = std.fmt.parseInt(u32, parts.next() orelse return error.BadLayout, 10) catch return error.BadLayout;
        try list.append(gpa, .{ .slot = slot, .access = access, .stride = stride });
    }
    return .{ .entry = entry, .workgroup = if (wg == 0) 1 else wg, .bindings = try list.toOwnedSlice(gpa) };
}

/// Kind 125 `text`: "ID,ID,...\tX[ Y Z]": the invocations in each dimension (a missing one is 1).
pub const Dispatch = struct {
    ids: []u32,
    items: u32,
    y: u32 = 1,
    z: u32 = 1,

    pub fn deinit(d: *Dispatch, gpa: std.mem.Allocator) void {
        gpa.free(d.ids);
    }
};

pub fn parseDispatch(gpa: std.mem.Allocator, text: []const u8) error{ BadDispatch, OutOfMemory }!Dispatch {
    const tab = std.mem.indexOfScalar(u8, text, '\t') orelse return error.BadDispatch;
    var dims = [3]u32{ 0, 1, 1 };
    var n: usize = 0;
    var parts = std.mem.splitScalar(u8, text[tab + 1 ..], ' ');
    while (parts.next()) |p| : (n += 1) {
        if (n == 3) return error.BadDispatch;
        dims[n] = std.fmt.parseInt(u32, p, 10) catch return error.BadDispatch;
    }
    var list: std.ArrayList(u32) = .empty;
    errdefer list.deinit(gpa);
    if (tab > 0) {
        var it = std.mem.splitScalar(u8, text[0..tab], ',');
        while (it.next()) |p| try list.append(gpa, std.fmt.parseInt(u32, p, 10) catch return error.BadDispatch);
    }
    return .{ .ids = try list.toOwnedSlice(gpa), .items = dims[0], .y = dims[1], .z = dims[2] };
}

/// Workgroups for `items` invocations of `workgroup` each.
pub fn workgroups(items: u32, workgroup: u32) u32 {
    const wg = @max(workgroup, 1);
    return items / wg + @intFromBool(items % wg != 0);
}

/// Two numbers split by a tab (kind 126 "OFFSET\tLEN", kind 129 "W\tH").
pub fn parsePair(text: []const u8) ?[2]u64 {
    const tab = std.mem.indexOfScalar(u8, text, '\t') orelse return null;
    const a = std.fmt.parseInt(u64, text[0..tab], 10) catch return null;
    const b = std.fmt.parseInt(u64, text[tab + 1 ..], 10) catch return null;
    return .{ a, b };
}

/// Kind 123 `text`: "USAGE\tOWNER". Kind 131 `text`: "FORMAT\tUSAGE\tMIPS\tOWNER".
pub fn field(text: []const u8, n: usize) []const u8 {
    var it = std.mem.splitScalar(u8, text, '\t');
    var i: usize = 0;
    while (it.next()) |p| : (i += 1) if (i == n) return p;
    return "";
}

/// A texture format of kind 131, by its Roc name (6.4). `px`: bytes per texel, 0 for a depth
/// format (no initial data). What WebGPU core gives besides Sampled and Target, the same on
/// every native host and on the web (gpu.js `FORMATS`): `storage`, `ms4` (4 samples), and
/// `cpu_mips` (generate_mips on the CPU: 8-bit formats). `srgb`: colors in sRGB. `block`: the
/// texels on one side of a block of a compressed format, whose `px` is the bytes of a block.
pub const FormatInfo = struct {
    name: []const u8,
    px: u32,
    storage: bool = false,
    ms4: bool = true,
    cpu_mips: bool = false,
    srgb: bool = false,
    block: u32 = 1,
    needs: enum { nothing, rg11b10, bc, astc } = .nothing,

    /// The blocks that cover `texels`.
    pub fn blocks(f: FormatInfo, texels: u32) u32 {
        return texels / f.block + @intFromBool(texels % f.block != 0);
    }
};

/// The optional parts of WebGPU that the device has (the names of `Render.Caps`). `astc`: also
/// ETC2 and EAC, because WebGPU needs BC or both of them. `rg11b10`: that format as a render target.
pub const Features = struct { bc: bool = false, astc: bool = false, rg11b10: bool = false };

/// The order is the order of `gpu.zig` `wgpu_formats`.
pub const formats = [_]FormatInfo{
    .{ .name = "R8", .px = 1, .cpu_mips = true },
    .{ .name = "Rg8", .px = 2, .cpu_mips = true },
    .{ .name = "Rgba8", .px = 4, .storage = true, .cpu_mips = true },
    .{ .name = "Rgba8Srgb", .px = 4, .cpu_mips = true, .srgb = true },
    .{ .name = "Bgra8", .px = 4, .cpu_mips = true },
    .{ .name = "Bgra8Srgb", .px = 4, .cpu_mips = true, .srgb = true },
    .{ .name = "Rg16Float", .px = 4 },
    .{ .name = "Rgba16Float", .px = 8, .storage = true },
    .{ .name = "R32Float", .px = 4, .storage = true },
    .{ .name = "Rgba32Float", .px = 16, .storage = true, .ms4 = false },
    .{ .name = "Depth32", .px = 0 },
    .{ .name = "Depth24Stencil8", .px = 0 },
    .{ .name = "Rg11b10Float", .px = 4, .needs = .rg11b10 },
    .{ .name = "Bc5", .px = 16, .block = 4, .ms4 = false, .needs = .bc },
    .{ .name = "Bc7", .px = 16, .block = 4, .ms4 = false, .needs = .bc },
    .{ .name = "Bc7Srgb", .px = 16, .block = 4, .ms4 = false, .srgb = true, .needs = .bc },
    .{ .name = "Astc4x4", .px = 16, .block = 4, .ms4 = false, .needs = .astc },
    .{ .name = "Astc4x4Srgb", .px = 16, .block = 4, .ms4 = false, .srgb = true, .needs = .astc },
    .{ .name = "EacRg11", .px = 16, .block = 4, .ms4 = false, .needs = .astc },
};

/// The place in `formats` of the format of every surface texture, `Screen` in the texts.
pub const screen_format = formatNamed("Rgba8").?;

pub fn formatNamed(name: []const u8) ?usize {
    for (formats, 0..) |x, i| if (std.mem.eql(u8, x.name, name)) return i;
    return null;
}

/// `GpuDevice.follow!`: a texture whose size is `scale` times that of the surface.
pub const Follow = struct {
    surface: u32,
    /// The text as F64, as the web reads it.
    scale: f64,

    pub fn size(f: Follow, n: u32) u32 {
        return @intFromFloat(std.math.clamp(@floor(@as(f64, @floatFromInt(n)) * f.scale), 1, std.math.maxInt(u32)));
    }

    fn parse(text: []const u8) error{BadTexture}!?Follow {
        if (text.len == 0) return null;
        var it = std.mem.splitScalar(u8, text, ' ');
        const surface = std.fmt.parseInt(u32, it.first(), 10) catch return error.BadTexture;
        const scale = std.fmt.parseFloat(f64, it.next() orelse "") catch return error.BadTexture;
        if (!(scale > 0) or !std.math.isFinite(scale)) return error.BadTexture;
        return .{ .surface = surface, .scale = scale };
    }
};

pub const Dimension = enum { D2, D2Array, Cube, D3 };

/// Kind 131: `num` WIDTH * 2^32 + HEIGHT, `text`
/// "FORMAT\tUSAGE\tMIPS\tOWNER\tDIMENSION\tLAYERS\tDEPTH\tSAMPLES\tGENERATE" (6.5). `follow!` sends
/// a `num` of 0 and one more field, "SURFACE SCALE"; `w` and `h` are 0 until the host sets them.
pub const TextureSpec = struct {
    w: u32,
    h: u32,
    format: usize,
    usage: u64,
    mips: u32,
    owner: []const u8,
    dim: Dimension,
    layers: u32,
    depth: u32,
    samples: u32,
    generate: bool,
    follow: ?Follow = null,

    pub fn info(t: TextureSpec) FormatInfo {
        return formats[t.format];
    }

    /// Size `n` at level `i`: max(1, n >> i).
    pub fn level(n: u32, i: u32) u32 {
        return if (i >= 32) 1 else @max(1, n >> @intCast(i));
    }

    /// The slices of level `i`: 1, the layers, 6 per cube, or the depth of the level (D3).
    pub fn slices(t: TextureSpec, i: u32) u32 {
        return switch (t.dim) {
            .D2 => 1,
            .D2Array => t.layers,
            .Cube => 6 * t.layers,
            .D3 => level(t.depth, i),
        };
    }

    /// The levels in the bytes: level 0 only with GENERATE.
    pub fn sent(t: TextureSpec) u32 {
        return if (t.generate) 1 else t.mips;
    }

    pub fn levelLen(t: TextureSpec, i: u32) u64 {
        const f = t.info();
        return @as(u64, f.blocks(level(t.w, i))) * f.blocks(level(t.h, i)) * t.slices(i) * f.px;
    }

    /// The byte length of the upload (6.4): the levels sent, tight rows.
    pub fn uploadLen(t: TextureSpec) u64 {
        var n: u64 = 0;
        var i: u32 = 0;
        while (i < t.sent()) : (i += 1) n += t.levelLen(i);
        return n;
    }
};

/// A text that is not kind 131's is status 9. core checks the other wrong values first.
pub fn parseTexture(num: u64, text: []const u8) error{BadTexture}!TextureSpec {
    const name = field(text, 0);
    const follow = try Follow.parse(field(text, 9));
    const screen = follow != null and std.mem.eql(u8, name, "Screen");
    const f = if (screen) screen_format else formatNamed(name) orelse return error.BadTexture;
    const n = struct {
        fn of(t: []const u8, k: usize) error{BadTexture}!u32 {
            const v = std.fmt.parseInt(u32, field(t, k), 10) catch return error.BadTexture;
            return if (v == 0) error.BadTexture else v;
        }
    };
    const t: TextureSpec = .{
        .w = @intCast(num >> 32),
        .h = @truncate(num),
        .format = f,
        .usage = std.fmt.parseInt(u64, field(text, 1), 10) catch return error.BadTexture,
        .mips = try n.of(text, 2),
        .owner = field(text, 3),
        .dim = std.meta.stringToEnum(Dimension, field(text, 4)) orelse return error.BadTexture,
        .layers = try n.of(text, 5),
        .depth = try n.of(text, 6),
        .samples = try n.of(text, 7),
        .generate = std.mem.eql(u8, field(text, 8), "1"),
        .follow = follow,
    };
    if ((t.w == 0 or t.h == 0) != (follow != null)) return error.BadTexture;
    return t;
}

/// Status 3 (6.4): what the host cannot make, or null. `body_len`: the bytes sent.
pub fn textureUnsupported(t: TextureSpec, body_len: usize, have: Features) ?[]const u8 {
    const f = t.info();
    const target = t.usage & 4 != 0 or t.samples > 1;
    switch (f.needs) {
        .nothing => {},
        .bc => if (!have.bc) return "this device has no BC textures",
        .astc => if (!have.astc) return "this device has no ASTC textures",
        .rg11b10 => if (target and !have.rg11b10) return "this device cannot draw into this format",
    }
    if (f.block > 1 and (target or t.dim == .D3)) return "a compressed format is for sampled 2D textures";
    if (body_len > 0 and f.px == 0) return "a depth format takes no initial data";
    if (t.usage & 2 != 0 and !f.storage) return "this format as a storage texture is not in WebGPU core";
    if (t.samples > 1 and (t.samples != 4 or !f.ms4)) return "this sample count of this format: WebGPU core has 1 or 4";
    if (t.generate and !f.cpu_mips) return "generate_mips of this format is not on this host";
    return null;
}

fn toLinear(v: u8) f32 {
    const x = @as(f32, @floatFromInt(v)) / 255;
    return if (x <= 0.04045) x / 12.92 else std.math.pow(f32, (x + 0.055) / 1.055, 2.4);
}

fn toSrgb(v: f32) f32 {
    return 255 * (if (v <= 0.0031308) v * 12.92 else 1.055 * std.math.pow(f32, v, 1.0 / 2.4) - 0.055);
}

/// The next mip level of 8-bit texels (as gpu.js `halve`): each texel the mean of the 2 by 2
/// (D3: 2 by 2 by 2) texels under it, clamped at the edge; sRGB colors in linear light. `n`: the
/// slices of `src`. The caller frees the result.
pub fn halve(gpa: std.mem.Allocator, src: []const u8, w: u32, h: u32, n: u32, volume: bool, px: u32, srgb: bool) ![]u8 {
    const w2 = TextureSpec.level(w, 1);
    const h2 = TextureSpec.level(h, 1);
    const n2 = if (volume) TextureSpec.level(n, 1) else n;
    const out = try gpa.alloc(u8, @as(usize, w2) * h2 * n2 * px);
    const zs: u32 = if (volume) 2 else 1;
    var z: u32 = 0;
    while (z < n2) : (z += 1) for (0..h2) |y| for (0..w2) |x| for (0..px) |c| {
        const lin = srgb and c < 3;
        var sum: f32 = 0;
        for (0..zs) |dz| for (0..2) |dy| for (0..2) |dx| {
            const sz: usize = if (volume) @min(2 * z + dz, n - 1) else z;
            const sy = @min(2 * y + dy, h - 1);
            const sx = @min(2 * x + dx, w - 1);
            const v = src[((sz * h + sy) * w + sx) * px + c];
            sum += if (lin) toLinear(v) else @floatFromInt(v);
        };
        const m = sum / @as(f32, @floatFromInt(4 * zs));
        out[((z * h2 + y) * w2 + x) * px + c] = @intFromFloat(@round(std.math.clamp(if (lin) toSrgb(m) else m, 0, 255)));
    };
    return out;
}

/// Round up to a multiple of 4 (buffer sizes and copies), at least 4.
pub fn pad4(n: u64) u64 {
    return @max(4, (n + 3) & ~@as(u64, 3));
}

/// The pipeline cache key: the layout (entry, workgroup, bindings) and the source. Two entries of
/// one source, or one entry with another binding list, are other pipelines.
pub fn pipelineKey(gpa: std.mem.Allocator, source: []const u8, layout_body: []const u8) ![]u8 {
    return std.mem.concat(gpa, u8, &.{ layout_body, "\x00", source });
}

/// The handles of one device. `Obj` is the host's object; `release` frees it (called once per
/// handle, by `remove` and the owner sweeps only), with its id, so the host can drop what it
/// cached for the id (docs/design/perf/bindgroup-cache.md 5).
pub fn Table(comptime Obj: type) type {
    return struct {
        const Self = @This();

        pub const Entry = struct {
            kind: Kind,
            owner: Owner,
            obj: Obj,
            /// The pipeline cache key (owned), for a pipeline.
            key: []u8 = &.{},
        };

        gpa: std.mem.Allocator,
        map: std.AutoArrayHashMapUnmanaged(u32, Entry) = .empty,
        cache: std.StringHashMapUnmanaged(u32) = .empty,
        /// Ids are never used again, so a stale handle stays stale (answer 9).
        next: u32 = 1,
        release: *const fn (ctx: ?*anyopaque, kind: Kind, id: u32, obj: *Obj) void,
        ctx: ?*anyopaque = null,

        pub fn init(gpa: std.mem.Allocator, release: *const fn (ctx: ?*anyopaque, kind: Kind, id: u32, obj: *Obj) void, ctx: ?*anyopaque) Self {
            return .{ .gpa = gpa, .release = release, .ctx = ctx };
        }

        /// Releases every handle (the device goes).
        pub fn deinit(t: *Self) void {
            while (t.map.count() > 0) _ = t.free(t.map.keys()[t.map.count() - 1]);
            t.map.deinit(t.gpa);
            t.cache.deinit(t.gpa);
        }

        pub fn add(t: *Self, kind: Kind, owner: Owner, obj: Obj) error{ OutOfMemory, TooMany }!u32 {
            const id = try t.reserve();
            try t.map.put(t.gpa, id, .{ .kind = kind, .owner = owner, .obj = obj });
            return id;
        }

        /// The number of an object that is not there yet. A surface or a pipeline takes it when the
        /// game asks, so the numbers do not depend on what is ready first: a tape needs that.
        pub fn reserve(t: *Self) error{TooMany}!u32 {
            if (t.next == std.math.maxInt(u32)) return error.TooMany;
            defer t.next += 1;
            return t.next;
        }

        /// The entry of `id` when it is of `kind`; null for a stale or wrong handle.
        pub fn get(t: *Self, id: u64, kind: Kind) ?*Entry {
            if (id > std.math.maxInt(u32)) return null;
            const e = t.map.getPtr(@intCast(id)) orelse return null;
            return if (e.kind == kind) e else null;
        }

        pub fn getAny(t: *Self, id: u64) ?*Entry {
            if (id > std.math.maxInt(u32)) return null;
            return t.map.getPtr(@intCast(id));
        }

        /// A cached pipeline id for `key`.
        pub fn cached(t: *Self, key: []const u8) ?u32 {
            return t.cache.get(key);
        }

        /// Add a pipeline (`kind` compute or render) with the reserved number `id` under `key` (taken: owned by the table from
        /// here, also on error).
        pub fn addPipeline(t: *Self, id: u32, kind: Kind, key: []u8, obj: Obj) error{OutOfMemory}!void {
            errdefer t.gpa.free(key);
            try t.cache.ensureUnusedCapacity(t.gpa, 1);
            try t.map.put(t.gpa, id, .{ .kind = kind, .owner = .app, .obj = obj, .key = key });
            t.cache.putAssumeCapacity(key, id);
        }

        /// Free one handle: false when it is stale. A surface frees what it owns first.
        pub fn free(t: *Self, id: u64) bool {
            if (id > std.math.maxInt(u32)) return false;
            var kv = t.map.fetchSwapRemove(@intCast(id)) orelse return false;
            if (kv.value.kind == .surface) _ = t.sweep(.{ .surface = kv.key });
            if (kv.value.key.len > 0) {
                _ = t.cache.remove(kv.value.key);
                t.gpa.free(kv.value.key);
            }
            t.release(t.ctx, kv.value.kind, kv.key, &kv.value.obj);
            return true;
        }

        /// Free every handle with this owner (the end of a task scope, the end of a surface).
        /// `app` handles are never swept. The number freed.
        pub fn sweep(t: *Self, owner: Owner) usize {
            if (owner == .app) return 0;
            var n: usize = 0;
            var i: usize = t.map.count();
            while (i > 0) {
                i -= 1;
                if (i >= t.map.count()) continue;
                const e = t.map.values()[i];
                if (std.meta.eql(e.owner, owner)) {
                    if (t.free(t.map.keys()[i])) n += 1;
                }
            }
            return n;
        }

        pub fn count(t: *const Self) usize {
            return t.map.count();
        }
    };
}

// ------------------------------------------------------------------ render (kinds 132, 134, 135)

pub const Compare = enum { Less, LessEqual, Equal, GreaterEqual, Greater, NotEqual, Always, Never };
pub const Wrap = enum { Clamp, Repeat, Mirror };

/// Kind 132 `text`: "FILTER\tWRAP_U\tWRAP_V\tWRAP_W\tCOMPARE\tANISOTROPY\tLOD_MIN\tLOD_MAX\tMARK".
pub const SamplerSpec = struct { linear: bool, wrap: [3]Wrap, compare: ?Compare, anisotropy: u16, lod_min: f32, lod_max: f32 };

pub fn parseSampler(text: []const u8) SamplerSpec {
    var s: SamplerSpec = .{ .linear = std.mem.eql(u8, field(text, 0), "Linear"), .wrap = undefined, .compare = std.meta.stringToEnum(Compare, field(text, 4)), .anisotropy = std.fmt.parseInt(u16, field(text, 5), 10) catch 1, .lod_min = std.fmt.parseFloat(f32, field(text, 6)) catch 0, .lod_max = std.fmt.parseFloat(f32, field(text, 7)) catch 32 };
    for (&s.wrap, 1..) |*w, i| w.* = std.meta.stringToEnum(Wrap, field(text, i)) orelse .Clamp;
    return s;
}

pub const SlotKind = enum {
    Uniform,
    Storage,
    Texture2d,
    Texture2dArray,
    TextureDepth,
    Sampler,
    CompareSampler,

    /// The word of its entry in kind 135.
    pub fn bound(k: SlotKind) @FieldType(Bound, "kind") {
        return switch (k) {
            .Uniform, .Storage => .Buf,
            .Texture2d, .Texture2dArray, .TextureDepth => .Tex,
            .Sampler, .CompareSampler => .Samp,
        };
    }
};
pub const Stages = enum { Vertex, Fragment, Both };
/// One slot of a group of a render pipeline. `min_size`: of a uniform, or the stride of storage.
pub const Slot = struct { binding: u32, stages: Stages, kind: SlotKind, min_size: u64 = 0, dynamic: bool = false };

pub const VertexFormat = enum { F32, F32x2, F32x3, F32x4, U32, U8x4, U8x4Norm, U16x2, U16x2Norm, I16x2Norm, I16x4Norm };
pub const Attribute = struct { location: u32, format: VertexFormat, offset: u64 };
pub const VertexBuffer = struct { stride: u64, instanced: bool, attributes: []Attribute };
pub const TargetFormat = enum { Screen, Rgba8, Rgba8Srgb, Rgba16Float, Rg11b10Float };
pub const Blend = enum { Replace, Alpha, Premultiplied, Add };
pub const Target = struct { format: TargetFormat, blend: Blend };
pub const Topology = enum { Triangles, TriangleStrip, Lines, Points };
pub const Cull = enum { None, Back, Front };
pub const Depth = struct { compare: Compare, write: bool };
pub const Bias = struct { constant: i32 = 0, slope: f32 = 0 };

/// Kind 134 `body`: for each shape the byte length of its WGSL and of its text (U32 each), then
/// both, with no padding.
pub const Shapes = struct {
    body: []const u8,

    pub const One = struct { source: []const u8, text: []const u8 };

    pub fn next(s: *Shapes) error{BadShape}!?One {
        if (s.body.len == 0) return null;
        if (s.body.len < 8) return error.BadShape;
        const source: u64 = std.mem.readInt(u32, s.body[0..4], .little);
        const text: u64 = std.mem.readInt(u32, s.body[4..8], .little);
        const rest = s.body[8..];
        if (source + text > rest.len) return error.BadShape;
        const split: usize = @intCast(source);
        const end: usize = @intCast(source + text);
        s.body = rest[end..];
        return .{ .source = rest[0..split], .text = rest[split..end] };
    }
};

/// One shape: the lines of packages/core/Render.roc `shape_text`. The names are slices of the
/// text. An empty `fragment` is a pipeline that writes depth only.
pub const Shape = struct {
    vertex: []const u8 = "",
    fragment: []const u8 = "",
    topology: Topology = .Triangles,
    cull: Cull = .None,
    depth: ?Depth = null,
    samples: u32 = 1,
    bias: Bias = .{},
    buffers: []VertexBuffer = &.{},
    targets: []Target = &.{},
    groups: [][]Slot = &.{},
};

fn tabs(line: []const u8) std.mem.SplitIterator(u8, .scalar) {
    return std.mem.splitScalar(u8, line, '\t');
}

fn word_(comptime T: type, text: []const u8) error{BadShape}!T {
    return std.meta.stringToEnum(T, text) orelse error.BadShape;
}

fn number(comptime T: type, text: []const u8) error{BadShape}!T {
    return std.fmt.parseInt(T, text, 10) catch error.BadShape;
}

/// The shape of the lines, its slices in `arena`; `BadShape` for a word that is not of `shape_text`.
pub fn parseShape(arena: std.mem.Allocator, text: []const u8) error{ BadShape, OutOfMemory }!Shape {
    var s: Shape = .{};
    var buffers: std.ArrayList(VertexBuffer) = .empty;
    var targets: std.ArrayList(Target) = .empty;
    var groups: std.ArrayList(std.ArrayList(Slot)) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        var w = tabs(line);
        const head = w.first();
        const a = w.next() orelse "";
        const eql = std.mem.eql;
        if (eql(u8, head, "vertex")) {
            s.vertex = a;
        } else if (eql(u8, head, "fragment")) {
            s.fragment = a;
        } else if (eql(u8, head, "topology")) {
            s.topology = try word_(Topology, a);
        } else if (eql(u8, head, "cull")) {
            s.cull = try word_(Cull, a);
        } else if (eql(u8, head, "depth")) {
            if (!eql(u8, a, "NoDepth")) s.depth = .{ .compare = try word_(Compare, a), .write = eql(u8, w.next() orelse "", "1") };
        } else if (eql(u8, head, "samples")) {
            s.samples = try number(u32, a);
        } else if (eql(u8, head, "bias")) {
            s.bias = .{ .constant = try number(i32, a), .slope = std.fmt.parseFloat(f32, w.next() orelse "") catch return error.BadShape };
        } else if (eql(u8, head, "buffer")) {
            const step = w.next() orelse "";
            var attrs: std.ArrayList(Attribute) = .empty;
            var list = std.mem.splitScalar(u8, w.next() orelse "", ',');
            while (list.next()) |one| {
                if (one.len == 0) continue;
                var f = std.mem.splitScalar(u8, one, ':');
                const location = try number(u32, f.first());
                const format = try word_(VertexFormat, f.next() orelse "");
                try attrs.append(arena, .{ .location = location, .format = format, .offset = try number(u64, f.next() orelse "") });
            }
            try buffers.append(arena, .{ .stride = try number(u64, a), .instanced = eql(u8, step, "PerInstance"), .attributes = attrs.items });
        } else if (eql(u8, head, "target")) {
            try targets.append(arena, .{ .format = try word_(TargetFormat, a), .blend = try word_(Blend, w.next() orelse "") });
        } else if (eql(u8, head, "group")) {
            try groups.append(arena, .empty);
        } else if (eql(u8, head, "slot")) {
            const stages = w.next() orelse "";
            const kind = try word_(SlotKind, w.next() orelse "");
            const size = w.next() orelse "";
            const slot: Slot = .{
                .binding = try number(u32, a),
                .stages = if (eql(u8, stages, "Vertex")) .Vertex else if (eql(u8, stages, "Fragment")) .Fragment else .Both,
                .kind = kind,
                .min_size = std.fmt.parseInt(u64, size, 10) catch 0,
                .dynamic = kind == .Uniform and eql(u8, w.next() orelse "", "1"),
            };
            if (groups.items.len == 0) return error.BadShape;
            try groups.items[groups.items.len - 1].append(arena, slot);
        } else return error.BadShape;
    }
    const slots = try arena.alloc([]Slot, groups.items.len);
    for (slots, groups.items) |*to, from| to.* = from.items;
    s.buffers = buffers.items;
    s.targets = targets.items;
    s.groups = slots;
    if (s.fragment.len == 0 and s.targets.len > 0) return error.BadShape;
    return s;
}

/// Kind 135 `body`: one line "Buf\tID\tOFFSET\tSIZE", "Tex\tID" or "Samp\tID" for a slot.
pub const Bound = struct { kind: enum { Buf, Tex, Samp }, id: u64, offset: u64, size: u64 };

pub fn parseBound(line: []const u8) ?Bound {
    var w = tabs(line);
    const kind = std.meta.stringToEnum(@FieldType(Bound, "kind"), w.first()) orelse return null;
    const n = struct {
        fn of(it: *std.mem.SplitIterator(u8, .scalar)) u64 {
            return std.fmt.parseInt(u64, it.next() orelse "", 10) catch 0;
        }
    };
    const id = n.of(&w);
    const offset = n.of(&w);
    return .{ .kind = kind, .id = id, .offset = offset, .size = n.of(&w) };
}

/// The text of kind 145: INTO of packages/core/Asset.roc, where the bytes of an upload go. Two forms
/// are only for hostlib/media, which uploads in parts: `about ID`, and a `rect` with a level at its end.
pub const Into = union(enum) {
    /// A buffer or a texture: `gpu.zig` `aboutInto`.
    about: u32,
    range: struct { buffer: u32, at: u64 },
    levels: struct { texture: u32, layer: u32, first: u32, count: u32 },
    rect: struct { texture: u32, layer: u32, x: u32, y: u32, w: u32, h: u32, mips: bool, level: u32 = 0 },
};

pub fn parseInto(text: []const u8) error{BadInto}!Into {
    var it = std.mem.splitScalar(u8, text, ' ');
    const head = it.first();
    var n: [8]u64 = undefined;
    var len: usize = 0;
    while (it.next()) |x| : (len += 1) {
        if (len == n.len) return error.BadInto;
        n[len] = std.fmt.parseInt(u64, x, 10) catch return error.BadInto;
    }
    // Only the offset of a range has 64 bits.
    const is_range = std.mem.eql(u8, head, "range");
    for (n[0..len], 0..) |x, i| if (x > std.math.maxInt(u32) and !(is_range and i == 1)) return error.BadInto;
    if (is_range and len == 2) return .{ .range = .{ .buffer = @intCast(n[0]), .at = n[1] } };
    if (std.mem.eql(u8, head, "about") and len == 1) return .{ .about = @intCast(n[0]) };
    if (std.mem.eql(u8, head, "levels") and len == 4) return .{ .levels = .{ .texture = @intCast(n[0]), .layer = @intCast(n[1]), .first = @intCast(n[2]), .count = @intCast(n[3]) } };
    if (std.mem.eql(u8, head, "rect") and len >= 7) return .{ .rect = .{ .texture = @intCast(n[0]), .layer = @intCast(n[1]), .x = @intCast(n[2]), .y = @intCast(n[3]), .w = @intCast(n[4]), .h = @intCast(n[5]), .mips = n[6] == 1, .level = if (len == 8) @intCast(n[7]) else 0 } };
    return error.BadInto;
}

// ------------------------------------------------------------------ tests

const testing = std.testing;

const Probe = struct {
    released: std.ArrayList(u32) = .empty,

    fn release(ctx: ?*anyopaque, _: Kind, _: u32, obj: *u32) void {
        const p: *Probe = @ptrCast(@alignCast(ctx.?));
        p.released.append(testing.allocator, obj.*) catch unreachable;
    }
};

test "a handle is released once; a second free is stale" {
    var p: Probe = .{};
    defer p.released.deinit(testing.allocator);
    var t = Table(u32).init(testing.allocator, Probe.release, &p);
    defer t.deinit();
    const id = try t.add(.buffer, .app, 77);
    try testing.expect(t.get(id, .buffer) != null);
    try testing.expect(t.get(id, .texture) == null);
    try testing.expect(t.free(id));
    try testing.expect(!t.free(id));
    try testing.expectEqualSlices(u32, &.{77}, p.released.items);
    try testing.expect(t.get(id, .buffer) == null);
    // Ids are not used again.
    const id2 = try t.add(.buffer, .app, 78);
    try testing.expect(id2 != id);
}

test "a task scope frees only its own task handles" {
    var p: Probe = .{};
    defer p.released.deinit(testing.allocator);
    var t = Table(u32).init(testing.allocator, Probe.release, &p);
    defer t.deinit();
    const a = try t.add(.buffer, .{ .task = 1 }, 1);
    const b = try t.add(.buffer, .{ .task = 2 }, 2);
    const c = try t.add(.buffer, .app, 3);
    const d = try t.add(.texture, .{ .task = 1 }, 4);
    try testing.expectEqual(@as(usize, 2), t.sweep(.{ .task = 1 }));
    try testing.expect(t.getAny(a) == null and t.getAny(d) == null);
    try testing.expect(t.getAny(b) != null and t.getAny(c) != null);
    try testing.expectEqual(@as(usize, 0), t.sweep(.app));
    try testing.expect(t.getAny(c) != null);
    try testing.expectEqual(@as(usize, 2), p.released.items.len);
}

test "a surface frees what it owns, once" {
    var p: Probe = .{};
    defer p.released.deinit(testing.allocator);
    var t = Table(u32).init(testing.allocator, Probe.release, &p);
    defer t.deinit();
    const s = try t.add(.surface, .app, 10);
    const o1 = try t.add(.buffer, .{ .surface = s }, 11);
    const o2 = try t.add(.buffer, .{ .surface = s }, 12);
    const keep = try t.add(.buffer, .app, 13);
    try testing.expect(t.free(s));
    try testing.expect(t.getAny(o1) == null and t.getAny(o2) == null);
    try testing.expect(t.getAny(keep) != null);
    try testing.expectEqual(@as(usize, 3), p.released.items.len);
    try testing.expect(!t.free(o1));
}

test "the pipeline cache keys on the layout and the source" {
    var p: Probe = .{};
    defer p.released.deinit(testing.allocator);
    const gpa = testing.allocator;
    var t = Table(u32).init(gpa, Probe.release, &p);
    defer t.deinit();
    const src = "@compute @workgroup_size(64) fn a() {} @compute @workgroup_size(64) fn b() {}";
    const ka = try pipelineKey(gpa, src, "a\n64\n0 rw 4\n");
    const pa = try t.reserve();
    try t.addPipeline(pa, .pipeline, ka, 1);
    const kb = try pipelineKey(gpa, src, "b\n64\n0 rw 4\n");
    defer gpa.free(kb);
    try testing.expect(t.cached(kb) == null);
    const kb2 = try pipelineKey(gpa, src, "b\n64\n0 rw 4\n");
    const pb = try t.reserve();
    try t.addPipeline(pb, .pipeline, kb2, 2);
    try testing.expect(pa != pb);
    const again = try pipelineKey(gpa, src, "a\n64\n0 rw 4\n");
    defer gpa.free(again);
    try testing.expectEqual(@as(?u32, pa), t.cached(again));
    const other_src = try pipelineKey(gpa, "fn a() {}", "a\n64\n0 rw 4\n");
    defer gpa.free(other_src);
    try testing.expect(t.cached(other_src) == null);
    // A freed pipeline leaves the cache.
    try testing.expect(t.free(pa));
    try testing.expect(t.cached(again) == null);
}

test "wire forms" {
    const gpa = testing.allocator;
    try testing.expectEqual(Owner{ .task = 9 }, try parseOwner("task", 9));
    try testing.expectEqual(Owner.app, try parseOwner("app", 9));
    try testing.expectEqual(Owner.app, try parseOwner("", 9));
    try testing.expectEqual(Owner{ .surface = 4 }, try parseOwner("surface 4", 9));
    try testing.expectError(error.BadOwner, parseOwner("surface x", 9));

    var l = try parseLayout(gpa, "main\n64\n0 r 4\n1 s 0\n");
    defer l.deinit(gpa);
    try testing.expectEqualStrings("main", l.entry);
    try testing.expectEqual(@as(u32, 64), l.workgroup);
    try testing.expectEqual(@as(usize, 2), l.bindings.len);
    try testing.expectEqual(Access.surface, l.bindings[1].access);
    try testing.expectError(error.BadLayout, parseLayout(gpa, "main\nx\n"));
    try testing.expectError(error.BadLayout, parseLayout(gpa, "main\n64\n0 q 4\n"));

    var d = try parseDispatch(gpa, "3,4,5\t1000");
    defer d.deinit(gpa);
    try testing.expectEqualSlices(u32, &.{ 3, 4, 5 }, d.ids);
    try testing.expectEqual(@as(u32, 1000), d.items);
    var e = try parseDispatch(gpa, "\t7");
    defer e.deinit(gpa);
    try testing.expectEqual(@as(usize, 0), e.ids.len);
    try testing.expectError(error.BadDispatch, parseDispatch(gpa, "1,2"));
    var grid = try parseDispatch(gpa, "3\t3840 2160 1");
    defer grid.deinit(gpa);
    try testing.expectEqual(@as(u32, 3840), grid.items);
    try testing.expectEqual(@as(u32, 2160), grid.y);
    try testing.expectEqual(@as(u32, 1), grid.z);
    try testing.expectError(error.BadDispatch, parseDispatch(gpa, "3\t1 2 3 4"));

    try testing.expectEqual(@as(u32, 16), workgroups(1000, 64));
    try testing.expectEqual(@as(u32, 1), workgroups(64, 64));
    try testing.expectEqual(@as(u32, 0), workgroups(0, 64));
    try testing.expectEqual([2]u64{ 8, 16 }, parsePair("8\t16").?);
    try testing.expect(parsePair("8") == null);
    try testing.expectEqualStrings("33", field("33\ttask", 0));
    try testing.expectEqualStrings("task", field("33\ttask", 1));
    try testing.expectEqualStrings("", field("33\ttask", 2));
    try testing.expectEqual(@as(u64, 4), pad4(0));
    try testing.expectEqual(@as(u64, 8), pad4(5));
}

test "kind 131: the text, the byte layout, the status 3 rules" {
    const t = try parseTexture((2 << 32) | 2, "R8\t1\t2\tapp\tD2Array\t2\t1\t1\t0");
    try testing.expectEqualStrings("R8", t.info().name);
    try testing.expectEqual(Dimension.D2Array, t.dim);
    try testing.expectEqual(@as(u64, 10), t.uploadLen());
    try testing.expectEqual(@as(u64, 2), t.levelLen(1));
    const v = try parseTexture((2 << 32) | 2, "R8\t1\t2\tapp\tD3\t1\t2\t1\t0");
    try testing.expectEqual(@as(u64, 9), v.uploadLen());
    const c = try parseTexture((2 << 32) | 2, "Rg8\t1\t1\ttask\tCube\t1\t1\t1\t0");
    try testing.expectEqual(@as(u64, 48), c.uploadLen());
    const g = try parseTexture((4 << 32) | 2, "Rgba8\t1\t3\tapp\tD2\t1\t1\t1\t1");
    try testing.expectEqual(@as(u64, 32), g.uploadLen());
    try testing.expectError(error.BadTexture, parseTexture((2 << 32) | 2, "rgba8unorm\t1\t1\tapp\tD2\t1\t1\t1\t0"));
    try testing.expectError(error.BadTexture, parseTexture((2 << 32) | 2, "R8\t1\t0\tapp\tD2\t1\t1\t1\t0"));
    try testing.expectError(error.BadTexture, parseTexture((2 << 32) | 2, "R8\t1\t1\tapp\tD4\t1\t1\t1\t0"));
    try testing.expectError(error.BadTexture, parseTexture(2, "R8\t1\t1\tapp\tD2\t1\t1\t1\t0"));

    const d = try parseTexture((1 << 32) | 1, "Depth32\t5\t1\ttask\tD2\t1\t1\t1\t0");
    try testing.expect(textureUnsupported(d, 0, .{}) == null);
    try testing.expect(textureUnsupported(d, 4, .{}) != null);
    const st = try parseTexture((2 << 32) | 2, "R8\t2\t1\ttask\tD2\t1\t1\t1\t0");
    try testing.expect(textureUnsupported(st, 0, .{}) != null);
    const st2 = try parseTexture((2 << 32) | 2, "Rgba8\t2\t1\ttask\tD2\t1\t1\t1\t0");
    try testing.expect(textureUnsupported(st2, 0, .{}) == null);
    const ms = try parseTexture((2 << 32) | 2, "Rgba8\t4\t1\ttask\tD2\t1\t1\t2\t0");
    try testing.expect(textureUnsupported(ms, 0, .{}) != null);
    const ms4 = try parseTexture((2 << 32) | 2, "Rgba8\t4\t1\ttask\tD2\t1\t1\t4\t0");
    try testing.expect(textureUnsupported(ms4, 0, .{}) == null);
    const ms32 = try parseTexture((2 << 32) | 2, "Rgba32Float\t4\t1\ttask\tD2\t1\t1\t4\t0");
    try testing.expect(textureUnsupported(ms32, 0, .{}) != null);
    const gf = try parseTexture((2 << 32) | 2, "R32Float\t1\t2\ttask\tD2\t1\t1\t1\t1");
    try testing.expect(textureUnsupported(gf, 16, .{}) != null);
    try testing.expect(textureUnsupported(g, 32, .{}) == null);
}

test "kind 131: compressed formats, the features and follow!" {
    const all: Features = .{ .bc = true, .astc = true, .rg11b10 = true };
    // Levels 8x4, 4x2 and 2x1: 2, 1 and 1 blocks.
    const bc = try parseTexture((8 << 32) | 4, "Bc7\t1\t3\tapp\tD2\t1\t1\t1\t0");
    try testing.expectEqual(@as(u64, 64), bc.uploadLen());
    try testing.expect(textureUnsupported(bc, 64, all) == null);
    try testing.expect(textureUnsupported(bc, 64, .{ .astc = true, .rg11b10 = true }) != null);
    const astc = try parseTexture((4 << 32) | 4, "Astc4x4Srgb\t1\t1\tapp\tD2Array\t2\t1\t1\t0");
    try testing.expectEqual(@as(u64, 32), astc.uploadLen());
    try testing.expect(textureUnsupported(astc, 32, .{ .bc = true }) != null);
    const eac = try parseTexture((4 << 32) | 4, "EacRg11\t1\t1\tapp\tD2\t1\t1\t1\t0");
    try testing.expectEqual(@as(u64, 16), eac.uploadLen());
    try testing.expect(textureUnsupported(eac, 16, all) == null);
    try testing.expect(textureUnsupported(eac, 16, .{ .bc = true }) != null);
    for ([_][]const u8{ "Bc5\t4\t1\tapp\tD2\t1\t1\t1\t0", "Bc5\t2\t1\tapp\tD2\t1\t1\t1\t0", "Bc5\t1\t1\tapp\tD2\t1\t1\t4\t0", "Bc5\t1\t1\tapp\tD3\t1\t4\t1\t0" }) |text| {
        try testing.expect(textureUnsupported(try parseTexture((4 << 32) | 4, text), 0, all) != null);
    }
    // Without the feature this format can still be sampled.
    const hdr = try parseTexture((4 << 32) | 4, "Rg11b10Float\t1\t1\tapp\tD2\t1\t1\t1\t0");
    try testing.expect(textureUnsupported(hdr, 64, .{}) == null);
    const drawn = try parseTexture((4 << 32) | 4, "Rg11b10Float\t5\t1\tapp\tD2\t1\t1\t4\t0");
    try testing.expect(textureUnsupported(drawn, 0, .{}) != null and textureUnsupported(drawn, 0, all) == null);

    const f = try parseTexture(0, "Screen\t4\t1\tsurface 6\tD2\t1\t1\t4\t0\t6 0.5");
    try testing.expectEqualStrings("Rgba8", f.info().name);
    try testing.expectEqual(Follow{ .surface = 6, .scale = 0.5 }, f.follow.?);
    try testing.expect(f.follow.?.size(9) == 4 and f.follow.?.size(1) == 1);
    try testing.expectEqual(@as(u32, 28), (Follow{ .surface = 6, .scale = 0.29 }).size(100));
    try testing.expectEqual(@as(u32, std.math.maxInt(u32)), (Follow{ .surface = 6, .scale = 1e30 }).size(100));
    try testing.expectError(error.BadTexture, parseTexture((4 << 32) | 4, "Screen\t4\t1\tapp\tD2\t1\t1\t1\t0"));
    for ([_][]const u8{ "6", "6 0", "6 -1", "6 nan", "6 inf", "x 1" }) |tail| {
        var buf: [96]u8 = undefined;
        const text = try std.fmt.bufPrint(&buf, "Rgba8\t4\t1\tsurface 6\tD2\t1\t1\t1\t0\t{s}", .{tail});
        try testing.expectError(error.BadTexture, parseTexture(0, text));
    }
}

test "kind 145: where an upload goes" {
    try testing.expectEqual(Into{ .range = .{ .buffer = 7, .at = 0x1_0000_0004 } }, try parseInto("range 7 4294967300"));
    try testing.expectEqual(Into{ .levels = .{ .texture = 7, .layer = 1, .first = 2, .count = 3 } }, try parseInto("levels 7 1 2 3"));
    try testing.expectEqual(Into{ .rect = .{ .texture = 7, .layer = 1, .x = 2, .y = 3, .w = 4, .h = 5, .mips = true } }, try parseInto("rect 7 1 2 3 4 5 1"));
    try testing.expectEqual(Into{ .rect = .{ .texture = 7, .layer = 1, .x = 2, .y = 3, .w = 4, .h = 5, .mips = false, .level = 9 } }, try parseInto("rect 7 1 2 3 4 5 0 9"));
    try testing.expectEqual(Into{ .about = 7 }, try parseInto("about 7"));
    for ([_][]const u8{ "", "range 7", "levels 7 1 2", "rect 7 1 2 3 4 5", "rect 7 1 2 3 4 5 0 9 9", "about", "about 7 7", "levels 4294967296 1 2 3", "range x 0" }) |bad| try testing.expectError(error.BadInto, parseInto(bad));
}

test "kind 134: the shapes of a body and the new words of a shape" {
    var s: Shapes = .{ .body = &[_]u8{ 2, 0, 0, 0, 1, 0, 0, 0 } ++ "abc" ++ [_]u8{ 0, 0, 0, 0, 2, 0, 0, 0 } ++ "de" };
    const a = (try s.next()).?;
    try testing.expect(std.mem.eql(u8, a.source, "ab") and std.mem.eql(u8, a.text, "c"));
    const b = (try s.next()).?;
    try testing.expect(b.source.len == 0 and std.mem.eql(u8, b.text, "de"));
    try testing.expect(try s.next() == null);
    for ([_][]const u8{ &.{ 1, 0, 0 }, &.{ 1, 0, 0, 0, 0, 0, 0, 0 }, &.{ 255, 255, 255, 255, 255, 255, 255, 255, 0 } }) |bad| {
        var x: Shapes = .{ .body = bad };
        try testing.expectError(error.BadShape, x.next());
    }

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const n = try parseShape(arena.allocator(), "vertex\tvs\nfragment\tfs\ndepth\tGreaterEqual\t0\nsamples\t4\nbias\t-2\t1.5\nbuffer\t8\tPerVertex\t0:I16x4Norm:0\ntarget\tRg11b10Float\tPremultiplied\ngroup\nslot\t0\tFragment\tTexture2dArray\nslot\t1\tFragment\tTextureDepth\nslot\t2\tFragment\tCompareSampler\ngroup\ngroup\nslot\t0\tBoth\tStorage\t4");
    try testing.expect(n.samples == 4 and n.bias.constant == -2 and n.bias.slope == 1.5 and n.depth.?.compare == .GreaterEqual);
    try testing.expect(n.targets[0].format == .Rg11b10Float and n.targets[0].blend == .Premultiplied);
    try testing.expect(n.groups[0][0].kind == .Texture2dArray and n.groups[0][1].kind == .TextureDepth and n.groups[0][2].kind == .CompareSampler);
    try testing.expect(n.groups.len == 3 and n.groups[1].len == 0);
    try testing.expect((try parseShape(arena.allocator(), "vertex\tvs\nfragment\t")).fragment.len == 0);
    try testing.expectError(error.BadShape, parseShape(arena.allocator(), "fragment\t\ntarget\tRgba8\tReplace"));
    try testing.expectError(error.BadShape, parseShape(arena.allocator(), "bias\t1"));
}

test "halve: the mean of 2 by 2 texels, clamped at the edge, sRGB in linear light" {
    const gpa = testing.allocator;
    const a = try halve(gpa, &.{ 0, 100, 200, 100 }, 2, 2, 1, false, 1, false);
    defer gpa.free(a);
    try testing.expectEqualSlices(u8, &.{100}, a);
    // A 3 by 1 row: the edge texel is not read twice over; the last column is left out.
    const b = try halve(gpa, &.{ 10, 30, 90 }, 3, 1, 1, false, 1, false);
    defer gpa.free(b);
    try testing.expectEqualSlices(u8, &.{20}, b);
    // Two layers stay two layers.
    const c = try halve(gpa, &.{ 4, 4, 4, 4, 8, 8, 8, 8 }, 2, 2, 2, false, 1, false);
    defer gpa.free(c);
    try testing.expectEqualSlices(u8, &.{ 4, 8 }, c);
    // A volume of depth 2 becomes depth 1.
    const v = try halve(gpa, &.{ 0, 0, 0, 0, 8, 8, 8, 8 }, 2, 2, 2, true, 1, false);
    defer gpa.free(v);
    try testing.expectEqualSlices(u8, &.{4}, v);
    // sRGB: black and white give 188 (linear 0.5), not 128; alpha stays linear.
    const s = try halve(gpa, &.{ 0, 0, 0, 0, 255, 255, 255, 255, 0, 0, 0, 0, 255, 255, 255, 255 }, 2, 2, 1, false, 4, true);
    defer gpa.free(s);
    try testing.expectEqualSlices(u8, &.{ 188, 188, 188, 128 }, s);
}

test "kinds 132, 134 and 135: the texts" {
    const sm = parseSampler("Linear\tRepeat\tMirror\tClamp\tLess\t4\t1\t8\tmark");
    try testing.expect(sm.linear and sm.wrap[0] == .Repeat and sm.wrap[1] == .Mirror and sm.wrap[2] == .Clamp);
    try testing.expect(sm.compare.? == .Less and sm.anisotropy == 4 and sm.lod_min == 1 and sm.lod_max == 8);
    try testing.expect(parseSampler("Nearest\t\t\t\t\t\t\t").compare == null);

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const s = try parseShape(a, "vertex\tvs\nfragment\tfs\ntopology\tLines\ncull\tBack\ndepth\tLess\t1\nbuffer\t20\tPerInstance\t0:F32x3:0,1:U8x4Norm:12\nbuffer\t4\tPerVertex\t\ntarget\tScreen\tAlpha\ngroup\nslot\t0\tVertex\tUniform\t64\t1\nslot\t2\tFragment\tSampler\ngroup\nslot\t1\tBoth\tStorage\t16");
    try testing.expectEqualStrings("vs", s.vertex);
    try testing.expectEqualStrings("fs", s.fragment);
    try testing.expect(s.topology == .Lines and s.cull == .Back and s.depth.?.compare == .Less and s.depth.?.write);
    try testing.expect(s.buffers.len == 2 and s.buffers[0].stride == 20 and s.buffers[0].instanced and !s.buffers[1].instanced);
    try testing.expect(s.buffers[0].attributes[1].offset == 12 and s.buffers[0].attributes[1].format == .U8x4Norm and s.buffers[1].attributes.len == 0);
    try testing.expect(s.targets[0].format == .Screen and s.targets[0].blend == .Alpha);
    try testing.expect(s.groups.len == 2 and s.groups[0].len == 2 and s.groups[1].len == 1);
    try testing.expect(s.groups[0][0].dynamic and s.groups[0][0].min_size == 64 and !s.groups[1][0].dynamic);
    try testing.expect((try parseShape(a, "depth\tNoDepth")).depth == null);
    try testing.expectError(error.BadShape, parseShape(a, "slot\t0\tVertex\tSampler"));
    try testing.expectError(error.BadShape, parseShape(a, "buffer\t4\tPerVertex\t0:F64:0"));
    try testing.expectError(error.BadShape, parseShape(a, "nope"));

    const b = parseBound("Buf\t7\t256\t16").?;
    try testing.expect(b.kind == .Buf and b.id == 7 and b.offset == 256 and b.size == 16);
    try testing.expect(parseBound("Tex\t3").?.kind == .Tex);
    try testing.expect(parseBound("Nope\t3") == null);
}

test {
    // The cache of the replay has no build step of its own: its tests run with these.
    _ = @import("bindcache.zig");
}
