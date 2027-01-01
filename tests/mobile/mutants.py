# Mutants of packages/mobile: each edit must make its check fail. Alone: python3 -I tests/mobile/mutants.py [--root DIR] [--jobs N] [--roc PATH]
# Run by the mobile-mutants step (zig build mobile-mutants); it is not part of mobile-check. Exits 1 when a check fails with no mutant, or a mutant survives or does not apply.
import os, re, shutil, sys, tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import mutant

T = "\t"
M = "packages/mobile/Mobile.roc"
A = "packages/mobile/MobileAnim.roc"


def marker(kind, name):
    # A method pair of a phantom marker: the text of the two lines.
    return f"accepts_{name} : {kind} -> {{}}\n{T}{T}accepts_{name} = |_| {{}}\n{T}{T}"


def add_method(kind, name, before):
    # Add accepts_<name> to <kind>, in front of its method <before>.
    old = f"accepts_{before} : {kind} -> {{}}"
    return [(M, old, marker(kind, name) + old)]


# Each mutant: (name, kind, edits, case); kind "test" runs roc test, "typing" runs typing/check.sh on one case.
# An edit is (file, old, new); old must occur exactly once.
muts = []


def t(name, f, old, new):
    muts.append((name, "test", [(f, old, new)], None))


def ty(name, case, edits):
    muts.append((name, "typing", edits, case))


t("V1 anchor Top is top-start", M, 'Top => "top"\n\t\t\tTopEnd', 'Top => "top-start"\n\t\t\tTopEnd')
t("V2 Rgba swaps red and blue", M, "Mobile.hex6(r.to_u32() * 65536 + g.to_u32() * 256 + b.to_u32())", "Mobile.hex6(b.to_u32() * 65536 + g.to_u32() * 256 + r.to_u32())")
t("V3 Rgba without alpha", M, '${Mobile.hex6(a.to_u32()).drop_prefix("0000")}', "")
t("V4 the anchor prop is align", M, 'Mobile.Prop.static("anchor",', 'Mobile.Prop.static("align",')

# MobileAnim.roc (A1 to A7)
t("A1 Fade default duration 300", A, "Fade := { duration : U64 ?? 400", "Fade := { duration : U64 ?? 300")
t("A2 flip delta is shift(1,0)", A, '[(0, "transform:shift(1,1)")]', '[(0, "transform:shift(1,0)")]')
t("A3 frame_wire drops rotate", A, "concat(scaled).concat(rotate)", "concat(scaled)")
t("A4 frame_wire swaps translate and scale", A, "translate.concat(scaled).concat(rotate)", "scaled.concat(translate).concat(rotate)")
t("A5 OutCubic y2 is 2", A, "OutCubic => bezier(0.33, 1, 0.68, 1)", "OutCubic => bezier(0.33, 1, 0.68, 2)")
t("A6 always without AnimSpec.always", A, "{ spec: AnimSpec.always(a.spec) }", "{ spec: a.spec }")
t("A7 intro uses data-boink-t", A, 'Static("data-boink-in", a.spec)', 'Static("data-boink-t", a.spec)')

