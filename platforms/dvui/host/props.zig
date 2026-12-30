//! Props of the desktop tree (docs/gpu/DESIGN.md 6.10, round2-ui.md 2.2 and 3.3; phase 7):
//! the parsed `Style` of a node and the name table that parses the wire values of
//! `packages/dvui/Dvui.roc` (sizes `"120" | "fill" | "fit"`, colors `"#rrggbbaa" |
//! "@token" | ""` (`""`: none), `pad` one number or `"l t r b"`, `anchor` `"gx gy"`,
//! `weight` `"400" | "700"`, flags present as `""`, state props
//! `hover:`/`pressed:`/`focused:`/`disabled:` + `bg`, `fg` or `border`).
//!
//! A static prop is parsed once at clone; a hole only when its cell changed. An
//! unknown name or an unparsable value is a check line, never a crash. Strings in the
//! style (title, tooltip, ...) are slices of the attribute's bytes: static values live
//! in the template ops (for the whole run); a hole's cell is parsed again whenever it
//! changes, so its slice is refreshed with it. Colors keep their token: the walk
//! resolves tokens against the window's theme (phase 9).
//!
//! The live widget state (`value`, `selected`, `checked`, `disabled`) is not here: the
//! tree keeps it in the node (`Node.flags`, the `value` cell). `id` and `class` are
//! identity (tests, DVUI tag), not style.
const std = @import("std");

/// `pct`: percent of the parent's content size (batch 3B).
pub const Size = union(enum) { fit, fill, px: f32, pct: f32 };
pub const Color = union(enum) { none, rgba: [4]u8, token: []const u8 };
pub const Align = enum { start, center, end, stretch };
pub const Justify = enum { start, center, end, between, evenly };
pub const Wrap = enum { clip, ellipsis, words };
pub const Axis = enum { y, x, xy };
pub const Border = struct { px: f32, color: Color };
/// `spread` (CSS M2): grows the shadow on every side (DVUI's negative `shrink`).
pub const Shadow = struct { x: f32, y: f32, blur: f32, color: Color, spread: f32 = 0 };
/// Batch 3B: `radius`, `shadow` and `opacity` too (paint only, no relayout).
pub const StateProps = struct { bg: Color = .none, fg: Color = .none, border: ?Border = null, radius: ?f32 = null, shadow: ?Shadow = null, opacity: ?f32 = null };
/// The pointer over a node (`cursor`, batch 2B).
pub const Cursor = enum { default, pointer, text, move, not_allowed, wait, crosshair };
/// A window's layout engine (`auto`: CSS, or DVUI's under `BOINK_LAYOUT=dvui`; `dvui` is deprecated).
pub const LayoutMode = enum { auto, css, dvui };

/// Where a popover opens next to its anchor (batch 2A).
pub const Placement = enum { below, above, start, end };

