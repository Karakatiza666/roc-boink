//! The frontend schema (docs/BOINK_SCHEMA.md 4, step D2): the vocabulary of a frontend as
//! data. The parser knows the grammar only; gen and the language server read the element,
//! attribute, directive, event and subscription names from here.
//!
//! The `.zon` files live next to their Roc packages (`packages/core/boink.zon`,
//! `packages/html/boink.zon`). build.zig gives each to boink as a module, so boink embeds
//! them at build time (decision O3); `include` is resolved here, at comptime.

const std = @import("std");
const app_pathm = @import("app_path.zig");
const stage = @import("stage.zig");

/// `bind:<name>={p}` on an element: a hole and a handler (docs/BOINK_SCHEMA.md 16). `bind:`
/// is part of the reactivity system (it reads and writes `p`), so its form is built into gen;
/// the table is schema data. An entry with a `tag` is for that element only and wins over
/// the entry without a tag (DVUI: `bind:value` on `slider` sends `change` with an F64); an
/// entry with a `when` wins over the same entry without one (16.9).
pub const Bind = struct {
    name: []const u8,
    /// The element; empty: any element.
    tag: []const u8 = "",
    /// An entry without `tag` is for these elements only, and for custom elements (a `-` in
    /// the name), whose properties boink does not know; empty: any element.
    tags: []const []const u8 = &.{},
    /// A static attribute and its decoded text that the element must have (`type="radio"`;
    /// no text: the attribute with any text, `multiple`); empty: no condition.
    when: Match = .{},
    /// The hole kind; a `refuse` entry has none.
    hole: u8 = 0,
    /// The attribute that the hole writes; empty: `name`.
    prop: []const u8 = "",
    /// The attribute of the element that `value` and `decode` read as `{attr}`: its static
    /// text as a Roc `Str` literal, or its one hole as that expression.
    attr: []const u8 = "",
    /// The hole's Roc expression; `{value}` is the bound path: `boink_str({value})`,
    /// `boink_flag({value})`.
    value: []const u8 = "boink_str({value})",
    /// The event of the handler; a `refuse` entry has none.
    event: []const u8 = "",
    /// What the handler writes to the path: a Roc expression of the event text `{ev}` (as
    /// `Sub.value`): `{ev} == "true"`, `F64.from_str({ev}) ?? 0`. Empty: the text itself.
    /// `{value}` is the path (a read of its old value), `{attr}` as in `value`.
    decode: []const u8 = "",
    /// In place of `decode`, for a value that may not be of the field's type: a
    /// `Try(_, [InvalidJson(Str)])` of `{ev}`. An `Err` writes nothing and is reported.
    read: []const u8 = "",
    /// Not a binding: the error text for this name on this element. With `types` it is the
    /// error BIND TYPE, and `{type}` is the field's declared type.
    refuse: []const u8 = "",
    /// FM10 (16.10): the kinds of field type the entry is for (the type that the script
    /// declares for the bound path); empty: any. An entry with `types` wins over one without.
    /// A path whose type boink cannot read takes only the entries without `types`.
    types: []const Ty = &.{},
    /// The import that `value` and `decode` need (`import core.Bind`).
    import: []const u8 = "",
    /// FM10: the child elements whose `value`s are the field's values (`option`): in
    /// `value` and `decode`, `{options}` is the list of those values in template order (through
    /// `optgroup`s and `{#each}` blocks), and each such element's DOM `value` is
    /// `option_value` (`{option}`: its value), its place in the list.
    options: []const u8 = "",
    option_value: []const u8 = "",
    /// FM14: `{options}` is the list of the `attr` values of the elements of the template that
    /// have this same bind (`bind:group` of the same path on `<input type="checkbox">`), in
    /// document order (through `{#each}` blocks and `{#if}` blocks): the group's options.
    peers: bool = false,
    /// A flag hole on each option (`selected`, for `select multiple`): `option_flag`, with
    /// `{value}` the path and `{option}` the option's value. Empty: none.
    option_prop: []const u8 = "",
    option_flag: []const u8 = "",
    /// FM11: the attribute of the element that holds the list of titles (macOS `choices`), for
    /// an element whose choices are an attribute and not child elements: `{options}` in `value`
    /// and `decode` is that attribute's expression (it must be a hole). Not with `options`.
    options_attr: []const u8 = "",
    doc: []const u8 = "",

    /// The kinds of the field type of a `bind:` (FM10). `entry`: `Bind.Entry(t)`, a typed
    /// text that may not read yet; `value`: any other type (a tag union, a record, a
    /// nominal type); `number`: `U8` to `I128`, `F32`, `F64`, `Dec`.
    pub const Ty = enum { str, bool, number, entry, list, value };

    /// The attribute that the hole writes.
    pub fn propName(b: *const Bind) []const u8 {
        return if (b.prop.len > 0) b.prop else b.name;
    }

    fn isOn(b: *const Bind, tag: []const u8) bool {
        if (b.tag.len > 0) return eql(b.tag, tag);
        return b.tags.len == 0 or has(b.tags, tag) or std.mem.indexOfScalar(u8, tag, '-') != null;
    }

    fn takes(b: *const Bind, ty: ?Ty) bool {
        if (b.types.len == 0) return true;
        const t = ty orelse return false;
        for (b.types) |x| if (x == t) return true;
        return false;
    }
};

/// How a template gives values to a custom element (a tag with a hyphen) and reads them back
/// (docs/BOINK_SCHEMA.md 11.2). A value is the hole `.<name>` and a bind the event `.<name>`:
/// the runtime finds the property.
pub const CustomElements = struct {
    /// The module of the expressions here.
    import: []const u8,
    /// The attributes that are never a value: those that every HTML element has. A name that
    /// ends in `*` stands for each name that starts so (`data-*`).
    attributes: []const []const u8,
    /// The wire of a value `{value}`: of a `Str`, a `Bool`, a number and any other type.
    text: []const u8,
    flag: []const u8,
    number: []const u8,
    json: []const u8,
    /// The value of the event text `{ev}`, a `Try(_, [InvalidJson(Str)])`.
    read: []const u8,
    /// The entries of `bind:<name>` for any name, by the type of the field: `{name}` in `prop`
    /// and `event` is the name.
    bind: []const Bind,

    pub fn isAttribute(c: *const CustomElements, name: []const u8) bool {
        for (c.attributes) |x| {
            if (std.mem.endsWith(u8, x, "*") and std.mem.startsWith(u8, name, x[0 .. x.len - 1])) return true;
            if (eql(x, name)) return true;
        }
        return false;
    }

    /// The entry for a field of kind `ty` (null: unknown), with its `{name}` still to fill in.
    pub fn bindFor(c: *const CustomElements, ty: ?Bind.Ty) *const Bind {
        for (c.bind) |*b| if (b.types.len > 0 and b.takes(ty)) return b;
        return &c.bind[c.bind.len - 1];
    }
};

/// Whether `tag` is a custom element: it has a hyphen, and is no name that SVG and MathML have
/// (HTML 4.13.2, "valid custom element name").
pub fn isCustomTag(tag: []const u8) bool {
    if (tag.len == 0 or !std.ascii.isLower(tag[0])) return false;
    if (std.mem.indexOfScalar(u8, tag, '-') == null or std.mem.indexOfScalar(u8, tag, ':') != null) return false;
    return !has(&.{ "annotation-xml", "color-profile", "font-face", "font-face-src", "font-face-uri", "font-face-format", "font-face-name", "missing-glyph" }, tag);
}

/// An attribute with its decoded static text: the `when` of a `Bind`, and the static
/// attributes of an element that `bindOf` matches it against.
pub const Match = struct {
    attr: []const u8 = "",
    text: []const u8 = "",

    /// `statics` has this attribute with this text (any text when `text` is empty: a flag
    /// attribute such as `multiple`); true for the empty `Match`.
    pub fn in(m: Match, statics: []const Match) bool {
        if (m.attr.len == 0) return true;
        for (statics) |x| if (eql(x.attr, m.attr) and (m.text.len == 0 or eql(x.text, m.text))) return true;
        return false;
    }
};

/// What a directive prefix does. `bind` is the built-in reactive form (a hole and a handler);
/// `hole` and `static` are generic forms whose lowering is all schema data
/// (docs/BOINK_SCHEMA.md 3, the rule, and 16).
pub const Form = enum {
    /// `style:x={e}`, `class:x={c}`: one hole of kind `hole`, attribute `name`, Roc
    /// expression `value`. With `join`, the holes of one element with the same attribute
    /// name and the plain attribute of that name are one hole, the parts joined by spaces.
    hole,
    bind, // `bind:x={p}`: the `bind` table (built in: reactivity)
    /// `in:css|global={v}`: a static attribute from a Roc call, `call(arg(v).method())`
    /// (docs/BOINK_SCHEMA.md 2.3 and 12). The value must not read the model (O4).
    static,
};

/// A modifier of a `static` directive: `|global` adds `.global()`; no method: nothing.
pub const Mod = struct {
    name: []const u8,
    method: []const u8 = "",
    doc: []const u8 = "",
};

/// The spec text of a built-in kind for one engine module, with typed holes, for dev level 2
/// (docs/ANIMATION_ENGINES.md 5.3 ii, decision Q6). `spec` is the text of the `Static` value
/// as the module writes it (encoded), with a hole `${name:type=default}` for each option:
///
/// | Type | Option literal | Text of the hole |
/// |---|---|---|
/// | `int` | a U64 (`200`, `2_000`) | the digits |
/// | `dec` | a Dec (`-1.50`) | the module's `num`: `-1.5`, no `.0` |
/// | `css` | a string (`"linear(0, 1)"`) | `encode(tight(s))`: `linear(0,1)` |
///
/// The default is in the option's form (`400`, `cubic-bezier(0.33, 1, 0.68, 1)`). An
/// option with no hole of its name gives no fold (dev level 1).
pub const Fold = struct { module: []const u8, spec: []const u8 };

/// A known arg of a `static` directive (`css` of `in:css`), for the language server and dev
/// level 2. The arg is a Roc name: `roc check` finds a wrong one, so the list does not limit it.
pub const Arg = struct {
    name: []const u8,
    doc: []const u8 = "",
    /// The fold templates, one per engine module (`html.Anim`; later `dvui.Tween`).
    fold: []const Fold = &.{},
    /// The modifiers that do not change this kind's spec (`always` on `css`).
    inert: []const []const u8 = &.{},
    /// `table_row` (MAA2, macOS `row_fade`): the kind goes only on the row of a table element,
    /// the root element of an `{#each}` item in it; elsewhere it is the boink error PLACE.
    place: Place = .any,
    /// On the row of a table element this layer kind is the boink error ROW KIND, which names
    /// this table row kind instead (`fade` names `row_fade`). Empty: the kind plays on a row.
    row: []const u8 = "",
    /// Not on the row of a table element: there this kind is the boink error ROW KIND with this
    /// text (`flip`: the table animates the moves of its rows itself). Empty: it plays on a row.
    no_row: []const u8 = "",

    /// The fold template of `module`.
    pub fn foldFor(x: *const Arg, module: []const u8) ?[]const u8 {
        for (x.fold) |f| if (eql(f.module, module)) return f.spec;
        return null;
    }
};
pub const ArgSet = struct { name: []const u8, args: []const Arg = &.{} };

/// A kind of a `static` directive that the target refuses (MAA2b): another target's kind
/// (`crossfade` of the web on macOS). `in:crossfade` is the boink error REFUSED KIND with
/// `doc`, which names the target's own alternative, in place of a `roc check` error on a
/// missing engine function. `prefix` empty: every static directive. A `<script>` name, an
/// import or a qualified name of the same text is the app's own and is not refused.
pub const Refused = struct { prefix: []const u8 = "", arg: []const u8, doc: []const u8 };

/// Where a `static` directive may stand. `any`: on any element (not on a component or a
/// `<boink:*>` node). `each_item_root` (D5, `animate:`): only on the root element of a keyed
/// `{#each}` item, the one element of the item's body; elsewhere it is a boink error.
/// `table_row` (an arg's place, MAA2): only on the root element of an `{#each}` item in a
/// table element (`list`), keyed or not. `swap_container` (an arg's place, MAA3): only on an
/// element with `swap` (macOS `vstack`, `hstack`, `form`) that has an `{#if}`, `{#match}` or
/// `{#key}` child, whose branches the batch swaps. `stack_child` (an arg's place, MAA4a): only on
/// an element whose parent element is one with `disclose` (macOS `vstack`, `hstack`), with
/// `{#if}`, `{#each}` and the other blocks between them.
pub const Place = enum { any, each_item_root, table_row, swap_container, stack_child };

pub const Directive = struct {
    prefix: []const u8,
    form: Form,
    hole: u8 = 0, // hole form: the hole kind
    /// hole form: the attribute name; `{arg}` is the arg (`style:color` gives `color`).
    name: []const u8 = "{arg}",
    /// hole form: the Roc expression of the hole; `{value}` is the attribute's expression
    /// (mapped to the `.boink` text), `{arg}` the arg: `if ({value}) "{arg}" else ""`.
    value: []const u8 = "boink_str({value})",
    /// hole form: join with the other parts of the same attribute name (`class`).
    join: bool = false,
    /// hole form: the rule of the arg (XS1). `css_property`: one CSS property name, letters,
    /// digits and `-` that start with a letter or one `-` and a letter (`background-color`,
    /// `-webkit-mask`), or a custom property `--` and letters, digits, `-`, `_` and non-ASCII bytes.
    names: Names = .any,
    /// hole form: names that the arg is compared with: one typo from one of them is a warning.
    known: []const []const u8 = &.{},
    /// static form: the Roc function `T -> Attr(s)` (`Anim.intro`); it must give `Static`.
    call: []const u8 = "",
    /// static form: the Roc expression of `T`, `{arg}` the arg of the attribute name
    /// (`Anim.{arg}`), applied to the value, or to `{}` when there is none.
    arg: []const u8 = "",
    /// static form: the module the generated code imports for `call` (`html.Anim`). Empty: the
    /// schema's `engine` (an animation directive of the frontend, docs/ANIMATION_ENGINES.md 2.3).
    module: []const u8 = "",
    /// static form: the attribute name of the `Static` that `call` gives (`data-boink-in`), for
    /// dev level 2 (markup.zig `foldStatic`).
    attr: []const u8 = "",
    /// static form: the name of the `arg_sets` entry the language server completes.
    arg_set: []const u8 = "",
    /// static form: the kinds of `arg_set` are all the built-in ones; another arg is a
    /// function of the app.
    closed: bool = false,
    mods: []const Mod = &.{},
    place: Place = .any,
    doc: []const u8 = "",

    pub fn mod(d: *const Directive, name: []const u8) ?*const Mod {
        for (d.mods) |*m| if (eql(m.name, name)) return m;
        return null;
    }
};

/// The rule of a hole directive's arg (`Directive.names`).
pub const Names = enum { any, css_property };

/// A CSS property name (`Names.css_property`): `color`, `-webkit-mask`, `--gap`, `--café`. A
/// custom property also takes non-ASCII bytes (CSS Syntax 3 ident code points), as the engine's
/// style rule does; a standard property is ASCII. The style value scanner of XS1 (e) sets this
/// one property; a `;`, `:` or space would start another.
pub fn isCssProperty(name: []const u8) bool {
    if (std.mem.startsWith(u8, name, "--")) {
        if (name.len == 2) return false;
        for (name[2..]) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c >= 0x80)) return false;
        return true;
    }
    const body = if (std.mem.startsWith(u8, name, "-")) name[1..] else name;
    if (body.len == 0 or !std.ascii.isAlphabetic(body[0])) return false;
    for (body) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-')) return false;
    return true;
}

/// The kinds of the holes of plain attributes with an expression.
/// A `bind:` entry names its own hole kind: 15 is a media hole (`bind:paused` of `<audio>` and
/// `<video>`), which the host gives to its media code, not to an attribute.
pub const Holes = struct {
    attr: u8 = 0, // any attribute (`boink_str`)
    live: u8 = 0, // a `live_value` attribute (`boink_str`)
    flag: u8 = 0, // a `flag_attrs` attribute (`boink_flag`)
};

pub const Live = struct { tag: []const u8, attr: []const u8 };

/// The check of a subscription's argument. `media_query` (`<boink:match query>`): a media
/// query with balanced parentheses; the browser checks the rest.
pub const Check = enum { any, int, words, media_query };
pub const Word = struct { name: []const u8, values: []const []const u8 };
/// A word of a `words` argument that the target refuses, with the reason (DVUI has no
/// `online` for `<boink:status of>`).
pub const RefusedWord = struct { name: []const u8, doc: []const u8 };