# MobileAnim.roc, row AN4 (docs/MOBILE_ANIMATION_DESIGN.md 10, "Roc and boink")
t("B1 Spring default mass 2", A, "Spring := { mass : Dec ?? 1,", "Spring := { mass : Dec ?? 2,")
t("B2 Spring default stiffness 120", A, "stiffness : Dec ?? 100, damping", "stiffness : Dec ?? 120, damping")
t("B3 Spring default damping 12", A, "damping : Dec ?? 10 }", "damping : Dec ?? 12 }")
t("B4 stagger=0 is written", A, 'if (ms == 0) "" else ms.to_str()', 'ms.to_str()')
t("B5 stagger written after frames", A, 'Str.join_with(words.append(t), " ")', '"${t} ${Str.join_with(words, " ")}"')
t("B6 a second stagger keeps the first", A, '!(t.starts_with("stagger=") or ', '!(')
t("B7 per_os swaps the OS", A, 'android=${AnimSpec.encode(o.android.spec)} ios=${AnimSpec.encode(o.ios.spec)}', 'android=${AnimSpec.encode(o.ios.spec)} ios=${AnimSpec.encode(o.android.spec)}')
t("B8 per_os part is not encoded", A, "ios=${AnimSpec.encode(o.ios.spec)}", "ios=${o.ios.spec}")
t("B9 stagger skips per_os", A, 'if (spec.starts_with("os "))', 'if (spec.starts_with("oss "))')
t("B10 pose default duration 400", A, "duration : U64 ?? 300", "duration : U64 ?? 400")
t("B11 pose is a keyframes spec", A, '"pose ${timing_wire(', '"keyframes ${timing_wire(')
t("B12 pose frame at 0%", A, "AnimSpec.frames([(1, frame)])", "AnimSpec.frames([(0, frame)])")
t("B13 spring writes a duration", A, 'Spring(sp) => "delay=${delay.to_str()}', 'Spring(sp) => "duration=${duration.to_str()} delay=${delay.to_str()}')
t("B14 spring mass and damping swapped", A, "spring(${num(sp.mass)},${num(sp.stiffness)},${num(sp.damping)})", "spring(${num(sp.damping)},${num(sp.stiffness)},${num(sp.mass)})")
t("B15 fly puts x in dy", A, "dx: o.x, dy: o.y", "dx: o.y, dy: o.x")
t("B16 scale sets sx only", A, "sx: o.start, sy: o.start", "sx: o.start")
t("B17 custom ignores its easing", A, "wire(o.duration, o.delay, Curve(o.easing), AnimSpec.sample", "wire(o.duration, o.delay, Curve(Linear), AnimSpec.sample")
t("B18 pose drops rotate", A, "sy: p.sy, rotate: p.rotate })", "sy: p.sy })")
t("B19 pose default easing is linear", A, "delay : U64 ?? 0, timing : Timing ?? Curve(OutCubic) }", "delay : U64 ?? 0, timing : Timing ?? Curve(Linear) }")
t("B20 pose delay is not written", A, "pose ${timing_wire(p.duration, p.delay, p.timing)}", "pose ${timing_wire(p.duration, 0, p.timing)}")
t("B21 fly default timing is linear", A, "Fly := { duration : U64 ?? 400, delay : U64 ?? 0, timing : Timing ?? Curve(OutCubic)", "Fly := { duration : U64 ?? 400, delay : U64 ?? 0, timing : Timing ?? Curve(Linear)")
t("B22 Mobile.pose is the attribute motion", M, 'Mobile.Prop.static("pose", MobileAnim.pose_word(p))', 'Mobile.Prop.static("motion", MobileAnim.pose_word(p))')
t("B23 pose_of is a live hole", M, 'Hole(11, "pose", View.str_fn(', 'Hole(12, "pose", View.str_fn(')
t("B24 pose_of reads the wrong hole name", M, 'Hole(11, "pose", View.str_fn(', 'Hole(11, "motion", View.str_fn(')
t("B25 repeat(1) is written", A, 'if (n == 1) "" else n.to_str()', 'n.to_str()')
t("B26 alternate is written before repeat", A, '["stagger", "repeat", "alternate"]', '["stagger", "alternate", "repeat"]')
t("B27 a second repeat keeps the first", A, 't.starts_with("repeat=") or ', '')
t("B28 play writes the attribute of in:", A, 'Static("data-boink-play", a.spec)', 'Static("data-boink-in", a.spec)')

# Mobile.roc, E1 to E5
t("E1 AtLeast emits at-least", M, 'AtLeast(n) => "min:', 'AtLeast(n) => "at-least:')
t("E2 insets start and top swapped", M, "[edges.start, edges.top, edges.end", "[edges.top, edges.start, edges.end")
t("E3 OnSurface is on_surface", M, 'OnSurface => "on-surface"', 'OnSurface => "on_surface"')
t("E4a Hex prints decimal", M, 'Hex(n) => "#${Mobile.hex6(n)}"', 'Hex(n) => "#${n.to_str()}"')
t("E4b hex digits upper case", M, '"0123456789abcdef"', '"0123456789ABCDEF"')
t("E4c Hex drops the hash", M, 'Hex(n) => "#${Mobile.hex6(n)}"', "Hex(n) => Mobile.hex6(n)")
t("E4d hex6 drops % 16", M, "((value // place) % 16).to_u64()", "(value // place).to_u64()")
t("E5a choices_word keeps CR", M, 't.replace_each("\\r", " ").replace_each("\\n", " ")', 't.replace_each("\\n", " ")')
t("E5b choices_word keeps LF", M, 't.replace_each("\\r", " ").replace_each("\\n", " ")', 't.replace_each("\\r", " ")')
t("E5c choices_word keeps CR and LF", M, 't.replace_each("\\r", " ").replace_each("\\n", " ")', "t")

