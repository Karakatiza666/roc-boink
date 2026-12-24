# Mutants of packages/wgsl: each edit must make an expect of the package, of
# tests/wgsl/main.roc, of tests/wgsl/messages.roc or the report of tests/wgsl/refused.sh fail (or the compile crash).
# Run by tests/wgsl/run.sh with the reify compiler; alone, from the repo root:
#   python3 -I tests/wgsl/mutants.py ROC
# Exits 1 when a mutant survives, does not apply or does not compile.
import os, shutil, subprocess, sys

roc = sys.argv[1] if len(sys.argv) > 1 else "tools/roc/roc"
W = "wgsl/Wgsl.roc"
E = "wgsl/Emit.roc"
K = "wgsl/Walk.roc"
B = "wgsl/Builtins.roc"
R = "wgsl/Refusal.roc"
LA = "wgsl/Layout.roc"
IN = "wgsl/Interface.roc"
IP = "wgsl/Interp.roc"
OU = "wgsl/Output.roc"
T = "wgsl/Ty.roc"
muts = [
    ("grid2: x and y are swapped", W, "x: id.index.rem_by(w), y: id.index.div_trunc_by(w) }", "x: id.index.div_trunc_by(w), y: id.index.rem_by(w) }"),
    ("grid2: the row is one too high", W, "y: id.index.div_trunc_by(w) }", "y: id.index.div_trunc_by(w).plus_wrap(1) }"),
    ("grid3: the layer ignores the height", W, "z: id.index.div_trunc_by(w.times_wrap(h)),", "z: id.index.div_trunc_by(w),"),
    ("grid3: the row is not taken modulo the height", W, "y: id.index.div_trunc_by(w).rem_by(h),", "y: id.index.div_trunc_by(w),"),
    ("compile_with: the options are ignored", W, "compile_with = |code, options| Wgsl.from_graph(code.graph(), options)", "compile_with = |code, options| Wgsl.from_graph(code.graph(), Wgsl.default_options)"),
    ("compile: the default is not 64", W, "workgroup_size = 64", "workgroup_size = 32"),
    ("workgroup: a size that is not a multiple of 32 passes", W, " or options.workgroup.rem_by(32) != 0 {", " or Bool.False {"),
    ("workgroup: a size above 256 passes", W, " or options.workgroup > 256 or", " or"),
    ("workgroup: the attribute stays at 64", E, "@compute @workgroup_size(${options.workgroup.to_str()})", "@compute @workgroup_size(64)"),
    ("workgroup: the id stride stays at 64", E, "(groups.x * ${options.workgroup.to_str()}u)", "(groups.x * 64u)"),
    ("helpers: the function name leaves out the bindings", K, 'binds.map(|b| "_in_${b.name}")), "")', '[]), "")'),
    ("helpers: a buffer argument is passed as a value", K, ".keep_if(|(_, k)| !binds.any(|b| b.param == k))", ".keep_if(|_| Bool.True)"),
    ("helpers: a buffer parameter stays in the signature", E, ".keep_if(|(_, index)| !f.binds.any(|b| b.param == index))", ".keep_if(|_| Bool.True)"),
    ("helpers: a parameter takes the first binding of its function", K, "ctx.binds.find_first(|b| b.param == k.to_u64())", "ctx.binds.find_first(|_| Bool.True)"),
    ("helpers: a function called from a helper is not followed", E, "match List.get($calls, $next) {", "match List.get($calls, $calls.len()) {"),
    ("helpers: two sets of bindings share one name", E, "if other.binds != binds {", "if Bool.False {"),
    ("helpers: a buffer chosen at run time takes a binding", K, 'Err(_) => Err(Unsupported("a helper function takes a Wgsl.Buffer that is not one of the kernel\'s inputs; a buffer chosen at run time has no WGSL form"))', 'Err(_) => Ok({ param, name: "a" })'),
    ("the result type is checked before the owner", K, "if !Builtins.has_owner(p.owner) {", "if Bool.False {"),
    ("List.len: no count hint", B, 'if (method == "len") ', 'if (method == "no") '),
    ("List: no message of its own", B, '"List" => {', '"Listx" => {'),
    ("a U64 literal does not name List.len", B, 'U64 => Err(BadType("WGSL has no U64', 'U128 => Err(BadType("WGSL has no U64'),
    ("the outer node replaces the inner one", K, "At(_, _) => error", "At(_, inner) => Walk.placed(ctx, n, inner)"),
    ("the chain stops at the first op", K, "[Node(first), ..] if depth > 1 =>", "[Node(first), ..] if depth > 9 =>"),
    ("a helper node is placed in the kernel", K, 'else "in helper r${ctx.row.id.to_str()}"', 'else "in the kernel"'),
    ("to_str drops the chain", R, '"${inner.to_str()} (${place.chain})"', "inner.to_str()"),
    ("kernel crashes without a node", W, "code.refuse_or(at, message, |_| crash message)", "crash message"),
    ("kernel ignores the node of the error", W, "at = error.node() ?? {", "at = Err(NoNode) ?? {"),
    ("layout: the leaves are not in name order", IN, "Interface.leaves(members, name,", "Interface.leaves(members.drop_first(1).concat(members.take_first(1)), name,"),
    ("layout: every leaf is at offset 0", IN, "offset: 4 * acc.len().to_u32_wrap() })", "offset: 0 * acc.len().to_u32_wrap() })"),
    ("layout: an input has no in_ prefix", IN, '("in_${name}", Input)', "(name, Input)"),
    ("struct name: a structural record has no hash", LA, 'Err(_) => "S_${Layout.hex8(Layout.fnv1a(s.key))}"', 'Err(_) => "S_0"'),
    ("struct name: the hash is not FNV-1a", LA, "times_wrap(16777619)", "times_wrap(16777617)"),
    ("struct name: two short names are not qualified", LA, "short.count_if(|other| other == name) > 1", "short.count_if(|other| other == name) > 9"),
    ("struct name: the last nominal by name", LA, "if (Layout.before(name, best)) name else best", "if (Layout.before(name, best)) best else name"),
    ("struct name: a wgsl nominal wins", LA, 'others = nominals.keep_if(|name| !name.starts_with("Wgsl."))', "others = nominals"),
    ("struct name: a longer name sorts first", LA, "left.len() < right.len()", "left.len() > right.len()"),
    ("struct name: a second type does not add its nominal", LA, "nominals: List.concat(s.nominals, nominals)", "nominals: s.nominals"),
    ("struct text: no newline after a struct", IN, '"${Layout.struct_decl(structs, s)}\\n"', '"${Layout.struct_decl(structs, s)}"'),
    ("struct text: any type is an item", IN, '_ = Interface.item_slot(ty, "item", 0, Read)?\n', ""),
    ("pack: every leaf is written at offset 0", IP, "field.offset.to_u64(), word))", "0, word))"),
    ("unpack: every leaf is read at offset 0", IP, "base + field.offset.to_u64()", "base"),
    # XL7: Wgsl.function and the scan skeleton.
    ("function: any name passes", E, "if !Ident.is_name(name) {", "if Bool.False {"),
    ("function: a digit can come first", "wgsl/Ident.roc", "Ident.is_letter(first) and", "Bool.True and"),
    ("function: a reserved word is a name", "wgsl/Ident.roc", "c == '_') and !Ident.is_reserved(name)", "c == '_')"),
    ("function: recursion passes", E, 'if row.recursive {\n				return Err(Unsupported("a spliced', 'if Bool.False {\n				return Err(Unsupported("a spliced'),
    ("function: a buffer parameter passes", E, 'if root.params.any(|ty| Ty.is_named(ty, "Wgsl.Buffer")) {', "if Bool.False {"),
    ("function: helpers have no prefix", E, 'prefix = "${name}_"', 'prefix = ""'),
    ("function: a call leaves out the prefix", K, 'Ok("${ctx.prefix}${Walk.function_name(id, binds)}(', 'Ok("${Walk.function_name(id, binds)}('),
    ("function: the helpers are left out", E, '"${Str.join_with(helpers.append(own), ', '"${Str.join_with([own], '),
    ("function: a Bool struct has no buffer form", E, 'structs: Str.join_with(structs.map(|s| "${Layout.struct_decl(structs, s)}\\n"), ""),\n			params', 'structs: Str.join_with(structs.map(|s| "${Layout.block(s.name, s.fields)}\\n"), ""),\n			params'),
    ("function: no structs", E, 'structs: Str.join_with(structs.map(', 'structs: Str.join_with([].map('),
    ("function: an error is placed in a helper", K, 'else if (ctx.row.id == ctx.graph.root_row().id) "in the function" ', ""),
    ("scan: the twin is inclusive", "../tests/wgsl/skeleton/Scan.roc", "acc.out.append(acc.total)", "acc.out.append(op(acc.total, item))"),
    ("scan: the twin swaps the operands", "../tests/wgsl/skeleton/Scan.roc", "total: op(acc.total, item)", "total: op(item, acc.total)"),
    ("scan: the identity is not spliced", "../tests/wgsl/skeleton/Scan.roc", '.replace_each("/*@identity*/", identity),', ''),
    # XL3: nested records, tuples and Bool in items.
    ("items: a nested path has no dot", IN, '"${path}.", acc)', 'path, acc)'),
    ("items: a scalar Bool is an item", IN, "Ok(Bool) => Err(refused)", 'Ok(Bool) => Ok({ ..empty, fields: [{ path: "value", kind: Bool, offset: 0 }] })'),
    ("Bool struct: no struct has a Bool", LA, 's.key.contains(":bool")', 's.key.contains(":boolx")'),
    ("Bool struct: the buffer form keeps bool", LA, 'if (field.wgsl == "bool") "u32" else', 'if (field.wgsl == "bool") "bool" else'),
    ("Bool struct: a nested struct keeps its value form", LA, 'else Layout.stored_name(structs, field.wgsl) })', 'else field.wgsl })'),
    ("Bool struct: a read is True only for 1", LA, '"s.${field.name} != 0u"', '"s.${field.name} == 1u"'),
    ("Bool struct: True is stored as 0", LA, '"select(0u, 1u, v.${field.name})"', '"select(1u, 0u, v.${field.name})"'),
    ("Bool struct: a nested load is skipped", LA, 'Ok(_) => "${field.wgsl}_load(s.${field.name})"', 'Ok(_) => "s.${field.name}"'),
    ("Bool struct: a nested store is skipped", LA, 'Ok(_) => "${field.wgsl}_store(v.${field.name})"', 'Ok(_) => "v.${field.name}"'),
    ("Bool struct: the binding takes the value form", LA, 'Ok(_) => "${name}_s"', 'Ok(_) => name'),
    ("Bool struct: a read is not loaded", LA, 'Ok(_) => "${name}_load(${text})"', 'Ok(_) => text'),
    ("Bool struct: a result is not stored", LA, 'Ok(_) => "${name}_store(${text})"', 'Ok(_) => text'),
    ("Bool struct: a taken name passes", LA, "if structs.any(|other| other.name == added) {", "if Bool.False {"),
    ("Bool struct: a struct in no buffer has a buffer form", LA, "if (Layout.in_buffer(structs, slots, s.name)) Layout.struct_decl", "if (Bool.True) Layout.struct_decl"),
    ("Bool struct: a nested struct of a buffer has no buffer form", LA, "or structs.any(|outer| outer.fields.any(", "or [].any(|outer| outer.fields.any("),
    ("len: a buffer is opened", LA, "if graph.rows().any(Layout.opens_buffer) {", "if Bool.False {"),
    ("len: a helper is not looked at", LA, "Ok(ty) => Ty.is_named(ty, \"Wgsl.Buffer\")", "Ok(_) => Bool.False"),
    ("pack: True is 0", IP, "(Bool, Boolean(flag)) => if (flag) 1 else 0", "(Bool, Boolean(flag)) => if (flag) 0 else 0"),
    ("unpack: only 1 is True", IP, "Bool => Value.Boolean(word != 0)", "Bool => Value.Boolean(word == 1)"),
    ("unpack: a tuple is a record", IP, "Value.Tuple(children.map(|child| child.value))", "Value.Fields(children)"),
    ("unpack: each leaf has its own group", IP, "Ok(group) if group.name == head =>", "Ok(group) if Bool.False =>"),
    ("pack: a tuple index is one too high", IP, "U64.from_str(part) ?? items.len()) ??", "(U64.from_str(part) ?? items.len()).plus_wrap(1)) ??"),
    # XL4: several outputs.
    ("outputs: a record of Own fields is one item", IN, "if !fields.any(|field| Ty.out_kind(field.ty).is_ok()) {", "if Bool.True {"),
    ("outputs: a record with a plain field is one item", IN, "if !fields.any(|field| Ty.out_kind(field.ty).is_ok()) {", "if !fields.all(|field| Ty.out_kind(field.ty).is_ok()) {"),
    ("outputs: a binding has no out_ prefix", IN, 'Interface.kind_slots(out, "out_${out.name}", ', "Interface.kind_slots(out, out.name, "),
    ("outputs: every output is at the first binding", IN, "first + acc.len().to_u32_wrap())?)),", "first)?)),"),
    ("outputs: an Own is a buffer item", IN, "if Ty.own_item(ty).is_ok() {", "if Bool.False {"),
    ("limit: one binding more passes", E, "if slots.len() <= limit.to_u64() {", "if slots.len() <= limit.to_u64() + 1 {"),
    ("limit: the default is 9", W, "max_bindings: 8 }", "max_bindings: 9 }"),
    ("guard: a later Own output gives the domain", OU, "outs.find_first(Output.is_own)", "outs.keep_if(Output.is_own).drop_first(1).find_first(Output.is_own)"),
    ("write: only the first output is written", OU, "outs.join_map(|target|", "outs.take_first(1).join_map(|target|"),
    ("own: the translator does not know the primitive", K, "if p.id == ctx.own_prim {", "if Bool.False {"),
    ("own: Interp does not know the primitive", IP, "if p.id == Code.prim(Wgsl.own) {", "if Bool.False {"),
    ("own: a hand-built Own is translated", K, "Ty.own_item(node.ty).is_ok() or ", ""),
    ("own: a read of an Own is translated", K, " or Ty.own_item(Walk.val_ty(ctx, only)).is_ok()", ""),
    ("outputs: a Bool output is not stored", E, "stored: Layout.store(structs, out.item, item)? })", "stored: item })"),
    ("outputs: a Bool output binds the value form", E, "type_name: Layout.stored(structs, r.item)? }", "type_name: Layout.type_in(structs, r.item)? }"),
    ("outputs: an Own field is flattened in an item", "wgsl/Ty.roc", ' | Named("Wgsl.Own", _, _) => Err(NotAStruct)', " => Err(NotAStruct)"),
    ("run_outputs: every output has one name", IP, "{ name: s.out.name, got }", '{ name: "event", got }'),
    # XL5: output kinds, the order and race checks of Interp.
    ("kinds: Scatter is not a kind", T, '"Wgsl.Scatter" => Ok((Scatter, item))', '"Wgsl.Scatterx" => Ok((Scatter, item))'),
    ("kinds: Min is Max", T, '"Wgsl.Min" => Ok((Min, item))', '"Wgsl.Min" => Ok((Max, item))'),
    ("kinds: SumWrap is Sum", T, '"Wgsl.SumWrap" => Ok((SumWrap, item))', '"Wgsl.SumWrap" => Ok((Sum, item))'),
    ("kinds: a Scatter binding has the role Own", IN, "Scatter => items(Scatter)", "Scatter => items(Own)"),
    ("append: the counter has no _count name", IN, '"out_${out.name}_count", first', '"out_${out.name}", first'),
    ("append: the items are at the binding of the counter", IN, "Interface.item_slot(out.item, binding, at + 1, ReadWrite)?", "Interface.item_slot(out.item, binding, at, ReadWrite)?"),
    ("bins: an I32 bin is atomic<u32>", IN, 'Ok(I32) => (AtomicI32, "atomic<i32>")', 'Ok(I32) => (AtomicU32, "atomic<u32>")'),
    ("outputs: two outputs bind one name", IN, "names.count_if(|other| other == name) > 1)", "names.count_if(|other| other == name) > 9)"),
    ("scatter: no bounds test", OU, '"${i}if (${t.emit}.tag == 1u && ${t.emit}.at < arrayLength(&${t.binding})) {", "${i}\\t${t.binding}[${t.emit}.at]', '"${i}if (${t.emit}.tag == 1u) {", "${i}\\t${t.binding}[${t.emit}.at]'),
    ("append: a Skip is pushed", OU, 'tag == 1u) {",', 'tag != 2u) {",'),
    ("append: the capacity is not tested", OU, '"${i}\\tif (slot < arrayLength(&${t.binding})) {",', '"${i}\\tif (true) {",'),
    ("bins: no bounds test", OU, '"${i}if (${t.emit}.tag == 1u && ${t.emit}.at < arrayLength(&${t.binding})) {", "${i}\\t${op}(', '"${i}if (${t.emit}.tag == 1u) {", "${i}\\t${op}('),
    ("guard: a kernel with no Own output is guarded", OU, "Err(_) => []", 'Err(_) => Output.guard_of("result")'),
    ("bins: Max is atomicMin", E, 'Max => Bins("atomicMax")', 'Max => Bins("atomicMin")'),
    ("bins: Or is atomicXor", E, 'Or => Bins("atomicOr")', 'Or => Bins("atomicXor")'),
    ("emit: the item of an emit is the emit", E, '_ => "${emit}.value"', "_ => emit"),
    ("emit: Skip has tag 1", K, 'if name == "Skip" {', 'if name == "Skipx" {'),
    ("emit: Push has an index", LA, '("Push", [item]) => Ok({ tag: "Push", item, fields: [{ name: "tag", ty: U32 }, { name: "value", ty: item }] })', '("Push", [item]) => Ok({ tag: "Push", item, fields: [{ name: "tag", ty: U32 }, { name: "at", ty: U32 }, { name: "value", ty: item }] })'),
    ("emit: Write is not an emit", LA, '("Write", [U32, item]) =>', '("Writex", [U32, item]) =>'),
    ("emit: the struct of an emit has a buffer form", LA, ' and !s.key.starts_with("emit")', ""),
    ("emit: the name leaves out the item", LA, '"Wgsl.${emit.tag}${item}"', '"Wgsl.${emit.tag}"'),
    ("interp: a tag has no payload", IP, "Tag(name) => Ok(Value.Tagged(name, Interp.reads(env, nd.args)?))", "Tag(name) => Ok(Value.Tagged(name, []))"),
    ("race: the writer of an index is not kept", IP, "by: List.set(target.by, at.to_u64(), Ok(index)) ?? target.by", "by: target.by"),
    ("scatter: an index past the end is dropped", IP, 'Err(_) => Err(OutOfRange("invocation ${index.to_str()} writes index ${at.to_str()} of ${target.items.len().to_str()} of ${out.binding}"))', "Err(_) => Ok(state)"),
    ("append: the capacity is ignored", IP, "if list.count < list.capacity {", "if Bool.True {"),
    ("append: the counter starts at 0", IP, "Append({ count: given.start,", "Append({ count: 0,"),
    ("append: a dropped push is not counted", IP, "Ok(Append({ ..list, count: list.count.plus_wrap(1), dropped: list.dropped + 1 }))", "Ok(Append({ ..list, dropped: list.dropped + 1 }))"),
    ("sum: a wrap passes", IP, "(Sum, U32(a), U32(b)) => a.plus_try(b).map_ok(|x| Value.U32(x)).map_err(|_| wrapped)", "(Sum, U32(a), U32(b)) => Ok(Value.U32(a.plus_wrap(b)))"),
    ("min: keeps the larger", IP, "(Min, I32(a), I32(b)) => Ok(Value.I32(a.min(b)))", "(Min, I32(a), I32(b)) => Ok(Value.I32(a.max(b)))"),
    ("or: is and", IP, "(Or, U32(a), U32(b)) => Ok(Value.U32(a.bitwise_or(b)))", "(Or, U32(a), U32(b)) => Ok(Value.U32(a.bitwise_and(b)))"),
    ("bins: an index past the end is dropped", IP, 'Err(_) => Err(OutOfRange("invocation ${index.to_str()} writes bin ${at.to_str()} of ${items.len().to_str()} of ${out.binding}"))', "Err(_) => Ok(state)"),
    ("padded: the run is never padded", IP, "domain = if (spec.padded and", "domain = if (Bool.False and"),
    ("padded: a kernel with an Own output is padded", IP, " and !outs.any(|out| out.kind == Own)) Interp.padded", ") Interp.padded"),
    ("padded: whole workgroups of 32", IP, "size = Wgsl.workgroup_size\n", "size = 32\n"),
    ("mismatch: an init of no output passes", IP, "if !outs.any(|out| out.name == given.name) {", "if Bool.False {"),
    ("mismatch: an Own init fits any output", IP, "(Own, Own) => Own([])", "(_, Own) => Own([])"),
    ("same_set: the order counts", IP, "a.all(|x| a.count_if(|y| y == x) == b.count_if(|y| y == x))", "a == b"),
    ("same_set: the lengths are not compared", IP, "a.len() == b.len() and a.all(", "a.all("),
    ("run_outputs: a whole emit is read as a field", IP, "emit = if (s.out.whole) Ok(value) else", "emit = if (Bool.False) Ok(value) else"),
]
work = os.path.join(".tmp", "wgsl-mutants")
killed = 0
for name, f, old, new in muts:
    shutil.rmtree(work, ignore_errors=True)
    for d in ["packages/wgsl", "packages/floatexp", "tests/wgsl"]:
        shutil.copytree(d, os.path.join(work, d), ignore=shutil.ignore_patterns("expected"))
    path = os.path.join(work, "packages", f)
    text = open(path).read()
    if text.count(old) != 1:
        print("NOT APPLIED:", name)
        continue
    open(path, "w").write(text.replace(old, new))
    tests = os.path.join(work, "tests", "wgsl")
    steps = [
        [roc, "test", os.path.join(work, "packages", "wgsl", "main.roc")],
        [roc, "test", os.path.join(tests, "main.roc")],
        [roc, "test", os.path.join(tests, "messages.roc")],
        [os.path.join(tests, "refused.sh"), roc, tests],
    ]
    failed = False
    try:
        for step in steps:
            r = subprocess.run(step, capture_output=True, text=True, timeout=300)
            out = r.stdout + r.stderr
            # A failed expect or a wrong report, not a mutant that only fails to compile.
            if r.returncode != 0 and ("failed" in out or "crashed" in out or "✗" in out or "refused.sh: the report lacks" in out or "refused.sh: roc check passed" in out):
                failed = True
                break
    except subprocess.TimeoutExpired:
        print("TIMEOUT:", name)
        continue
    killed += failed
    print("killed  " if failed else "SURVIVED" if r.returncode == 0 else "BROKEN  ", name)
shutil.rmtree(work, ignore_errors=True)
print(f"wgsl mutants: {killed} of {len(muts)} killed")
sys.exit(0 if killed == len(muts) else 1)
