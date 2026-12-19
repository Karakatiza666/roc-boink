Dep := { v : U64 }.{
	make : U64 -> Dep
	make = |v| Dep.{ v }
}