# E6 to E11
t("E6 column emits vstack", M, 'View.node("column"', 'View.node("vstack"')
t("E7 submit_button drops submit", M, '[Static("submit", "")].concat(flat(props))', "flat(props)")
t("E8 selected_of is kind 11", M, "selected_of = |f| Mobile.Prop.one(Hole(12,", "selected_of = |f| Mobile.Prop.one(Hole(11,")
t("E8b value_of is kind 11", M, "value_of = |f| Mobile.Prop.one(Hole(12,", "value_of = |f| Mobile.Prop.one(Hole(11,")
t("E9 align_y emits valign", M, 'Mobile.Prop.static("align", Mobile.vertical_align_word(a))', 'Mobile.Prop.static("valign", Mobile.vertical_align_word(a))')
t("E10 on_click uses tap", M, 'on_click = |k| Mobile.Prop.one(On("click"', 'on_click = |k| Mobile.Prop.one(On("tap"')
t("E11a on_toggle decodes 1", M, 'k(ev == "true", s)', 'k(ev == "1", s)')
t("E11b on_change uses input", M, 'on_change = |k| Mobile.Prop.one(On("change"', 'on_change = |k| Mobile.Prop.one(On("input"')

# E12, E13 and the palette pins
t("E12a palette joined with a comma", M, '.concat(entry("outline", p.outline)),\n' + T * 3 + '";",', '.concat(entry("outline", p.outline)),\n' + T * 3 + '",",')
t("E12b light and dark swapped", M, '"#${Mobile.hex6(light)}/#${Mobile.hex6(dark)}"', '"#${Mobile.hex6(dark)}/#${Mobile.hex6(light)}"')
t("E12c Inherit is sent", M, "Inherit => []", 'Inherit => ["x=inherit"]')
t("E12d palette field order wrong", M, '.concat(entry("primary", p.primary))\n' + T * 4 + '.concat(entry("on-primary", p.on_primary))', '.concat(entry("on-primary", p.on_primary))\n' + T * 4 + '.concat(entry("primary", p.primary))')
t("E12e palette drops primary", M, '.concat(entry("primary", p.primary))\n' + T * 4, "")
t("E13a palette emits theme", M, 'Mobile.Prop.static("palette", Mobile.palette_word(p))', 'Mobile.Prop.static("theme", Mobile.palette_word(p))')
t("E13b palette_of is kind 12", M, 'Hole(11, "palette"', 'Hole(12, "palette"')
t("E13c palette_of hole is theme", M, 'Hole(11, "palette"', 'Hole(11, "theme"')
t("P1 on-primary written on_primary", M, 'entry("on-primary"', 'entry("on_primary"')
t("P2 OnPrimary is onprimary", M, 'OnPrimary => "on-primary"', 'OnPrimary => "onprimary"')

# progress and busy
t("G1 amount_word writes a whole number", M, "n.to_f64().to_str()", "n.to_f64().to_i64_wrap().to_str()")
t("G2 progress drops its max", M, '[Static("max", Mobile.amount_word(max))].concat(flat(props))', "flat(props)")
t("G3 busy is a bar", M, '[Static("indeterminate", "")].concat(flat(props))', "flat(props)")
t("G4 progress_of is a live hole", M, 'progress_of = |f| Mobile.Prop.one(Hole(11,', 'progress_of = |f| Mobile.Prop.one(Hole(12,')

# The native stack (NV4)
t("S1 Small is large", M, 'Small => "small"', 'Small => "large"')
t("S2 Large is small", M, 'Large => "large"', 'Large => "small"')
t("S3 screen exit is another text", A, '{ spec: "screen" }', '{ spec: "screens" }')

# Sheets and covers (NV8)
t("S4 Sheet is a cover", M, 'Sheet => "sheet"', 'Sheet => "cover"')
t("S5 HalfSheet is a sheet", M, 'HalfSheet => "half-sheet"', 'HalfSheet => "sheet"')
t("S6 Cover is a push", M, 'Cover => "cover"', 'Cover => "push"')
t("S7 Push is a sheet", M, 'Push => "push"', 'Push => "sheet"')

