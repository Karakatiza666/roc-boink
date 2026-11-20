//! The per-node layout cache (port of taffy/src/tree/cache.rs).
//!
//! One slot for the final layout (`perform_layout`) and 9 slots for measurements
//! (`compute_size`), with a second-chance replacement policy. The cache owns a copy of the
//! out-of-flow candidates of its final-layout entry: `deinit` (or `clear`) frees it.

const std = @import("std");
const Allocator = std.mem.Allocator;
const geo = @import("geometry.zig");
const style = @import("style.zig");
const tree = @import("tree.zig");
const Size = geo.Size;
const AvailableSpace = style.AvailableSpace;
const LayoutInput = tree.LayoutInput;
const LayoutOutput = tree.LayoutOutput;

const cache_size = 9;
const infinity_bits: u32 = @bitCast(std.math.inf(f32));
const neg_infinity_bits: u32 = @bitCast(-std.math.inf(f32));
const sign_bit_1: u64 = 1 << 63;
const sign_bit_2: u64 = 1 << 31;
const both_sign_bits_mask: u64 = sign_bit_1 | sign_bit_2;
const non_sign_bits_mask: u64 = ~both_sign_bits_mask;
const x_axis_value_mask: u64 = @as(u64, std.math.maxInt(u32)) << 32;

fn bits(v: f32) u32 {
    return @bitCast(v);
}
fn optionCacheKey(input: ?f32) u32 {
    return if (input) |v| bits(v) else infinity_bits;
}
fn sizeOptionCacheKey(input: Size(?f32)) u64 {
    return @as(u64, optionCacheKey(input.width)) << 32 | optionCacheKey(input.height);
}
fn availableSpaceCacheKey(input: AvailableSpace) u32 {
    return switch (input) {
        .definite => |v| bits(-v),
        .min_content => neg_infinity_bits,
        .max_content => infinity_bits,
    };
}
fn mixedCacheKey(kd: ?f32, avs: AvailableSpace) u32 {
    return if (kd) |v| bits(v) else availableSpaceCacheKey(avs);
}
fn sizeMixedCacheKey(kd: Size(?f32), avs: Size(AvailableSpace)) u64 {
    return @as(u64, mixedCacheKey(kd.width, avs.width)) << 32 | mixedCacheKey(kd.height, avs.height);
}

const CacheKey = struct {
    kd_available_space: u64,
    parent_size: u64,
    known_dimensions_are_definite: Size(bool),

    fn fromInput(input: *const LayoutInput) CacheKey {
        const extra_bits: u64 = switch (input.axis) {
            .horizontal => sign_bit_1,
            .vertical => sign_bit_2,
            .both => sign_bit_1 | sign_bit_2,
        };
        return .{
            .kd_available_space = sizeMixedCacheKey(input.known_dimensions, input.available_space),
            .parent_size = (sizeOptionCacheKey(input.parent_size) & non_sign_bits_mask) | extra_bits,
            .known_dimensions_are_definite = .{
                .width = input.known_dimensions_are_definite.width or input.known_dimensions.width == null,
                .height = input.known_dimensions_are_definite.height or input.known_dimensions.height == null,
            },
        };
    }
    fn eql(a: CacheKey, b: CacheKey) bool {
        return a.kd_available_space == b.kd_available_space and a.parent_size == b.parent_size and
            a.known_dimensions_are_definite.width == b.known_dimensions_are_definite.width and
            a.known_dimensions_are_definite.height == b.known_dimensions_are_definite.height;
    }
    fn xAxisParentSize(self: CacheKey) u64 {
        return self.parent_size & (x_axis_value_mask & non_sign_bits_mask);
    }
    fn requestedAxisBits(self: CacheKey) u64 {
        return self.parent_size & both_sign_bits_mask;
    }
    fn sizeIsValidFor(self: CacheKey, other: CacheKey) bool {
        const entry_axis = self.requestedAxisBits();
        return entry_axis == both_sign_bits_mask or entry_axis == other.requestedAxisBits();
    }
};

const CacheMode = u8;
fn cacheMode(input: *const LayoutInput) CacheMode {
    var m: u8 = 0;
    if (input.sizing_mode == .inherent_size) m |= 0b001;
    if (input.vertical_margins_are_collapsible.start) m |= 0b010;
    if (input.vertical_margins_are_collapsible.end) m |= 0b100;
    return m;
}

const MeasureEntry = struct { key: CacheKey, content: Size(f32) };
const FinalEntry = struct { key: CacheKey, content: LayoutOutput };

pub const ClearState = enum { cleared, already_empty };