/// `<boink:<kind> arg="..." on={...} />`: a `Sub(kind, arg, On)`.
pub const Sub = struct {
    kind: []const u8,
    /// The word of the tag, `<boink:<tag>>`, when it is not the kind: the task node is
    /// `<boink:effect>` and a `Sub("task", ...)` (docs/BOINK_TASK_WRITES.md 3.2).
    tag: []const u8 = "",
    /// The place of the kind in lists (completion, messages); the included and the own
    /// entries are sorted by it.
    order: u8,
    arg: ?[]const u8 = null, // the attribute that gives the argument (`name`, `ms`)
    check: Check = .any,
    unit: []const u8 = "", // int: the unit in the message
    words: []const Word = &.{}, // words: the values, the default last
    /// The words of other targets that this one refuses, each with its reason.
    refused_words: []const RefusedWord = &.{},
    /// The event the handler gets: the argument (a port name, a window event), or the kind.
    event: enum { kind, arg } = .kind,
    /// The built-in task node `<boink:effect>` (`at`, `run`, `key`, `name`: docs/EFFECT_DESIGN.md 4).
    task: bool = false,
    /// RT10 (`<boink:title>`): the argument is the text of the element, with holes; the node
    /// has no handler and no attributes.
    text: bool = false,
    /// RT11 (`<boink:leave>`): the leave guard, `when={bool}` and a static
    /// `holds={Path|Query|Fragment}`; no handler. It lowers to a `Show` of a `Sub` whose
    /// argument is the level (`0`, `1`, `2`).
    leave: bool = false,
    /// ST8 (`<boink:persist>`): keeps a model path in a stored key, `stored={key}`,
    /// `bind:value={path}` and `onproblem={|p| ...}` (`value_type`: `Stored.Problem`). It lowers to a plain
    /// view, `View.persist(key, <lens of the path>, <the handler>)`, not to a `Sub`.
    persist: bool = false,
    /// `<boink:listen>` (JS effects): `to={events}`, `args={a}`, `on`, `onfail`, `onend`. It
    /// lowers to a `js` subscription whose act decodes each event with `read` (`{to}` is the
    /// endpoint of `to`).
    stream: bool = false,
    /// DV9 (`<boink:key>`): the key names of a shortcut (shortcut.zig); not empty makes the
    /// kind a key subscription, `event="keydown"` or `event="shortcut" keys="ctrl+s"`.
    key_names: []const []const u8 = &.{},
    /// The values of `event` of a key subscription.
    key_events: []const []const u8 = &.{},
    /// A key subscription whose `keys` is a list and which takes `repeat`: the wire is
    /// `shortcut\nREPEAT\nKEYS...`, not `shortcut\nKEYS`.
    key_list: bool = false,
    /// A key subscription that lowers to this element of the host, not to a `Sub` (macOS:
    /// `shortcut`, whose host hears the keys of its window). The element gets the shortcuts in
    /// the words of `shortcut.Shortcut.appleWord` and its `key` handler gets the canonical form.
    element: []const u8 = "",
    /// Why the target has no other value of `event` of a key subscription, a sentence.
    events_refusal: []const u8 = "",
    /// The handler's `event`: a Roc expression of the event text `{ev}` (A9, `<boink:frame>`:
    /// `F64.from_str({ev}) ?? 0`, the time in ms); empty: the text itself.
    value: []const u8 = "",
    /// The type of `event`, for the language server.
    value_type: []const u8 = "Str",
    /// The import that `value` needs.
    import: []const u8 = "",
    /// A path after `on|` reads that part of the event (`<boink:window event="message"
    /// on|data.text={|t| ...}>`): the `Try(_, [InvalidJson(Str)])` of `{ev}` that decodes the
    /// part to the type of the handler's use (`Js.read({ev})`). Empty: no path reads.
    read: []const u8 = "",
    /// The import that `read` needs.
    read_import: []const u8 = "",
    /// With no `read`: why the target reads no part of the event (Blitz runs no JavaScript).
    no_read: []const u8 = "",
    doc: []const u8 = "",

    /// The word after `boink:` in the tag.
    pub fn word(x: *const Sub) []const u8 {
        return if (x.tag.len > 0) x.tag else x.kind;
    }
};

/// NV1b: a `<boink:...>` kind that the target has no host for. The tag is an error with
/// `doc` as its reason (no `Sub` entry: the kind is not in `subs`).
pub const RefusedSub = struct { kind: []const u8, doc: []const u8 };

/// NV1b: a literal attribute that the target's host cannot show. `over` null: the attribute
/// as a flag or with any literal value (`multiple`); else a literal whole number over `over`
/// (`size` over 1). A hole value is the runtime's, not checked, unless `any_value` (an
/// attribute the element never takes, as `width` on a macOS `window`). `doc` is the reason.
pub const RefusedAttr = struct { tag: []const u8, attr: []const u8, over: ?u32 = null, any_value: bool = false, doc: []const u8 };

/// A directive prefix that another target has and this one refuses on purpose: the error
/// REFUSED DIRECTIVE at the attribute's name, with `doc` as its reason. Not offered in completion.
pub const RefusedDirective = struct { prefix: []const u8, doc: []const u8 };

/// KE1: the typed event of an element handler (docs/BOINK_SCHEMA.md 25): the parameter of
/// `on<event>` for each of `events` is `value_type`, decoded from the event text `{ev}` by
/// `value`. The `fields` are for the checks and the language server.
pub const EventValue = struct {
    events: []const []const u8,
    /// FM10: only on this element (`input`); empty: on any element.
    tag: []const u8 = "",
    /// FM10: only when the element's static `type` is one of these (`checkbox`, `radio`).
    types: []const []const u8 = &.{},
    /// The Roc expression of the whole value, one `{ev}`: `Html.key_data({ev})`.
    value: []const u8,
    value_type: []const u8,
    /// The import that `value` needs (`import html.Html`).
    import: []const u8 = "",
    fields: []const EventField = &.{},
    /// EV1: a second decoder for a handler that reads one of `fields` (`e.samples`), or that
    /// uses its parameter whole (a function it calls may read them). Such a handler's op
    /// has the samples flag, so the host sends the extra data. Null: `value` always.
    when_read: ?WhenRead = null,
    doc: []const u8 = "",

    pub fn field(v: *const EventValue, name: []const u8) ?*const EventField {
        for (v.fields) |*f| if (eql(f.name, name)) return f;
        return null;
    }
};

/// EV1: the decoder of an `EventValue` for a handler that reads one of `fields`.
pub const WhenRead = struct {
    /// The events whose hosts send the extra data (`pointermove`); empty: every event of the
    /// `EventValue`. On another event the fields are empty and `value` is used.
    events: []const []const u8 = &.{},
    fields: []const []const u8,
    /// The Roc expression of the whole value, one `{ev}`: `Input.pointer_samples({ev})`.
    value: []const u8,
};

/// EV1: an event name that templates refuse, as UNKNOWN EVENT with `use` (what replaces it)
/// in the message. `Html.on` in a plain view keeps any name.
pub const RetiredEvent = struct { name: []const u8, use: []const u8 };

/// EV1 (G1): on a value element the events that are its value change have no handler: the
/// error VALUE EVENT with `doc`. `types`: the static `type` values the entry is for (empty:
/// any element `tag`); a `type` that is a hole is a warning when some entry of the tag has
/// `types`. `labels`: only an element that labels a control (a `for` attribute, or a
/// labelable element or a component in it): a `<label>` whose click the browser forwards.
pub const ValueEvent = struct {
    tag: []const u8,
    types: []const []const u8 = &.{},
    labels: bool = false,
    events: []const []const u8,
    doc: []const u8,
};

/// EV1: a handler modifier that only some events take (`|capture` on `onpointerdown`).
pub const ModOn = struct {
    name: []const u8,
    on: []const []const u8,
    /// Why the other events refuse it (EV5, `|prevent` on macOS); empty: the pointer-down text.
    doc: []const u8 = "",
};

/// What a string literal compared with an event field is checked against (KE1, KE4).
pub const FieldCheck = enum { none, key_value, key_code };

/// A field of an `EventValue`.
pub const EventField = struct {
    name: []const u8,
    ty: []const u8,
    /// A string literal compared with this field must be one of the schema's `key_values`
    /// (`.key_value`) or `key_codes` (`.key_code`).
    check: FieldCheck = .none,
    /// The fields of a record field (the language server completes them).
    subfields: []const EventSubfield = &.{},
    doc: []const u8 = "",
};

pub const EventSubfield = struct { name: []const u8, ty: []const u8, doc: []const u8 = "" };

/// An element of a closed vocabulary (docs/BOINK_SCHEMA.md 17).
pub const Element = struct {
    name: []const u8,
    /// Its attributes besides the schema's `attributes` (which every element has).
    attrs: []const []const u8 = &.{},
    /// A table element (macOS `list`, an NSTableView): each child is one table row, so each
    /// item of an `{#each}` in it must be one element (docs/BOINK_SCHEMA.md 21.3).
    table: bool = false,
    /// A container whose children a swap transition changes (MAA3, macOS `transition:swap`: a
    /// stack, whose layer plays the `CATransition`).
    swap: bool = false,
    /// A stack whose direct children may disclose (MAA4a, macOS `in:disclose`: an NSStackView,
    /// which animates a child's hide and show in its layout).
    disclose: bool = false,
    doc: []const u8 = "",
};

/// A typed attribute (A+, T7; docs/BOINK_SCHEMA.md 18): the hole and the static words of
/// a plain attribute. `width={Fill}` lowers to `value` with `{value}` the expression (an
/// encoder call, `Style.size_wire(Fill)`), so `roc check` types the value at its `.boink`
/// line. A static `weight="bold"` must be one of `words` (empty: any text). An entry with a
/// `tag` is for that element only and wins over the entry without a tag, as in `Bind`
/// (macOS: `align` is a `HorizontalAlign` on `vstack`, a `VerticalAlign` on `hstack`).
pub const Typed = struct {
    name: []const u8,
    /// The element; empty: any element.
    tag: []const u8 = "",
    /// The hole's Roc expression, one `{value}`: `Style.size_wire({value})`.
    value: []const u8 = "boink_str({value})",
    /// The module the generated code imports for `value` (`dvui.Style`).
    module: []const u8 = "",
    /// The allowed static values; empty: any text.
    words: []const []const u8 = &.{},
    /// How many numbers, with spaces between, a static value may have (`pad`: 1 or 4);
    /// empty: any text.
    numbers: []const u8 = &.{},
    /// false: a static value is refused (FM3: the ARIA states that take a `Bool` in braces,
    /// so `aria-invalid="false"` cannot be written as a string).
    static: bool = true,
    /// `keys`: the value is one shortcut of shortcut.zig, written as static text (`keys="mod+k"`);
    /// boink checks it (error KEYS) and writes it as `keys_form` says. `value` and `words` do
    /// not apply.
    check: enum { any, keys } = .any,
    keys_form: KeysForm = .canonical,
    /// `keys`: the shortcuts that a standard item of the host has first, so the element's own
    /// never runs (error MENU KEY), unless the element's `owner_attr` is the entry's `owner`.
    reserved: []const ReservedKeys = &.{},
    owner_attr: []const u8 = "",
    /// `keys`: the element whose `keys` hears a key before this one does (macOS `shortcut`,
    /// whose value is a `List(Mac.Shortcut)` literal): the same shortcut on both in one
    /// template is the warning MENU KEY SHADOWED.
    shadowed_by: []const u8 = "",
    doc: []const u8 = "",
};

/// A shortcut of a standard item of the host (`Typed.reserved`). `keys` is in the grammar of
/// shortcut.zig. `declared`: the host has the item only while a template has an element
/// whose `owner_attr` is `owner` (macOS Settings, `mod+comma`).
pub const ReservedKeys = struct { keys: []const u8, owner: []const u8, declared: bool = false };

/// How a shortcut of a `keys` attribute is written for the host. `canonical`: `mod+shift+k`.
/// `apple_word`: the words of the macOS host, `shift+cmd+k`.
pub const KeysForm = enum { canonical, apple_word };

/// `row` children of a `parent` element go in a `group` element, as the builder does it
/// (HTML: `View.el` puts the `tr` runs of a `table` in a `tbody`); the op spec does the same.
pub const Rows = struct { parent: []const u8, row: []const u8, group: []const u8 };

/// The Roc call that makes an element node (`View.el` or `View.node`), and its row rule.
pub const Builder = struct {
    call: []const u8 = "View.node",
    rows: ?Rows = null,
};

/// What a platform lowers: the op list (`ops`) or the view (`view`).
pub const Lowering = enum { ops, view };

/// The neutral group of a frontend (RT3): an element of the schema with its literal
/// attributes as markup (`style="display: contents"`), which lays out its children as if it
/// were not there.
pub const Group = struct { tag: []const u8 = "", attrs: []const u8 = "" };

/// The top-level elements of a frontend whose app holds several of them (macOS: windows;
/// docs/BOINK_SCHEMA.md 31). A template may have several root nodes when each element among
/// them, seen through blocks, is one of `tags` or a `<boink:...>` node; boink puts them in
/// one element `tag`, which is not an element of the schema (a template cannot write it).
pub const Roots = struct {
    tag: []const u8,
    tags: []const []const u8,
    /// What the several roots are, for the ONE ROOT message: a sentence with its period.
    doc: []const u8,
};

/// FM3: the wiring of a form's binds (docs/BOINK_SCHEMA.md 27): for a `bind:` into
/// `F.draft.<rest>` of a field declared `Form(...)`, boink writes the key `<rest>` and, in the
/// bind's own act after its write, `F = F.edit(key)`. The fields say what else the target's
/// hosts take. No entry: no wiring (a template there calls `touch` and `edit` itself).
pub const FormWiring = struct {
    /// The elements whose bind is a choice (a checkbox, a radio, a select, a range): the bind's
    /// own act also touches the field (`F = F.touch(key)`).
    choice: []const FormElement = &.{},
    /// The event of any other bound element (a text field) that touches it when the focus
    /// leaves it, merged with the element's own handler of that event; "": none.
    blur: []const u8 = "",
    /// The attribute that says the field's issues show (`aria-invalid`, a `Bool` of the
    /// typed table), unless the element has it; "": none.
    invalid: []const u8 = "",
    /// The attribute that gives the field its key as its name (autofill), unless given; "": none.
    name: []const u8 = "",
    /// The element that holds a form's fields (`form`): its flag `novalidate` (the schema is
    /// the only judge; "": none), and one effect per form when `F.focus` changes: `ctx.focus!`
    /// of `focus`, the first invalid field ("": no effect).
    container: []const u8 = "",
    novalidate: []const u8 = "",
    focus: []const u8 = "",
    /// BUTTON TYPE and RESET: the element whose default type submits its container (`button`);
    /// "": no check.
    button: []const u8 = "",
    /// FM14: the view of a form container also holds a check note (a "note" subscription,
    /// `boink_orphans`): in the render law of a web check build, the issues of the form that
    /// none of its binds' keys lead to, which the check host logs once. Only the web has a
    /// render law that takes it out, so Blitz has none (0 B in every release).
    orphans: bool = false,
    /// FM9: the native constraint attributes of a field, from its `F.hint(key)`, each only on
    /// the elements it means something on and unless the element has it.
    constraints: []const Constraint = &.{},
};

/// A native attribute of a form field (`FormWiring.constraints`): its name, whether it is a
/// flag, the Roc of its value (`{hint}` is `F.hint(key)`) and the elements it goes on.
pub const Constraint = struct { attr: []const u8, flag: bool = false, value: []const u8, on: []const FormElement };

/// An element of `FormWiring.choice`: the tag, and the static `type`s it needs (empty: any;
/// `""` in the list: no `type` attribute).
pub const FormElement = struct { tag: []const u8, types: []const []const u8 = &.{} };

/// The lazy list of a frontend (`{#each xs as x (x.id) lazy}`, docs/BOINK_SCHEMA.md 22): the host
/// has the lazy hook (op LAZY, the `LAZY` record), mounts only the rows in view and owns the
/// window. No entry: `lazy` is the error LAZY TARGET, so boink never gives a lazy each to a
/// host that does not know op LAZY.
pub const Lazy = struct {
    /// The tags that can be the parent of a lazy each; empty: any tag.
    parents: []const []const u8 = &.{},
    /// The each is the only child of its parent (white space and `{@const}` aside).
    only: bool = false,
    /// With `only`: the element tags that can be children of the parent beside the each
    /// (macOS `column`, the columns of a table).
    beside: []const []const u8 = &.{},
    /// A parent in `parents` other than this tag must be the only child of an element with this
    /// tag (DVUI: a `column` or `row` in a `scroll`); empty: no such rule.
    within: []const u8 = "",
    /// The language server hover of `lazy`.
    doc: []const u8 = "",
};

/// HE1: an element whose content takes no hole (`hole_free`, docs/TEMPLATES_DESIGN.md 7,
/// INERT HOLE). `detached`: the content is not in the document (`template`), so the runtime
/// cannot reach a hole there. `text`: the browser's HTML parser reads the content as text
/// (`noscript`, `iframe`), so a hole renders on the server and does not hydrate.
pub const HoleFree = struct {
    tag: []const u8,
    why: enum { detached, text },
    /// A sentence after the message: what to write instead.
    hint: []const u8 = "",
};

/// The range of the `tag` children of an element of a nesting rule.
pub const Count = struct { tag: []const u8, min: u32, max: u32 };

/// A nesting rule of the platform's elements (docs/BOINK_SCHEMA.md 30): an element of `tag`
/// in the wrong place is the boink error NESTING (content.zig `checkNesting`).
pub const Nest = struct {
    tag: []const u8,
    /// The elements that `tag` can be a child of; empty: only the root of the template;
    /// null: any place.
    parents: ?[]const []const u8 = null,
    /// The `tag` children of an element come before its other children (macOS `column` before
    /// the rows of a `list`); a `tag` child after another child is the error NESTING.
    first: bool = false,
    /// The elements that `tag` cannot be inside of, at any depth.
    not_within: []const []const u8 = &.{},
    /// The elements that can be children of `tag`, which then takes no text; null: any.
    kids: ?[]const []const u8 = null,
    /// How many `tag` children `tag` takes; a count out of range is the warning CHILD COUNT.
    count: ?Count = null,
    /// The reason, a sentence with its period.
    doc: []const u8,
};