pub const Style = struct {
    width: Size = .fit,
    height: Size = .fit,
    min: [2]?f32 = .{ null, null },
    max: [2]?f32 = .{ null, null },
    pad: [4]f32 = .{ 0, 0, 0, 0 },
    gap: f32 = 0,
    align_items: ?Align = null,
    align_self: ?Align = null,
    justify: Justify = .start,
    equal: bool = false,
    anchor: ?[2]f32 = null,
    cols: u16 = 0,
    axis: Axis = .y,
    bg: Color = .none,
    fg: Color = .none,
    border: ?Border = null,
    radius: ?f32 = null,
    shadow: ?Shadow = null,
    opacity: f32 = 100,
    font: ?[]const u8 = null,
    font_size: ?f32 = null,
    /// null: inherited; `weight` sets it either way.
    bold: ?bool = null,
    italic: bool = false,
    wrap: Wrap = .ellipsis,
    selectable: bool = false,
    hover: StateProps = .{},
    pressed: StateProps = .{},
    focused: StateProps = .{},
    /// Applied while the node is disabled (`disabled_of`), over the other states.
    disabled: StateProps = .{},
    tooltip: ?[]const u8 = null,
    placeholder: ?[]const u8 = null,
    password: bool = false,
    tab_index: ?u16 = null,
    autofocus: bool = false,
    /// The field is invalid (`invalid="true"`, the form wiring): the error border.
    invalid: bool = false,
    /// `maxlength`: the most characters the user can type into a text input (0: no limit).
    max_len: u32 = 0,
    /// A `button` with `submit`: a click also sends `submit` to the `form` around it.
    submit: bool = false,
    lo: f64 = 0,
    hi: f64 = 1,
    step: ?f64 = null,
    src: ?[]const u8 = null,
    icon: ?[]const u8 = null,
    key: ?[]const u8 = null,
    title: ?[]const u8 = null,
    size: ?[2]f32 = null,
    min_size: ?[2]f32 = null,
    /// `Dvui.latency` of the main window: the frame latency of the window surfaces of the
    /// GPU host, 1 (`low`) or 2 (`smooth`). Read one time, at start (loop.zig).
    latency: u8 = 1,
    /// `name=color;...` as written; the walk builds the window's `dvui.Theme` from it.
    theme: ?[]const u8 = null,
    /// Batch 2A: a popover's or an expander's open state from the model (null: host state).
    open: ?bool = null,
    placement: Placement = .below,
    /// The key hint of a menu item.
    accel: ?[]const u8 = null,
    /// A progress bar's value, 0 to 1.
    fraction: f32 = 0,
    /// `family\tpath` or `family\tpath\tbold|italic|bold_italic` (the walk reads every
    /// `font_face` attribute of a window, `windows.zig`).
    font_face: ?[]const u8 = null,
    /// Batch 2B. The dark theme of `theme_auto`: used instead of `theme` while the
    /// system prefers dark.
    theme_dark: ?[]const u8 = null,
    /// `text_align`: the label's text in its rect, 0 left, 0.5 center, 1 right.
    text_align: f32 = 0,
    cursor: ?Cursor = null,
    // Batch 3B.
    /// `grid_cols`, `table`: one size per column ("120 fill fit 50%").
    col_sizes: ?[]const u8 = null,
    /// A canvas's shapes, one per line (Dvui.roc `shape_wire`).
    shapes: []const u8 = "",
    /// A plot's series, one per line (`color\tlabel\tx y x y ...`).
    series: []const u8 = "",
    /// A canvas's GPU surface name (core `GpuDevice.surface!`): its picture is drawn under the shapes.
    gpu: []const u8 = "",
    /// The accessible name (`Options.label`) and the test locator `name "..."`.
    a11y: ?[]const u8 = null,
    /// A `field`'s caption: the accessible name of its first focusable widget.
    caption: ?[]const u8 = null,
    fit: Fit = .contain,
    line_height: ?f32 = null,
    /// A text input's suggestions, one per line (`suggest_of`).
    suggest: ?[]const u8 = null,
    /// The texts of a `code_editor` (editwire.zig).
    spans: ?[]const u8 = null,
    marks: ?[]const u8 = null,
    selection: ?[]const u8 = null,
    // Desktop: subscriptions, widgets 3.
    /// `transition`: color and opacity changes of the node move to their new value over
    /// this many ms (0: at once). On `animate`, `expander` and `dialog`: the enter duration.
    transition: f32 = 0,
    /// `animate`: how the children enter.
    motion: Motion = .fade,
    /// `tree_row`: the depth (0 for a root) and whether it has children.
    depth: u16 = 0,
    branch: bool = false,
    /// `tree_view`: the expanded keys, one per line, when the model owns them (`expanded_of`).
    expanded: ?[]const u8 = null,
    /// `tree_view`: logical px per depth level (null: 16). `code_editor`: the spaces that Tab
    /// inserts (0 or null: a tab).
    indent: ?f32 = null,
    /// `color_picker`: an alpha slider and alpha in the hex entry.
    alpha: bool = false,
    /// `table`: the x alignment of each column ("start center end ...").
    col_align: ?[]const u8 = null,
    /// `table`: the user can drag the column borders (host-owned widths unless `col_widths`).
    resizable: bool = false,
    /// `table`: the column widths from the model (`column_widths`), "120 0 80" (0: as sized).
    col_widths: ?[]const u8 = null,
    // CSS M1 (`style.zig`): set only by the cascade; the typed props never touch them.
    /// `display: none`: not walked, out of layout.
    css_display_none: bool = false,
    /// `visibility: hidden`: laid out, not drawn (alpha 0).
    css_hidden: bool = false,
    /// `flex-direction` (`display: block` on a row: a column): the box's direction.
    flex_dir: ?FlexDir = null,
    /// `padding` was set, even to 0 (a typed `pad(0)` keeps the widget's own padding).
    pad_explicit: bool = false,
    /// Per-corner radii (top left, top right, bottom right, bottom left) when they differ.
    radii: ?[4]f32 = null,
    /// `text-decoration-line`.
    decoration: Decoration = .none,
    /// CSS M2: `accent-color`, the fill of a checked checkbox or radio.
    accent: Color = .none,
    /// CSS M3: `layout` on a window: Taffy (`css`) or DVUI's own layout.
    layout: LayoutMode = .auto,
};

