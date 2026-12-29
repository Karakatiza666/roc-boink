import gltf.Bake
import "art/cove/coin.glb" as coin : List(U8)
import "art/cove/pling.wav" as pling : List(U8)
import "art/cove/wind.wav" as wind : List(U8)
import "art/later/words.bin" as words : List(U8)

## The packs `cove` and `later`, which have the numbers 1 and 2.
CovePacks :: [].{
	cove : Try(Bake.Packed, List(Bake.Problem))
	cove = Bake.pack({
		name: "cove",
		folder: "art/cove",
		files: [{ path: "art/cove/coin.glb", bytes: coin }, { path: "art/cove/pling.wav", bytes: pling }, { path: "art/cove/wind.wav", bytes: wind }],
		options: {},
	}, [])

	later : Try(Bake.Packed, List(Bake.Problem))
	later = Bake.pack({ name: "later", folder: "art/later", files: [{ path: "art/later/words.bin", bytes: words }], options: {} }, [])

	index : Try(List(U8), [BadIndex(Str), BadBake])
	index =
		match (CovePacks.cove, CovePacks.later) {
			(Ok(a), Ok(b)) => Bake.index([a.entry, b.entry]).map_ok(|i| i.bytes)
			_ => Err(BadBake)
		}
}
