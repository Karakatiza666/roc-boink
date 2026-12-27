import "fruits.txt" as fruits_txt : Str
import "badge.svg" as badge_svg : Str
import "badge.svg" as badge_bytes : List(U8)

Files :: [].{
	fruits : List(Str)
	fruits = Str.split_on(Str.trim(fruits_txt), "\n")

	badge_url : Str
	badge_url = "data:image/svg+xml,${percent(badge_svg)}"

	badge_size : U64
	badge_size = List.len(badge_bytes)
}

percent : Str -> Str
percent = |text| Str.replace_each(Str.replace_each(text, "%", "%25"), "#", "%23")