/// The main axis of a container set by CSS.
pub const FlexDir = enum { row, column };

/// `text-decoration-line` as DVUI draws it.
pub const Decoration = enum { none, underline, strike };

/// How an `animate` node's children enter (widgets 3).
pub const Motion = enum { fade, vertical, horizontal };

/// How an image fills its box (batch 3B).
pub const Fit = enum { contain, cover, fill, none };

/// What a prop change invalidates.
pub const Dirty = packed struct(u8) {
    layout: bool = false,
    paint: bool = false,
    state: bool = false,
    _: u5 = 0,

    pub fn any(d: Dirty) bool {
        return d.layout or d.paint or d.state;
    }
    pub fn merge(a: Dirty, b: Dirty) Dirty {
        return .{ .layout = a.layout or b.layout, .paint = a.paint or b.paint, .state = a.state or b.state };
    }
};

const L = Dirty{ .layout = true, .paint = true };
const P = Dirty{ .paint = true };
const N = Dirty{};

pub const Result = union(enum) { ok: Dirty, unknown, bad };

// ---------------------------------------------------------------- parsers

fn num(s: []const u8) ?f32 {
    return std.fmt.parseFloat(f32, std.mem.trim(u8, s, " ")) catch null;
}

fn num64(s: []const u8) ?f64 {
    return std.fmt.parseFloat(f64, std.mem.trim(u8, s, " ")) catch null;
}

pub fn size(s: []const u8) ?Size {
    if (std.mem.eql(u8, s, "fill")) return .fill;
    if (std.mem.eql(u8, s, "fit")) return .fit;
    if (s.len > 1 and s[s.len - 1] == '%') {
        const p = num(s[0 .. s.len - 1]) orelse return null;
        return if (p >= 0 and p <= 100) .{ .pct = p } else null;
    }
    const v = num(s) orelse return null;
    return if (v >= 0) .{ .px = v } else null;
}

fn hexByte(s: []const u8) ?u8 {
    return std.fmt.parseInt(u8, s, 16) catch null;
}

/// `""` is no color (`Color.Default` in Dvui): a hole that goes back to the default.
pub fn color(s: []const u8) ?Color {
    if (s.len == 0) return .none;
    if (s.len > 1 and s[0] == '@') return .{ .token = s[1..] };
    if (s.len != 9 or s[0] != '#') return null;
    var c: [4]u8 = undefined;
    for (0..4) |k| c[k] = hexByte(s[1 + 2 * k ..][0..2]) orelse return null;
    return .{ .rgba = c };
}

/// Up to `out.len` numbers split by spaces; how many.
fn nums(s: []const u8, out: []f32) ?usize {
    var it = std.mem.tokenizeScalar(u8, s, ' ');
    var n: usize = 0;
    while (it.next()) |w| {
        if (n == out.len) return null;
        out[n] = num(w) orelse return null;
        n += 1;
    }
    return n;
}

fn pair(s: []const u8) ?[2]f32 {
    var v: [2]f32 = undefined;
    return if ((nums(s, &v) orelse return null) == 2) v else null;
}

fn alignOf(s: []const u8) ?Align {
    return std.meta.stringToEnum(Align, s);
}

/// `px color` (`border`).
fn border(s: []const u8) ?Border {
    const sp = std.mem.indexOfScalar(u8, s, ' ') orelse return null;
    return .{ .px = num(s[0..sp]) orelse return null, .color = color(s[sp + 1 ..]) orelse return null };
}

/// `x y blur color` (`shadow`).
fn shadow(v: []const u8) ?Shadow {
    var it = std.mem.splitScalar(u8, v, ' ');
    var p: [3]f32 = undefined;
    for (&p) |*x| x.* = num(it.next() orelse return null) orelse return null;
    return .{ .x = p[0], .y = p[1], .blur = p[2], .color = color(it.rest()) orelse return null };
}

fn opacityOf(v: []const u8) ?f32 {
    const o = num(v) orelse return null;
    return if (o < 0 or o > 100) null else o;
}

fn flag(s: []const u8) ?bool {
    return if (s.len == 0) true else null;
}

/// The face of a `font_face` file: `{ bold, italic }` (batch 2B).
pub fn fontVariant(s: []const u8) ?[2]bool {
    if (std.mem.eql(u8, s, "regular")) return .{ false, false };
    if (std.mem.eql(u8, s, "bold")) return .{ true, false };
    if (std.mem.eql(u8, s, "italic")) return .{ false, true };
    if (std.mem.eql(u8, s, "bold_italic")) return .{ true, true };
    return null;
}

