# Mutants of packages/mobile: each edit must make its check fail. Alone: python3 -I tests/mobile/mutants.py [--root DIR] [--jobs N] [--roc PATH]
# Run by the mobile-mutants step (zig build mobile-mutants); it is not part of mobile-check. Exits 1 when a mutant survives or does not apply.
import os, re, shutil, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor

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


# MobileAnim.roc (A1 to A7)
t("A1 Fade default duration 300", A, "Fade := { duration : U64 ?? 400", "Fade := { duration : U64 ?? 300")
t("A2 flip closed frame has mx only", A, "closed: { mx: 1, my: 1 } })", "closed: { mx: 1 } })")
t("A3 frame_wire drops rotate", A, "concat(scaled).concat(rotate)", "concat(scaled)")
t("A4 frame_wire swaps scale and shift", A, ".concat(shift).concat(scaled)", ".concat(scaled).concat(shift)")
t("A5 OutCubic y2 is 2", A, "OutCubic => bezier(0.33, 1, 0.68, 1)", "OutCubic => bezier(0.33, 1, 0.68, 2)")
t("A6 always without AnimSpec.always", A, "{ spec: AnimSpec.always(a.spec) }", "{ spec: a.spec }")
t("A7 intro uses data-boink-t", A, 'Static("data-boink-in", a.spec)', 'Static("data-boink-t", a.spec)')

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
    (M, 'End => "end"', 'End => "end"\n' + T * 3 + 'Top => "top"'),
])
ty("N4 VerticalAlign has Start", "bad_n04_start_is_not_vertical", [
    (M, "VerticalAlign : [Top, Center, Bottom]", "VerticalAlign : [Top, Center, Bottom, Start]"),
    (M, 'Bottom => "bottom"', 'Bottom => "bottom"\n' + T * 3 + 'Start => "start"'),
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
])
ty("N17 Hex takes Str", "bad_n17_hex_string", [
    (M, "Transparent, Hex(U32)]", "Transparent, Hex(Str)]"),
    (M, 'Hex(n) => "#${Mobile.hex6(n)}"', 'Hex(n) => "#${n}"'),
])
ty("N18 Hex takes I64", "bad_n18_hex_negative", [
    (M, "Transparent, Hex(U32)]", "Transparent, Hex(I64)]"),
    (M, 'Hex(n) => "#${Mobile.hex6(n)}"', 'Hex(n) => "#${Mobile.hex6(n.to_u32_wrap())}"'),
])
ty("N19 Text accepts palette", "bad_n19_palette_on_text", add_method("Text", "palette", "text"))
ty("N20 Palette gets a field", "bad_n20_unknown_palette_token", [(M, "\t\toutline : [Inherit, Set(Mobile.Swatch)] ?? Inherit,\n", "\t\toutline : [Inherit, Set(Mobile.Swatch)] ?? Inherit,\n\t\tlabel : [Inherit, Set(Mobile.Swatch)] ?? Inherit,\n")])
ty("O1 ListBox drops accepts_padding", "ok_o1_props_on_allowed_markers", [(M, T + T + "accepts_padding : ListBox -> {}\n" + T + T + "accepts_padding = |_| {}\n", "")])
ty("O2 intro renamed", "ok_o2_animation_and_hex", [(A, "intro : MobileAnim -> Attr(s)\n\tintro = |a|", "intro_x : MobileAnim -> Attr(s)\n\tintro_x = |a|")])


def run_one(i, mut, root, roc):
    name, kind, edits, case = mut
    d = os.path.join(root, ".tmp/mobile-mutants", str(i))
    shutil.rmtree(d, ignore_errors=True)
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
        p = os.path.join(d, f)
        s = open(p).read()
        n = s.count(old)
        if n != 1:
            return name, "NOT APPLIED", f"old text found {n} times in {f}: {old[:60]!r}"
        open(p, "w").write(s.replace(old, new, 1))
    if kind == "test":
        cmd = ["bash", "-c", '. scripts/roc-env.sh; exec "$0" test $ROC_LOWER packages/mobile/main.roc', roc]
    else:
        cmd = ["bash", "tests/mobile/typing/check.sh", roc]
    r = subprocess.run(cmd, cwd=d, capture_output=True, text=True, timeout=600)
    out = r.stdout + r.stderr
    if kind == "test":
        m = re.search(r"(\d+) failed", out)
        killed = r.returncode != 0 and m is not None and int(m.group(1)) > 0 and "0 compiler errors" in out
        why = "a test fails" if killed else out.strip().splitlines()[-1:] or ["no output"]
    else:
        killed = r.returncode != 0 and case + ".roc" in out
        why = "the case fails" if killed else out.strip().splitlines()[-1:] or ["no output"]
    shutil.rmtree(d, ignore_errors=True)
    return name, "killed" if killed else "SURVIVED", why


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
    t0 = time.time()
    bad = 0
    with ThreadPoolExecutor(jobs) as pool:
        for name, verdict, why in pool.map(lambda a: run_one(a[0], a[1], root, roc), enumerate(muts)):
            if verdict != "killed":
                bad += 1
            print(f"{verdict:11} {name} | {why}", flush=True)
    shutil.rmtree(os.path.join(root, ".tmp/mobile-mutants"), ignore_errors=True)
    print(f"mobile-mutants: {len(muts) - bad} of {len(muts)} killed in {time.time() - t0:.1f} s")
    sys.exit(1 if bad else 0)


main()
