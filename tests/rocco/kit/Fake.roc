import assets.Library
import core.Frame
import draw.Draw
import draw.Models
import rocco.Kit
import rocco.Show
import stage.Stage
import Cove
import CovePacks
import text.Book

## A frame and a loaded kit with no host.
Fake :: [].{

	## The bytes of `Frame.Raw.fixed`: a canvas of 1280 x 720 and running audio. `held`: the key
	## KeyD. `arrival`: the port of an arrival turn, 0 for a vsync turn.
	fixed : { now_ns : U64, held : Bool, arrival : U32 } -> List(U8)
	fixed = |x| {
		low = x.now_ns.to_u32_wrap()
		high = x.now_ns.shr_zf_wrap(32).to_u32_wrap()
		words = [(0, 1), (1, 200), (4, low), (5, high), (8, 16666667), (10, 1280), (11, 720), (12, (1.F32).to_bits()), (13, x.arrival), (14, if (x.held) 8 else 0), (192, 2)]
		words.fold(List.repeat(0.U32, 200), |all, (at, word)| all.set(at, word) ?? []).fold([], |b, word| word.to_u64().append_le_bytes_to(b, 4) ?? [])
	}

	raw : { now_ns : U64, held : Bool, arrival : U32 } -> Frame.Raw
	raw = |x| { fixed: Fake.fixed(x), events: [], readbacks: [], mail: [1, 0, 0, 0] }

	parts : Stage.Parts
	parts = { ..Stage.no_parts, target: 1, colour: 2, depth: 3, resolved: 4, atlas: 5, frame: 6, view_group: 7, lit_group: 8, records: 9, display: { pipeline: 10, group: 11 }, bloom: List.repeat({ target: 12, pipeline: 13, group: 14 }, 7) }

	## The GPU objects with invented handles.
	art : {} -> Show.Art
	art = |{}| {
		built = match Book.build(Book.tiny, |key| key, tiny_sheets, [], Book.no_packs) {
			Ok(b) => b
			Err(_) => crash "the tiny book"
		}
		pair = |n| { main: n, cast: n + 1 }
		Show.Art.make(
			{ vertices: 20, skinned: 21, indices: 22, materials: 23, joints: 24, keys: 25, poses: 26, pose: 27, posed: 28, sampler: 29, blank: 30, records: 9, kinds: [pair(31), pair(33), pair(35)], skinned_kinds: [pair(37), pair(39), pair(41)], heads: { still: 0, skinned: 0 }, plain: 43, sheets: [] },
			Draw.handles(Fake.parts, built, { pipelines: [50, 51], buffers: [52, 53], textures: [54, 55], samplers: [56], groups: [57] }),
		)
	}

	library : {} -> Library
	library = |{}| {
		empty = Library.new({ ..Library.defaults, packs: [Cove.cove_pack] }).builtin(Models.built_in({}))
		with_pack(empty.indexed(CovePacks.index ?? []))
	}

	port : U32
	port = 0x8000_0001

	## A kit as the load task leaves it, with this world.
	ready : Kit.Spec(w, a, ev, c), w -> Kit(w, a, ev, c)
	ready = |spec, w| {
		k = Kit.new(spec)
		Kit.play({ ..k, parts: k.parts.edit(|p| { ..p, stage: p.stage.install(Fake.parts), speakers: p.speakers.on_port(Fake.port) }), art: Fake.art({}), library: Fake.library({}), status: Ready }, spec, w)
	}
}

with_pack : Try(Library, [Stale(Str), BadIndex(Str)]) -> Library
with_pack = |indexed|
	match indexed {
		Ok(l) => loaded(l.want({ owner: 0, pack: Cove.cove_pack, priority: 1 }))
		Err(_) => crash "the index of the packs"
	}

# The library after all its jobs. The clips have the ids 1, 2 and so on.
loaded : Library -> Library
loaded = |l|
	match l.next() {
		Ok(job) => loaded(l.begin(job).finish(job, Ok({ clips: job.sounds.map_with_index(|_, i| i.to_u32_wrap() + 1), data: job.keep.map(|_| []), textures: job.sheets.map(|_| 9) })))
		Err(Nothing) => l
	}

tiny_sheets : List(Book.Sheet)
tiny_sheets = Book.jobs(Book.tiny, |key| key).map(
	|job|
		match job {
			Tiny(request) => Book.tiny_sheet(request).sheet
			_ => crash "a job that is not tiny"
		},
)