pub const Cache = struct {
    final_layout_entry: ?FinalEntry = null,
    measure_entries: [cache_size]?MeasureEntry = @splat(null),
    recently_used_entries: u16 = 0,
    next_measure_entry: u8 = 0,
    is_empty_: bool = true,
    mode: CacheMode = 0,

    pub const empty: Cache = .{};

    pub fn deinit(self: *Cache, gpa: Allocator) void {
        if (self.final_layout_entry) |*e| e.content.deinit(gpa);
        self.* = .{};
    }

    /// A cached output for `input`, if any. The returned output owns a copy of the candidates.
    pub fn get(self: *Cache, gpa: Allocator, input: *const LayoutInput) tree.Error!?LayoutOutput {
        if (self.mode != cacheMode(input)) return null;
        const key = CacheKey.fromInput(input);
        switch (input.run_mode) {
            .perform_layout => {
                const e = &(self.final_layout_entry orelse return null);
                if (!e.key.eql(key)) return null;
                return try self.final_layout_entry.?.content.clone(gpa);
            },
            .compute_size => {
                for (self.measure_entries, 0..) |maybe, index| {
                    const entry = maybe orelse continue;
                    if (entry.key.kd_available_space == key.kd_available_space and
                        entry.key.known_dimensions_are_definite.width == key.known_dimensions_are_definite.width and
                        entry.key.known_dimensions_are_definite.height == key.known_dimensions_are_definite.height and
                        entry.key.xAxisParentSize() == key.xAxisParentSize() and
                        entry.key.sizeIsValidFor(key))
                    {
                        self.recently_used_entries |= @as(u16, 1) << @intCast(index);
                        return LayoutOutput.fromOuterSize(entry.content);
                    }
                }
                return null;
            },
            .perform_hidden_layout => return null,
        }
    }

    /// Store `output` for `input` (the cache keeps its own copy of the candidates).
    pub fn store(self: *Cache, gpa: Allocator, input: *const LayoutInput, output: *const LayoutOutput) tree.Error!void {
        if (input.run_mode == .perform_hidden_layout) return;
        const mode = cacheMode(input);
        if (self.mode != mode) {
            _ = self.clear(gpa);
            self.mode = mode;
        }
        const key = CacheKey.fromInput(input);
        switch (input.run_mode) {
            .perform_layout => {
                const copy = try output.clone(gpa);
                if (self.final_layout_entry) |*e| e.content.deinit(gpa);
                self.is_empty_ = false;
                self.final_layout_entry = .{ .key = key, .content = copy };
            },
            .compute_size => {
                // Measure entries only keep the size; results with margin-collapse metadata
                // could not be reconstructed from it.
                if (output.margins_can_collapse_through or !output.top_margin.eql(.zero) or !output.bottom_margin.eql(.zero)) return;
                self.is_empty_ = false;
                for (&self.measure_entries, 0..) |*maybe, index| {
                    if (maybe.*) |*e| if (e.key.eql(key)) {
                        e.content = output.size;
                        self.recently_used_entries |= @as(u16, 1) << @intCast(index);
                        return;
                    };
                }
                while (self.recently_used_entries & (@as(u16, 1) << @intCast(self.next_measure_entry)) != 0) {
                    self.recently_used_entries &= ~(@as(u16, 1) << @intCast(self.next_measure_entry));
                    self.next_measure_entry += 1;
                    if (self.next_measure_entry == cache_size) self.next_measure_entry = 0;
                }
                const idx = self.next_measure_entry;
                self.measure_entries[idx] = .{ .key = key, .content = output.size };
                self.recently_used_entries |= @as(u16, 1) << @intCast(idx);
                self.next_measure_entry += 1;
                if (self.next_measure_entry == cache_size) self.next_measure_entry = 0;
            },
            .perform_hidden_layout => {},
        }
    }

    pub fn clear(self: *Cache, gpa: Allocator) ClearState {
        if (self.is_empty_) return .already_empty;
        if (self.final_layout_entry) |*e| e.content.deinit(gpa);
        const mode = self.mode;
        self.* = .{};
        self.mode = mode;
        return .cleared;
    }

    pub fn isEmpty(self: *const Cache) bool {
        if (self.final_layout_entry != null) return false;
        for (self.measure_entries) |e| if (e != null) return false;
        return true;
    }
};

test "cache: second chance and in-place update" {
    const t = std.testing;
    const gpa = t.allocator;
    const mk = struct {
        fn input(width: f32) LayoutInput {
            return .{
                .run_mode = .compute_size,
                .sizing_mode = .inherent_size,
                .axis = .both,
                .known_dimensions = .{ .width = width, .height = null },
                .parent_size = geo.size_none,
                .available_space = style.available_max_content,
            };
        }
        fn output(w: f32) LayoutOutput {
            return LayoutOutput.fromOuterSize(.{ .width = w, .height = w });
        }
    };
    var cache: Cache = .{};
    defer cache.deinit(gpa);
    var i: usize = 0;
    while (i < cache_size) : (i += 1) try cache.store(gpa, &mk.input(@floatFromInt(i)), &mk.output(@floatFromInt(i)));
    try cache.store(gpa, &mk.input(cache_size), &mk.output(cache_size));
    try t.expectEqual(@as(f32, 1), (try cache.get(gpa, &mk.input(1))).?.size.width);
    try cache.store(gpa, &mk.input(cache_size + 1), &mk.output(cache_size + 1));
    try t.expect((try cache.get(gpa, &mk.input(1))) != null);
    try t.expect((try cache.get(gpa, &mk.input(2))) == null);

    var c2: Cache = .{};
    try c2.store(gpa, &mk.input(1), &mk.output(1));
    try c2.store(gpa, &mk.input(2), &mk.output(2));
    try c2.store(gpa, &mk.input(1), &mk.output(3));
    try t.expectEqual(@as(f32, 3), (try c2.get(gpa, &mk.input(1))).?.size.width);
}
