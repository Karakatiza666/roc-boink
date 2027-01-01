# Mutants of the command list replay and the present thread of hostlib/gpu (commands.zig, gpu.zig,
# present.zig, uiframe.zig): each edit must fail a test of gpu_test.zig or present_test.zig on a
# real adapter. Run by gpu-zig-test on a Linux x64 build host, which gives
# the arguments: python3 -I tests/gpu/mutants.py ZIG WGPU_C.zig LIBWGPU.a
# Exits 1 when a mutant survives, does not apply or does not compile. No adapter: skipped. A
# mutant whose test skips here for another reason (a hardware adapter) is named and left out.
# BOINK_GPU_MUTANTS=A:B[:STEP] runs only that slice of the list, as in Python: 0::2 is every second mutant.
import os, shutil, subprocess, sys, time

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import mutant

G = "gpu.zig"
C = "commands.zig"
P = "present.zig"
U = "uiframe.zig"
R = "uirec.zig"
S = "start.zig"
muts = [
    ("slot: a task's kernel binds by its place", G, "entries[i].binding = b.slot;", "entries[i].binding = @intCast(i);", "by its slot"),
    ("slot: a list's kernel binds by its place", G, "entries[k].binding = b.slot;", "entries[k].binding = @intCast(k);", "by its slot"),
    ("R13: one submission", G, "if (!timed and ticket == 0 and plan.last_read != null and plan.last_read.? < plan.last_work) plan.last_read else null;", "null;", "R13"),
    ("T5: a render pass of an arrival turn is only unsupported", G, "if (r.op == 0x0101 and arrival) return failed(9, i,", "if (r.op == 0x0101 and arrival and i == 9999) return failed(9, i,", "render passes"),
    ("R12: the reads of a list that does not run keep 200", G, "for (reads.items) |*r| r.status = status;", "_ = status;", "a bad record"),
    ("R6: no usage scope check", G, "if (o.access == .read and d.entry(m).id == en.id) return", "if (o.access == .surface and d.entry(m).id == en.id) return", "a bad record"),
    ("R5: any window offset", C, "if (offset % window_align != 0)", "if (offset % 4 != 0)", "a bad record"),
    ("write: straight to the queue", G, "if (n > 0) lib.wgpuCommandEncoderCopyBufferToBuffer(enc, up_buf, up_at, to, w.offset, n);", "if (n > 0) lib.wgpuQueueWriteBuffer(g.queue, to, w.offset, w.data.ptr, n);", "write order"),
    ("write: every record from the start of the upload", G, "up_at += n;", "up_at += 0;", "write order"),
    ("long form: 16 bits of the length", C, "len = word(it.list[it.at..], 1);", "len = word(it.list[it.at..], 1) & 0xFFFF;", "long form"),
    ("windows: the whole buffer", G, "entries[k].offset = en.offset;", "entries[k].offset = 0;", "windows"),
    ("grid: y and z swapped", G, "d.x, workgroup) else d.x, d.y, d.z };", "d.x, workgroup) else d.x, d.z, d.y };", "grid"),
    ("copy: offsets swapped", G, "from, x.source_offset, to, x.target_offset, x.len);", "from, x.target_offset, to, x.source_offset, x.len);", "windows"),
    ("copy in one buffer: the temporary is not copied back", G, "lib.wgpuCommandEncoderCopyBufferToBuffer(enc, t, 0, to, x.target_offset, x.len);", "", "windows"),
    ("clear: from the start", G, "lib.wgpuCommandEncoderClearBuffer(enc, b.b, x.offset, n);", "lib.wgpuCommandEncoderClearBuffer(enc, b.b, 0, n);", "windows"),
    ("read: stamp and frame swapped", G, "if (!r.times) return commands.putReadback(out, g.s.gpa, r.tag, r.stamp, b.frame,", "if (!r.times) return commands.putReadback(out, g.s.gpa, r.tag, b.frame, r.stamp,", "write order"),
    ("the thread waits for the map", G, "_ = lib.wgpuBufferMapAsync(g.slabs[s].buf, c.WGPUMapMode_Read, 0, @intCast(used), info);", "_ = lib.wgpuBufferMapAsync(g.slabs[s].buf, c.WGPUMapMode_Read, 0, @intCast(used), info);\n            _ = lib.wgpuDevicePoll(g.device, 1, null, 0);", "does not wait"),
    ("full ring: the reads are not refused", G, "x.status = 12;", "x.len = 0;", "full ring"),
    ("full ring: twice the slabs", G, "const max_slabs = 8;", "const max_slabs = 16;", "full ring"),
    ("lost: the reads answer 9", G, "r.status = 11;\n            };", "r.status = 9;\n            };", "lost device"),
    ("lost: no report", G, "if (g.framed) g.report(commands.device_lost, 0, g.lost_buf[0..g.lost_len]);", "", "lost device"),
    ("136: the error text has no record", G, 'return g.textAnswer(f.status, "command {d}: {s}", .{ f.index, f.text() });', 'return g.textAnswer(f.status, "{s}", .{f.text()});', "kinds 136"),
    ("limits: no reads of one list", G, "if (n_reads > commands.max_reads or", "if (n_reads > 100000 or", "kinds 136"),
    # Sent lists (kinds 136 with `ahead` and 138) and kind 125 as a batch (SB5; the "sent lists",
    # "kind 125" and "a full ring: a task list" tests of gpu_test.zig).
    ("send: ahead is ignored", G, "return n < @min(j.num, max_ahead);", "return n < 99;", "sent lists: ahead"),
    ("send: the count is per device, not per task", G, "if (x.scope == j.scope and !x.done) n += 1;", "if (!x.done) n += 1;", "sent lists: ahead"),
    ("send: a canceled send that waits for its place still runs", G, "for ([_]*std.ArrayList(Job){ &s.jobs, &s.parked }) |list|", "for ([_]*std.ArrayList(Job){&s.jobs}) |list|", "sent lists: ahead"),
    ("send: a ticket outlives its task scope", G, "                g.endSent(j.scope);\n", "", "sent lists: ahead"),
    ("wait: the oldest list, not the one asked for", G, "if (x.id == j.num and x.scope == j.scope) {", "if (x.scope == j.scope) {", "sent lists: tickets"),
    ("wait: the error of a sent list is dropped", G, "return g.addSent(ticket, scope, reads.items.len > 0, a);", "_ = a;\n                return g.addSent(ticket, scope, reads.items.len > 0, .{ .status = 200 });", "sent lists: tickets"),
    ("wait: EXACT 1 with no timestamps", G, ".exact = stamped != null", ".exact = true", "sent lists: with no timestamps"),
    ("wait: no timestamps asked for", G, "if (timestamps) g.times = g.newTimes(1);", "if (timestamps and false) g.times = g.newTimes(1);", "sent lists: timestamps"),
    ("wait: the GPU time is never used", G, "const stamped = if (b.timed and", "const stamped = if (b.timed and false and", "sent lists: timestamps"),
    ("send: the error that only the GPU library finds is the error of the send", G, "return g.addSent(ticket, scope, reads.items.len > 0, a);", "_ = scope;\n                return a;", "sent lists: tickets"),
    ("send: no limit of 64 finished lists", G, "if (n <= max_sent_done) return;", "if (n <= 1000) return;", "sent lists: 64"),
    ("send: the limit drops a list with a read", G, "if (oldest == null and !x.reads) oldest = i;", "if (oldest == null) oldest = i;", "sent lists: 64"),
    ("125: the GPU thread waits for a dispatch", G, "        g.mapSlab(slab, 4);\n", "        g.mapSlab(slab, 4);\n        _ = lib.wgpuDevicePoll(g.device, 1, null, 0);\n", "kind 125 is a batch"),
    ("park: a task list does not wait for a free slab", G, "var wait = !g.placeFree(j) or !g.slabFree();", "var wait = !g.placeFree(j);", "a full ring: a task list"),
    # The render kinds and records (gpu.zig; the "render" tests of gpu_test.zig).
    ("present: a frame list shows nothing", G, "                g.presentListed();\n", "", "a frame list presents: once"),
    ("present: a list that draws something else presents", G, "if (sf.picture != .listed) continue;", "", "a frame list presents: once"),
    ("present: frame! presents a picture again", G, "if (sf.target and sf.picture == .shown) return .{ .status = 200 };", "", "a frame list presents: once"),
    ("present: the next frame list shows what a task drew", G, "sf.picture = if (ticket == 0) .listed else .new,", "sf.picture = .listed,", "a frame list presents: once"),
    ("present: a list that failed presents", G, "        g.submitted_now = false;\n", "", "a frame list presents: not a list"),
    ("present: an outdated surface keeps its configuration", G, "return if (g.configure(sf, sf.w, sf.h)) .again else", "return if (sf.configured) .again else", "a frame list presents: a surface"),
    ("render: no pipeline cache", G, "if (g.handles.cached(key)) |id| return .{ .id = id };", "", "render: depth"),
    ("render: the depth test always passes", G, "depth.depthCompare = Gpu.compareOf(z.compare);", "depth.depthCompare = c.WGPUCompareFunction_Always;", "render: depth"),
    ("render: Keep clears the target", G, "att.loadOp = if (b.has(Begin.keep_color)) c.WGPULoadOp_Load else c.WGPULoadOp_Clear;", "att.loadOp = c.WGPULoadOp_Clear;", "render: bind groups"),
    ("render: the dynamic offsets are dropped", G, "o.* = commands.word(x.offsets, k);", "o.* = commands.word(x.offsets, k) * 0;", "render: bind groups"),
    ("render: an indexed draw of one instance", G, "lib.wgpuRenderPassEncoderDrawIndexed(draw, x.indices, x.instances,", "lib.wgpuRenderPassEncoderDrawIndexed(draw, x.indices, 1,", "render: bind groups"),
    ("render: no scissor", G, ".scissor => |x| if (draw != null) lib", ".scissor => |x| if (draw != null and x[0] == 9999) lib", "render: bind groups"),
    ("render: no viewport", G, ".viewport => |v| if (draw != null) lib", ".viewport => |v| if (draw != null and v[0] == 9999) lib", "render: bind groups"),
    ("render: no blending", G, "if (from.blend != .Replace) {", "if (from.blend != .Replace and targets.len > 9) {", "render: bind groups"),
    ("render: the rows of WriteTexture are read without their padding", G, "w.data[y * w.bytes_per_row ..][0..row]", "w.data[y * row ..][0..row]", "render: depth"),
    ("render: WriteTexture writes at the origin", G, "texture.t, w.level, w.layer, w.x, w.y);", "texture.t, w.level, w.layer, 0, 0);", "render: depth"),
    ("render: a write past the edge is taken", G, "@as(u64, x.x) + x.w > tw or", "", "render: depth"),
    ("render: a depth texture of another size is used", G, "if (t.depth) |d| if (d.w != color.w or d.h != color.h)", "if (t.depth) |d| if (d.w == 9999)", "render: depth"),
    ("render: a skipped pass of a frame list is not reported", G, "g.report(commands.pass_invalid, 0, why);", "_ = why;", "render: depth"),
    ("render: a draw outside a pass is taken", G, 'if (r.op != 0x0101 and !pass) return', 'if (r.op != 0x0101 and !pass and i == 9999) return', "render: depth"),
    ("render: a pass inside a pass is taken", G, "if (r.op == 0x0101 and pass) return", "if (r.op == 0x0101 and pass and i == 9999) return", "render: depth"),
    ("render: a compute record inside a pass is taken", G, "if (pass and r.op >> 8 == 2) return", "if (pass and r.op >> 8 == 2 and i == 9999) return", "render: depth"),
    ("render: an open pass is taken", G, "if (pass) return failed(9, count,", "if (pass and count == 9999) return failed(9, count,", "render: depth"),
    ("render: a sampled texture is a target", G, "if (t.usage & 4 == 0 or t.dim == .D3) return null;", "", "render: depth"),
    ("render: a bind group takes too few entries", G, "if (bound.len != slots.len) return", "if (bound.len > slots.len) return", "render: bind groups"),
    ("render: a Target surface opens as Storage", G, "if (sf.target != target) return", "if (sf.target != target and !sf.target) return", "render: a Target"),
    ("render: a Storage surface opens as Target", G, "if (sf.target != target) return", "if (sf.target != target and sf.target) return", "render: a Target"),
    ("render: a kernel writes a Target surface", G, 'if (e.kind == .surface and e.obj.surface.target) return failed', 'if (e.kind == .surface and e.obj.surface.w == 9999) return failed', "render: a Target"),
    ("render: kind 125 writes a Target surface", G, "if (e.kind == .surface and e.obj.surface.target) return g.textAnswer", "if (e.kind == .surface and e.obj.surface.w == 9999) return g.textAnswer", "render: a Target"),
    ("render: a Target surface shows only after frame!", G, "if (sf.target) if (g.blitTo(sf, sf.screen)) |err| return err;", "", "render: a Target"),
    # The indirect ops (the "indirect" test of gpu_test.zig).
    ("indirect: no usage check", G, "if (!b.indirect) return failed", "if (!b.indirect and i == 9999) return failed", "indirect"),
    ("indirect: no offset check", G, "if (x.offset % 4 != 0 or !commands.within(x.offset, size, b.len)) return", "if (x.offset == 9999) return", "indirect"),
    ("indirect: a dispatch may write its own arguments", G, "if (b.access == .read_write and d.entry(k).id == x.buffer) return", "if (b.access == .surface and d.entry(k).id == x.buffer) return", "indirect"),
    ("indirect: a draw reads from offset 0", G, "lib.wgpuRenderPassEncoderDrawIndirect(draw, g.bufferOf(x.buffer).?.b, x.offset)", "lib.wgpuRenderPassEncoderDrawIndirect(draw, g.bufferOf(x.buffer).?.b, 0)", "indirect"),
    ("indirect: an indexed draw reads from offset 0", G, "lib.wgpuRenderPassEncoderDrawIndexedIndirect(draw, g.bufferOf(x.buffer).?.b, x.offset)", "lib.wgpuRenderPassEncoderDrawIndexedIndirect(draw, g.bufferOf(x.buffer).?.b, 0)", "indirect"),
    ("indirect: a dispatch reads from offset 0", G, "lib.wgpuComputePassEncoderDispatchWorkgroupsIndirect(pass, g.bufferOf(x.buffer).?.b, x.offset)", "lib.wgpuComputePassEncoderDispatchWorkgroupsIndirect(pass, g.bufferOf(x.buffer).?.b, 0)", "indirect"),
    ("indirect: no validation of the counts", G, "extras.flags = c.WGPUInstanceFlag_ValidationIndirectCall;", "extras.flags = c.WGPUInstanceFlag_Empty;", "indirect"),
    # Passes, shapes and textures of a game (the "pass:", "WriteTexture", "compressed", "follow!",
    # "TimeSections", "submitHeld" and "kind 145" tests of gpu_test.zig).
    ("pass: a transient texture is an ordinary one", G, "        if (bits & 32 != 0) u |= c.WGPUTextureUsage_TransientAttachment;\n", "", "pass: a transient"),
    ("pass: no resolve", G, "att.resolveTarget = views[1];", "", "pass: a resolve"),
    ("pass: the depth is kept with the color", G, "z.depthLoadOp = if (b.has(Begin.keep_depth))", "z.depthLoadOp = if (b.has(Begin.keep_color))", "pass: a resolve"),
    ("pass: a dropped color stays", G, "if (b.has(Begin.drop_color)) c.WGPUStoreOp_Discard", "if (b.has(Begin.drop_color)) c.WGPUStoreOp_Store", "pass: a resolve"),
    ("pass: no depth bias", G, "depth.depthBias = shape.bias.constant;", "", "pass: depth only"),
    ("pass: the size of the resolve target is not checked", G, "if (r.w != color.w or r.h != color.h)", "if (r.w == 9999)", "pass: what no device"),
    ("pass: the samples of the depth are not checked", G, "if (d.samples != to.samples)", "if (d.samples == 9999)", "pass: what no device"),
    ("pass: a target with levels takes the default view", G, "if (!a.part) return", "if (true) return", "pass: a target with levels"),
    ("write: always level 0", G, "to.mipLevel = level;", "to.mipLevel = level * 0;", "WriteTexture: one level"),
    ("write: always layer 0", G, ".y = y, .z = layer };", ".y = y, .z = layer * 0 };", "WriteTexture: one level"),
    ("write: the limits of level 0 for each level", G, "const tw = f.blocks(table.TextureSpec.level(t.w, x.level)) * f.block;", "const tw = f.blocks(t.w) * f.block;", "WriteTexture: one level"),
    ("formats: a part of a block is taken", G, "if (n % f.block != 0) return failed", "if (n == 9999) return failed", "compressed formats"),
    ("shapes: the count is not checked", G, "if (n != j.num) return parts.append", "if (n == 9999) return parts.append", "render: the packed vertex"),
    ("shapes: Premultiplied as Add", G, "if (mode == .Alpha or mode == .Premultiplied)", "if (mode == .Alpha)", "render: Add over"),
    ("shapes: an array slot with the default view", G, "if (slot.kind == .Texture2dArray) d.dimension = c.WGPUTextureViewDimension_2DArray;", "", "render: an array slot"),
    ("sections: a mark starts none", G, ".nothing => {\n                    run_open = false;\n                    pass_open = false;", ".nothing => {\n                    pass_open = false;", "TimeSections: one U64"),
    ("sections: a write starts one", G, "else => pass_open = false,", "else => {\n                    pass_open = false;\n                    run_open = false;\n                },", "TimeSections: one U64"),
    ("sections: the times before the reads", G, "reads.appendSlice(g.s.gpa, timers.items)", "reads.insertSlice(g.s.gpa, 0, timers.items)", "TimeSections: one U64"),
    ("sections: all time in the first", G, "ns[section] +=", "ns[section * 0] +=", "TimeSections: the time"),
    ("follow!: no new texture after a resize", G, "        g.followSurface(id, sf);\n", "", "follow!:"),
    ("follow!: the bind groups keep the old texture", G, "const r = x.recipe orelse continue;", "const r = x.recipe orelse continue;\n            if (r.slots.len < 99) continue;", "follow!:"),
    ("follow!: a bind group with a freed resource is used", G, "if (e.obj.group.group == null) return failed", "if (e.obj.group.dynamic == 9999) return failed", "follow!:"),
    ("submitHeld: a parked request gives its bytes back twice", G, "        j.held = null;\n        return true;", "        return true;", "submitHeld:"),
    ("145: always layer 0", G, "g.writeTight(textureAt(t.t, level, x.layer, 0, 0)", "g.writeTight(textureAt(t.t, level, 0, 0, 0)", "kind 145"),
    ("145: no smaller levels", G, "if (x.mips) g.writeSmaller(t, x.layer, body)", "if (x.mips and t.mips == 99) g.writeSmaller(t, x.layer, body)", "kind 145"),
    # The bind group cache and the frame lists with no error scope (perf-010 P1, P7; docs/design/perf/bindgroup-cache.md).
    ("cache: a freed handle stays in the cache", G, "        g.cache.evictId(id);\n", "        _ = id;\n", "repeated frame list"),
    ("cache: every dispatch makes a bind group", G, "const bg = g.cache.lookup() orelse try g.makeGroup(p, d, &owned);", "owned = true;\n            const bg = try g.makeGroup(p, d, &owned);\n            owned = true;", "repeated frame list"),
    ("P7: the sink does not take the error of a frame list", G, "            if (kind_ == c.WGPUErrorType_OutOfMemory) fs.oom = true;\n            return;", "            if (kind_ == c.WGPUErrorType_OutOfMemory) fs.oom = true;", "no error scope on frame lists"),
    # The staging ring and the held lists (perf-010 P5, W14; the "one copy", "staging ring",
    # "released once" and "no staging ring" tests of gpu_test.zig).
    ("ring: a chunk is never mapped again", G, "_ = lib.wgpuBufferMapAsync(ch.buf, c.WGPUMapMode_Write, 0, @intCast(ch.cap), info);", "if (info.mode == 9999) _ = lib.wgpuBufferMapAsync(ch.buf, c.WGPUMapMode_Write, 0, @intCast(ch.cap), info);", "one copy"),
    ("ring: a list takes a chunk whose map is pending", G, "if (ch.ptr == null or ch.cap < len) continue;", "if ((ch.ptr == null and !ch.pending) or ch.cap < len) continue;", "staging ring"),
    ("ring: the chunk stays mapped in its submission", G, "lib.wgpuBufferUnmap(ch.buf);", "", "one copy"),
    ("ring: every payload at the start of the chunk", G, "@memcpy(ch.ptr.?[@intCast(up_at)..][0..w.data.len], w.data);", "@memcpy(ch.ptr.?[0..w.data.len], w.data);", "one copy"),
    ("ring: no zero padding in a reused chunk", G, "@memset(ch.ptr.?[@intCast(up_at + w.data.len)..@intCast(up_at + n)], 0);", "", "one copy"),
    ("no ring: a write after a use goes straight to its buffer", G, "} else if (r.index < plan.first_use) {", "} else if (true) {", "one copy"),
    ("no ring: WriteTexture after a use goes straight to the texture", G, "if (chunk == null and r.index < plan.first_use) {", "if (chunk == null) {", "no staging ring"),
    ("count: the copy of a list is not counted", G, "if (j.held == null) j.body.len else 0", "0", "one copy"),
    ("held: the service frees a held list", G, "return h.release(h.ctx, h.token);", "_ = h;", "released once"),
    ("window: it goes with the handle of its surface", G, "        if (k.away) return;\n        defer", "        if (k.away) {\n            _ = g.handles.free(id);\n            return;\n        }\n        defer", "a window that"),
    ("window: the new one shows no picture", G, "        switch (g.present1(sf)) {\n            .done, .again => {},", "        if (true) return;\n        switch (g.present1(sf)) {\n            .done, .again => {},", "a window that"),
    ("window: the size of the new one is ignored", G, "if (w != sf.w or h != sf.h) g.surfaceResized(sf.name, w, h) else _ =", "_ =", "a window that"),
    ("window: frame! does not wait for it", G, "if (g.known.get(sf.name)) |k| if (k.away) {", "if (g.known.get(sf.name)) |k| if (k.away and false) {", "a window that"),
    ("window: the waits of frame! stay", G, "        defer g.answerFrames(id);\n", "", "a window that"),
    ("window: a removed element leaves the wait of frame!", G, "if ((w.kind == 129 or w.kind == 130) and", "if (w.kind == 129 and", "a window that"),
    ("window: gone twice is a size of 0", G, "if (!k.away) g.surfaceResized(name, w, h);", "g.surfaceResized(name, w, h);", "a window that"),
    ("window: target! does not wait for it", G, "if (!k.away or k.id != null) return g.shown", "return g.shown", "a window that"),
    # The present thread of the DVUI GPU host (present.zig, uiframe.zig; present_test.zig).
    ("P: the record does not wait for its frame list", P, "if (r.frame > 0 and !p.s.waitFrameRun(r.frame, timeout_frame_ms)) {", "if (r.frame > 0 and false) {", "present: the canvas"),
    ("P: the canvas texture is not bound", P, "const t = e.refs.get(cv.handle);", "const t = if (p.white) |x| x.tex else null;", "present: the canvas"),
    ("P: frame lists have no gate", P, "snap.all_seq = p.handed;", "snap.all_seq = 0;", "present: two records"),
    ("G: the gate is always open", G, "return done >= need;", "return done >= need * 0;", "present: two records"),
    ("P: the scissor is ignored", P, "lib.wgpuRenderPassEncoderSetScissorRect(e.pass, sx, sy, sw, sh);", "lib.wgpuRenderPassEncoderSetScissorRect(e.pass, 0, 0, e.tw, e.th);", "present: a record"),
    ("P: blend add as over", P, ".dstFactor = if (blend == .add) one else", ".dstFactor = if (blend == .copy) one else", "present: a record"),
    ("P: blend copy as over", P, "target.blend = if (blend == .copy) null else &bs;", "target.blend = &bs;", "present: a record"),
    ("P: a destroyed texture stays", P, ".destroy => |id| if (p.textures.fetchRemove(id)) |old| releaseTex(old.value),", ".destroy => |id| if (p.textures.get(id)) |old| {\n                _ = old;\n            },", "present: a record"),
    ("P: destroys run before the draws", P, "        p.runOps(r);\n", "        p.runOps(r);\n        p.runDestroys(r);\n", "present: a record"),
    ("ids: a destroyed id is used again", U, "i.next +%= 1;", "i.next +%= 0;", "present: a record"),
    ("P: reads of a BGRA window keep BGRA", P, "while (i < line) : (i += 4) std.mem.swap(u8, &out[i], &out[i + 2]);", "while (i < line) : (i += 4) {}", "present: a record"),
    ("P: a skipped record draws no target", P, "if (buffers_ok) p.encode(", "if (buffers_ok and frame_tex != null) p.encode(", "present: a hidden"),
    ("P: a skipped record runs no ops", P, "        p.runOps(r);\n", "        if (visible) p.runOps(r);\n", "present: a hidden"),
    ("G: rounds ignore the device lock", G, "        if (d.surface != .none or (need_scope and d.scope != .none)) {", "        if (false) {", "present: the device lock"),
    # Frame pipelining (docs/design/perf/frame-pipelining.md; perf-010 W10).
    ("wait: P wakes every 10 ms", G, "s.frame_cv.timedWait(&s.lock, @intCast(@max((end - now) / std.time.ns_per_ms, 1)));", "s.frame_cv.timedWait(&s.lock, 10);", "present: P waits for a frame list"),
    ("gate: the write set is always empty", G, "const id = d.entry(k).id;\n                    if (g.isSurface(id)) ws.add(id);", "const id = d.entry(k).id;\n                    _ = id;", "present: two records"),
    ("gate: the snapshot ignores the handle", G, "if (ws.has(h)) need = @max(need, seq);", "if (ws.has(h) or true) need = @max(need, seq);", "present: the gate is per surface"),
    ("gate: the samples of a record are not filled", P, "const samples = Samples.of(r);", "const samples: Samples = .{};", "present: two records"),
    ("gate: the overflow of the samples is ignored", P, "if (sm.all) snap.all = true;", "", "present: the gate falls back"),
    ("gate: a kind behind a gated list runs first", G, "                } else {\n                    deferred = true;\n                    if (!head.gate_waited) {", "                } else if (s.jobs.items.len > 1 and s.jobs.items[1].op == .kind) {\n                    job = s.jobs.orderedRemove(1);\n                } else {\n                    deferred = true;\n                    if (!head.gate_waited) {", "present: the gate keeps the order"),
    ("126: the read waits for the GPU on G", G, "        g.mapSlab(slab, size);\n", "        g.mapSlab(slab, size);\n        if (g.readBack(lib.wgpuDeviceCreateCommandEncoder(g.device, null), g.upload, 0)) |x| g.s.gpa.free(x);\n", "kind 126 goes through"),
    ("126: the read does not wait for a free slab", G, "if ((j.kind == 125 or j.kind == 126 or j.kind == 136) and", "if ((j.kind == 125 or j.kind == 136) and", "a full ring of slabs"),
    ("canvas: G destroys a published canvas", G, "if (sf.storage != null) lib.wgpuTextureRelease(sf.storage);\n        sf.storage = t;", "if (sf.storage != null) {\n            lib.wgpuTextureDestroy(sf.storage);\n            lib.wgpuTextureRelease(sf.storage);\n        }\n        sf.storage = t;", "present: a canvas that G resizes"),
    ("canvas: P keeps its references", P, "        defer p.giveCanvases(&canvases);\n", "", "present: a canvas that G resizes"),
    ("lock: a scoped round of G ignores P's scope lock", G, "if (d.surface != .none or (need_scope and d.scope != .none)) {", "if (d.surface != .none) {", "present: the scope lock: a scoped kind"),
    ("lock: every round of G takes the scope lock", G, "if (!s.dev.tryG(!scopeless)) {", "if (!s.dev.tryG(!scopeless or true)) {", "present: the scope lock: a frame list"),
    # Full overlap of G and P on wgpu-core 30 (step 7): acquire and present take no device lock,
    # a configure takes both.
    ("overlap: the acquire holds both locks (wgpu-core 29)", P, "            frame_tex = if (w.fake != null) p.fakeAcquire(", "            p.surfaceHold();\n            defer p.surfaceRelease();\n            frame_tex = if (w.fake != null) p.fakeAcquire(", "present: full overlap: G runs"),
    ("overlap: the acquire holds the scope lock", P, "            frame_tex = if (w.fake != null) p.fakeAcquire(", "            p.hold();\n            defer p.release();\n            frame_tex = if (w.fake != null) p.fakeAcquire(", "present: full overlap: G runs"),
    ("overlap: the present holds both locks", P, "            if (w.fake != null) p.fakePresent(w) else _ = lib.wgpuSurfacePresent(w.surface);", "            p.surfaceHold();\n            if (w.fake != null) p.fakePresent(w) else _ = lib.wgpuSurfacePresent(w.surface);\n            p.surfaceRelease();", "present: full overlap: G submits"),
    ("overlap: the present holds the scope lock", P, "            if (w.fake != null) p.fakePresent(w) else _ = lib.wgpuSurfacePresent(w.surface);", "            p.hold();\n            if (w.fake != null) p.fakePresent(w) else _ = lib.wgpuSurfacePresent(w.surface);\n            p.release();", "present: full overlap: G submits"),
    ("overlap: a configure holds only the scope lock", P, "        p.surfaceHold();\n        defer p.surfaceRelease();\n        p.m.lock();\n        p.fakeWait(w, .configure);", "        p.hold();\n        defer p.release();\n        p.m.lock();\n        p.fakeWait(w, .configure);", "present: a configure keeps"),
    ("latency: no limit of 2", P, "p.opts.latency = @min(@max(opts.latency, 1), 2);", "", "present: Options.latency"),
    ("stop: detachPresent not called", P, "        p.s.detachPresent();\n        for (p.wins.items) |w| {", "        for (p.wins.items) |w| {", "present: stop with a gated list"),
    # The recording side of a window of the DVUI GPU host (uirec.zig; uirec_test.zig).
    ("uirec: no mouse motion scale", R, "else pixel_width / window_width;", "else pixel_width / window_width * 0 + 1.0;", "uirec: the mouse"),
    ("uirec: green from the second byte always", R, "buf.items[i + 1] = s[order.g];", "buf.items[i + 1] = s[1];", "uirec: byte orders"),
    ("uirec: no alpha keeps the fourth byte", R, "if (order.a) |a| s[a] else 255;", "if (order.a) |a| s[a] else s[3];", "uirec: byte orders"),
    ("uirec: an update from the first row", R, "rows[rect.y * pitch ..][0 .. rect.h * pitch]", "rows[0 .. rect.h * pitch]", "uirec: byte orders"),
    ("uirec: the blend of a texture is ignored", R, ".texture => |id| blends.get(id) orelse .over,", ".texture => .over,", "uirec: byte orders"),
    ("uirec: a read drops the window draws before it", R, ".draw => |d| if (at == 0) try k.draws.append(win.gpa, d),", ".draw => {},", "uirec: a read of a target"),
    ("uirec: a read runs the destroys of the frame", R, ".destroy => |id| try k.destroys.append(win.gpa, id),", ".destroy => |id| {\n                try k.destroys.append(win.gpa, id);\n                r.ops.items[n] = op;\n                n += 1;\n            },", "uirec: a read of a target"),
    ("uirec: a read gives what was there before", R, "        const seq = try win.hand(r);\n        win.p.wait(seq);", "        const seq = try win.hand(r);\n        _ = seq;", "uirec: a read of a target"),
    # The start lines of the DVUI GPU host (start.zig; start_test.zig) and its adapter rules in G.
    ("G: software adapters always", G, "            if (software and !g.s.opts.software) {\n                lib.wgpuAdapterRelease", "            if (false) {\n                lib.wgpuAdapterRelease", "start: a software"),
    ("G: the device test limit is not set", G, "if (g.s.opts.fail_device) most.maxTextureDimension2D", "if (false) most.maxTextureDimension2D", "start: a software"),
    ("G: a device failure is an adapter step", G, "g.failWhat(.device, g.adapter_text[0..g.adapter_len]);", "g.failWhat(.adapter, g.adapter_text[0..g.adapter_len]);", "start: a software"),
    ("start: a dialog in checks", S, "return !d.check and !d.no_dialog and d.video;", "return !d.no_dialog and d.video;", "start: a dialog"),
    ("start: a dialog with BOINK_NO_DIALOG=1", S, "return !d.check and !d.no_dialog and d.video;", "return !d.check and d.video;", "start: a dialog"),
    ("work: with the wait for the window", G, "g.s.list_work.done(monoNs() - start_ns -| g.acquire_ns);", "g.s.list_work.done(monoNs() - start_ns);", "the work of a frame list"),
    ("times: no pass is timed", G, "const timed = plan.timed or (clock != null and plan.passes > 0);", "const timed = plan.timed;", "the report of times"),
    ("times: a list of a task is in the report", G, "const times = if (ticket == 0) times_api.api() else null;", "const times = times_api.api();", "the report of times"),
    ("times: the size of the first pass for all", G, "t.pass(@intCast(spans.items.len),", "t.pass(0,", "the report of times"),
    ("start: software adapters always", S, "return if (fallback) |v| std.mem.eql(u8, v, \"1\") else false;", "return if (fallback) |_| true else false;", "start: a dialog"),
    ("start: the adapter line without the needs text", S, "fmt(buf, prefix ++ needs ++ \": no adapter ({s}; {s})\\n\"", "fmt(buf, prefix ++ \": no adapter ({s}; {s})\\n\"", "start: the line"),
    ("start: a long line loses its newline", S, "        buf[n] = '\\n';\n", "", "start: the line"),
    # The helpers that make render pipelines (pipes.zig).
    ("pipes: the first error that is ready answers", G, "                if (!m.done.load(.acquire)) return false;\n", "                if (!m.done.load(.acquire)) continue;\n", "pipes: the first wrong"),
    ("pipes: G waits for the pipelines", "pipes.zig", "            try p.queue.append(p.gpa, item);\n", "            work(item);\n            if (true) return;\n            try p.queue.append(p.gpa, item);\n", "pipes: the GPU thread goes on"),
    ("pipes: with no helper nobody makes them", "pipes.zig", "work(p.take(null) orelse return);", "", "pipes: the first wrong"),
    ("pipes: equal shapes are made twice", G, "(!m.done.load(.acquire) or m.result != .id) and std.mem.eql(u8, m.key, key)", "false", "pipes: the GPU thread goes on"),
    ("pipes: an error of a helper is an uncaptured error", G, "    sink.open();\n    defer sink.close();\n    var wgsl", "    sink = .{};\n    var wgsl", "pipes: the first wrong"),
    ("pipes: a request is not cancelled", G, "if (a.ticket == j.ticket) {", "if (a.ticket == j.ticket and false) {", "pipes: the GPU thread goes on"),
    # The file of the pipeline cache (pipe_file.zig).
    ("pipe file: the checksum is not read", "pipe_file.zig", "if (std.hash.Crc32.hash(data) != sum) return null;", "", "pipe file: broken"),
    ("pipe file: the key is not read", "pipe_file.zig", "if (std.mem.readInt(u64, bytes[magic.len..][0..8], .little) != f.key) return null;", "", "pipe file: broken"),
    ("pipe file: read in place, so a crash comes again", "pipe_file.zig", "if (!f.move(.kept, .used)) return null;", "if (!f.move(.kept, .used)) return null;\n        _ = f.move(.used, .kept);", "pipe file: broken"),
    ("pipe file: no limit", "pipe_file.zig", "if (data.len == 0 or data.len > most)", "if (data.len == 0)", "pipe file: broken"),
    ("pipe file: the version of the app is not in the key", G, "g.s.opts.app_version, lib.wgpuGetVersion()", "0, lib.wgpuGetVersion()", "pipe file: the second start"),
    ("pipe file: only written at the end", G, "v.cv.timedWait(&v.m, 1000);\n                if (v.made == before) break;", "_ = before;\n                v.cv.wait(&v.m);", "pipe file: it is written while"),
]


