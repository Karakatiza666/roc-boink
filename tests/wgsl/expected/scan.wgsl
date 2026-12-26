// An exclusive scan of a U32 buffer with a spliced associative `op`: out[i] is
// op(...op(op(identity, in[0]), in[1])..., in[i - 1]). Three passes in this order, each with
// its own entry point, at most 65536 items (256 blocks of 256):
//   block_scan  ceil(n / 256) workgroups   the scan of each block, and the total of the block
//   scan_sums   1 workgroup                the scan of the totals
//   add         ceil(n / 256) workgroups   the total of the earlier blocks before each item
// n is the length of `in_items` and `out_items`; `block_sums` has one item for each block.

fn op(p0 : u32, p1 : u32) -> u32 {
	var n0_0 : u32;
	if (p1 == 0u) {
		let n0_t0 = p0;
		n0_0 = n0_t0;
	} else {
		let n0_t0 = p1;
		n0_0 = n0_t0;
	}
	return n0_0;
}

alias Item = u32;
const IDENTITY : Item = 0u;
const BLOCK : u32 = 256u;

@group(0) @binding(0) var<storage, read> in_items : array<Item>;
@group(0) @binding(1) var<storage, read_write> out_items : array<Item>;
@group(0) @binding(2) var<storage, read_write> block_sums : array<Item>;

var<workgroup> cells : array<Item, 256>;
var<workgroup> next_cells : array<Item, 256>;

// The inclusive scan of `cells` in place, keeping the order of the operands.
fn scan_cells(lane : u32) {
	for (var step = 1u; step < BLOCK; step = step * 2u) {
		if (lane >= step) {
			next_cells[lane] = op(cells[lane - step], cells[lane]);
		} else {
			next_cells[lane] = cells[lane];
		}
		workgroupBarrier();
		cells[lane] = next_cells[lane];
		workgroupBarrier();
	}
}

fn item_or_identity(i : u32) -> Item {
	if (i < arrayLength(&in_items)) {
		return in_items[i];
	}
	return IDENTITY;
}

// cells[lane] starts with the item before it, so the inclusive scan gives the exclusive one.
@compute @workgroup_size(256)
fn block_scan(@builtin(local_invocation_index) lane : u32, @builtin(workgroup_id) group : vec3<u32>) {
	let base = group.x * BLOCK;
	if (lane == 0u) {
		cells[lane] = IDENTITY;
	} else {
		cells[lane] = item_or_identity(base + lane - 1u);
	}
	workgroupBarrier();
	scan_cells(lane);
	if (base + lane < arrayLength(&out_items)) {
		out_items[base + lane] = cells[lane];
	}
	if (lane == BLOCK - 1u) {
		block_sums[group.x] = op(cells[lane], item_or_identity(base + lane));
	}
}

@compute @workgroup_size(256)
fn scan_sums(@builtin(local_invocation_index) lane : u32) {
	let blocks = arrayLength(&block_sums);
	if (lane == 0u || lane > blocks) {
		cells[lane] = IDENTITY;
	} else {
		cells[lane] = block_sums[lane - 1u];
	}
	// Every read of `block_sums` is done before the first write to it.
	storageBarrier();
	workgroupBarrier();
	scan_cells(lane);
	if (lane < blocks) {
		block_sums[lane] = cells[lane];
	}
}

@compute @workgroup_size(256)
fn add(@builtin(global_invocation_id) gid : vec3<u32>) {
	if (gid.x >= arrayLength(&out_items)) {
		return;
	}
	out_items[gid.x] = op(block_sums[gid.x / BLOCK], out_items[gid.x]);
}