# each_lazy and each_lazy_kept (WN8)
t("L1 each_lazy is a column", M, 'View.node("list", flat(props), [Lift.each_lazy(lens, key, opts, item)])', 'View.node("column", flat(props), [Lift.each_lazy(lens, key, opts, item)])')
t("L2 each_lazy drops the options", M, "[Lift.each_lazy(lens, key, opts, item)]", "[Lift.each_lazy(lens, key, Lazy.{}, item)]")
t("L3 each_lazy_kept keeps every item", M, "[Lift.each_lazy_kept(lens, keep, key, opts, item)]", "[Lift.each_lazy_kept(lens, |_| Bool.True, key, opts, item)]")
t("L4 each_lazy_kept is not kept", M, "[Lift.each_lazy_kept(lens, keep, key, opts, item)]", "[Lift.each_lazy(lens, key, opts, item)]")

# Typing cases N1 to N20, O1, O2 (spec 3.2)
ty("N1 Row accepts align_x", "bad_n01_align_x_on_row", add_method("Row", "align_x", "align_y"))
ty("N2 Column accepts align_y", "bad_n02_align_y_on_column", add_method("Column", "align_y", "align_x"))
ty("N3 HorizontalAlign has Top", "bad_n03_top_is_not_horizontal", [
    (M, "HorizontalAlign : [Start, Center, End]", "HorizontalAlign : [Start, Center, End, Top]"),
    (M, 'End => "end"\n\t\t}', 'End => "end"\n' + T * 3 + 'Top => "top"\n\t\t}'),
])
ty("N4 VerticalAlign has Start", "bad_n04_start_is_not_vertical", [
    (M, "VerticalAlign : [Top, Center, Bottom]", "VerticalAlign : [Top, Center, Bottom, Start]"),
    (M, 'Bottom => "bottom"\n\t\t}', 'Bottom => "bottom"\n' + T * 3 + 'Start => "start"\n\t\t}'),
])
ty("N5 Button accepts field", "bad_n05_placeholder_on_button", add_method("Button", "field", "control"))
ty("N6 Text accepts press", "bad_n06_click_on_text", add_method("Text", "press", "text"))
ty("N7 TextField accepts check", "bad_n07_checked_on_text_field", add_method("TextField", "check", "control"))
ty("N8 Checkbox accepts edit", "bad_n08_value_on_checkbox", add_method("Checkbox", "edit", "control"))
ty("N9 Text accepts spacing", "bad_n09_spacing_on_text", add_method("Text", "spacing", "text"))
ty("N10 Column accepts submit", "bad_n10_submit_on_column", add_method("Column", "submit", "spacing"))
ty("N11 width takes U32", "bad_n11_width_is_not_a_number", [
    (M, "width : Mobile.Length -> Mobile.Prop(s, w)", "width : U32 -> Mobile.Prop(s, w)"),
    (M, 'Mobile.Prop.static("width", Mobile.length_word(l))', 'Mobile.Prop.static("width", l.to_str())'),
])
ty("N12 Color has Label", "bad_n12_unknown_color", [
    (M, "Transparent, Hex(U32)]", "Transparent, Label, Hex(U32)]"),
    (M, 'Transparent => "transparent"', 'Transparent => "transparent"\n' + T * 3 + 'Label => "label"'),
])
ty("N13 Fade gets a field", "bad_n13_misspelled_fade_option", [(A, "Fade := { duration : U64 ?? 400,", "Fade := { duraton : U64 ?? 0, duration : U64 ?? 400,")])
ty("N14 Checkbox accepts choose", "bad_n14_change_on_checkbox", add_method("Checkbox", "choose", "control"))
ty("N15 Choice accepts check", "bad_n15_toggle_on_picker", add_method("Choice", "check", "control"))
ty("N16 picker takes Str", "bad_n16_picker_takes_a_list", [
    (M, "picker : List(Str), List(", "picker : Str, List("),
    (M, "Static(\"choices\", Mobile.choices_word(choices))", 'Static("choices", choices)'),
    (M, 'Mobile.picker(["All", "Done"]', 'Mobile.picker("All"'),
])
ty("N17 Hex takes Str", "bad_n17_hex_string", [
    (M, "Transparent, Hex(U32)]", "Transparent, Hex(Str)]"),
    (M, 'Hex(n) => "#${Mobile.hex6(n)}"', 'Hex(n) => "#${n}"'),
    (M, "Mobile.color_word(Hex(n))", "Mobile.color_word(Hex(Mobile.hex6(n)))"),
])
ty("N18 Hex takes I64", "bad_n18_hex_negative", [
    (M, "Transparent, Hex(U32)]", "Transparent, Hex(I64)]"),
    (M, 'Hex(n) => "#${Mobile.hex6(n)}"', 'Hex(n) => "#${Mobile.hex6(n.to_u32_wrap())}"'),
    (M, "Mobile.color_word(Hex(n))", "Mobile.color_word(Hex(n.to_i64()))"),
])
ty("N19 Text accepts palette", "bad_n19_palette_on_text", add_method("Text", "palette", "text"))
ty("N20 Palette gets a field", "bad_n20_unknown_palette_token", [(M, "\t\toutline : [Inherit, Set(Mobile.Swatch)] ?? Inherit,\n", "\t\toutline : [Inherit, Set(Mobile.Swatch)] ?? Inherit,\n\t\tlabel : [Inherit, Set(Mobile.Swatch)] ?? Inherit,\n")])
ty("O1 ListBox drops accepts_padding", "ok_o1_props_on_allowed_markers", [(M, T + T + "accepts_padding : ListBox -> {}\n" + T + T + "accepts_padding = |_| {}\n", "")])
ty("O2 intro renamed", "ok_o2_animation_and_hex", [(A, "intro : MobileAnim -> Attr(s)\n\tintro = |a|", "intro_x : MobileAnim -> Attr(s)\n\tintro_x = |a|")])
ty("N21 Pose gets a field", "bad_n21_misspelled_pose_field", [(A, "Pose := { opacity", "Pose := { dyy : Dec ?? 0, opacity")])
ty("N22 Spring gets a field", "bad_n22_spring_field_is_not_a_field", [(A, "Spring := { mass", "Spring := { stiff : Dec ?? 0, mass")])
ty("N25 the value is a Str", "bad_n25_progress_value_is_text", [
    (M, "progress_of : (s -> n) -> Mobile.Prop(s, w) where [w.accepts_meter : w -> {}, n.to_f64 : n -> F64]", "progress_of : (s -> Str) -> Mobile.Prop(s, w) where [w.accepts_meter : w -> {}]"),
    (M, 'progress_of = |f| Mobile.Prop.one(Hole(11, "value", View.str_fn(|s| Mobile.amount_word(f(s)))))', 'progress_of = |f| Mobile.Prop.one(Hole(11, "value", View.str_fn(f)))'),
])
ty("N26 Text accepts meter", "bad_n26_progress_of_on_text", add_method("Text", "meter", "text"))
ty("N27 BarSize has Medium", "bad_n27_bar_size_unknown", [
    (M, "BarSize : [Small, Large]", "BarSize : [Small, Large, Medium]"),
    (M, 'Large => "large"', 'Large => "large"\n' + T * 3 + 'Medium => "medium"'),
])
ty("N28 Present has Popover", "bad_n28_present_unknown", [
    (M, "Present : [Push, Sheet, HalfSheet, Cover]", "Present : [Push, Sheet, HalfSheet, Cover, Popover]"),
    (M, 'Cover => "cover"', 'Cover => "cover"\n' + T * 3 + 'Popover => "popover"'),
])
ty("N30 ButtonRole has Ok", "bad_n30_dialog_role_unknown", [
    (M, "ButtonRole : [Default, Cancel, Destructive]", "ButtonRole : [Default, Cancel, Destructive, Ok]"),
    (M, 'Destructive => "destructive"', 'Destructive => "destructive"\n' + T * 3 + 'Ok => "ok"'),
])
ty("O8 button_role_word renamed", "ok_o8_dialog_role", [(M, "button_role_word : Mobile.ButtonRole -> Str\n\tbutton_role_word = |v|", "button_role_x : Mobile.ButtonRole -> Str\n\tbutton_role_x = |v|")])
ty("O6 Screen has no present", "ok_o6_screen_present", [(M, "Screen : { present : Mobile.Present }", "Screen : { presents : Mobile.Present }")])
ty("N29 a tab icon is any record", "bad_n29_tab_icon_record", [(M, "Tab(r) : { route : r, title : Str, icon : Str }", "Tab(r) : { route : r, title : Str, icon : { asset : Str } }")])
ty("O7 Tab has no icon", "ok_o7_tabs_value", [(M, "Tab(r) : { route : r, title : Str, icon : Str }", "Tab(r) : { route : r, title : Str, image : Str }")])
ty("N33 Button accepts entry", "bad_n33_secure_on_button", add_method("Button", "entry", "control"))
ty("N34 Button accepts fill", "bad_n34_fill_on_button", add_method("Button", "fill", "control"))
ty("N31 Keyboard has Search", "bad_n31_keyboard_unknown", [
    (M, "Keyboard : [Text, Number, Decimal, Email, Phone, Url]", "Keyboard : [Text, Number, Decimal, Email, Phone, Url, Search]"),
    (M, 'Url => "url"', 'Url => "url"\n' + T * 3 + 'Search => "search"'),
])
ty("N32 Switch accepts range", "bad_n32_step_on_switch", add_method("Switch", "range", "control"))
ty("O9 slider renamed", "ok_o9_new_elements", [(M, "slider : n, n, List(Mobile.Prop(s, Mobile.Slider)) -> View(s) where [n.to_f64 : n -> F64]\n\tslider = |min", "slider_x : n, n, List(Mobile.Prop(s, Mobile.Slider)) -> View(s) where [n.to_f64 : n -> F64]\n\tslider_x = |min")])
ty("O5 bar_size_word renamed", "ok_o5_bar_size_and_hidden", [(M, "bar_size_word : Mobile.BarSize -> Str\n\tbar_size_word = |v|", "bar_size_x : Mobile.BarSize -> Str\n\tbar_size_x = |v|")])
ty("O3 pose renamed", "ok_o3_pose_springs_and_per_os", [(M, "pose : MobileAnim.Pose -> Mobile.Prop(s, w)\n\tpose = |p|", "pose_x : MobileAnim.Pose -> Mobile.Prop(s, w)\n\tpose_x = |p|")])