/// MW1: the content model of the HTML parser, for boink's warnings (content.zig,
/// docs/BOINK_SCHEMA.md 24.3). Tags are lower case.
pub const Content = struct {
    /// The children that a table element keeps (foster parenting moves the others).
    table: []const TableKids = &.{},
    /// The parents of a table part (the parser drops its tag elsewhere).
    parts: []const TablePart = &.{},
    /// Nestings that the parser closes or breaks.
    nesting: []const Nesting = &.{},
    /// The HTML parser's special elements (13.2.4.3), where the walk of `stop_special` stops.
    special: []const []const u8 = &.{},
    /// Foreign elements (`svg`, `math`) and the HTML integration points in them.
    foreign: []const []const u8 = &.{},
    integration: []const []const u8 = &.{},
    /// Tags that the parser ignores in a page's content (`body`).
    ignored: []const []const u8 = &.{},
    /// Elements whose content the parser reads as text (RCDATA, RAWTEXT).
    text_only: []const []const u8 = &.{},
    /// Elements after which the parser reads all as text (`plaintext`).
    rest_is_text: []const []const u8 = &.{},
    /// Elements whose first newline the parser drops (`pre`).
    newline: []const []const u8 = &.{},
    /// Tags that the parser renames (`image` to `img`).
    renamed: []const Renamed = &.{},

    pub fn tableOf(c: *const Content, tag: []const u8) ?[]const []const u8 {
        for (c.table) |t| if (eql(t.parent, tag)) return t.kids;
        return null;
    }
    pub fn partOf(c: *const Content, tag: []const u8) ?[]const []const u8 {
        for (c.parts) |t| if (eql(t.tag, tag)) return t.parents;
        return null;
    }
};
pub const TableKids = struct { parent: []const u8, kids: []const []const u8 };
pub const TablePart = struct { tag: []const u8, parents: []const []const u8 };
pub const Renamed = struct { from: []const u8, to: []const u8 };
/// An element of `tags` with an ancestor of `in`: the walk up goes from the parent, and
/// stops (no warning) at a tag of `stop`, at a `special` element not in `pass` when
/// `stop_special`, at a tag of `tags` when `stop_at_tags`, or after the parent when `direct`. `rule` gives the title.
pub const Nesting = struct {
    rule: enum { implied_end, same, breakout },
    tags: []const []const u8,
    in: []const []const u8,
    stop: []const []const u8 = &.{},
    stop_special: bool = false,
    /// An ancestor of `tags` stops the walk too: it was checked itself (a `ul` that ended
    /// the `p` around it holds its `li`).
    stop_at_tags: bool = false,
    pass: []const []const u8 = &.{},
    direct: bool = false,
};

/// KT5: the WAI-ARIA 1.2 roles, states and properties, for boink's ARIA warnings (aria.zig,
/// docs/BOINK_SCHEMA.md 24.4).
pub const Aria = struct {
    /// The global states and properties: valid on every role.
    globals: []const []const u8 = &.{},
    /// Names that are known and not checked against a role (ARIA 1.3 drafts: `aria-description`).
    unchecked: []const []const u8 = &.{},
    /// The id references (`aria-labelledby`): each word is an `id` of the document.
    refs: []const []const u8 = &.{},
    /// The abstract roles: for the specification only.
    abstract: []const []const u8 = &.{},
    /// The prefixes of the roles of other modules (DPUB `doc-`, Graphics `graphics-`): not checked.
    modules: []const []const u8 = &.{},
    roles: []const AriaRole = &.{},

    pub fn role(x: *const Aria, name: []const u8) ?*const AriaRole {
        for (x.roles) |*r| if (eql(r.name, name)) return r;
        return null;
    }
    pub fn isModule(x: *const Aria, name: []const u8) bool {
        for (x.modules) |m| if (std.mem.startsWith(u8, name, m)) return true;
        return false;
    }
    /// `name` is a state or property: a global, an unchecked one or one of a role.
    pub fn known(x: *const Aria, name: []const u8) bool {
        if (has(x.globals, name) or has(x.unchecked, name) or has(x.refs, name)) return true;
        for (x.roles) |r| if (has(r.attrs, name)) return true;
        return false;
    }
};
/// A concrete role: its own and inherited states and properties besides the global ones,
/// and the ones it prohibits.
pub const AriaRole = struct {
    name: []const u8,
    attrs: []const []const u8 = &.{},
    prohibited: []const []const u8 = &.{},
};

pub const Schema = struct {
    /// The target name (`--target=<name>`).
    name: []const u8,
    /// The platform directories of the target (`platforms/dvui`): an app whose platform
    /// path is a file in one of them gets this schema (docs/BOINK_SCHEMA.md 17.1).
    platforms: []const []const u8 = &.{},
    include: []const []const u8 = &.{},
    builder: Builder = .{},
    /// A closed vocabulary: an element, an attribute or an `on<event>` that the schema does
    /// not list is a boink error. Open (HTML): any name passes, as in HTML.
    closed: bool = false,
    /// Custom element events (CE1, docs/BOINK_SCHEMA.md 11.2): a lower-case `on<name>` handler for
    /// an event that is not in `events` compiles when the tag or the name has a hyphen. For a
    /// DOM runtime that listens to any event type (html), not for an open vocabulary.
    custom_events: bool = false,
    /// The values and binds of custom elements (docs/BOINK_SCHEMA.md 11.2); null: a target that
    /// runs no elements of JavaScript.
    custom_elements: ?CustomElements = null,
    elements: []const Element = &.{},
    /// The attributes of every element (closed vocabulary).
    attributes: []const []const u8 = &.{},
    void_elements: []const []const u8 = &.{},
    /// Elements whose text keeps its white space (`pre`).
    raw_text: []const []const u8 = &.{},
    /// Elements whose contents are raw text (`style`): no holes, no markup, no entities, up
    /// to the end tag; the text goes through verbatim.
    raw_content: []const []const u8 = &.{},
    holes: Holes = .{},
    flag_attrs: []const []const u8 = &.{},
    live_value: []const Live = &.{},
    /// The `on<ev>` events: the language server completes them, and an `on<ev>` whose
    /// event is not here is a boink error (XS1), on every target.
    events: []const []const u8 = &.{},
    /// KE1: the typed events of element handlers (`onkeydown`: `Html.KeyEvent`).
    event_values: []const EventValue = &.{},
    /// EV1: the event names that templates refuse, each with its replacement. Not in `events`.
    retired_events: []const RetiredEvent = &.{},
    /// EV1 (G1): the handlers that a value element refuses (`onclick` on a checkbox).
    value_events: []const ValueEvent = &.{},
    /// KE1: the named key values (W3C UI Events key values) of a field with `check`.
    key_values: []const []const u8 = &.{},
    /// KE4: the W3C code values, for a field with `check = .key_code`.
    key_codes: []const []const u8 = &.{},
    bind: []const Bind = &.{},
    directives: []const Directive = &.{},
    /// Prefixes that stay plain attributes (`xlink:href`); any other unknown prefix is an error.
    pass_prefixes: []const []const u8 = &.{},
    subs: []const Sub = &.{},
    /// The known args of `static` directives, by set (`arg_set`).
    arg_sets: []const ArgSet = &.{},
    /// The kinds of the static directives that the target refuses, with their messages.
    refused: []const Refused = &.{},
    /// Typed attributes (A+, T7): the encoder of a hole and the words of a static value.
    typed: []const Typed = &.{},
    /// The animation engine of the frontend (docs/ANIMATION_ENGINES.md 2.3): the module that
    /// each `static` directive with no own `module` imports (`html.Anim`).
    /// Empty: the frontend has no engine and no animation directives (DVUI).
    engine: []const u8 = "",
    /// What the platform lowers (docs/BOINK_SCHEMA.md 20, step DL): `ops`, the module's op
    /// list with read and write masks (web, blitz); `view`, the module's `view` at run time
    /// (`Template.lower_checked`, DVUI, decision D7). With `view` boink writes the labels
    /// into the view (label scopes and handler labels) and writes no op list.
    lowering: Lowering = .ops,
    /// `{#await}` (docs/BOINK_TASK_WRITES.md 4.1, AW6.5a): true when the platform settles an
    /// await part. False: `{#await}` is the error `AWAIT TARGET` (every frontend here has
    /// a settle since macOS step M10).
    /// It is the frontend's own.
    awaits: bool = true,
    /// The lazy list (docs/BOINK_SCHEMA.md 22); null: `lazy` is the error LAZY TARGET. It is the
    /// schema's own: an included schema cannot set it.
    lazy: ?Lazy = null,
    /// The handler modifiers that the target's hosts honor (`prevent`, `stop`; JF4,
    /// docs/BOINK_SCHEMA.md 23). An `on<ev>|prevent` or `on<ev>|stop` not in this list is
    /// a MODIFIER error. It is the frontend's own: an included schema cannot set it.
    handler_mods: []const []const u8 = &.{},
    /// Why the target refuses a handler modifier that `handler_mods` does not list: the
    /// `doc` of its entry (no period) is the reason in the MODIFIER message. A modifier
    /// with no entry gets a generic reason. The frontend's own, as `handler_mods`.
    handler_mods_doc: []const Mod = &.{},
    /// EV1: the handler modifiers of `handler_mods` that only some events take (`|capture`
    /// and `|lock` on `onpointerdown`); another event with one is a MODIFIER error. The
    /// frontend's own, as `handler_mods`.
    handler_mods_on: []const ModOn = &.{},
    /// The attributes of `attributes` that only the elements of `on` show: on another element
    /// each is an UNKNOWN ATTRIBUTE error that ends with `doc`. The frontend's own.
    attrs_on: []const ModOn = &.{},
    /// HE1: the elements whose content takes no hole, at any depth: no text hole, attribute
    /// hole, handler, directive, block, `{@render}`, component or `<boink:*>` node. The
    /// element's own attributes may be holes. The frontend's own, as `lazy`.
    hole_free: []const HoleFree = &.{},
    /// JU1: `refuse`: a literal attribute value that the web hosts drop (hostlib/urls.zig
    /// `refuses`: a `javascript:` URL) is the error SCRIPT URL. The frontend's own.
    script_urls: enum { keep, refuse } = .keep,
    /// NV1b: the `<boink:...>` kinds that the target refuses with a reason, in place of the
    /// list of its subscriptions alone. The frontend's own.
    refused_subs: []const RefusedSub = &.{},
    /// NV1b: the literal attributes that the target refuses: the error REFUSED ATTRIBUTE at
    /// the attribute's name. The frontend's own.
    refused_attrs: []const RefusedAttr = &.{},
    /// The directives that the target refuses with a reason (`play:`), in place of UNKNOWN DIRECTIVE.
    refused_directives: []const RefusedDirective = &.{},
    /// MW1: the content model of the HTML parser; null: no content warnings. The frontend's own.
    content: ?Content = null,
    /// The nesting rules of the elements, errors. Those of an included schema apply too.
    nest: []const Nest = &.{},
    /// KT5: the WAI-ARIA tables; null: no ARIA warnings. The frontend's own.
    aria: ?Aria = null,
    /// RT3: the neutral group, the element that holds siblings with no box of its own: the root
    /// of the generated router template (`Routes.boink`), which holds the port, the guard
    /// effect and the root layout. The frontend's own.
    group: Group = .{},
    /// The several root nodes of an app template (`Roots`); null: one root node only. The
    /// frontend's own.
    roots: ?Roots = null,
    /// NV4: the route scan makes the stack form of the router (docs/MOBILE_NAVIGATION_DESIGN.md 3.1):
    /// the open pages are the `screen` children of a `stack` element, each with its own state. The
    /// frontend's own.
    stack: bool = false,
    /// FM3: the wiring of a form's binds; null: none. The frontend's own.
    form: ?FormWiring = null,

    /// FM3: the element `tag` with static attributes `st` is a choice of `form`: its bind touches.
    pub fn formChoice(s: *const Schema, tag: []const u8, st: []const Match) bool {
        const f = s.form orelse return false;
        for (f.choice) |c| {
            if (!eql(c.tag, tag)) continue;
            if (c.types.len == 0) return true;
            for (st) |m| if (eql(m.attr, "type") and has(c.types, m.text)) return true;
        }
        return false;
    }

    /// FM9: the constraint `c` goes on the element `tag` with static attributes `st`.
    pub fn constraintOn(c: Constraint, tag: []const u8, st: []const Match) bool {
        for (c.on) |e| {
            if (!eql(e.tag, tag)) continue;
            if (e.types.len == 0) return true;
            var typed = false;
            for (st) |m| if (eql(m.attr, "type")) {
                typed = true;
                if (has(e.types, m.text)) return true;
            };
            if (!typed and has(e.types, "")) return true;
        }
        return false;
    }

    /// The reason that the target refuses `<boink:<w>>`; null: it is not a refused kind.
    pub fn refusedSub(s: *const Schema, w: []const u8) ?[]const u8 {
        for (s.refused_subs) |x| if (eql(x.kind, w)) return x.doc;
        return null;
    }

    /// The reason of the MODIFIER error for the handler modifier `word`.
    pub fn handlerModDoc(s: *const Schema, word: []const u8) []const u8 {
        for (s.handler_mods_doc) |m| if (eql(m.name, word)) return m.doc;
        if (eql(word, "capture") or eql(word, "lock")) return "its host has no pointer capture or pointer lock";
        return "its host has no prevent or stop";
    }

    /// The events that the handler modifier `word` goes on (EV1); null: any event.
    pub fn handlerModOn(s: *const Schema, word: []const u8) ?[]const []const u8 {
        for (s.handler_mods_on) |m| if (eql(m.name, word)) return m.on;
        return null;
    }

    /// The reason that `|word` is refused on an event outside `handlerModOn` (EV5); "" : none.
    pub fn handlerModOnDoc(s: *const Schema, word: []const u8) []const u8 {
        for (s.handler_mods_on) |m| if (eql(m.name, word)) return m.doc;
        return "";
    }

    /// The replacement of the retired event `event` (EV1); null: not retired.
    pub fn retired(s: *const Schema, event: []const u8) ?[]const u8 {
        for (s.retired_events) |r| if (eql(r.name, event)) return r.use;
        return null;
    }

    /// The `hole_free` entry of `tag` (HE1).
    pub fn holeFree(s: *const Schema, tag: []const u8) ?*const HoleFree {
        for (s.hole_free) |*h| if (eql(h.tag, tag)) return h;
        return null;
    }
    pub fn isVoid(s: *const Schema, tag: []const u8) bool {
        return has(s.void_elements, tag);
    }
    pub fn isRawText(s: *const Schema, tag: []const u8) bool {
        return has(s.raw_text, tag);
    }
    pub fn isRawContent(s: *const Schema, tag: []const u8) bool {
        return has(s.raw_content, tag);
    }
    pub fn isFlag(s: *const Schema, attr: []const u8) bool {
        return has(s.flag_attrs, attr);
    }
    pub fn isLive(s: *const Schema, tag: []const u8, attr: []const u8) bool {
        for (s.live_value) |l| if (eql(l.tag, tag) and eql(l.attr, attr)) return true;
        return false;
    }
    pub fn element(s: *const Schema, tag: []const u8) ?*const Element {
        for (s.elements) |*e| if (eql(e.name, tag)) return e;
        return null;
    }
    /// `name` is an attribute of `tag`: one of the schema's or of the element's. Open: any name.
    pub fn isAttr(s: *const Schema, tag: []const u8, name: []const u8) bool {
        if (!s.closed or has(s.attributes, name)) return true;
        const e = s.element(tag) orelse return false;
        return has(e.attrs, name);
    }
    /// The typed event of an element handler on `event` (KE1); null: the event text, a `Str`.
    pub fn eventValue(s: *const Schema, event: []const u8) ?*const EventValue {
        return s.eventValueOn(event, "", &.{});
    }
    /// The typed event of `on<event>` on `tag` with the static attributes `statics`: an entry
    /// for the element (its `tag` and static `type`) wins over one for any element.
    pub fn eventValueOn(s: *const Schema, event: []const u8, tag: []const u8, statics: []const Match) ?*const EventValue {
        var any: ?*const EventValue = null;
        for (s.event_values) |*v| if (has(v.events, event)) {
            if (v.tag.len == 0) {
                if (any == null) any = v;
                continue;
            }
            if (!eql(v.tag, tag)) continue;
            if (v.types.len > 0) {
                const ty = for (statics) |m| {
                    if (eql(m.attr, "type")) break m.text;
                } else continue;
                if (!has(v.types, ty)) continue;
            }
            return v;
        };
        return any;
    }
    /// `name` is a key value of `key_values`, or of the open families `F<digits>` and
    /// `Soft<digits>` (the W3C list names F1 to F12 and Soft1 to Soft4 as their first indexes).
    pub fn isKeyValue(s: *const Schema, name: []const u8) bool {
        if (has(s.key_values, name)) return true;
        for ([_][]const u8{ "F", "Soft" }) |p| if (std.mem.startsWith(u8, name, p) and name.len > p.len) {
            for (name[p.len..]) |c| {
                if (!std.ascii.isDigit(c)) break;
            } else return true;
        };
        return false;
    }
    /// `name` is a code value of `key_codes`, or of the open family `F<digits>` (browsers
    /// send `F13` to `F24`; the W3C list names F1 to F12).
    pub fn isKeyCode(s: *const Schema, name: []const u8) bool {
        if (has(s.key_codes, name)) return true;
        if (std.mem.startsWith(u8, name, "F") and name.len > 1) {
            for (name[1..]) |c| {
                if (!std.ascii.isDigit(c)) return false;
            }
            return true;
        }
        return false;
    }
    /// `on<event>` is known: open and closed schemas alike (XS1).
    pub fn isEvent(s: *const Schema, event: []const u8) bool {
        return has(s.events, event);
    }
    pub fn isPass(s: *const Schema, prefix: []const u8) bool {
        return has(s.pass_prefixes, prefix);
    }
    pub fn refusedDirective(s: *const Schema, prefix: []const u8) ?[]const u8 {
        for (s.refused_directives) |d| if (eql(d.prefix, prefix)) return d.doc;
        return null;
    }
    pub fn directive(s: *const Schema, prefix: []const u8) ?*const Directive {
        for (s.directives) |*d| if (eql(d.prefix, prefix)) return d;
        return null;
    }
    /// The `bind:` entry of `name` on `tag`, whose static attributes are `statics`: an entry
    /// for the tag with a `when` that matches, else the one for the tag, else one for any
    /// element with a `when` that matches, else the one for any element. A `refuse` entry
    /// takes part.
    pub fn bindOf(s: *const Schema, tag: []const u8, name: []const u8, statics: []const Match) ?*const Bind {
        return s.bindOfType(tag, name, statics, null);
    }
    /// `bindOf` for a field whose declared type is of kind `ty` (FM10; null: unknown): an
    /// entry for the tag wins, then one for the kind, then one with a `when`.
    pub fn bindOfType(s: *const Schema, tag: []const u8, name: []const u8, statics: []const Match, ty: ?Bind.Ty) ?*const Bind {
        var best: ?*const Bind = null;
        var rank: u8 = 0;
        for (s.bind) |*b| if (eql(b.name, name)) {
            if (!b.isOn(tag)) continue;
            if (!b.when.in(statics)) continue;
            if (!b.takes(ty)) continue;
            const r: u8 = 1 + @as(u8, if (b.tag.len > 0) 4 else 0) + @as(u8, if (b.types.len > 0) 2 else 0) + @as(u8, if (b.when.attr.len > 0) 1 else 0);
            if (r > rank) {
                best = b;
                rank = r;
            }
        };
        return best;
    }
    /// The typed entry of attribute `name` (the arg of a pass prefix: `bg` of `hover:bg`) on
    /// `tag`: the entry for the tag, else the one for any element.
    pub fn typedOf(s: *const Schema, tag: []const u8, name: []const u8) ?*const Typed {
        var any: ?*const Typed = null;
        for (s.typed) |*t| if (eql(t.name, name)) {
            if (eql(t.tag, tag)) return t;
            if (t.tag.len == 0) any = t;
        };
        return any;
    }
    /// `tag` is a table element: each item of an `{#each}` in it is one element.
    pub fn isTable(s: *const Schema, tag: []const u8) bool {
        const e = s.element(tag) orelse return false;
        return e.table;
    }
    pub fn isDisclose(s: *const Schema, tag: []const u8) bool {
        const e = s.element(tag) orelse return false;
        return e.disclose;
    }
    pub fn isSwap(s: *const Schema, tag: []const u8) bool {
        const e = s.element(tag) orelse return false;
        return e.swap;
    }
    /// The names of the elements with `swap`, for a message.
    pub fn swapNames(s: *const Schema, a: std.mem.Allocator) error{OutOfMemory}![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        var n: usize = 0;
        for (s.elements) |e| if (e.swap) {
            n += 1;
        };
        var i: usize = 0;
        for (s.elements) |e| if (e.swap) {
            if (i > 0) try out.appendSlice(a, if (i + 1 == n) " or " else ", ");
            try out.print(a, "`<{s}>`", .{e.name});
            i += 1;
        };
        return out.items;
    }
    /// The subscription of tag `<boink:<w>>`.
    pub fn sub(s: *const Schema, w: []const u8) ?*const Sub {
        for (s.subs) |*x| if (eql(x.word(), w)) return x;
        return null;
    }
    /// The known args of a `static` directive (empty when it names no set).
    pub fn argsOf(s: *const Schema, d: *const Directive) []const Arg {
        for (s.arg_sets) |x| if (eql(x.name, d.arg_set)) return x.args;
        return &.{};
    }
    /// The known arg `name` of a `static` directive.
    pub fn argOf(s: *const Schema, d: *const Directive, name: []const u8) ?*const Arg {
        for (s.argsOf(d)) |*x| if (eql(x.name, name)) return x;
        return null;
    }
    /// The refusal of kind `arg` of directive `prefix`, if the target refuses it.
    pub fn refusedOf(s: *const Schema, prefix: []const u8, arg: []const u8) ?*const Refused {
        for (s.refused) |*r| if (eql(r.arg, arg) and (r.prefix.len == 0 or eql(r.prefix, prefix))) return r;
        return null;
    }
    /// `d` is an animation directive: a `static` directive of the engine module.
    pub fn isEngine(s: *const Schema, d: *const Directive) bool {
        return d.form == .static and s.engine.len > 0 and eql(d.module, s.engine);
    }
};

