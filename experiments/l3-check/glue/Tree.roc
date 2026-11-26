## L0 (b): print the type tree of each hosted function's argument, one path per line.
app [make_glue] { pf: platform glue }

import pf.Types
import pf.File
import pf.GlueInput
import pf.TypeInfo

make_glue : List(Types) -> Try(List(File), Str)
make_glue = |types_list| {
	input = GlueInput.from_types(types_list)
	lines = input.hosted_functions.map(
		|f| {
			arg = f.arg_type_ids.first() ?? 0
			"# ${f.name} : ${f.type_str}\n${walk(input.types, arg, "", 0)}"
		},
	)
	Ok([{ name: "tree.txt", content: Str.join_with(lines, "") }])
}

walk : List(TypeInfo), U64, Str, U64 -> Str
walk = |types, id, path, depth| {
	p = if path == "" "." else path
	if depth > 16 {
		return "${p} : <too deep>\n"
	}
	match types.get(id) {
		Err(_) => "${p} : <no type ${id.to_str()}>\n"
		Ok(info) =>
			match info.repr {
				RocRecord(r) => {
					head = if path == "" "" else "${p} : {...}\n"
					kids = r.fields.keep_if(|f| !f.is_padding).map(
						|f| {
							sub = if path == "" f.name else "${path}.${f.name}"
							walk(types, f.type_id, sub, depth + 1)
						},
					)
					Str.concat(head, Str.join_with(kids, ""))
				}
				RocList(e) => "${p} : List\n${walk(types, e, "${path}[]", depth + 1)}"
				RocBox(e) => "${p} : Box\n${walk(types, e, "${path}.box", depth + 1)}"
				RocTagUnion(u) => {
					tags = u.tags.map(|t| if t.payload.is_empty() t.name else "${t.name}(${Str.join_with(t.payload.map(|x| x.to_str()), ",")})")
					"${p} : tags ${u.name} [${Str.join_with(tags, ", ")}]\n"
				}
				RocStr => "${p} : Str\n"
				RocBool => "${p} : Bool\n"
				RocU64 => "${p} : U64\n"
				RocI64 => "${p} : I64\n"
				RocF64 => "${p} : F64\n"
				RocDec => "${p} : Dec\n"
				RocU8 => "${p} : U8\n"
				RocU32 => "${p} : U32\n"
				RocUnit => "${p} : {}\n"
				RocErasedCallable(_) => "${p} : <closure>\n"
				RocUnknown(s) => "${p} : <unknown ${s}>\n"
				_ => "${p} : <other>\n"
			}
	}
}