fn theme(s: []const u8) bool {
    var it = std.mem.splitScalar(u8, s, ';');
    while (it.next()) |entry| {
        if (entry.len == 0) continue;
        const eq = std.mem.indexOfScalar(u8, entry, '=') orelse return false;
        if (eq == 0 or color(entry[eq + 1 ..]) == null) return false;
    }
    return true;
}

// ---------------------------------------------------------------- the table

/// Parse `value` into the field of prop `name`. The style is unchanged on `.bad`.
pub fn apply(st: *Style, name: []const u8, value: []const u8) Result {
    if (std.mem.indexOfScalar(u8, name, ':')) |colon| return applyState(st, name[0..colon], name[colon + 1 ..], value);
    const Fn = *const fn (*Style, []const u8) ?Dirty;
    const table = comptime std.StaticStringMap(Fn).initComptime(.{
        .{ "id", struct {
            fn f(_: *Style, _: []const u8) ?Dirty {
                return N;
            }
        }.f },
        // ST1b: a file button (`Dvui.file_button`): its click opens the file chooser (walk.zig).
        .{ "picks", struct {
            fn f(_: *Style, v: []const u8) ?Dirty {
                return if (std.mem.eql(u8, v, "many")) N else null;
            }
        }.f },
        .{ "class", struct {
            fn f(_: *Style, _: []const u8) ?Dirty {
                return N;
            }
        }.f },
        // CSS M1: inline CSS and a window's stylesheets (the cascade reads them, `style.zig`).
        .{ "css", struct {
            fn f(_: *Style, _: []const u8) ?Dirty {
                return N;
            }
        }.f },
        .{ "stylesheet", struct {
            fn f(_: *Style, _: []const u8) ?Dirty {
                return N;
            }
        }.f },
        .{ "width", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.width = size(v) orelse return null;
                return L;
            }
        }.f },
        .{ "height", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.height = size(v) orelse return null;
                return L;
            }
        }.f },
        .{ "min_width", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.min[0] = num(v) orelse return null;
                return L;
            }
        }.f },
        .{ "min_height", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.min[1] = num(v) orelse return null;
                return L;
            }
        }.f },
        .{ "max_width", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.max[0] = num(v) orelse return null;
                return L;
            }
        }.f },
        .{ "max_height", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.max[1] = num(v) orelse return null;
                return L;
            }
        }.f },
        .{ "pad", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                var p: [4]f32 = undefined;
                switch (nums(v, &p) orelse return null) {
                    1 => s.pad = .{ p[0], p[0], p[0], p[0] },
                    4 => s.pad = p,
                    else => return null,
                }
                return L;
            }
        }.f },
        .{ "gap", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.gap = num(v) orelse return null;
                return L;
            }
        }.f },
        .{ "align", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.align_items = alignOf(v) orelse return null;
                return L;
            }
        }.f },
        .{ "align_self", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.align_self = alignOf(v) orelse return null;
                return L;
            }
        }.f },
        .{ "justify", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.justify = std.meta.stringToEnum(Justify, v) orelse return null;
                return L;
            }
        }.f },
        .{ "equal", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.equal = flag(v) orelse return null;
                return L;
            }
        }.f },
        .{ "anchor", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.anchor = pair(v) orelse return null;
                return L;
            }
        }.f },
        .{ "cols", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.cols = std.fmt.parseInt(u16, v, 10) catch return null;
                return L;
            }
        }.f },
        .{ "axis", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.axis = std.meta.stringToEnum(Axis, v) orelse return null;
                return L;
            }
        }.f },
        .{ "bg", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.bg = color(v) orelse return null;
                return P;
            }
        }.f },
        .{ "fg", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.fg = color(v) orelse return null;
                return P;
            }
        }.f },
        .{ "border", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.border = border(v) orelse return null;
                return L;
            }
        }.f },
        .{ "radius", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.radius = num(v) orelse return null;
                return P;
            }
        }.f },
        .{ "shadow", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.shadow = shadow(v) orelse return null;
                return P;
            }
        }.f },
        .{ "opacity", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.opacity = opacityOf(v) orelse return null;
                return P;
            }
        }.f },
        .{
            "font",
            struct {
                fn f(s: *Style, v: []const u8) ?Dirty {
                    // DVUI keeps a family name in a fixed array (`Font.NAME_MAX_LEN`).
                    if (v.len == 0 or v.len >= 50) return null;
                    s.font = v;
                    return L;
                }
            }.f,
        },
        .{ "font_size", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.font_size = num(v) orelse return null;
                return L;
            }
        }.f },
        .{ "weight", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.bold = if (std.mem.eql(u8, v, "700")) true else if (std.mem.eql(u8, v, "400")) false else return null;
                return L;
            }
        }.f },
        .{ "italic", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.italic = flag(v) orelse return null;
                return L;
            }
        }.f },
        .{ "wrap", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.wrap = std.meta.stringToEnum(Wrap, v) orelse return null;
                return L;
            }
        }.f },
        .{ "selectable", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.selectable = flag(v) orelse return null;
                return L;
            }
        }.f },
        .{ "tooltip", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.tooltip = v;
                return P;
            }
        }.f },
        .{ "placeholder", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.placeholder = v;
                return P;
            }
        }.f },
        .{ "password", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.password = flag(v) orelse return null;
                return P;
            }
        }.f },
        .{ "tab_index", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.tab_index = std.fmt.parseInt(u16, v, 10) catch return null;
                return N;
            }
        }.f },
        .{ "autofocus", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.autofocus = flag(v) orelse return null;
                return N;
            }
        }.f },
        .{ "invalid", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.invalid = if (std.mem.eql(u8, v, "true")) true else if (std.mem.eql(u8, v, "false")) false else return null;
                return P;
            }
        }.f },
        .{
            "maxlength",
            struct {
                fn f(s: *Style, v: []const u8) ?Dirty {
                    // "": no limit (the form wiring's value for a field with no `max_len`).
                    s.max_len = if (v.len == 0) 0 else std.fmt.parseInt(u32, v, 10) catch return null;
                    return N;
                }
            }.f,
        },
        .{ "submit", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.submit = flag(v) orelse return null;
                return N;
            }
        }.f },
        .{ "min", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.lo = num64(v) orelse return null;
                return P;
            }
        }.f },
        .{ "max", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.hi = num64(v) orelse return null;
                return P;
            }
        }.f },
        .{ "step", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.step = num64(v) orelse return null;
                return N;
            }
        }.f },
        .{ "src", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.src = v;
                return L;
            }
        }.f },
        .{ "name", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.icon = v;
                return L;
            }
        }.f },
        .{ "key", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.key = v;
                return N;
            }
        }.f },
        .{ "title", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.title = v;
                return P;
            }
        }.f },
        .{ "size", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.size = pair(v) orelse return null;
                return L;
            }
        }.f },
        .{ "min_size", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.min_size = pair(v) orelse return null;
                return L;
            }
        }.f },
        .{ "latency", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.latency = if (std.mem.eql(u8, v, "low")) 1 else if (std.mem.eql(u8, v, "smooth")) 2 else return null;
                return P;
            }
        }.f },
        .{ "theme", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                if (!theme(v)) return null;
                s.theme = v;
                return L;
            }
        }.f },
        .{ "font_face", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                const tab = std.mem.indexOfScalar(u8, v, '\t') orelse return null;
                if (tab == 0 or tab >= 50 or tab + 1 == v.len) return null;
                if (std.mem.indexOfScalarPos(u8, v, tab + 1, '\t')) |t2| {
                    if (fontVariant(v[t2 + 1 ..]) == null or t2 == tab + 1) return null;
                }
                s.font_face = v;
                return L;
            }
        }.f },
        .{ "theme_dark", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                if (!theme(v)) return null;
                s.theme_dark = v;
                return L;
            }
        }.f },
        .{ "text_align", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.text_align = if (std.mem.eql(u8, v, "left")) 0 else if (std.mem.eql(u8, v, "center")) 0.5 else if (std.mem.eql(u8, v, "right")) 1 else return null;
                return P;
            }
        }.f },
        .{ "cursor", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.cursor = std.meta.stringToEnum(Cursor, v) orelse return null;
                return N;
            }
        }.f },
        // Batch 3B.
        .{ "col_sizes", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                var it = std.mem.tokenizeScalar(u8, v, ' ');
                var n: usize = 0;
                while (it.next()) |x| : (n += 1) _ = size(x) orelse return null;
                if (n == 0) return null;
                s.col_sizes = v;
                return L;
            }
        }.f },
        .{ "shapes", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.shapes = v;
                return P;
            }
        }.f },
        .{ "series", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.series = v;
                return P;
            }
        }.f },
        .{ "gpu", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.gpu = v;
                return P;
            }
        }.f },
        // `<canvas data-gpu="name">` of an html view.
        .{ "data-gpu", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.gpu = v;
                return P;
            }
        }.f },
        .{ "a11y", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.a11y = v;
                return N;
            }
        }.f },
        .{ "caption", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.caption = v;
                return N;
            }
        }.f },
        .{ "fit", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.fit = std.meta.stringToEnum(Fit, v) orelse return null;
                return L;
            }
        }.f },
        .{ "line_height", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                const x = num(v) orelse return null;
                if (!(x > 0 and x <= 10)) return null;
                s.line_height = x;
                return L;
            }
        }.f },
        .{ "suggest", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.suggest = v;
                return P;
            }
        }.f },
        .{ "spans", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.spans = v;
                return P;
            }
        }.f },
        .{ "marks", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.marks = v;
                return P;
            }
        }.f },
        .{ "selection", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.selection = v;
                return P;
            }
        }.f },
        // Widgets 3.
        .{ "transition", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                const x = num(v) orelse return null;
                if (!(x >= 0 and x <= 10_000)) return null;
                s.transition = x;
                return N;
            }
        }.f },
        .{ "motion", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.motion = std.meta.stringToEnum(Motion, v) orelse return null;
                return N;
            }
        }.f },
        .{ "depth", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.depth = std.fmt.parseInt(u16, v, 10) catch return null;
                return L;
            }
        }.f },
        .{ "branch", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.branch = if (std.mem.eql(u8, v, "true")) true else if (std.mem.eql(u8, v, "false")) false else return null;
                return P;
            }
        }.f },
        .{ "expanded", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.expanded = v;
                return L;
            }
        }.f },
        .{ "indent", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.indent = num(v) orelse return null;
                return L;
            }
        }.f },
        .{ "alpha", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.alpha = flag(v) orelse return null;
                return L;
            }
        }.f },
        .{ "col_align", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                var it = std.mem.tokenizeScalar(u8, v, ' ');
                while (it.next()) |x| _ = std.meta.stringToEnum(Align, x) orelse return null;
                s.col_align = v;
                return L;
            }
        }.f },
        .{ "resizable", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.resizable = flag(v) orelse return null;
                return L;
            }
        }.f },
        .{ "col_widths", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                var it = std.mem.tokenizeScalar(u8, v, ' ');
                while (it.next()) |x| _ = num(x) orelse return null;
                s.col_widths = v;
                return L;
            }
        }.f },
        // Batch 2A.
        .{ "open", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.open = if (std.mem.eql(u8, v, "true")) true else if (std.mem.eql(u8, v, "false")) false else return null;
                return P;
            }
        }.f },
        .{ "placement", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.placement = std.meta.stringToEnum(Placement, v) orelse return null;
                return P;
            }
        }.f },
        .{ "accel", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.accel = v;
                return L;
            }
        }.f },
        .{ "fraction", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                const x = num(v) orelse return null;
                if (!(x >= 0 and x <= 1)) return null;
                s.fraction = x;
                return P;
            }
        }.f },
        // CSS M3: a window's layout engine.
        .{ "layout", struct {
            fn f(s: *Style, v: []const u8) ?Dirty {
                s.layout = std.meta.stringToEnum(LayoutMode, v) orelse return null;
                return L;
            }
        }.f },
    });
    const f = table.get(name) orelse return .unknown;
    return if (f(st, value)) |d| .{ .ok = d } else .bad;
}