/// One hole of a fold template: `${name:type=default}`.
pub const Hole = struct { name: []const u8, ty: HoleType, def: []const u8 };
pub const HoleType = enum { int, dec, css };

/// The hole at `spec[at..]` (`at` is the `$`), and the offset after its `}`. Null: no hole.
pub fn holeAt(spec: []const u8, at: usize) ?struct { hole: Hole, end: usize } {
    if (!std.mem.startsWith(u8, spec[at..], "${")) return null;
    const close = std.mem.indexOfScalarPos(u8, spec, at, '}') orelse return null;
    const body = spec[at + 2 .. close];
    const colon = std.mem.indexOfScalar(u8, body, ':') orelse return null;
    const eq = std.mem.indexOfScalarPos(u8, body, colon, '=') orelse return null;
    const ty = std.meta.stringToEnum(HoleType, body[colon + 1 .. eq]) orelse return null;
    if (colon == 0) return null;
    return .{ .hole = .{ .name = body[0..colon], .ty = ty, .def = body[eq + 1 ..] }, .end = close + 1 };
}

/// What is wrong with the holes of a fold template; null: nothing.
fn holesError(comptime spec: []const u8) ?[]const u8 {
    @setEvalBranchQuota(1_000_000);
    var k: usize = 0;
    while (std.mem.indexOfScalarPos(u8, spec, k, '$')) |at| {
        const h = holeAt(spec, at) orelse return "a `$` that is not a hole `${name:type=default}` (type int, dec or css)";
        k = h.end;
    }
    return null;
}

/// `pattern` with `{arg}` replaced by `arg`: the text before, and after, the arg.
pub fn splitArg(pattern: []const u8) struct { pre: []const u8, post: []const u8 } {
    const k = std.mem.indexOf(u8, pattern, "{arg}") orelse return .{ .pre = pattern, .post = "" };
    return .{ .pre = pattern[0..k], .post = pattern[k + "{arg}".len ..] };
}

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

/// Two `types` lists of `bind:` entries share a kind, or both are empty (any).
fn typesMeet(a: []const Bind.Ty, b: []const Bind.Ty) bool {
    if (a.len == 0 or b.len == 0) return a.len == b.len;
    for (a) |x| for (b) |y| if (x == y) return true;
    return false;
}

fn has(list: []const []const u8, name: []const u8) bool {
    for (list) |x| if (eql(x, name)) return true;
    return false;
}

// ---- the schemas of this repository ----

const core_file: Schema = @import("core_boink");
const html_file: Schema = @import("html_boink");
const dvui_file: Schema = @import("dvui_boink");
const macos_file: Schema = @import("macos_boink");
const mobile_file: Schema = @import("mobile_boink");

/// The schemas that an `include` can name.
const files = [_]struct { name: []const u8, s: Schema }{
    .{ .name = "core", .s = core_file },
    .{ .name = "html", .s = html_file },
    .{ .name = "dvui", .s = dvui_file },
    .{ .name = "macos", .s = macos_file },
    .{ .name = "mobile", .s = mobile_file },
};

/// The core schema, alone (every frontend includes it).
pub const core: Schema = resolve(core_file);
/// The HTML schema with core: the web.
pub const html: Schema = resolve(html_file);
/// The DVUI schema with core (`packages/dvui/boink.zon`): a closed vocabulary.
pub const dvui: Schema = resolve(dvui_file);
/// The DVUI schema with the view lowering (step DL), which no shipped target uses: the unit
/// tests of gen.zig keep that lowering compiled and tested.
pub const dvui_view: Schema = blk: {
    var s = dvui;
    s.lowering = .view;
    break :blk s;
};
/// The macOS schema with core (`packages/macos/boink.zon`): a closed vocabulary, the op list.
pub const macos: Schema = resolve(macos_file);

/// The Blitz target (NV1b): the html schema less what the Blitz host cannot do. A desktop
/// app has one port, the router's `boink.nav` (RT5; `<boink:port>` of another name has no page
/// to send to), and a `<select>` with
/// `multiple` or a `size` over 1 is drawn as a drop-down list of one choice. The web keeps
/// them: this is a copy of `html` that names `platforms/blitz`, so a change of `html` is a
/// change of Blitz too.
pub const blitz: Schema = blk: {
    // The loops over the lists of html are more than the 1000 branches of the default.
    @setEvalBranchQuota(10_000);
    var s = html;
    s.name = "blitz";
    s.platforms = &.{"platforms/blitz"};
    // Blitz runs no JavaScript.
    s.custom_elements = null;
    if (s.form) |w| {
        var nw = w;
        nw.orphans = false;
        s.form = nw;
    }
    var kept: [html.subs.len]Sub = undefined;
    var n_kept: usize = 0;
    for (html.subs) |x| {
        // A media query of any text needs the CSS engine of a browser (`refused_subs` below).
        if (eql(x.word(), "match")) continue;
        // No region formats in the Blitz host yet (`refused_subs` below).
        if (eql(x.word(), "region")) continue;
        // No paste outside a text field in the Blitz host yet (`refused_subs` below).
        if (eql(x.word(), "paste")) continue;
        // JS runs on the web only (`refused_subs` below).
        if (eql(x.word(), "listen")) continue;
        var k = x;
        // Only the router's port: the name is one of the words, which add no value.
        if (eql(x.word(), "port")) {
            k.check = .words;
            k.words = &.{.{ .name = "boink.nav", .values = &.{} }};
            k.doc = "the router's port `boink.nav` (Blitz has no other port: a desktop app has no page to send them; keep the state in the model and call the OS through `pf.Desktop`, `pf.File` and `pf.Process`)";
        }
        if (eql(x.word(), "window")) {
            k.read = "";
            k.read_import = "";
            k.no_read = "Blitz runs no JavaScript, so a window event has no parts to read: the handler gets the event text (the key of a key event)";
        }
        // The host reads two features of the window (ui.rs `media_value`).
        if (eql(x.word(), "media")) {
            k.words = x.words[0..2];
            var refused: [x.words.len - 2]RefusedWord = undefined;
            for (x.words[2..], 0..) |w, i| refused[i] = .{ .name = w.name, .doc = "the Blitz host reads `prefers-color-scheme` and `prefers-reduced-motion` only" };
            const frozen = refused;
            k.refused_words = &frozen;
            k.doc = "a media feature (prefers-color-scheme, prefers-reduced-motion): feature, on";
        }
        if (eql(x.word(), "status")) {
            k.words = &.{ .{ .name = "focused", .values = &.{} }, .{ .name = "visible", .values = &.{} } };
            k.refused_words = &.{.{ .name = "online", .doc = "a desktop app on Blitz has no network state; an `Http` request that fails gives its error" }};
            k.doc = "a fact of the window (focused, visible), at mount and on each change: of, on";
        }
        kept[n_kept] = k;
        n_kept += 1;
    }
    const subs = kept[0..n_kept].*;
    s.subs = &subs;
    s.refused_subs = html.refused_subs ++ &[_]RefusedSub{
        .{ .kind = "region", .doc = "the Blitz host does not report the user's region yet. `Region.current!` gives `Region.default` there." },
        .{ .kind = "match", .doc = "a media query of any text needs the CSS engine of a browser. Blitz reads the features of `<boink:media>`; keep a width in the model from `onsize` when the web has it." },
        .{ .kind = "listen", .doc = "it runs JS effects, which only the web has." },
        .{ .kind = "paste", .doc = "a paste outside a text field does not reach a Blitz app yet. macOS has `<boink:paste>`." },
    };
    // No ResizeObserver and no IntersectionObserver in the Blitz host yet (web-apis 3.1.4).
    var events: [html.events.len][]const u8 = undefined;
    var n_events: usize = 0;
    for (html.events) |e| if (!eql(e, "size") and !eql(e, "visible")) {
        events[n_events] = e;
        n_events += 1;
    };
    const events_final = events[0..n_events].*;
    s.events = &events_final;
    s.retired_events = html.retired_events ++ &[_]RetiredEvent{
        .{ .name = "size", .use = "the Blitz host does not watch the size of an element yet. Give the element its size in CSS (`width`, `flex`, a grid), so that the model does not need it." },
        .{ .name = "visible", .use = "the Blitz host does not watch what is in view yet. A lazy list (`{#each ... lazy}`) mounts only the rows in view." },
    };
    // Blitz draws no audio and no video: the media binds of html are refusals here.
    var binds: [html.bind.len + media_binds.len]Bind = undefined;
    var n_binds: usize = 0;
    for (html.bind) |b| if (!isMediaBind(b)) {
        binds[n_binds] = b;
        n_binds += 1;
    };
    for (media_binds) |name| {
        binds[n_binds] = .{ .name = name, .tags = &.{ "audio", "video" }, .refuse = "`bind:" ++ name ++ "` on `<audio>` or `<video>`: Blitz draws no audio and no video, so the element plays nothing. Play a sound with `Media.play_sound!` on the web, or leave the element out of the desktop app." };
        n_binds += 1;
    }
    const binds_final = binds[0..n_binds].*;
    s.bind = &binds_final;
    s.refused_attrs = html.refused_attrs ++ &[_]RefusedAttr{
        .{ .tag = "select", .attr = "multiple", .doc = "Blitz draws a `<select>` as a drop-down list of one choice, so `multiple` does nothing there. Use checkboxes for a choice of many (docs/RECIPES.md, \"Desktop on Blitz\")." },
        .{ .tag = "select", .attr = "size", .over = 1, .doc = "Blitz draws a `<select>` as a drop-down list of one choice, so a `size` over 1 does nothing there. Remove `size`, or use radio buttons (docs/RECIPES.md, \"Desktop on Blitz\")." },
    };
    break :blk s;
};

/// The binds of `<audio>` and `<video>` (web-apis 3.1.3): one contract for every schema
/// that has a playback element, with hole kind 15. The schema test "media bind contract"
/// checks the names and the field types of each schema.
pub const media_binds = [_][]const u8{ "paused", "time", "volume", "muted", "rate" };

/// `b` is an entry of a media bind: for `<audio>` and `<video>`.
fn isMediaBind(b: Bind) bool {
    return has(b.tags, "audio") or eql(b.tag, "audio") or eql(b.tag, "video");
}

/// The mobile schema (`packages/mobile/boink.zon`): the union of the Android and iOS hosts.
/// Not a target: `android` and `ios` are copies of it, as `blitz` is of `html`.
pub const mobile: Schema = resolve(mobile_file);

/// A copy of `mobile` for the host of `platforms/<name>`. The port is the router's `boink.nav`
/// only. `refuse` is the attribute of the other host: a literal value is REFUSED ATTRIBUTE,
/// and it is not in the element or `typed`, so a hole value is UNKNOWN ATTRIBUTE.
fn mobileHost(comptime name: []const u8, comptime refuse: RefusedAttr) Schema {
    @setEvalBranchQuota(100_000);
    var s = mobile;
    s.name = name;
    s.platforms = &.{"platforms/" ++ name};
    var kept: [mobile.subs.len]Sub = undefined;
    for (mobile.subs, 0..) |x, i| {
        kept[i] = x;
        if (eql(x.word(), "port")) {
            kept[i].check = .words;
            kept[i].words = &.{.{ .name = "boink.nav", .values = &.{} }};
            kept[i].doc = "the router's port `boink.nav` (the " ++ name ++ " host runs no other port)";
        }
    }
    const subs = kept;
    s.subs = &subs;
    var els: [mobile.elements.len]Element = undefined;
    for (mobile.elements, 0..) |e, i| {
        els[i] = e;
        if (!eql(e.name, refuse.tag)) continue;
        var attrs: [e.attrs.len][]const u8 = undefined;
        var n: usize = 0;
        for (e.attrs) |x| if (!eql(x, refuse.attr)) {
            attrs[n] = x;
            n += 1;
        };
        if (n == e.attrs.len) @compileError("boink schema `" ++ name ++ "`: `<" ++ refuse.tag ++ ">` has no `" ++ refuse.attr ++ "` to refuse");
        const frozen = attrs[0..n].*;
        els[i].attrs = &frozen;
    }
    const elements = els;
    s.elements = &elements;
    var typed: [mobile.typed.len]Typed = undefined;
    var nt: usize = 0;
    for (mobile.typed) |t| if (!(eql(t.name, refuse.attr) and (t.tag.len == 0 or eql(t.tag, refuse.tag)))) {
        typed[nt] = t;
        nt += 1;
    };
    const typed_final = typed[0..nt].*;
    s.typed = &typed_final;
    s.refused_attrs = &.{refuse};
    return s;
}

/// The Android target (Compose): `mobile` less the SwiftUI extension `image.ios-symbol`.
pub const android: Schema = mobileHost("android", .{ .tag = "image", .attr = "ios-symbol", .doc = "SF Symbols require SwiftUI. Use `asset` on a shared image." });
/// The iOS target (SwiftUI): `mobile` less the Compose extension `button.compose-ripple-color`.
/// It has no `lazy` entry: the SwiftUI host does not know op LAZY yet, so `lazy` is LAZY TARGET.
pub const ios: Schema = blk: {
    var s = mobileHost("ios", .{ .tag = "button", .attr = "compose-ripple-color", .doc = "Material ripple color requires Compose. Use the native button feedback." });
    s.lazy = null;
    break :blk s;
};

