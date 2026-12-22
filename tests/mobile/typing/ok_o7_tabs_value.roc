import mobile.Mobile

Case :: [].{
	tabs : List(Mobile.Tab([Index, Profile]))
	tabs = [
		{ route: Index, title: "Home", icon: "house" },
		{ route: Profile, title: "Profile", icon: "person" },
	]
}