fn applyState(st: *Style, state: []const u8, name: []const u8, value: []const u8) Result {
    const sp: *StateProps = if (std.mem.eql(u8, state, "hover")) &st.hover else if (std.mem.eql(u8, state, "pressed")) &st.pressed else if (std.mem.eql(u8, state, "focused")) &st.focused else if (std.mem.eql(u8, state, "disabled")) &st.disabled else return .unknown;
    if (std.mem.eql(u8, name, "bg")) {
        sp.bg = color(value) orelse return .bad;
    } else if (std.mem.eql(u8, name, "fg")) {
        sp.fg = color(value) orelse return .bad;
    } else if (std.mem.eql(u8, name, "border")) {
        sp.border = border(value) orelse return .bad;
    } else if (std.mem.eql(u8, name, "radius")) {
        sp.radius = num(value) orelse return .bad;
    } else if (std.mem.eql(u8, name, "shadow")) {
        sp.shadow = shadow(value) orelse return .bad;
    } else if (std.mem.eql(u8, name, "opacity")) {
        sp.opacity = opacityOf(value) orelse return .bad;
    } else return .unknown;
    return .{ .ok = P };
}

/// Names the tree keeps as live widget state, not in the style.
pub fn isState(name: []const u8) bool {
    inline for (.{ "value", "selected", "checked", "disabled" }) |n| {
        if (std.mem.eql(u8, name, n)) return true;
    }
    return false;
}