/// `s` with its includes: the lists of the included schemas first, then its own; the
/// subscriptions sorted by `order`. Duplicate names are a compile error.
pub fn resolve(comptime s: Schema) Schema {
    @setEvalBranchQuota(100_000);
    var r = s;
    r.include = &.{};
    for (s.include) |inc| {
        const f = for (files) |x| {
            if (eql(x.name, inc)) break resolve(x.s);
        } else @compileError("boink schema `" ++ s.name ++ "`: no schema `" ++ inc ++ "` to include");
        r.elements = f.elements ++ r.elements;
        r.attributes = f.attributes ++ r.attributes;
        r.void_elements = f.void_elements ++ r.void_elements;
        r.raw_text = f.raw_text ++ r.raw_text;
        r.raw_content = f.raw_content ++ r.raw_content;
        r.flag_attrs = f.flag_attrs ++ r.flag_attrs;
        r.live_value = f.live_value ++ r.live_value;
        r.events = f.events ++ r.events;
        r.event_values = f.event_values ++ r.event_values;
        r.key_values = f.key_values ++ r.key_values;
        r.key_codes = f.key_codes ++ r.key_codes;
        r.bind = f.bind ++ r.bind;
        // A frontend's own directives first, then the included (core) ones: the order of
        // messages and completion.
        r.directives = r.directives ++ f.directives;
        r.arg_sets = f.arg_sets ++ r.arg_sets;
        r.pass_prefixes = f.pass_prefixes ++ r.pass_prefixes;
        r.subs = f.subs ++ r.subs;
        r.typed = f.typed ++ r.typed;
        r.refused = f.refused ++ r.refused;
        r.nest = f.nest ++ r.nest;
        if (r.holes.attr == 0) r.holes.attr = f.holes.attr;
        if (r.holes.live == 0) r.holes.live = f.holes.live;
        if (r.holes.flag == 0) r.holes.flag = f.holes.flag;
        if (r.engine.len == 0) r.engine = f.engine;
        // The lowering is the platform's: a schema that others include does not set it.
        if (f.lowering != .ops) @compileError("boink schema `" ++ inc ++ "`: `lowering` is for a frontend; an included schema cannot set it");
        if (!f.awaits) @compileError("boink schema `" ++ inc ++ "`: `awaits` is for a frontend; an included schema cannot set it");
        if (f.aria != null) @compileError("boink schema `" ++ inc ++ "`: `aria` is for a frontend; an included schema cannot set it");
        if (f.content != null) @compileError("boink schema `" ++ inc ++ "`: `content` is for a frontend; an included schema cannot set it");
        if (f.group.tag.len > 0) @compileError("boink schema `" ++ inc ++ "`: `group` is for a frontend; an included schema cannot set it");
        if (f.form != null) @compileError("boink schema `" ++ inc ++ "`: `form` is for a frontend; an included schema cannot set it");
        if (f.script_urls != .keep) @compileError("boink schema `" ++ inc ++ "`: `script_urls` is for a frontend; an included schema cannot set it");
        if (f.hole_free.len > 0) @compileError("boink schema `" ++ inc ++ "`: `hole_free` is for a frontend; an included schema cannot set it");
        if (f.lazy != null) @compileError("boink schema `" ++ inc ++ "`: `lazy` is for a frontend; an included schema cannot set it");
        if (f.handler_mods.len > 0 or f.handler_mods_doc.len > 0 or f.handler_mods_on.len > 0) @compileError("boink schema `" ++ inc ++ "`: `handler_mods` is for a frontend; an included schema cannot set it");
        if (f.attrs_on.len > 0) @compileError("boink schema `" ++ inc ++ "`: `attrs_on` is for a frontend; an included schema cannot set it");
        if (f.retired_events.len > 0 or f.value_events.len > 0) @compileError("boink schema `" ++ inc ++ "`: `retired_events` and `value_events` are for a frontend; an included schema cannot set them");
    }
    if (eventsError(r)) |why| @compileError("boink schema `" ++ s.name ++ "`: " ++ why);
    if (nestError(r)) |why| @compileError("boink schema `" ++ s.name ++ "`: " ++ why);
    // A static directive with no `module` imports the engine.
    var dirs: [r.directives.len]Directive = r.directives[0..r.directives.len].*;
    for (&dirs) |*d| if (d.form == .static and d.module.len == 0) {
        d.module = r.engine;
    };
    const dirs_final = dirs;
    r.directives = &dirs_final;
    // An included kind that the frontend refuses (RT11: DVUI and core's `leave`) is not one
    // of its subscriptions: `refusedSub` gives its reason.
    var subs: [r.subs.len]Sub = undefined;
    var n_subs: usize = 0;
    for (r.subs) |x| if (r.refusedSub(x.word()) == null) {
        subs[n_subs] = x;
        n_subs += 1;
    };
    std.mem.sort(Sub, subs[0..n_subs], {}, struct {
        fn lt(_: void, a: Sub, b: Sub) bool {
            return a.order < b.order;
        }
    }.lt);
    const sorted = subs[0..n_subs].*;
    r.subs = &sorted;
    for (r.directives, 0..) |d, i| {
        for (r.directives[0..i]) |e| if (eql(d.prefix, e.prefix)) @compileError("boink schema `" ++ s.name ++ "`: two directives `" ++ d.prefix ++ ":`");
        if (has(r.pass_prefixes, d.prefix)) @compileError("boink schema `" ++ s.name ++ "`: `" ++ d.prefix ++ ":` is a directive and a pass prefix");
        if (d.form == .hole and std.mem.count(u8, d.value, "{value}") != 1) @compileError("boink schema `" ++ s.name ++ "`: the `value` of `" ++ d.prefix ++ ":` needs `{value}` one time");
        if (d.form == .static) {
            if (d.call.len == 0) @compileError("boink schema `" ++ s.name ++ "`: `" ++ d.prefix ++ ":` needs a `call`");
            if (std.mem.indexOf(u8, d.arg, "{arg}") == null) @compileError("boink schema `" ++ s.name ++ "`: the `arg` of `" ++ d.prefix ++ ":` needs `{arg}`");
            if (d.arg_set.len > 0) for (r.arg_sets) |x| {
                if (eql(x.name, d.arg_set)) break;
            } else @compileError("boink schema `" ++ s.name ++ "`: no arg set `" ++ d.arg_set ++ "`");
            for (d.mods, 0..) |m, k| for (d.mods[0..k]) |n| if (eql(m.name, n.name)) @compileError("boink schema `" ++ s.name ++ "`: two modifiers `|" ++ m.name ++ "` of `" ++ d.prefix ++ ":`");
            for (r.argsOf(&d)) |x| {
                if (x.fold.len > 0 and d.attr.len == 0) @compileError("boink schema `" ++ s.name ++ "`: `" ++ d.prefix ++ ":` has fold templates and needs `attr`");
                for (x.fold) |f| if (holesError(f.spec)) |why| @compileError("boink schema `" ++ s.name ++ "`: the fold of `" ++ x.name ++ "` for " ++ f.module ++ ": " ++ why);
                for (x.inert) |m| if (d.mod(m) == null) @compileError("boink schema `" ++ s.name ++ "`: `" ++ x.name ++ "` names `|" ++ m ++ "`, not a modifier of `" ++ d.prefix ++ ":`");
            }
        } else if (d.mods.len > 0 or d.call.len > 0) @compileError("boink schema `" ++ s.name ++ "`: only a `static` directive has `call` and `mods`");
    }
    for (r.directives) |d| if (d.join and d.form != .hole) @compileError("boink schema `" ++ s.name ++ "`: only a `hole` directive has `join`");
    for (r.subs, 0..) |x, i| for (r.subs[0..i]) |y| {
        if (eql(x.kind, y.kind) or eql(x.word(), y.word())) @compileError("boink schema `" ++ s.name ++ "`: two subscriptions `" ++ x.kind ++ "`");
        if (x.order == y.order) @compileError("boink schema `" ++ s.name ++ "`: `" ++ x.kind ++ "` and `" ++ y.kind ++ "` have the same order");
    };
    for (r.bind, 0..) |b, i| {
        const on = b.tag ++ (if (b.when.attr.len > 0) " " ++ b.when.attr ++ "=\"" ++ b.when.text ++ "\"" else "");
        for (r.bind[0..i]) |c| if (eql(b.name, c.name) and eql(b.tag, c.tag) and eql(b.when.attr, c.when.attr) and eql(b.when.text, c.when.text) and typesMeet(b.types, c.types)) @compileError("boink schema `" ++ s.name ++ "`: two `bind:" ++ b.name ++ "` for `" ++ on ++ "` and one field type");
        if (b.when.attr.len == 0 and b.when.text.len > 0) @compileError("boink schema `" ++ s.name ++ "`: the `when` of `bind:" ++ b.name ++ "` has `text` and needs `attr`");
        if (b.refuse.len > 0) {
            if (b.hole != 0 or b.event.len > 0 or b.decode.len > 0 or b.attr.len > 0 or b.prop.len > 0 or !eql(b.value, (Bind{ .name = "" }).value))
                @compileError("boink schema `" ++ s.name ++ "`: `bind:" ++ b.name ++ "` for `" ++ on ++ "` refuses, so it has no `hole`, `value`, `event`, `decode`, `attr` or `prop`");
            continue;
        }
        // FM10: `select multiple` has no hole of its own: each option has its flag hole.
        if ((b.hole == 0 and b.option_prop.len == 0) or b.event.len == 0) @compileError("boink schema `" ++ s.name ++ "`: `bind:" ++ b.name ++ "` needs a `hole` and an `event`");
        if (b.hole != 0 and std.mem.count(u8, b.value, "{value}") != 1) @compileError("boink schema `" ++ s.name ++ "`: the `value` of `bind:" ++ b.name ++ "` needs `{value}` one time");
        if (b.options.len == 0 and b.options_attr.len == 0 and !b.peers and (std.mem.indexOf(u8, b.value, "{options}") != null or std.mem.indexOf(u8, b.decode, "{options}") != null)) @compileError("boink schema `" ++ s.name ++ "`: `bind:" ++ b.name ++ "` uses `{options}` and needs `options`");
        if (b.options.len > 0 and (std.mem.indexOf(u8, b.option_value, "{option}") == null or std.mem.indexOf(u8, b.option_value, "{options}") == null)) @compileError("boink schema `" ++ s.name ++ "`: the `option_value` of `bind:" ++ b.name ++ "` needs `{option}` and `{options}`");
        if ((b.option_prop.len == 0) != (b.option_flag.len == 0) or (b.option_prop.len > 0 and b.options.len == 0)) @compileError("boink schema `" ++ s.name ++ "`: `bind:" ++ b.name ++ "` has `option_prop` and `option_flag` together, with `options`");
        if (b.attr.len == 0 and (std.mem.indexOf(u8, b.value, "{attr}") != null or std.mem.indexOf(u8, b.decode, "{attr}") != null)) @compileError("boink schema `" ++ s.name ++ "`: `bind:" ++ b.name ++ "` uses `{attr}` and needs `attr`");
    }
    for (r.typed, 0..) |t, i| {
        for (r.typed[0..i]) |x| if (eql(t.name, x.name) and eql(t.tag, x.tag)) @compileError("boink schema `" ++ s.name ++ "`: two typed attributes `" ++ t.name ++ "` for `" ++ t.tag ++ "`");
        if (std.mem.count(u8, t.value, "{value}") != 1) @compileError("boink schema `" ++ s.name ++ "`: the `value` of the typed attribute `" ++ t.name ++ "` needs `{value}` one time");
        // An entry with `words` alone checks the static text of a flag (`indeterminate="true"` is an error).
        if (has(r.flag_attrs, t.name) and (t.words.len == 0 or !eql(t.value, (Typed{ .name = "" }).value))) @compileError("boink schema `" ++ s.name ++ "`: `" ++ t.name ++ "` is a flag; a flag has its own hole");
        for (r.live_value) |l| if (eql(l.attr, t.name) and (t.tag.len == 0 or eql(l.tag, t.tag))) @compileError("boink schema `" ++ s.name ++ "`: `" ++ t.name ++ "` is a live value; a live value has its own hole");
        if (r.closed and t.tag.len > 0 and !r.isAttr(t.tag, t.name)) @compileError("boink schema `" ++ s.name ++ "`: the typed attribute `" ++ t.name ++ "` is not an attribute of `" ++ t.tag ++ "`");
        if (r.closed and t.tag.len == 0 and !has(r.attributes, t.name)) for (r.elements) |e| {
            if (has(e.attrs, t.name)) break;
        } else @compileError("boink schema `" ++ s.name ++ "`: the typed attribute `" ++ t.name ++ "` is not an attribute");
        if (t.tag.len > 0 and r.element(t.tag) == null and r.closed) @compileError("boink schema `" ++ s.name ++ "`: the typed attribute `" ++ t.name ++ "` names `" ++ t.tag ++ "`, not an element");
        if (t.check != .keys and (t.reserved.len > 0 or t.owner_attr.len > 0 or t.shadowed_by.len > 0)) @compileError("boink schema `" ++ s.name ++ "`: `reserved`, `owner_attr` and `shadowed_by` of `" ++ t.name ++ "` need `check = .keys`");
        if (t.reserved.len > 0 and t.owner_attr.len == 0) @compileError("boink schema `" ++ s.name ++ "`: the `reserved` keys of `" ++ t.name ++ "` need an `owner_attr`");
        if (t.owner_attr.len > 0 and r.closed and !r.isAttr(t.tag, t.owner_attr)) @compileError("boink schema `" ++ s.name ++ "`: the `owner_attr` `" ++ t.owner_attr ++ "` is not an attribute of `" ++ t.tag ++ "`");
        if (t.shadowed_by.len > 0 and r.closed and !r.isAttr(t.shadowed_by, t.name)) @compileError("boink schema `" ++ s.name ++ "`: the `shadowed_by` element `" ++ t.shadowed_by ++ "` has no attribute `" ++ t.name ++ "`");
    }
    if (r.builder.rows) |rows| for ([_][]const u8{ rows.parent, rows.row, rows.group }) |t| if (t.len == 0) @compileError("boink schema `" ++ s.name ++ "`: a `rows` rule needs `parent`, `row` and `group`");
    for (r.elements, 0..) |e, i| {
        for (r.elements[0..i]) |x| if (eql(e.name, x.name)) @compileError("boink schema `" ++ s.name ++ "`: two elements `" ++ e.name ++ "`");
        for (e.name) |c| if (!isTagChar(c) or c == ':') @compileError("boink schema `" ++ s.name ++ "`: `" ++ e.name ++ "` is not a tag name");
    }
    // A closed vocabulary names each element and attribute that its other lists use.
    if (r.closed) {
        if (r.elements.len == 0) @compileError("boink schema `" ++ s.name ++ "`: a closed schema needs `elements`");
        for (r.live_value) |l| if (!r.isAttr(l.tag, l.attr)) @compileError("boink schema `" ++ s.name ++ "`: the live value `" ++ l.attr ++ "` of `" ++ l.tag ++ "` is not an attribute of it");
        for (r.flag_attrs) |f| {
            if (has(r.attributes, f)) continue;
            for (r.elements) |e| {
                if (has(e.attrs, f)) break;
            } else @compileError("boink schema `" ++ s.name ++ "`: the flag `" ++ f ++ "` is not an attribute");
        }
        for (r.bind) |b| if (b.refuse.len == 0) {
            if (b.tag.len > 0 and !r.isAttr(b.tag, b.propName())) @compileError("boink schema `" ++ s.name ++ "`: `bind:" ++ b.name ++ "` of `" ++ b.tag ++ "` writes `" ++ b.propName() ++ "`, not an attribute of it");
            if (!has(r.events, b.event)) @compileError("boink schema `" ++ s.name ++ "`: the event `" ++ b.event ++ "` of `bind:" ++ b.name ++ "` is not in `events`");
        };
        for (r.void_elements ++ r.raw_text ++ r.raw_content) |t| if (r.element(t) == null) @compileError("boink schema `" ++ s.name ++ "`: `" ++ t ++ "` is not an element");
    }
    if (lazyError(r)) |why| @compileError("boink schema `" ++ s.name ++ "`: " ++ why);
    if (r.roots) |x| {
        if (r.element(x.tag) != null) @compileError("boink schema `" ++ s.name ++ "`: the `roots` element `" ++ x.tag ++ "` is implicit, not an element");
        for (x.tags) |t| if (r.closed and r.element(t) == null) @compileError("boink schema `" ++ s.name ++ "`: the `roots` tag `" ++ t ++ "` is not an element");
    }
    if (r.group.tag.len > 0 and r.closed and r.element(r.group.tag) == null) @compileError("boink schema `" ++ s.name ++ "`: the `group` `" ++ r.group.tag ++ "` is not an element");
    return r;
}

/// What is wrong with the `nest` rules of the resolved schema `r`; null: nothing.
/// `resolve` makes it a compile error; the tests call it directly.
fn nestError(comptime r: Schema) ?[]const u8 {
    @setEvalBranchQuota(1_000_000);
    for (r.nest, 0..) |x, i| {
        for (r.nest[0..i]) |y| if (eql(x.tag, y.tag)) return "two nesting rules for `" ++ x.tag ++ "`";
        if (x.doc.len == 0) return "the nesting rule of `" ++ x.tag ++ "` needs `doc`";
        if (x.parents == null and x.kids == null and x.not_within.len == 0) return "the nesting rule of `" ++ x.tag ++ "` needs `parents`, `not_within` or `kids`";
        if (!r.closed) continue;
        if (x.first and x.parents == null) return "the nesting rule of `" ++ x.tag ++ "` has `first`, which needs `parents`";
        if (x.count) |c| if (c.min > c.max) return "the `count` of `" ++ x.tag ++ "` has `min` over `max`";
        const counted: []const []const u8 = if (x.count) |c| &.{c.tag} else &.{};
        const lists = [_][]const []const u8{ &.{x.tag}, x.parents orelse &.{}, x.not_within, x.kids orelse &.{}, counted };
        for (lists) |list| for (list) |tag| if (r.element(tag) == null) return "the nesting rule of `" ++ x.tag ++ "` names `" ++ tag ++ "`, not an element";
    }
    return null;
}