# The line of gpu_test.zig, present_test.zig, uirec_test.zig and start_test.zig with no adapter.
NO_ADAPTER = "SKIP: no GPU adapter here"


# Seconds for the build and the run of one test. A mutant that reaches it is killed, when the same
# test without the mutant takes less than a quarter.
LIMIT = 240


def main():
    zig, wgpu_c, lib = sys.argv[1:4]
    part = os.environ.get("BOINK_GPU_MUTANTS", "")
    chosen = muts
    if part:
        chosen = muts[slice(*(int(x) if x else None for x in part.split(":")))]
        print(f"gpu mutants: part {part}, {len(chosen)} of {len(muts)}")
    work = os.path.join(".tmp", "gpu-mutants" + (part.replace(":", "-") if part else ""))
    cache = os.path.join(work, "cache")

    def run(d, name_filter):
        cmd = [zig, "test", "--cache-dir", cache, "--test-filter", name_filter,
               "--dep", "gpu", "-Mroot=" + os.path.join(d, "gpu_test.zig"),
               "--dep", "wgpu_c", "-Mgpu=" + os.path.join(d, "gpu.zig"), "-Mwgpu_c=" + wgpu_c,
               lib, "-lc", "-lm", "-ldl", "-lpthread", "-lgcc_s"]
        code, out = mutant.run(cmd, LIMIT)
        if code is None:
            raise subprocess.TimeoutExpired(cmd, LIMIT)
        return subprocess.CompletedProcess(cmd, code, "", out)

    def copy(d):
        shutil.rmtree(d, ignore_errors=True)
        os.makedirs(d)
        for n in os.listdir(os.path.join("hostlib", "gpu")):
            if n.endswith(".zig"):
                shutil.copy(os.path.join("hostlib", "gpu", n), d)

    d = os.path.join(work, "src")
    copy(d)
    # Without a mutant each filter runs and passes. Only the line of a test with no adapter skips
    # the run. A filter whose test skips for another reason (start_test.zig on a hardware adapter:
    # "SKIP: a hardware adapter here") cannot kill its mutants here: they are named and left out.
    skips = {}
    seconds = {}
    for name_filter in sorted({m[4] for m in chosen}):
        began = time.monotonic()
        r = run(d, name_filter)
        seconds[name_filter] = time.monotonic() - began
        if NO_ADAPTER in r.stderr:
            print("gpu mutants: SKIP, no GPU adapter here")
            return 0
        if r.returncode != 0:
            print(f"gpu mutants: the tests '{name_filter}' fail without a mutant\n{r.stderr[-3000:]}")
            return 1
        lines = [l for l in r.stderr.splitlines() if "SKIP: " in l]
        if lines:
            skips[name_filter] = lines[0][lines[0].index("SKIP: "):].strip()
    killed = 0
    left_out = 0
    for name, f, old, new, name_filter in chosen:
        if name_filter in skips:
            print("LEFT OUT", name, "(its test skips here:", skips[name_filter] + ")")
            left_out += 1
            continue
        copy(d)
        path = os.path.join(d, f)
        text = open(path).read()
        if text.count(old) != 1:
            print("NOT APPLIED:", name)
            continue
        open(path, "w").write(text.replace(old, new))
        try:
            r = run(d, name_filter)
        except subprocess.TimeoutExpired:
            ends = seconds[name_filter] < LIMIT / 4
            print("killed  " if ends else "TIMEOUT ", name, f"(no end in {LIMIT} s, without the mutant {seconds[name_filter]:.0f} s)", flush=True)
            killed += ends
            continue
        except mutant.OutOfMemory as e:
            print("killed  ", name, f"(no end, {e})", flush=True)
            killed += 1
            continue
        # A failed or aborted test run; a compile error has no test command.
        failed = r.returncode != 0 and "the following test command" in r.stderr
        killed += failed
        print("killed  " if failed else "SURVIVED" if r.returncode == 0 else "BROKEN  ", name, flush=True)
        if not failed and r.returncode != 0:
            print(r.stderr[-2000:])
    shutil.rmtree(work, ignore_errors=True)
    print(f"gpu mutants: {killed} of {len(chosen) - left_out} killed" + (f", {left_out} left out" if left_out else ""))
    return 0 if killed == len(chosen) - left_out else 1


if __name__ == "__main__":
    sys.exit(main())
