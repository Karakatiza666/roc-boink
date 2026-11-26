app [Model] { pf: platform "../../../platforms/web/main.roc" }

# L0 (a): shapes TodoMVC does not have, for the scan only (not built).
Mode := [All, Active, Done(U64)]

Model : { mode : Mode, inline : [On, Off(Str)], left ?: U64, port : U16 ?? 8080, pair : (Str, U64), nest : { a : { b : List(List(Str)) } }, box : Box(Str), poly : Pair(Str) }

Pair(a) : { x : a, y : a }