/// What is wrong with the EV1 event tables of the resolved schema `r` (`retired_events`,
/// `value_events`, `handler_mods_on`, `when_read`); null: nothing. `resolve` makes it a
/// compile error; the tests call it directly.
fn eventsError(comptime r: Schema) ?[]const u8 {
    @setEvalBranchQuota(1_000_000);
    for (r.retired_events, 0..) |x, i| {
        if (has(r.events, x.name)) return "`" ++ x.name ++ "` is in `events` and in `retired_events`";
        if (x.use.len == 0) return "the retired event `" ++ x.name ++ "` needs `use`: what replaces it";
        for (r.retired_events[0..i]) |y| if (eql(x.name, y.name)) return "two retired events `" ++ x.name ++ "`";
    }
    for (r.value_events) |v| {
        if (v.events.len == 0 or v.doc.len == 0) return "the value events of `" ++ v.tag ++ "` need `events` and `doc`";
        for (v.events) |e| if (!has(r.events, e)) return "the value event `" ++ e ++ "` of `" ++ v.tag ++ "` is not in `events`";
        if (r.closed and r.element(v.tag) == null) return "the value events name `" ++ v.tag ++ "`, not an element";
    }
    for (r.handler_mods_on) |m| {
        if (!has(r.handler_mods, m.name)) return "`handler_mods_on` names `|" ++ m.name ++ "`, not in `handler_mods`";
        if (m.on.len == 0) return "`|" ++ m.name ++ "` of `handler_mods_on` needs `on`";
        for (m.on) |e| if (!has(r.events, e)) return "`|" ++ m.name ++ "` goes on `" ++ e ++ "`, not in `events`";
    }
    for (r.attrs_on) |x| {
        if (!has(r.attributes, x.name)) return "`attrs_on` names `" ++ x.name ++ "`, not in `attributes`";
        if (x.doc.len == 0) return "`" ++ x.name ++ "` of `attrs_on` needs `doc`";
        for (x.on) |tag| if (r.closed and r.element(tag) == null) return "`attrs_on` names `" ++ tag ++ "`, not an element";
    }
    for (r.event_values) |v| if (v.when_read) |w| {
        if (w.fields.len == 0) return "a `when_read` of `" ++ v.value_type ++ "` needs `fields`";
        for (w.fields) |f| if (v.field(f) == null) return "the `when_read` field `" ++ f ++ "` is not a field of `" ++ v.value_type ++ "`";
        if (std.mem.count(u8, w.value, "{ev}") != 1) return "the `when_read` value of `" ++ v.value_type ++ "` needs `{ev}` one time";
        for (w.events) |e| if (!has(v.events, e)) return "the `when_read` event `" ++ e ++ "` is not an event of `" ++ v.value_type ++ "`";
    };
    return null;
}

/// What is wrong with the `lazy` entry of the resolved schema `r`; null: nothing (or no entry).
fn lazyError(comptime r: Schema) ?[]const u8 {
    const l = r.lazy orelse return null;
    if (l.doc.len == 0) return "a `lazy` needs `doc` (the hover of `lazy`)";
    for (l.parents) |t| if (t.len == 0) return "an empty name in the `parents` of `lazy`";
    if (l.within.len > 0 and l.parents.len == 0) return "the `within` of `lazy` needs `parents`";
    if (l.beside.len > 0 and !l.only) return "the `beside` of `lazy` needs `only`";
    if (r.closed) {
        for (l.beside) |t| if (r.element(t) == null) return "the `beside` element `" ++ t ++ "` of `lazy` is not an element";
        for (l.parents) |t| if (r.element(t) == null) return "the lazy parent `" ++ t ++ "` is not an element";
        if (l.within.len > 0 and r.element(l.within) == null) return "the `within` element `" ++ l.within ++ "` of `lazy` is not an element";
    }
    return null;
}

/// A character of a tag name: `text_input`, `my-el`, `boink:port` (every schema; no HTML
/// tag has `_`, DVUI's have).
pub fn isTagChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '-' or c == ':' or c == '_';
}

// ---- target selection (decision D6 of docs/TEMPLATE_TARGETS.md; docs/BOINK_SCHEMA.md 17.1) ----

/// The targets. An app whose platform no target claims gets the first, HTML.
/// `mobile` is not one: it would shadow `android` and `ios` (the first match wins).
pub const targets = [_]*const Schema{ &html, &dvui, &macos, &blitz, &android, &ios };

/// The target named `name` (`--target=dvui`).
pub fn named(name: []const u8) ?*const Schema {
    // `dvui-dev`: the name `boink dev` gives its DVUI emits; every DVUI build is the same.
    if (eql(name, "dvui-dev")) return &dvui;
    for (targets) |t| if (eql(t.name, name)) return t;
    return null;
}

/// The names of the targets, for a message: `` `html`, `dvui`, `macos`, `blitz`, `android` and `ios` ``.
pub fn targetNames(a: std.mem.Allocator) ![]const u8 {
    var names: [targets.len][]const u8 = undefined;
    for (targets, &names) |t, *n| n.* = t.name;
    return listText(a, &names, "", "");
}

/// The text of the platform string of an app header (`pf: platform "<it>"`).
pub fn platformOf(app_src: []const u8) ?[]const u8 {
    const key = "platform \"";
    const at = std.mem.indexOf(u8, app_src, key) orelse return null;
    const start = at + key.len;
    const end = std.mem.indexOfScalarPos(u8, app_src, start, '"') orelse return null;
    return app_src[start..end];
}

/// The target of a platform string. A path: the target that lists its directory
/// (`../../platforms/dvui/main.roc` is in `platforms/dvui`). A URL: the platform of its
/// release bundle's name (stage.zig `urlPlatform`: `roc-boink-blitz-HASH.tar.zst` is Blitz,
/// `roc-boink-web-...` HTML). No match: HTML.
pub fn forPlatform(platform: []const u8) *const Schema {
    if (stage.isUrl(platform)) return switch (stage.urlPlatform(platform) orelse return targets[0]) {
        .web => &html,
        .blitz => &blitz,
        .macos => &macos,
        .dvui => &dvui,
        .android => &android,
        .ios => &ios,
    };
    const dir = std.fs.path.dirnamePosix(platform) orelse return targets[0];
    for (targets) |t| {
        for (t.platforms) |p| if (eql(dir, p) or (std.mem.endsWith(u8, dir, p) and dir[dir.len - p.len - 1] == '/')) return t;
    }
    return targets[0];
}

/// The target of an app (the text of its `.roc` file).
pub fn forApp(app_src: []const u8) *const Schema {
    return forPlatform(platformOf(app_src) orelse "");
}

/// The target of a template file: from `app.roc` in its directory, else in the nearest
/// parent directory that has one, up to a directory with `.git`. No app: HTML.
pub fn forFile(a: std.mem.Allocator, io: std.Io, boink_path: []const u8) !*const Schema {
    const cwd = std.Io.Dir.cwd();
    const here = try std.process.currentPathAlloc(io, a);
    var dir: []const u8 = try std.fs.path.resolveAlloc(a, &.{ here, std.fs.path.dirname(boink_path) orelse "." });
    while (true) {
        const app = try std.fs.path.join(a, &.{ dir, app_pathm.name });
        if (cwd.readFileAlloc(io, app, a, .limited(1 << 20))) |src| return forApp(src) else |_| {}
        if (cwd.statFile(io, try std.fs.path.join(a, &.{ dir, ".git" }), .{})) |_| break else |_| {}
        dir = std.fs.path.dirname(dir) orelse break;
    }
    return targets[0];
}

/// `a`, `b` and `c`: the names of a list for a message, each in backticks with `pre` and `post`.
pub fn listText(a: std.mem.Allocator, names: []const []const u8, pre: []const u8, post: []const u8) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    for (names, 0..) |n, k| try o.print(a, "{s}`{s}{s}{s}`", .{ if (k == 0) "" else if (k + 1 == names.len) " and " else ", ", pre, n, post });
    return o.items;
}

// ---- tests ----

test "schema: the nest rules are checked; an included schema gives its rules" {
    const bad = [_]struct { rule: Nest, why: []const u8 }{
        .{ .rule = .{ .tag = "menu", .doc = "", .parents = &.{} }, .why = "the nesting rule of `menu` needs `doc`" },
        .{ .rule = .{ .tag = "menu", .doc = "d." }, .why = "the nesting rule of `menu` needs `parents`, `not_within` or `kids`" },
        .{ .rule = .{ .tag = "text", .doc = "d.", .kids = &.{"menu-itm"} }, .why = "the nesting rule of `text` names `menu-itm`, not an element" },
        .{ .rule = .{ .tag = "column", .doc = "d.", .first = true, .not_within = &.{"menu"} }, .why = "the nesting rule of `column` has `first`, which needs `parents`" },
    };
    inline for (bad) |c| {
        comptime var s = macos;
        s.nest = &.{c.rule};
        try std.testing.expectEqualStrings(c.why, (comptime nestError(s)).?);
    }
    const twice: Schema = .{ .name = "t", .nest = &.{ .{ .tag = "a", .doc = "d.", .parents = &.{} }, .{ .tag = "a", .doc = "d.", .parents = &.{} } } };
    try std.testing.expectEqualStrings("two nesting rules for `a`", (comptime nestError(twice)).?);
    const t: Schema = comptime resolve(.{ .name = "test", .include = &.{"core"}, .nest = &.{.{ .tag = "a", .doc = "d.", .parents = &.{} }} });
    try std.testing.expectEqualStrings("a", t.nest[0].tag);
    try std.testing.expectEqual(@as(usize, 0), html.nest.len);
}

test "schema: the EV1 event tables are checked" {
    const ok: Schema = .{ .name = "t", .events = &.{ "a", "b" }, .handler_mods = &.{"capture"}, .handler_mods_on = &.{.{ .name = "capture", .on = &.{"a"} }}, .retired_events = &.{.{ .name = "c", .use = "write `ona`" }}, .value_events = &.{.{ .tag = "x", .events = &.{"a"}, .doc = "d" }} };
    try std.testing.expect(comptime eventsError(ok) == null);
    comptime var bad = ok;
    bad.retired_events = &.{.{ .name = "a", .use = "x" }};
    try std.testing.expectEqualStrings("`a` is in `events` and in `retired_events`", comptime eventsError(bad).?);
    bad = ok;
    bad.value_events = &.{.{ .tag = "x", .events = &.{"z"}, .doc = "d" }};
    try std.testing.expectEqualStrings("the value event `z` of `x` is not in `events`", comptime eventsError(bad).?);
    bad = ok;
    bad.handler_mods_on = &.{.{ .name = "lock", .on = &.{"a"} }};
    try std.testing.expectEqualStrings("`handler_mods_on` names `|lock`, not in `handler_mods`", comptime eventsError(bad).?);
    bad = ok;
    bad.event_values = &.{.{ .events = &.{"a"}, .value = "f({ev})", .value_type = "T", .fields = &.{.{ .name = "s", .ty = "L" }}, .when_read = .{ .fields = &.{"q"}, .value = "g({ev})" } }};
    try std.testing.expectEqualStrings("the `when_read` field `q` is not a field of `T`", comptime eventsError(bad).?);
}

test "schema: html includes core; the lookups" {
    const s = &html;
    try std.testing.expect(s.isVoid("br") and s.isVoid("input") and !s.isVoid("div"));
    try std.testing.expect(s.isRawText("pre") and s.isRawText("textarea") and !s.isRawText("p"));
    try std.testing.expect(s.isRawContent("style") and s.isRawContent("script") and !s.isRawContent("pre"));
    try std.testing.expect(s.isFlag("checked") and s.isFlag("inert") and !s.isFlag("value"));
    try std.testing.expect(s.isLive("input", "value") and s.isLive("select", "value") and !s.isLive("div", "value"));
    try std.testing.expect(s.isPass("xlink") and s.isPass("xmlns") and !s.isPass("fade"));
    try std.testing.expectEqual(@as(u8, 11), s.holes.attr);
    try std.testing.expectEqual(@as(u8, 12), s.holes.live);
    try std.testing.expectEqual(@as(u8, 13), s.holes.flag);
    const st = s.directive("style").?;
    try std.testing.expect(st.form == .hole and st.hole == 14 and !st.join);
    try std.testing.expectEqualStrings("{arg}", st.name);
    try std.testing.expectEqualStrings("boink_str({value})", st.value);
    try std.testing.expect(s.directive("bind").?.form == .bind);
    // `class:` is a hole entry (16): attribute `class`, joined, kind 11.
    const cl = s.directive("class").?;
    try std.testing.expect(cl.form == .hole and cl.join and cl.hole == 11);
    try std.testing.expectEqualStrings("class", cl.name);
    try std.testing.expectEqualStrings("if ({value}) \"{arg}\" else \"\"", cl.value);
    try std.testing.expect(s.directive("fade") == null and s.directive("xlink") == null);
    // KE1: `onkeydown` and `onkeyup` take an `Html.KeyEvent`; the key values of W3C.
    const kv = s.eventValue("keyup").?;
    try std.testing.expectEqualStrings("Html.KeyEvent", kv.value_type);
    try std.testing.expect(kv == s.eventValue("keydown").? and s.eventValue("input") == null and s.eventValue("keypress") == null);
    // EV1: the pointer events and clicks are an `Input.PointerEvent`, with the samples decoder
    // for a move that reads them; the wheel, hover and lock are typed too.
    const pe = s.eventValue("click").?;
    try std.testing.expectEqualStrings("Input.PointerEvent", pe.value_type);
    try std.testing.expect(pe == s.eventValue("pointermove").? and pe == s.eventValue("contextmenu").? and pe.field("local").?.subfields.len == 4);
    try std.testing.expectEqualStrings("Input.pointer_samples({ev})", pe.when_read.?.value);
    try std.testing.expect(eql(s.eventValue("wheel").?.value_type, "Input.WheelEvent") and eql(s.eventValue("hover").?.value_type, "Bool"));
    // EV1: retired names with their replacement, value events, `|capture` on `onpointerdown`.
    try std.testing.expect(s.retired("mouseover") != null and s.retired("keypress") != null and s.retired("click") == null and !s.isEvent("touchstart"));
    try std.testing.expect(s.isEvent("hover") and s.isEvent("lock") and s.isEvent("auxclick"));
    try std.testing.expect(eql(s.handlerModOn("capture").?[0], "pointerdown") and s.handlerModOn("prevent") == null);
    try std.testing.expect(blitz.retired("touchstart") != null and blitz.value_events.len == s.value_events.len and dvui.retired_events.len == 2);
    // EV5: the same ten events and typed values on macOS and DVUI; `|capture` and `|lock` on
    // `onpointerdown`; macOS takes `|prevent` on `onwheel` and `oncontextmenu` only, DVUI none.
    inline for (.{ macos, dvui }) |t| {
        try std.testing.expect(eql(t.eventValue("pointermove").?.value_type, "Input.PointerEvent") and t.eventValue("click") == t.eventValue("auxclick").?);
        try std.testing.expect(eql(t.eventValue("wheel").?.value_type, "Input.WheelEvent") and eql(t.eventValue("hover").?.value_type, "Bool") and eql(t.eventValue("lock").?.value_type, "Bool"));
        try std.testing.expect(t.isEvent("pointerdown") and t.isEvent("pointercancel") and t.isEvent("contextmenu") and t.isEvent("lock") and t.value_events.len > 0);
        try std.testing.expect(eql(t.handlerModOn("capture").?[0], "pointerdown") and eql(t.handlerModOn("lock").?[0], "pointerdown"));
    }
    try std.testing.expect(macos.handlerModOn("prevent").?.len == 2 and has(macos.handlerModOn("prevent").?, "wheel") and has(macos.handlerModOn("prevent").?, "contextmenu"));
    try std.testing.expect(!has(dvui.handler_mods, "prevent") and !has(dvui.handler_mods, "stop") and has(macos.handler_mods, "stop"));
    try std.testing.expect(kv.field("key").?.check == .key_value and kv.field("code").?.check == .key_code and kv.field("mods").?.subfields.len == 4);
    try std.testing.expectEqual(@as(usize, 284), s.key_values.len);
    try std.testing.expect(s.isKeyValue("Enter") and s.isKeyValue("F12") and s.isKeyValue("F24") and s.isKeyValue("Soft9") and s.isKeyValue("Process"));
    try std.testing.expect(!s.isKeyValue("Entr") and !s.isKeyValue("F") and !s.isKeyValue("F1a") and !s.isKeyValue("enter"));
    try std.testing.expectEqual(@as(usize, 172), s.key_codes.len);
    try std.testing.expect(s.isKeyCode("KeyQ") and s.isKeyCode("Space") and s.isKeyCode("ArrowLeft") and s.isKeyCode("F13"));
    try std.testing.expect(!s.isKeyCode("KeyQQ") and !s.isKeyCode("F") and !s.isKeyCode("F1a") and !s.isKeyCode("keyq"));
    try std.testing.expect(dvui.eventValue("keydown") == null and dvui.key_values.len == 0 and dvui.key_codes.len == 0);
    const v = s.bindOf("input", "value", &.{}).?;
    try std.testing.expect(v.hole == 12 and eql(v.event, "input") and eql(v.value, "boink_str({value})") and v.decode.len == 0);
    const c = s.bindOf("input", "checked", &.{}).?;
    try std.testing.expect(c.hole == 13 and eql(c.event, "change") and eql(c.value, "boink_flag({value})"));
    try std.testing.expectEqualStrings("{ev} == \"true\"", c.decode);
    // `bind:group`: rows with a `when` on the static `type` (16.9); without it, no row.
    const radio = [_]Match{ .{ .attr = "value", .text = "s" }, .{ .attr = "type", .text = "radio" } };
    const box = [_]Match{.{ .attr = "type", .text = "checkbox" }};
    const text = [_]Match{.{ .attr = "type", .text = "text" }};
    try std.testing.expect(s.bindOf("input", "group", &.{}) == null and s.bindOf("input", "group", &text) == null);
    try std.testing.expect(s.bindOf("select", "group", &radio) == null);
    const r = s.bindOf("input", "group", &radio).?;
    try std.testing.expect(r.hole == 13 and eql(r.propName(), "checked") and eql(r.attr, "value") and eql(r.decode, "{attr}") and r.refuse.len == 0);
    try std.testing.expectEqualStrings("boink_flag({value} == {attr})", r.value);
    const k = s.bindOf("input", "group", &box).?;
    try std.testing.expectEqualStrings("boink_flag({value}.contains({attr}))", k.value);
    try std.testing.expect(k.peers and std.mem.indexOf(u8, k.decode, "{options}.keep_if(|boink_x| (boink_x == {attr} and {ev} == \"true\") or (boink_x != {attr} and {value}.contains(boink_x)))") != null);
    // On a radio, `bind:value` and `bind:checked` are refuse rows; on a checkbox, the rows with
    // no `when`.
    try std.testing.expect(s.bindOf("input", "value", &radio).?.refuse.len > 0 and s.bindOf("input", "checked", &radio).?.refuse.len > 0);
    try std.testing.expect(s.bindOf("input", "value", &box) == v and s.bindOf("input", "checked", &box) == c and s.bindOf("input", "value", &text) == v);
    // The rows with `tags` are for those elements and for custom elements.
    try std.testing.expect(s.bindOf("textarea", "value", &.{}) == v and s.bindOf("select", "value", &.{}) == v and s.bindOf("my-input", "value", &.{}) == v);
    try std.testing.expect(s.bindOf("div", "value", &.{}) == null and s.bindOf("div", "checked", &radio) == null and s.bindOf("textarea", "checked", &.{}) == null);
    try std.testing.expectEqual(@as(usize, 89), s.events.len);
}