const tt = std.testing;

test "sizes, colors, pad, state props" {
    var s = Style{};
    try tt.expectEqual(Result{ .ok = L }, apply(&s, "width", "120"));
    try tt.expectEqual(Size{ .px = 120 }, s.width);
    _ = apply(&s, "height", "fill");
    try tt.expectEqual(Size.fill, s.height);
    try tt.expectEqual(Result.bad, apply(&s, "width", "wide"));
    try tt.expectEqual(Size{ .px = 120 }, s.width);
    _ = apply(&s, "bg", "#ff0010ff");
    try tt.expectEqual([4]u8{ 255, 0, 16, 255 }, s.bg.rgba);
    _ = apply(&s, "fg", "@muted");
    try tt.expectEqualStrings("muted", s.fg.token);
    _ = apply(&s, "pad", "8 4 8 4");
    try tt.expectEqual([4]f32{ 8, 4, 8, 4 }, s.pad);
    _ = apply(&s, "pad", "16");
    try tt.expectEqual([4]f32{ 16, 16, 16, 16 }, s.pad);
    try tt.expectEqual(Result{ .ok = P }, apply(&s, "hover:bg", "@primary"));
    try tt.expectEqualStrings("primary", s.hover.bg.token);
    _ = apply(&s, "focused:border", "2 @focus");
    try tt.expectEqual(@as(f32, 2), s.focused.border.?.px);
    // Batch 3B: radius, shadow and opacity in a state.
    try tt.expectEqual(Result{ .ok = P }, apply(&s, "hover:radius", "2"));
    try tt.expectEqual(@as(f32, 2), s.hover.radius.?);
    try tt.expectEqual(Result{ .ok = P }, apply(&s, "pressed:opacity", "60"));
    try tt.expectEqual(Result.unknown, apply(&s, "hover:pad", "2"));
    try tt.expectEqual(Size{ .pct = 50 }, size("50%").?);
    try tt.expect(size("150%") == null);
    try tt.expectEqual(Result{ .ok = P }, apply(&s, "disabled:fg", "@text_muted"));
    try tt.expectEqualStrings("text_muted", s.disabled.fg.token);
    // "" is no color: a `bg_of` hole that returns `Default` clears the fill.
    _ = apply(&s, "bg", "");
    try tt.expectEqual(Color.none, s.bg);
    try tt.expectEqual(Result.bad, apply(&s, "bg", "#12"));
    try tt.expectEqual(Result.unknown, apply(&s, "colour", "#000000ff"));
    _ = apply(&s, "shadow", "-1 2 3 @s");
    try tt.expectEqual(@as(f32, -1), s.shadow.?.x);
    try tt.expectEqual(Result{ .ok = L }, apply(&s, "theme", "text=#000000ff;surface=@x"));
    try tt.expectEqual(Result.bad, apply(&s, "theme", "text=black"));
    _ = apply(&s, "weight", "700");
    try tt.expect(s.bold.?);
    try tt.expectEqual(Result.bad, apply(&s, "font", ""));
    try tt.expectEqual(Result.bad, apply(&s, "font_face", "Hack"));
    try tt.expectEqual(Result.bad, apply(&s, "opacity", "150"));
    try tt.expectEqual(Result.bad, apply(&s, "italic", "yes"));
    try tt.expectEqual(@as(u8, 1), s.latency);
    _ = apply(&s, "latency", "smooth");
    try tt.expectEqual(@as(u8, 2), s.latency);
    _ = apply(&s, "latency", "low");
    try tt.expectEqual(@as(u8, 1), s.latency);
    try tt.expectEqual(Result.bad, apply(&s, "latency", "2"));
    _ = apply(&s, "anchor", "1 0.5");
    try tt.expectEqual([2]f32{ 1, 0.5 }, s.anchor.?);
}