# A typing case shows its own error only when the package compiles, and the expects of the package use the changed names too.
def drop_expects(path):
    text = open(path).read()
    left = re.sub(r"^expect \{\n.*?^\}\n|^expect [^\n]*[^{\n]\n(?:[ \t][^\n]*\n)*", "", text, flags=re.M | re.S)
    if re.search(r"^expect\b", left, re.M):
        raise SystemExit(f"{path}: an expect is left")
    open(path, "w").write(left)


def run_one(m, start, root, roc):
    kind, case = start
    edits = m[2] if m else []
    os.makedirs(root + "/.tmp/mobile-mutants", exist_ok=True)
    d = tempfile.mkdtemp(dir=root + "/.tmp/mobile-mutants")
    os.makedirs(d + "/packages")
    os.makedirs(d + "/scripts")
    os.makedirs(d + "/tests/mobile/typing")
    shutil.copytree(root + "/packages/core", d + "/packages/core")
    shutil.copytree(root + "/packages/mobile", d + "/packages/mobile")
    shutil.copy(root + "/scripts/roc-env.sh", d + "/scripts/roc-env.sh")
    if kind == "typing":
        for f in ("check.sh", case + ".roc"):
            shutil.copy(f"{root}/tests/mobile/typing/{f}", d + "/tests/mobile/typing/" + f)
    for f, old, new in edits:
        mutant.edit_file(os.path.join(d, f), old, new)
    if kind == "typing":
        for f in (M, A):
            drop_expects(os.path.join(d, f))
    if kind == "test":
        cmd = ["bash", "-c", '. scripts/roc-env.sh; exec "$0" test $ROC_LOWER packages/mobile/main.roc', roc]
    else:
        cmd = ["bash", "tests/mobile/typing/check.sh", roc]
    if kind == "test":
        verdict, out = mutant.roc_test(cmd, 600, cwd=d)
    else:
        code, out = mutant.run(cmd, 600, cwd=d)
        verdict = mutant.TIMEOUT if code is None else mutant.PASSED if code == 0 else mutant.NO_RESULT
        if code and re.search(r"^── ✗ .*packages/mobile/", out, re.M):
            verdict = mutant.COMPILE
        elif code and case + ".roc" in out:
            verdict = mutant.FAILED
    shutil.rmtree(d, ignore_errors=True)
    return verdict, out


def main():
    args = sys.argv[1:]
    root = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../.."))
    jobs = min(4, os.cpu_count() or 2)
    roc = None
    while args:
        k = args.pop(0)
        if k == "--root":
            root = os.path.abspath(args.pop(0))
        elif k == "--jobs":
            jobs = int(args.pop(0))
        elif k == "--roc":
            roc = os.path.abspath(args.pop(0))
    roc = roc or os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../tools/roc/roc"))
    code = mutant.check("packages/mobile", muts, lambda m, start: run_one(m, start, root, roc), jobs=jobs, start=lambda m: (m[1], m[3]))
    shutil.rmtree(os.path.join(root, ".tmp/mobile-mutants"), ignore_errors=True)
    sys.exit(code)


main()