test "schema: the subscriptions, core and html, in their order" {
    // By label, in the order of the schema; the list can grow (A9: `frame`).
    const want = [_][]const u8{ "port", "every", "window", "effect", "media", "frame" };
    var k: usize = 0;
    for (html.subs) |x| if (k < want.len and eql(x.word(), want[k])) {
        k += 1;
    };
    try std.testing.expectEqual(want.len, k);
    // core alone: no HTML kind, no HTML element.
    try std.testing.expectEqual(@as(usize, 6), core.subs.len);
    // LD8: the query cache node is gone on every frontend; `<boink:query>` is the error QUERY.
    try std.testing.expect(core.sub("query") == null and html.sub("query") == null and dvui.sub("query") == null);
    // RT11: core's leave guard; Blitz, DVUI and macOS (MS-L1) keep it.
    try std.testing.expect(core.sub("leave").?.leave and blitz.sub("leave") != null and dvui.sub("leave") != null and dvui.refusedSub("leave") == null and macos.sub("leave").?.leave and macos.refusedSub("leave") == null);
    try std.testing.expect(core.sub("window") == null and core.sub("effect").?.task and core.sub("task") == null and eql(core.sub("effect").?.kind, "task"));
    try std.testing.expect(!core.isVoid("br") and core.directive("style") == null);
    const every = html.sub("every").?;
    try std.testing.expect(every.check == .int and eql(every.arg.?, "ms") and eql(every.unit, "milliseconds"));
    try std.testing.expect(html.sub("port").?.event == .arg);
    const media = html.sub("media").?;
    try std.testing.expect(media.check == .words and eql(media.words[0].name, "prefers-color-scheme"));
    try std.testing.expectEqualStrings("light", media.words[0].values[1]);
    // A9: the frame clock; its `event` is the time in ms, an F64 (not in core: an HTML host's).
    const frame = html.sub("frame").?;
    try std.testing.expect(frame.arg == null and frame.event == .kind and core.sub("frame") == null);
    try std.testing.expectEqualStrings("F64.from_str({ev}) ?? 0", frame.value);
    try std.testing.expectEqualStrings("F64", frame.value_type);
    try std.testing.expectEqualStrings("", every.value);
    try std.testing.expectEqualStrings("Str", every.value_type);
}

test "schema: media bind contract (web-apis 3.1.3): every schema with playback binds has the same names, hole 15 and value types" {
    for (targets) |sc| {
        var live: usize = 0;
        for (sc.bind) |b| if (isMediaBind(b) and b.refuse.len == 0) {
            live += 1;
            if (!has(&media_binds, b.name) or b.hole != 15 or !eql(b.event, b.name)) {
                std.debug.print("{s}: bad media bind {s}\n", .{ sc.name, b.name });
                return error.TestUnexpectedResult;
            }
            // `paused` and `muted` are a `Bool`, the others a number.
            const flag = eql(b.name, "paused") or eql(b.name, "muted");
            try std.testing.expectEqualStrings(if (flag) "{ev} == \"true\"" else "Bind.value({ev}, {value})", b.decode);
            try std.testing.expect(std.mem.indexOf(u8, b.value, "Media.bind_text(") != null);
        };
        // A schema with playback has each bind of the contract once; one without has none or refuses them.
        if (live > 0) try std.testing.expectEqual(media_binds.len, live);
        for (media_binds) |name| {
            const b = sc.bindOf("video", name, &.{}) orelse continue;
            if (live == 0) try std.testing.expect(b.refuse.len > 0);
        }
    }
    try std.testing.expect(html.bindOf("audio", "time", &.{}).?.hole == 15 and html.bindOf("div", "time", &.{}) == null);
    try std.testing.expect(blitz.bindOf("video", "paused", &.{}).?.refuse.len > 0);
}

test "schema: status, match, the media words and the observers per target (web-apis 3.1.4)" {
    try std.testing.expectEqual(@as(usize, 3), html.sub("status").?.words.len);
    try std.testing.expect(html.sub("match").?.check == .media_query and html.sub("window").?.read.len > 0);
    try std.testing.expectEqual(@as(usize, 10), html.sub("media").?.words.len);
    // MV-SV20: the accessibility features of the macOS host, the default keyword last.
    try std.testing.expectEqual(@as(usize, 5), macos.sub("media").?.words.len);
    try std.testing.expectEqualStrings("inverted-colors", macos.sub("media").?.words[4].name);
    // Blitz: two facts, two features, no match, no path reads, no observers.
    try std.testing.expectEqual(@as(usize, 2), blitz.sub("status").?.words.len);
    try std.testing.expectEqual(@as(usize, 2), blitz.sub("media").?.words.len);
    try std.testing.expectEqual(@as(usize, 8), blitz.sub("media").?.refused_words.len);
    try std.testing.expect(blitz.sub("match") == null and blitz.refusedSub("match") != null);
    try std.testing.expect(blitz.sub("window").?.read.len == 0 and blitz.sub("window").?.no_read.len > 0);
    try std.testing.expect(!blitz.isEvent("size") and blitz.retired("size") != null and html.isEvent("size") and html.isEvent("visible"));
    try std.testing.expect(has(blitz.handler_mods, "outside"));
    // DVUI: focused only; macOS and mobile refuse both kinds with a reason.
    try std.testing.expectEqual(@as(usize, 1), dvui.sub("status").?.words.len);
    try std.testing.expect(dvui.refusedSub("match") != null and !has(dvui.handler_mods, "outside"));
    for ([_]*const Schema{ &macos, &android, &ios }) |sc| {
        try std.testing.expect(sc.sub("status") == null and sc.refusedSub("status") != null and sc.refusedSub("match") != null);
        try std.testing.expect(!has(sc.handler_mods, "outside") and sc.handlerModDoc("outside").len > 0);
    }
    try std.testing.expectEqualStrings("Media.Info", html.eventValue("loadedmetadata").?.value_type);
    try std.testing.expectEqualStrings("Input.Size", html.eventValue("size").?.value_type);
}

test "schema: notification is a macOS sub with a typed click; the other targets refuse it (design 0010 3.4)" {
    const sub = macos.sub("notification").?;
    try std.testing.expectEqualStrings("Notify.Response", sub.value_type);
    try std.testing.expect(sub.arg == null and macos.refusedSub("notification") == null);
    for ([_]*const Schema{ &html, &blitz, &dvui, &android, &ios }) |sc|
        try std.testing.expect(sc.sub("notification") == null and sc.refusedSub("notification") != null);
}

test "schema: the animation directives (D3, E5, E8) are html's and dvui's, each with its engine; core has none" {
    const want = [_][3][]const u8{ .{ "transition", "Anim.transition", "data-boink-t" }, .{ "in", "Anim.intro", "data-boink-in" }, .{ "out", "Anim.outro", "data-boink-out" } };
    // The CSS engine (E5): the one line `.engine` of packages/html/boink.zon. The DVUI
    // engine (E8): `.engine = "dvui.Tween"` of packages/dvui/boink.zon.
    try std.testing.expectEqualStrings("html.Anim", html.engine);
    try std.testing.expectEqualStrings("dvui.Tween", dvui.engine);
    try std.testing.expect(core.engine.len == 0);
    for ([_][]const u8{ "transition", "in", "out", "animate" }) |p| try std.testing.expect(core.directive(p) == null);
    // DVUI: the same 4 prefixes, attributes and places, with `Tween.*` calls; its arg sets
    // have no fold template (no dev level 2) and no `css`.
    const wantd = [_][3][]const u8{ .{ "transition", "Tween.transition", "data-boink-t" }, .{ "in", "Tween.intro", "data-boink-in" }, .{ "out", "Tween.outro", "data-boink-out" }, .{ "animate", "Tween.animate", "data-boink-animate" } };
    for (wantd) |w| {
        const d = dvui.directive(w[0]).?;
        try std.testing.expect(d.form == .static and dvui.isEngine(d));
        try std.testing.expect(d.place == if (eql(w[0], "animate")) Place.each_item_root else Place.any);
        try std.testing.expectEqualStrings(w[1], d.call);
        try std.testing.expectEqualStrings(w[2], d.attr);
        try std.testing.expectEqualStrings("Tween.{arg}", d.arg);
        try std.testing.expectEqualStrings("dvui.Tween", d.module);
        try std.testing.expectEqualStrings("always", d.mod("always").?.method);
        for (dvui.argsOf(d)) |x| try std.testing.expect(x.fold.len == 0 and x.inert.len == 0);
    }
    const din = dvui.directive("in").?;
    try std.testing.expectEqualStrings("global", din.mod("global").?.method);
    try std.testing.expect(dvui.directive("animate").?.mod("global") == null);
    const kinds = [_][]const u8{ "fade", "fly", "slide", "custom" };
    try std.testing.expectEqual(kinds.len, dvui.argsOf(din).len);
    for (kinds, dvui.argsOf(din)) |k, x| try std.testing.expectEqualStrings(k, x.name);
    try std.testing.expect(dvui.argOf(din, "css") == null and dvui.argOf(din, "scale") == null);
    try std.testing.expectEqualStrings("flip", dvui.argsOf(dvui.directive("animate").?)[0].name);
    for ([_]*const Schema{&html}) |s| for (want) |w| {
        const d = s.directive(w[0]).?;
        try std.testing.expect(d.form == .static and d.place == .any and s.isEngine(d));
        try std.testing.expectEqualStrings(w[1], d.call);
        try std.testing.expectEqualStrings(w[2], d.attr);
        try std.testing.expectEqualStrings("Anim.{arg}", d.arg);
        try std.testing.expectEqualStrings(html.engine, d.module);
        try std.testing.expectEqualStrings("global", d.mod("global").?.method);
        try std.testing.expectEqualStrings("", d.mod("local").?.method);
        try std.testing.expect(d.mod("quiet") == null);
        try std.testing.expectEqualStrings("css", s.argsOf(d)[0].name);
    };
    // `animate:` (D5): only on the root element of a keyed each item; `|always`, no `|global`.
    const an = html.directive("animate").?;
    try std.testing.expect(an.form == .static and an.place == .each_item_root);
    try std.testing.expectEqualStrings("Anim.animate", an.call);
    try std.testing.expectEqualStrings("always", an.mod("always").?.method);
    try std.testing.expect(an.mod("global") == null);
    try std.testing.expectEqualStrings("flip", html.argsOf(an)[0].name);
    try std.testing.expectEqualStrings("data-boink-animate", an.attr);
    // Fold templates (5.3 ii): one per engine module; `custom` has none; `css` ignores `|always`.
    const in_ = html.directive("in").?;
    const fade = html.argOf(in_, "fade").?;
    try std.testing.expectEqualStrings("keyframes duration=${duration:int=400} delay=${delay:int=0} easing=${easing:css=linear} frames=0%25{opacity:0}", fade.foldFor("html.Anim").?);
    try std.testing.expect(fade.foldFor("dvui.Tween") == null);
    try std.testing.expect(html.argOf(in_, "custom").?.fold.len == 0 and html.argOf(in_, "nope") == null);
    try std.testing.expectEqualStrings("always", html.argOf(in_, "css").?.inert[0]);
    const h = holeAt("x=${easing:css=cubic-bezier(0.33, 1, 0.68, 1)} y", 2).?;
    try std.testing.expect(h.hole.ty == .css and h.end == 46);
    try std.testing.expectEqualStrings("easing", h.hole.name);
    try std.testing.expectEqualStrings("cubic-bezier(0.33, 1, 0.68, 1)", h.hole.def);
    try std.testing.expect(holeAt("${x:num=1}", 0) == null and holeAt("${:int=1}", 0) == null and holeAt("$x", 0) == null);
    // The frontend's own directives first, then core's (checked by name: a new core entry
    // goes after these).
    const order = [_][]const u8{ "bind", "class", "style", "transition", "in", "out", "animate" };
    var last: usize = 0;
    for (order) |w| {
        const k = for (html.directives, 0..) |d, k| {
            if (eql(d.prefix, w)) break k;
        } else return error.MissingDirective;
        try std.testing.expect(k >= last);
        last = k;
    }
    const parts = splitArg("Anim.{arg}");
    try std.testing.expectEqualStrings("Anim.", parts.pre);
    try std.testing.expectEqualStrings("", parts.post);
}

test "schema: bind entries by tag (DVUI: `slider` sends `change` with an F64)" {
    const t: Schema = comptime resolve(.{
        .name = "test",
        .bind = &.{
            .{ .name = "value", .hole = 12, .event = "input" },
            .{ .name = "value", .tag = "slider", .hole = 12, .event = "change", .decode = "F64.from_str({ev}) ?? 0" },
            .{ .name = "selected", .hole = 12, .event = "change" },
            // A `when` row with no tag comes before the row for any element; a refuse row
            // takes part in the lookup.
            .{ .name = "selected", .when = .{ .attr = "mode", .text = "many" }, .hole = 12, .event = "input" },
            .{ .name = "value", .tag = "slider", .when = .{ .attr = "mode", .text = "log" }, .refuse = "no log" },
        },
    });
    try std.testing.expectEqualStrings("input", t.bindOf("text_input", "value", &.{}).?.event);
    const sl = t.bindOf("slider", "value", &.{}).?;
    try std.testing.expectEqualStrings("change", sl.event);
    try std.testing.expectEqualStrings("F64.from_str({ev}) ?? 0", sl.decode);
    try std.testing.expectEqualStrings("boink_str({value})", t.bindOf("select", "selected", &.{}).?.value);
    try std.testing.expect(t.bindOf("slider", "checked", &.{}) == null);
    const many = [_]Match{.{ .attr = "mode", .text = "many" }};
    const log = [_]Match{.{ .attr = "mode", .text = "log" }};
    try std.testing.expectEqualStrings("input", t.bindOf("select", "selected", &many).?.event);
    try std.testing.expectEqualStrings("change", t.bindOf("select", "selected", &log).?.event);
    try std.testing.expectEqualStrings("no log", t.bindOf("slider", "value", &log).?.refuse);
    try std.testing.expect(t.bindOf("slider", "value", &many) == sl and t.bindOf("text_input", "value", &log).?.refuse.len == 0);
}

test "schema: listText" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    try std.testing.expectEqualStrings("`a:`, `b:` and `c:`", try listText(arena.allocator(), &.{ "a", "b", "c" }, "", ":"));
    try std.testing.expectEqualStrings("`<x>`", try listText(arena.allocator(), &.{"x"}, "<", ">"));
}

test "schema: target selection from the platform line (D6)" {
    const app = "app [Model, init!, view] {\n\tpf: platform \"../../../platforms/dvui/main.roc\",\n\tcore: \"../../../packages/core/main.roc\",\n}\n";
    try std.testing.expectEqualStrings("../../../platforms/dvui/main.roc", platformOf(app).?);
    try std.testing.expectEqualStrings("dvui", forApp(app).name);
    // A path: the directory of the platform file.
    try std.testing.expectEqualStrings("dvui", forPlatform("platforms/dvui/main.roc").name);
    try std.testing.expectEqualStrings("dvui", forPlatform("/abs/x/platforms/dvui/ops.roc").name);
    try std.testing.expectEqualStrings("html", forPlatform("../platforms/web/release.roc").name);
    try std.testing.expectEqualStrings("blitz", forPlatform("../../platforms/blitz/main.roc").name);
    // No match: HTML (a test platform, a file in another directory, no header).
    try std.testing.expectEqualStrings("html", forPlatform("./pf/main.roc").name);
    try std.testing.expectEqualStrings("html", forPlatform("../xplatforms/dvui/main.roc").name);
    try std.testing.expectEqualStrings("html", forPlatform("platforms/dvui").name);
    try std.testing.expectEqualStrings("html", forApp("module []\n").name);
    // A URL: the platform of its bundle's name (stage.zig `urlPlatform`).
    try std.testing.expectEqualStrings("blitz", forPlatform("https://h/r/download/0.0.2/roc-boink-blitz-H.tar.zst").name);
    try std.testing.expectEqualStrings("macos", forPlatform("https://h/r/download/0.0.2/roc-boink-macos-H.tar.zst").name);
    try std.testing.expectEqualStrings("dvui", forPlatform("https://h/r/download/0.0.2/roc-boink-dvui-platform-H.tar.zst").name);
    try std.testing.expectEqualStrings("android", forPlatform("https://h/r/download/0.0.2/roc-boink-android-H.tar.zst").name);
    try std.testing.expectEqualStrings("ios", forPlatform("https://h/r/download/0.0.8/roc-boink-ios-H.tar.zst").name);
    try std.testing.expectEqualStrings("html", forPlatform("https://h/r/download/0.0.2/roc-boink-web-H.tar.zst").name);
    try std.testing.expectEqualStrings("html", forPlatform("https://h/r/download/0.0.2/roc-boink-dvui-H.tar.zst").name);
    try std.testing.expectEqualStrings("html", forPlatform("https://h/r/download/0.1/EBNZjRm.tar.zst").name);
    // `--target=<name>`.
    try std.testing.expect(named("dvui") == &dvui and named("html") == &html);
    try std.testing.expect(named("core") == null and named("x64glibc") == null);
    // NV1b: Blitz is html less `port`; the web keeps it.
    try std.testing.expect(named("blitz") == &blitz and blitz.sub("every") != null);
    try std.testing.expect(html.sub("port") != null and html.refused_attrs.len == 1 and eql(html.refused_attrs[0].attr, "pose"));
    // K1: `play:` is refused on html and Blitz, known to neither. K2: known on mobile; K5: on macOS; K6: on DVUI.
    for ([_]*const Schema{ &html, &blitz }) |t| try std.testing.expect(t.refusedDirective("play") != null and t.directive("play") == null);
    for ([_]*const Schema{ &dvui, &mobile, &android, &ios, &macos }) |t| try std.testing.expect(t.refusedDirective("play") == null and t.directive("play") != null);
    // RT5: the port stays, for the router's name only.
    try std.testing.expect(blitz.sub("port").?.check == .words and eql(blitz.sub("port").?.words[0].name, "boink.nav") and html.sub("port").?.check == .any);
    // Blitz refuses `<boink:match>` (web-apis 3.1.4), `<boink:listen>`, `<boink:region>` and
    // `<boink:paste>`.
    try std.testing.expectEqual(html.subs.len, blitz.subs.len + 4);
    try std.testing.expect(targets[0] == &html);
}