test "every prop name of packages/dvui/Dvui.roc has a parser" {
    // The names `Static(..)`/`Hole(..)` use in Dvui.roc, each with a value as Dvui.roc
    // writes it (phase 9). The live widget state names are the tree's, not the style's.
    const cases = [_][2][]const u8{
        .{ "align", "center" },                          .{ "align_self", "stretch" },      .{ "anchor", "0.5 1" },
        .{ "autofocus", "" },                            .{ "axis", "xy" },                 .{ "bg", "@surface" },
        .{ "border", "2 #000000ff" },                    .{ "class", "a b" },               .{ "cols", "3" },
        .{ "equal", "" },                                .{ "fg", "#010203ff" },            .{ "font", "Vera Sans" },
        .{ "font_face", "Hack\thack/Hack-Regular.ttf" }, .{ "font_size", "14" },            .{ "gap", "4" },
        .{ "height", "fit" },                            .{ "id", "x" },                    .{ "italic", "" },
        .{ "justify", "evenly" },                        .{ "key", "pt" },                  .{ "max", "99" },
        .{ "max_height", "10" },                         .{ "max_width", "10" },            .{ "min", "18" },
        .{ "min_height", "10" },                         .{ "min_size", "320 240" },        .{ "min_width", "10" },
        .{ "name", "check" },                            .{ "opacity", "50" },              .{ "pad", "1 2 3 4" },
        .{ "password", "" },                             .{ "placeholder", "p" },           .{ "radius", "6" },
        .{ "selectable", "" },                           .{ "shadow", "-1 2 3 #00000050" }, .{ "size", "640 480" },
        .{ "src", "a.png" },                             .{ "step", "1" },                  .{ "tab_index", "0" },
        .{ "theme", "text=#000000ff;accent=@primary" },  .{ "title", "T" },                 .{ "tooltip", "t" },
        .{ "weight", "400" },                            .{ "width", "120" },               .{ "wrap", "words" },
        .{ "hover:bg", "@primary" },                     .{ "pressed:fg", "#ffffffff" },    .{ "focused:border", "2 @focus" },
        .{ "disabled:bg", "@control" },                  .{ "bg", "" },
        // Batch 2B.
                            .{ "theme_dark", "text=#ffffffff" },
        .{ "text_align", "center" },                     .{ "cursor", "pointer" },          .{ "font_face", "Hack\thack/Hack-Bold.ttf\tbold" },
        .{ "font", "@mono" },                            .{ "latency", "smooth" },
    };
    // Batch 2A.
    const cases2a = [_][2][]const u8{
        .{ "open", "true" },     .{ "open", "false" },       .{ "placement", "above" },             .{ "accel", "Ctrl+S" },
        .{ "fraction", "0.25" }, .{ "css", "padding: 4px" }, .{ "stylesheet", "row { gap: 2px }" },
    };
    // Batch 3B.
    const cases3b = [_][2][]const u8{
        .{ "col_sizes", "120 fill fit 20%" }, .{ "shapes", "R 1 2 3 4 @primary" }, .{ "series", "-\ta\t0 1" },
        .{ "gpu", "fractal" },                .{ "a11y", "Save" },                 .{ "caption", "Email" },
        .{ "fit", "cover" },                  .{ "line_height", "1.5" },           .{ "suggest", "a\nb" },
        .{ "spans", "020" },                  .{ "marks", "0 1 0 0\n" },           .{ "selection", "0 1" },
        .{ "width", "50%" },                  .{ "hover:shadow", "0 2 4 @text" },  .{ "picks", "many" },
    };
    // Widgets 3.
    const cases3 = [_][2][]const u8{
        .{ "transition", "150" },             .{ "motion", "vertical" }, .{ "depth", "2" },               .{ "branch", "true" },
        .{ "expanded", "a\nb" },              .{ "expanded", "" },       .{ "indent", "12" },             .{ "alpha", "" },
        .{ "col_align", "start end center" }, .{ "resizable", "" },      .{ "col_widths", "120 0 80.5" },
        // Forms.
        .{ "invalid", "true" },
        .{ "invalid", "false" },              .{ "maxlength", "12" },    .{ "maxlength", "" },            .{ "submit", "" },
    };
    for (cases3) |c| {
        var s = Style{};
        try tt.expect(apply(&s, c[0], c[1]) != .unknown and apply(&s, c[0], c[1]) != .bad);
    }
    for (cases3b) |c| {
        var s = Style{};
        try tt.expect(apply(&s, c[0], c[1]) != .unknown and apply(&s, c[0], c[1]) != .bad);
    }
    for (cases2a) |c| {
        var s = Style{};
        try tt.expect(apply(&s, c[0], c[1]) != .unknown and apply(&s, c[0], c[1]) != .bad);
    }
    for (cases) |c| {
        var s = Style{};
        tt.expect(apply(&s, c[0], c[1]) != .unknown and apply(&s, c[0], c[1]) != .bad) catch |e| {
            std.debug.print("prop {s}=\"{s}\" does not parse\n", .{ c[0], c[1] });
            return e;
        };
    }
    for ([_][]const u8{ "value", "selected", "checked", "disabled" }) |n| try tt.expect(isState(n));
}
