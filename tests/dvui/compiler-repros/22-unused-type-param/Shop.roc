Shop := [].{
	Id(item) := { number : U64 }

	User := { name : Str }

	Cart := { owner : [Of(Id(User)), Nobody] }
}
