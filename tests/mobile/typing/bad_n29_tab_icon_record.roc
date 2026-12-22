# expect: Str
import mobile.Mobile

Case :: [].{
	tabs : List(Mobile.Tab([Index]))
	tabs = [{ route: Index, title: "Home", icon: { asset: "home" } }]
}