test "schema: dvui is closed; its live values, flags, binds and builder" {
    const s = &dvui;
    try std.testing.expect(s.closed and !html.closed);
    try std.testing.expect(html.custom_events and !s.custom_events and !macos.custom_events);
    try std.testing.expectEqualStrings("View.node", s.builder.call);
    try std.testing.expect(s.builder.rows == null);
    try std.testing.expectEqualStrings("View.el", html.builder.call);
    try std.testing.expectEqualStrings("tbody", html.builder.rows.?.group);
    // Elements with `_` (break 3), and no HTML element.
    try std.testing.expect(s.element("text_input") != null and s.element("menu_item") != null);
    try std.testing.expect(s.element("div") == null and s.element("tbody") == null);
    // Attributes: global, per element, unknown (break 4). HTML is open.
    try std.testing.expect(s.isAttr("label", "font_size") and !s.isAttr("label", "font_siz"));
    try std.testing.expect(s.isAttr("text_input", "value") and !s.isAttr("label", "value"));
    try std.testing.expect(s.isAttr("select", "selected") and !s.isAttr("column", "selected"));
    try std.testing.expect(html.isAttr("div", "font_siz") and !html.isEvent("anything") and html.isEvent("pointerdown"));
    try std.testing.expect(s.isEvent("click") and s.isEvent("reorder") and !s.isEvent("keyup"));
    // Breaks 1 and 2: `selected` and `value` are live values (kind 12), not flags.
    try std.testing.expect(s.isLive("select", "selected") and s.isLive("text_input", "value") and s.isLive("slider", "value"));
    try std.testing.expect(!s.isFlag("selected") and s.isFlag("checked") and s.isFlag("disabled"));
    try std.testing.expectEqual(@as(u8, 12), s.holes.live);
    // No HTML void, raw or style entries.
    try std.testing.expect(s.void_elements.len == 0 and s.raw_text.len == 0 and s.raw_content.len == 0);
    // The `dvui.Tween` engine (E8): `in:` is a static directive of it. No `style:`.
    try std.testing.expect(s.directive("style") == null and s.directive("class").?.join and s.isEngine(s.directive("in").?));
    // The bind table: `slider` sends `change` with an F64.
    const sl = s.bindOf("slider", "value", &.{}).?;
    try std.testing.expectEqualStrings("change", sl.event);
    try std.testing.expectEqualStrings("F64.from_str({ev}) ?? 0", sl.decode);
    try std.testing.expectEqualStrings("input", s.bindOf("text_input", "value", &.{}).?.event);
    const sel = s.bindOf("select", "selected", &.{}).?;
    try std.testing.expect(sel.hole == 12 and eql(sel.event, "change") and sel.decode.len == 0);
    try std.testing.expectEqualStrings("{ev} == \"true\"", s.bindOf("checkbox", "checked", &.{}).?.decode);
    try std.testing.expect(s.bindOf("label", "value", &.{}) == null);
    // `bind:group` is a refuse row on every element, naming the controls that the target has.
    try std.testing.expect(std.mem.indexOf(u8, s.bindOf("checkbox", "group", &.{}).?.refuse, "<radio_group bind:selected={p}>") != null);
    try std.testing.expect(macos.bindOf("checkbox", "group", &.{}).?.peers and macos.bindOf("radio", "group", &.{}).?.refuse.len == 0);
    try std.testing.expect(std.mem.indexOf(u8, macos.bindOf("slider", "group", &.{}).?.refuse, "only `<radio>` and `<checkbox>`") != null);
    // The window subscription: its events; port, every and task from core; no HTML kinds.
    const w = s.sub("window").?;
    try std.testing.expect(w.check == .words and w.event == .arg and eql(w.words[0].name, "files"));
    try std.testing.expect(s.sub("every") != null and s.sub("effect").?.task and eql(s.sub("frame").?.value_type, "F64"));
    try std.testing.expect(s.sub("media").?.check == .words and eql(s.sub("media").?.words[1].name, "prefers-reduced-motion"));
    try std.testing.expect(s.isPass("hover") and !s.isPass("xlink"));
}

test "schema: the lowering (DL): every shipped schema lowers its ops; a schema can ask for the view" {
    try std.testing.expect(dvui.lowering == .ops and html.lowering == .ops and core.lowering == .ops);
    try std.testing.expect(named("dvui-dev").? == named("dvui").?);
    // A schema that includes core keeps its own lowering; the default is `ops`.
    const t: Schema = comptime resolve(.{ .name = "test", .include = &.{"core"}, .lowering = .view });
    try std.testing.expect(t.lowering == .view);
    const u: Schema = comptime resolve(.{ .name = "test2", .include = &.{"core"} });
    try std.testing.expect(u.lowering == .ops);
}

test "schema: awaits (AW6.5a, AW6.1a, macOS M10, A6): html, dvui, macos, android and ios settle await parts" {
    try std.testing.expect(html.awaits and core.awaits and macos.awaits and dvui.awaits and android.awaits and ios.awaits);
    const t: Schema = comptime resolve(.{ .name = "test", .include = &.{"core"}, .awaits = false });
    try std.testing.expect(!t.awaits);
}

test "schema: macos (T11) is closed and lowers its ops; typed entries by tag; list is a table" {
    const s = &macos;
    try std.testing.expect(s.closed and s.lowering == .ops);
    try std.testing.expectEqualStrings("View.node", s.builder.call);
    try std.testing.expect(s.builder.rows == null);
    try std.testing.expectEqualStrings("macos", forPlatform("../../../platforms/macos/main.roc").name);
    try std.testing.expect(named("macos") == &macos);
    // `align` is a HorizontalAlign in a vertical stack and form, a VerticalAlign in a
    // horizontal stack and row; `bezel` of a text field is its own type.
    try std.testing.expectEqualStrings("Mac.horizontal_align_word({value})", s.typedOf("vstack", "align").?.value);
    try std.testing.expectEqualStrings("Mac.horizontal_align_word({value})", s.typedOf("form", "align").?.value);
    try std.testing.expectEqualStrings("Mac.vertical_align_word({value})", s.typedOf("hstack", "align").?.value);
    try std.testing.expectEqualStrings("Mac.vertical_align_word({value})", s.typedOf("row", "align").?.value);
    try std.testing.expect(s.typedOf("text", "align") == null);
    try std.testing.expectEqualStrings("Mac.field_bezel_word({value})", s.typedOf("text-field", "bezel").?.value);
    try std.testing.expectEqualStrings("Mac.bezel_word({value})", s.typedOf("button", "bezel").?.value);
    // An entry with no tag is for every element; C4: `keys` of `shortcut`.
    try std.testing.expectEqualStrings("Mac.length_word({value})", s.typedOf("text", "width").?.value);
    try std.testing.expectEqualStrings("Mac.keys_word({value})", s.typedOf("shortcut", "keys").?.value);
    try std.testing.expect(s.isAttr("shortcut", "keys") and !s.isAttr("button", "keys"));
    try std.testing.expect(s.isEvent("key") and !s.isEvent("keydown"));
    // Live values (kind 12): what the user edits. `checked` is a word, not a flag.
    try std.testing.expect(s.isLive("text-field", "value") and s.isLive("slider", "value") and !s.isLive("progress", "value"));
    try std.testing.expect(!s.isFlag("checked") and s.typedOf("checkbox", "checked") != null);
    try std.testing.expect(s.isTable("list") and !s.isTable("row") and !s.isTable("vstack"));
    try std.testing.expect(!html.isTable("table") and !dvui.isTable("table"));
    // M19: the drawing elements. An overlay's `vertical` is its own type; `shader` is an event.
    try std.testing.expectEqualStrings("Mac.scene_word({value})", s.typedOf("surface", "scene").?.value);
    try std.testing.expectEqualStrings("Mac.overlay_vertical_word({value})", s.typedOf("overlay", "vertical").?.value);
    try std.testing.expect(s.typedOf("text", "vertical") == null);
    try std.testing.expect(s.isAttr("surface", "shader-warp") and !s.isAttr("overlay", "scene"));
    try std.testing.expect(s.isEvent("shader"));
}

test "schema: macos copies each core sub equal to core's, or refuses it" {
    // The macOS schema has no `include` of core: a change of a core entry must reach the copy.
    for (core.subs) |c| {
        if (macos.sub(c.word())) |m| {
            try std.testing.expectEqualDeep(c, m.*);
        } else {
            var refused = false;
            for (macos.refused_subs) |r| refused = refused or eql(r.kind, c.kind);
            try std.testing.expect(refused);
        }
    }
    try std.testing.expect(macos.sub("persist") != null and macos.sub("query") == null);
}

test "schema: mobile copies each core sub equal to core's, or refuses it" {
    // The mobile schema has no `include` of core: a change of a core entry must reach the copy.
    // Only `title` words its `doc` for the screen, so `doc` is not compared there.
    for (core.subs) |c| {
        if (mobile.sub(c.word())) |m| {
            var a = c;
            var b = m.*;
            if (eql(c.kind, "title")) {
                a.doc = "";
                b.doc = "";
            }
            try std.testing.expectEqualDeep(a, b);
        } else {
            var refused = false;
            for (mobile.refused_subs) |r| refused = refused or eql(r.kind, c.kind);
            try std.testing.expect(refused);
        }
    }
    // `persist` is equal with its `doc`, and the targets have it.
    for ([_][]const u8{"persist"}) |w| {
        try std.testing.expectEqualDeep(core.sub(w).?.*, mobile.sub(w).?.*);
        try std.testing.expect(android.sub(w) != null and ios.sub(w) != null);
    }
}

test "schema: android and ios (A2) are mobile less the other host's extension" {
    // Selection: the platform directory and `--target`; the base is no target.
    try std.testing.expect(forPlatform("../../../platforms/android/main.roc") == &android);
    try std.testing.expect(forPlatform("../../../platforms/ios/main.roc") == &ios);
    try std.testing.expect(named("android") == &android and named("ios") == &ios and named("mobile") == null);
    for (targets) |t| try std.testing.expect(t != &mobile);
    // The base has both extensions; each target refuses the other host's, also as a hole.
    try std.testing.expect(mobile.isAttr("image", "ios-symbol") and mobile.isAttr("button", "compose-ripple-color") and mobile.refused_attrs.len == 0);
    try std.testing.expect(!android.isAttr("image", "ios-symbol") and android.isAttr("button", "compose-ripple-color") and android.isAttr("image", "asset"));
    try std.testing.expect(!ios.isAttr("button", "compose-ripple-color") and ios.isAttr("image", "ios-symbol") and ios.isAttr("button", "variant"));
    try std.testing.expectEqualStrings("ios-symbol", android.refused_attrs[0].attr);
    try std.testing.expectEqualStrings("compose-ripple-color", ios.refused_attrs[0].attr);
    for (ios.typed) |t| try std.testing.expect(!eql(t.name, "compose-ripple-color"));
    try std.testing.expectEqual(mobile.typed.len, android.typed.len);
    try std.testing.expectEqual(mobile.typed.len - 1, ios.typed.len);
    // The shared parts are equal: the same elements, events, binds and engine.
    try std.testing.expectEqual(mobile.elements.len, android.elements.len);
    try std.testing.expectEqual(mobile.elements.len, ios.elements.len);
    // A6: the final schema settles await parts and has the task node.
    try std.testing.expect(mobile.closed and mobile.awaits and android.awaits and ios.awaits and android.lowering == .ops);
    try std.testing.expect(android.isLive("picker", "value") and ios.isLive("text-field", "value") and !android.isVoid("checkbox"));
    // `progress`: its `value` is an encoded number and no live value; `indeterminate` is a flag whose static text is empty.
    for ([_]*const Schema{ &android, &ios }) |t| {
        try std.testing.expect(t.isVoid("progress") and !t.isLive("progress", "value") and t.isFlag("indeterminate") and t.typedOf("text-field", "value") == null);
        try std.testing.expectEqualStrings("Mobile.amount_word({value})", t.typedOf("progress", "value").?.value);
        try std.testing.expect(!t.typedOf("progress", "max").?.static and t.typedOf("progress", "indeterminate").?.words.len == 1);
    }
    // The port is the router's only, as on Blitz; the base keeps any name.
    for ([_]*const Schema{ &android, &ios }) |t| {
        try std.testing.expect(t.sub("port").?.check == .words and eql(t.sub("port").?.words[0].name, "boink.nav"));
        try std.testing.expect(t.sub("effect") != null and t.sub("effect").?.task and t.sub("leave").?.leave and t.refusedSub("leave") == null);
    }
    try std.testing.expect(mobile.sub("port").?.check == .any);
}

test "schema: typed entries by tag win over the entry with no tag" {
    const t: Schema = comptime resolve(.{
        .name = "test",
        .typed = &.{
            .{ .name = "align", .value = "A.any({value})" },
            .{ .name = "align", .tag = "row", .value = "A.row({value})" },
        },
    });
    try std.testing.expectEqualStrings("A.row({value})", t.typedOf("row", "align").?.value);
    try std.testing.expectEqualStrings("A.any({value})", t.typedOf("column", "align").?.value);
    try std.testing.expect(t.typedOf("row", "width") == null);
}

test "schema: the lazy entries (WN2, WN4, WN8): html, blitz, macos, dvui and android have one; core and ios refuse" {
    try std.testing.expect(core.lazy == null);
    const h = html.lazy.?;
    try std.testing.expect(h.parents.len == 0 and !h.only and h.within.len == 0 and h.doc.len > 0);
    const m = macos.lazy.?;
    // MC-S22: the each is also the only child of `tiles`.
    try std.testing.expect(m.only and m.parents.len == 2 and eql(m.parents[0], "list") and eql(m.parents[1], "tiles") and m.doc.len > 0);
    const v = dvui.lazy.?;
    try std.testing.expect(!v.only and v.parents.len == 3 and eql(v.within, "scroll") and has(v.parents, "scroll") and has(v.parents, "column") and has(v.parents, "row"));
    // Blitz has the html entry (its host has the lazy hook, WN4).
    try std.testing.expect(blitz.lazy != null and eql(blitz.lazy.?.doc, h.doc));
    // The Android host has the lazy hook (WN8): the `mobile` entry, the only child of a `list` as on macOS.
    const a = android.lazy.?;
    try std.testing.expect(mobile.lazy != null and a.only and a.parents.len == 1 and eql(a.parents[0], "list") and eql(a.doc, mobile.lazy.?.doc));
    // The hosts that have no lazy hook yet: no entry, so `lazy` is LAZY TARGET and boink gives them no op LAZY.
    try std.testing.expect(ios.lazy == null);
    // A schema that includes core keeps its own.
    const t: Schema = comptime resolve(.{ .name = "test", .include = &.{"core"}, .lazy = .{ .doc = "d" } });
    try std.testing.expect(t.lazy != null);
    try std.testing.expect((comptime resolve(.{ .name = "test2", .include = &.{"core"} })).lazy == null);
}

test "schema: the lazy checks (WN2), one bad entry each" {
    const ok: Lazy = .{ .parents = &.{"scroll"}, .within = "scroll", .doc = "d" };
    try std.testing.expect((comptime lazyError(.{ .name = "t", .lazy = ok })) == null);
    try std.testing.expectEqualStrings("a `lazy` needs `doc` (the hover of `lazy`)", (comptime lazyError(.{ .name = "t", .lazy = .{} })).?);
    try std.testing.expectEqualStrings("an empty name in the `parents` of `lazy`", (comptime lazyError(.{ .name = "t", .lazy = .{ .parents = &.{""}, .doc = "d" } })).?);
    try std.testing.expectEqualStrings("the `within` of `lazy` needs `parents`", (comptime lazyError(.{ .name = "t", .lazy = .{ .within = "scroll", .doc = "d" } })).?);
    const els = [_]Element{.{ .name = "list" }};
    try std.testing.expectEqualStrings("the lazy parent `scroll` is not an element", (comptime lazyError(.{ .name = "t", .closed = true, .elements = &els, .lazy = ok })).?);
    // MC-S18: `beside` goes with `only`, and its tags are elements.
    try std.testing.expectEqualStrings("the `beside` of `lazy` needs `only`", (comptime lazyError(.{ .name = "t", .lazy = .{ .parents = &.{"list"}, .beside = &.{"column"}, .doc = "d" } })).?);
    try std.testing.expectEqualStrings("the `beside` element `column` of `lazy` is not an element", (comptime lazyError(.{ .name = "t", .closed = true, .elements = &els, .lazy = .{ .parents = &.{"list"}, .only = true, .beside = &.{"column"}, .doc = "d" } })).?);
    // The macOS entry: the columns of a table go beside a lazy each.
    try std.testing.expect(macos.lazy.?.beside.len == 1 and eql(macos.lazy.?.beside[0], "column"));
}
