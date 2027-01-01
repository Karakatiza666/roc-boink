import Shelf

## The text of the app: each box of Shelf.rocl as `line:depth name=size`.
Shown :: [].{
	text : Str
	text = Str.join_with(Shelf.built.rows().map(|r| "${r.line.to_str()}:${r.depth.to_str()} ${r.name}=${r.size.to_str()}"), ", ")
}

expect Shown.text == "14:0 =4, 15:0 front=3, 10:1 lid=1, 17:0 post#0=5, 18:1 =2, 17:0 post#1=6, 18:1 =2"
