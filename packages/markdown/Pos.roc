## A piece of text with the source offset of each byte. The parser reads and gives pieces.
## Exposed for the build plugin, not stable.
Pos :: [].{

	## Text with the source offset of each byte (`gen` for a byte that no source byte made).
	Piece : { bytes : List(U8), pos : List(U64) }

	## The source offset of a byte that was made, not copied.
	gen : U64
	gen = 18446744073709551615
}
