# Mutants of the command list, the frame loop and the limits of core (Encoder, Frame, Gpu, Render): each
# edit must make an expect of those modules fail under `roc test`. Run by the test-roc step
# (zig build test-roc), inside its capped job; alone: python3 -I tests/unit/frame_mutants.py [ROC]
# Exits 1 when a mutant survives, does not apply or does not compile.
import os, shutil, subprocess, sys

roc = sys.argv[1] if len(sys.argv) > 1 else "tools/roc/roc"
E = "Encoder.roc"
F = "Frame.roc"
G = "Gpu.roc"
R = "Render.roc"
muts = [
    ("new: another contract word", E, "new = |{}| { bytes: [1, 0, 0, 0] }", "new = |{}| { bytes: [2, 0, 0, 0] }"),
    ("u32: two bytes swapped", E, ".append(w.shr_zf_wrap(8).to_u8_wrap())\n\t\t\t.append(w.shr_zf_wrap(16).to_u8_wrap())", ".append(w.shr_zf_wrap(16).to_u8_wrap())\n\t\t\t.append(w.shr_zf_wrap(8).to_u8_wrap())"),
    ("padded: no padding", E, "while $out.len() % 4 != 0 {", "while $out.len() % 4 == 99 {"),
    ("words_of rounds down", E, "(count.to_u64() + 3) // 4", "count.to_u64() // 4"),
    ("long form: one word early", E, "if len <= 65535 {", "if len < 65535 {"),
    ("long form: one word late", E, "if len <= 65535 {", "if len <= 65536 {"),
    ("long form: the length word not counted", E, "e.u32(op).u32((len + 1).to_u32_wrap())", "e.u32(op).u32(len.to_u32_wrap())"),
    ("wide: the high word first", E, "e.u32(x.to_u32_wrap()).u32(x.shr_zf_wrap(32).to_u32_wrap())", "e.u32(x.shr_zf_wrap(32).to_u32_wrap()).u32(x.to_u32_wrap())"),
    ("write: another op", E, "0x0201, 4 + words_of(count)", "0x0202, 4 + words_of(count)"),
    ("dispatch: entry count not in the length", E, "header(e, 0x0203, 3 + n.to_u64())", "header(e, 0x0203, 3)"),
    ("grid: y and z swapped", E, "header(e, 0x0204, 5 + n.to_u64())\n\t\t.u32(p.id.to_u32_wrap())\n\t\t.u32(grid.x)\n\t\t.u32(grid.y)\n\t\t.u32(grid.z)", "header(e, 0x0204, 5 + n.to_u64())\n\t\t.u32(p.id.to_u32_wrap())\n\t\t.u32(grid.x)\n\t\t.u32(grid.z)\n\t\t.u32(grid.y)"),
    ("groups: one word per entry", E, "header(e, 0x0205, 5 + 5 * n.to_u64())", "header(e, 0x0205, 5 + n.to_u64())"),
    ("bind_at: size before offset", E, "e.u32(id.to_u32_wrap()).wide(offset).wide(size)", "e.u32(id.to_u32_wrap()).wide(size).wide(offset)"),
    ("copy: the target buffer is the source", E, ".u32(target.id.to_u32_wrap())", ".u32(source.id.to_u32_wrap())"),
    ("clear: another length", E, "header(e, 0x0207, 5)", "header(e, 0x0207, 4)"),
    ("read: tag and byte count swapped", E, ".u32(count)\n\t\t.u32(read.tag)", ".u32(read.tag)\n\t\t.u32(count)"),
    ("mark: no byte count", E, "header(e, 0x0401, 1 + words_of(count))\n\t\t.u32(count)", "header(e, 0x0401, words_of(count))"),
    ("post: another op", E, "header(e, 0x0601, 4 + words_of(count))", "header(e, 0x0501, 4 + words_of(count))"),
    ("reset: keeps the records", E, "Encoder.u32({ bytes: e.bytes.clear() }, 1)", "e"),
    ("arrivals: any contract", F, "var $on = word(b, 0) == 1\n\t\t\twhile", "var $on = Bool.True\n\t\t\twhile"),
    ("arrivals: a length past the end is read", F, "$at + size > b.len() or len", "$at + size > b.len() + 4 or len"),
    ("arrivals: a byte count past the record is read", F, "len.to_u64() > size - 32", "len.to_u64() > size - 28"),
    ("arrivals: stamp and frame swapped", F, "stamp: wide(b, $at + 8),\n\t\t\t\t\t\t\tframe: wide(b, $at + 16),", "stamp: wide(b, $at + 16),\n\t\t\t\t\t\t\tframe: wide(b, $at + 8),"),
    ("arrivals: the data starts in the header", F, "at: $at + 32,", "at: $at + 28,"),
    ("copy_into: one byte short", F, "while $i < n {", "while $i + 1 < n {"),
    ("copy_into: the target offset dropped", F, "$out.set(to + $i,", "$out.set($i,"),
    ("decode: now and present swapped", F, "now_ns: wide(f, 16),", "now_ns: wide(f, 24),"),
    ("decode: width and height swapped", F, "width: word(f, 40), height: word(f, 44)", "width: word(f, 44), height: word(f, 40)"),
    ("decode: mail reads the readbacks", F, "mail: { bytes: raw.mail },", "mail: { bytes: raw.readbacks },"),
    ("reports: a record of length 0 does not stop", F, "if size == 0 or $at + size > b.len() {", "if $at + size > b.len() {"),
    ("reports: any contract", F, "var $on = word(b, 0) == 1\n\twhile", "var $on = Bool.True\n\twhile"),
    ("reports: lost and behind swapped", F, "0x8006 => {", "0x8008 => {"),
    ("reports: the CommandInvalid text starts at the index", F, "CommandInvalid(word(record, 0), text_at(record, 4))", "CommandInvalid(word(record, 0), text_at(record, 0))"),
    ("loop: out reads the model before the step", F, "{ out: (game.out)(next), model: next }", "{ out: (game.out)(model), model: next }"),
    ("turn: an arrival turn reads as vsync", F, "if (n == 0) Vsync else Arrival(n)", "if (n <= 1) Vsync else Arrival(n)"),
    ("idle loop goes on", F, "idle = { commands: [], changed: 0, run: Idle, on_arrival: Bool.False }", "idle = { commands: [], changed: 0, run: Continue, on_arrival: Bool.False }"),
    ("idle asks for an arrival turn", F, "idle = { commands: [], changed: 0, run: Idle, on_arrival: Bool.False }", "idle = { commands: [], changed: 0, run: Idle, on_arrival: Bool.True }"),
    ("clock: the first frame counts the whole time", F, "if (c.last_ns == 0) 0 else", "if (Bool.False) 0 else"),
    ("clock: the rest is dropped", F, "acc_ns: rest, last_ns", "acc_ns: 0, last_ns"),
    ("clock: no cap", F, ".min(c.max_steps.to_u64())", ""),
    ("clock: a time that goes back wraps", F, "below = |a, b| if (a > b) a - b else 0", "below = |a, b| a - b"),
    ("pass: clear and keep swapped", E, "Keep => (1.U32,", "Keep => (0.U32,"),
    ("pass: depth clear value dropped", E, "Depth(t, v) => (t.id, v)", "Depth(t, _) => (t.id, 1)"),
    ("end pass: another op", E, "header(e, 0x0102, 0)", "header(e, 0x0103, 0)"),
    ("bind group: offsets not in the length", E, "header(e, 0x0104, 3 + offsets.len())", "header(e, 0x0104, 3)"),
    ("vertex buffer: slot and buffer swapped", E, ".u32(slot)\n\t\t.u32(buffer.id.to_u32_wrap())", ".u32(buffer.id.to_u32_wrap())\n\t\t.u32(slot)"),
    ("index buffer: 32 bits as 16", E, "Index32 => 32", "Index32 => 16"),
    ("draw: instances default 0", E, "header(e, 0x0107, 4)\n\t\t.u32(d.vertices)\n\t\t.u32(d.?instances ?? 1)", "header(e, 0x0107, 4)\n\t\t.u32(d.vertices)\n\t\t.u32(d.?instances ?? 0)"),
    ("draw indexed: first index and base vertex swapped", E, ".u32(d.?first_index ?? 0)\n\t\t.u32((d.?base_vertex ?? 0).to_u32_wrap())", ".u32((d.?base_vertex ?? 0).to_u32_wrap())\n\t\t.u32(d.?first_index ?? 0)"),
    ("viewport: max depth default 0", E, ".f32(v.?max_depth ?? 1)", ".f32(v.?max_depth ?? 0)"),
    ("scissor: another op", E, "header(e, 0x010A, 4)", "header(e, 0x0109, 4)"),
    ("write texture: bytes per row and width swapped", E, ".u32(at.width)\n\t\t.u32(at.height)\n\t\t.u32(at.bytes_per_row)", ".u32(at.bytes_per_row)\n\t\t.u32(at.height)\n\t\t.u32(at.width)"),
    ("f32s: the first number only", E, "f32s = |e, xs| xs.fold(e, |list, x| list.f32(x))", "f32s = |e, xs| e.f32(xs.first() ?? 0)"),
    ("shape: cull text swapped", R, 'Back => "Back"', 'Back => "Front"'),
    ("shape: instance step as vertex", R, 'PerInstance => "PerInstance"', 'PerInstance => "PerVertex"'),
    ("shape: depth write lost", R, '"depth\\t${compare}\\t${flag(x.write)}"', '"depth\\t${compare}\\t0"'),
    ("shape: no group line", R, 'lines.append("group").concat', "lines.concat"),
    ("entries: offset and size swapped", R, '"Buf\\t${b.id.to_str()}\\t${offset.to_str()}\\t${size.to_str()}"', '"Buf\\t${b.id.to_str()}\\t${size.to_str()}\\t${offset.to_str()}"'),
    ("limits: names mixed", G, '"storage_binding" => { ..l, storage_binding: n }', '"storage_binding" => { ..l, buffer: n }'),
    ("limits: another default", G, "readback_records: 256,", "readback_records: 257,"),
    ("limits: any value turns indirect on", G, "indirect: n == 1 }", "indirect: n >= 0 }"),
]
work = os.path.join(".tmp", "frame-mutants")
killed = 0
for i, (name, f, old, new) in enumerate(muts):
    d = os.path.join(work, str(i))
    shutil.rmtree(d, ignore_errors=True)
    shutil.copytree(os.path.join("packages", "core"), d)
    # Only the four modules and what they import: the other expects of core are not needed here.
    main = open(os.path.join(d, "main.roc")).read()
    open(os.path.join(d, "main.roc"), "w").write("package [Encoder, Frame, Gpu, Render]\n" + main[main.index("\n\t{\n") + 1 :])
    path = os.path.join(d, f)
    text = open(path).read()
    if text.count(old) != 1:
        print("NOT APPLIED:", name)
        continue
    open(path, "w").write(text.replace(old, new))
    try:
        r = subprocess.run([roc, "test", "--specialize=yes", os.path.join(d, "main.roc")], capture_output=True, text=True, timeout=120)
    except subprocess.TimeoutExpired:
        print("TIMEOUT:", name)
        continue
    out = r.stdout + r.stderr
    failed = r.returncode != 0 and ("✗ fail" in out or "crashed" in out)
    killed += failed
    print("killed  " if failed else "SURVIVED" if r.returncode == 0 else "BROKEN  ", name, flush=True)
    if not failed and r.returncode != 0:
        print(out[-2000:])
shutil.rmtree(work, ignore_errors=True)
print(f"frame mutants: {killed} of {len(muts)} killed")
sys.exit(0 if killed == len(muts) else 1)
