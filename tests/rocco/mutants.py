# Mutants of packages/rocco: each edit must make an expect fail in the package or in the tests of
# tests/rocco/kit, which `roc test tests/rocco/kit/main.roc` runs together.
# Run by the ci.sh step `rocco` (it fetches rocconstein first); alone:
# python3 -I tests/rocco/mutants.py [ROC]
# The load task has no expect, so it has no mutant: tests/rocco/kit/web.mjs runs it.
# Exits 1 when the tests fail with no mutant, or when a mutant survives, does not apply or does not compile.
import os, shutil, sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import mutant

roc = sys.argv[1] if len(sys.argv) > 1 else "tools/roc/roc"
F = "RoccoFrame.roc"
G = "RoccoGpu.roc"
I = "RoccoInput.roc"
A = "RoccoAssets.roc"
T = "RoccoText.roc"
S = "RoccoSound.roc"
K = "Kit.roc"
H = "Show.roc"
P = "Held.roc"
X = "Extra.roc"
L = "RoccoLand.roc"
M = "RoccoMade.roc"
N = "RoccoNet.roc"
muts = [
    ("spec: the labels have no path", F, '"game.${l}"', 'l'),
    ("out: the loop goes idle", F, "run: Continue, on_arrival", "run: Idle, on_arrival"),
    ("out: the changed bits dropped", F, "changed: Game.changed(game)", "changed: 0"),
    ("lens: a change writes the old value", F, "(f(a), a)", "(a, a)"),
    ("size: width and height swapped", F, "width: i.surface.width, height: i.surface.height", "width: i.surface.height, height: i.surface.width"),
    ("group: the offset of a part dropped", G, "BufPart(i, offset, size) => Buf(RoccoGpu.buffer_of(at(made.buffers, i)), offset, size)", "BufPart(i, _, size) => Buf(RoccoGpu.buffer_of(at(made.buffers, i)), 0, size)"),
    ("assets: the error has no path", A, 'at_path = |path, e| "${path}: ${Asset.message(e)}"', 'at_path = |_, e| Asset.message(e)'),
    ("assets: a join does not wait for all branches", A, "if (b.left == 0) Ok(b.result)", "if (b.left <= 1) Ok(b.result)"),
    ("assets: the problem of a branch is lost", A, "result: if (b.result.is_ok()) result else b.result", "result: b.result"),
    ("kit: a failed large level is tried without a pause", K, "ok_or(60) * 1000", "ok_or(60)"),
    ("text: the size of a picture is at another place", T, "width: word(16), height: word(20)", "width: word(20), height: word(16)"),
    ("sound: the step before", S, "tick: Game.tick(game)", "tick: Game.tick(game) + 1"),
    ("kit: a game that is not ready runs", K, "Err(MissingField) => Kit.idle(k, i)", "Err(MissingField) => Kit.show(spec, Kit.step(spec, k, i), i)"),
    ("kit: an arrival turn draws", K, "(Ready, Arrival(_)) => Kit.quiet(Kit.step(spec, k, i))", "(Ready, Arrival(_)) => Kit.show(spec, Kit.step(spec, k, i), i)"),
    ("kit: a report is not told", K, "if (k.told != Nothing or ", "if ("),
    ("kit: a problem is told again", K, "told: if (i.reports.is_empty()) Nothing else View", "told: View"),
    ("kit: a pause by control is not told", K, " or paused != before", ""),
    ("kit: the lamps that a picture leaves out are not counted", K, "k.parts.get().stage.stats().dropped", "0"),
    ("kit: no fault for lamps that are left out", K, "if Kit.dropped(k) > 0 {", "if Bool.False {"),
    ("kit: no fault for a spot too wide", K, "stage.wide_spots() > 0", "Bool.False"),
    ("kit: a 3D game with no scenery is black with no reason", K, "if !is_lit and stage.eye_of().deep {", "if Bool.False {"),
    ("kit: the quality of a phone is lost", K, "k.art.with_quality(quality.index() + 1)", "k.art"),
    ("kit: new models lose the changed numbers", "ShowArt.roc", "with_models = |{ held, chosen }, made| { held: Box.box({ ..Box.unbox(held), models: made }), chosen }", "with_models = |art, made| ShowArt.make(made, art.sprites())"),
    ("kit: new texts lose the changed numbers", "ShowArt.roc", "with_sprites = |{ held, chosen }, made| { held: Box.box({ ..Box.unbox(held), sprites: made }), chosen }", "with_sprites = |art, made| ShowArt.make(art.models(), made)"),
    ("kit: a game with no scenery is 3D", K, "config_of = |spec, chosen, now|\n\tmatch spec.?scenery {", "config_of = |spec, chosen, now|\n\tif (!spec.?scenery.is_ok()) { ..Stage.flat, picture: Direct } else match spec.?scenery {"),
    ("kit: the view does not learn of a fault of the picture", K, "{ ..k, fault, told: View }", "{ ..k, fault }"),
    ("kit: a box does not wake the task that tells it", K, "{ ..k, told: Net }", "k"),
    ("kit: a new fault hides the old one", K, 'k.status != Ready or k.fault != "" or', "k.status != Ready or"),
    ("kit: a lost device is no fault", K, 'DeviceLost(text) => "the GPU device was lost: ${text}"', "DeviceLost(_) => old"),
    ("kit: play keeps the clock", K, "game: Game.start(Box.unbox(k.rules), with_objects(spec, k.game.user, w1))", "game: { ..k.game, user: with_objects(spec, k.game.user, w1) }"),
    ("kit: reload keeps the old game", K, "Ok({ ..next, parts", "Ok({ ..next, game: k.game, parts"),
    ("kit: no cue has a sound", K, "sounding = cued(spec, speakers.begin(RoccoSound.clock(i, game, Box.unbox(rules).step_ns)), library, game.cues)", "sounding = if (alpha < 2) speakers.begin(RoccoSound.clock(i, game, spec.game.step_ns)) else cued(spec, speakers, library, game.cues)"),
    ("kit: the objects of the game are lost with `play`", K, "with_objects(spec, k.game.user, w1)", "w1"),
    ("kit: the objects of the game are lost with `reload`", K, "with_objects(spec, k.game.user, user)", "user"),
    ("kit: a new world has no heights of the land", K, "Ok(part) => (part.keep)(old, next)", "Ok(_) => next"),
    ("kit: the progress has no heights", K, "done: files.done + blocks.done", "done: files.done"),
    ("kit: the page does not see the progress", K, "status: Loading(part), told: View", "status: Loading(part)"),
    ("heights: a file is read for each of its blocks", "RoccoHeights.roc", "files.drop_last(1).append(file.append(spot))", "files.append([spot])"),
    ("heights: another bake changes nothing", "RoccoHeights.roc", "was == Ok(spot)", "was == Ok(spot) or True"),
    ("kit: the posts do not reach the list", K, "stage: stage2.records(enc2.bytes()).finish()", "stage: stage2.finish()"),
    ("kit: the cues go out in each frame", K, "game: Game.sent(game)", "game"),
    ("kit: the part of an empty pack", K, "if (p.total == 0) 0", "if (p.total == 0) 1"),
    ("show: the picture is at the last step", H, "stage: Draw.batch(a, art.sprites(), Blend(depth), all, e)", "stage: Draw.batch(a, art.sprites(), Blend(depth), all, 1)"),
    ("show: the map of the sky is not written", H, "Ok(map) => a.sky(map)", "Ok(_) => a"),
    ("show: the ear is in the corner of the field", H, "x: width / 2, y: height / 2", "x: 0, y: height / 2"),
    ("kit: the models are not drawn", K, "Ok(part) => (part.draw)(models, stage, handles)", "Ok(_) if handles.records > 0 => (models.skip(), stage)\n\t\tOk(part) => (part.draw)(models, stage, handles)"),
    ("kit: a 3D game without `models` starts", K, "if !is_flat and !spec.?models.is_ok() {", "if !is_flat and !spec.?models.is_ok() and spec.canvas == \"\" {"),
    ("kit: a flat game with models starts", K, "Ok(part) => part.on\n", "Ok(part) => part.on and !part.on\n"),
    ("kit: a game with `library` and no `packs` starts", K, "spec.?library.is_ok() and !spec.?packs.is_ok()", "spec.?library.is_ok() and spec.?packs.is_ok()"),
    ("kit: a pack that no code loads is wanted in silence", K, "if (k.loads) {", "if (k.loads or !k.loads) {"),
    ("kit: the lines of the panel are not drawn", K, "if (Debug.is_open(panel)) Draw.paint", "if !Debug.is_open(panel) Draw.paint"),
    ("kit: the groups of the panel do not reach show", K, "groups: panel_groups(spec, extra)", "groups: 0"),
    ("kit: a game with no panel is changed by it", K, "if (k.extra.get().panels.is_empty()) k else", "if (k.extra.get().panels.is_empty() and k.paused) k else"),
    ("kit: a turn closes the panel", K, "panels: room.append(panel) }), game1)", "panels: room.append(if (Debug.is_open(panel)) Debug.none else panel) }), game1)"),
    ("made: a tile is not on the metres of the function", M, "|_, i, k| height(i.to_f32(), k.to_f32())", "|_, i, k| height(k.to_f32(), i.to_f32())"),
    ("made: all tiles come in one turn", M, "extra, uploaded, left - 1)", "extra, uploaded, left)"),
    ("made: the last tile of a side is missing", M, "ceiling_to_u32_try", "floor_to_u32_try"),
    ("extra: a part for an empty place is lost", X, "if (place.is_empty()) Extra.new(parts) else", "if (place.is_empty()) Extra.none else"),
    ("extra: a game with no part has a place", X, "parts.crowds.is_empty() and parts.panels.is_empty()) Extra.none else", "parts.crowds.is_empty() and !parts.panels.is_empty()) Extra.none else"),
    ("extra: a taken part is still in its place", X, "(prev, { place: list })", "(prev, { place: if (list.is_empty()) list else [prev] })"),
    ("kit: a rebind is lost", K, "bindings: f(p.bindings)", "bindings: p.bindings"),
    ("kit: the turn reads the keys of the spec", K, "contexts(spec, mapper, i), bindings, i)", "contexts(spec, mapper, i), spec.keys, i)"),
    ("kit: a step does not put the parts back", K, "parts: place.put({ bindings, mapper, speakers, rumble, stage: stage1, models, cells: x.cache.cells, land_files: land1 })", "parts: place"),
    ("kit: an arrival turn does not put the parts back", K, "parts: place.put({ bindings, mapper, speakers, rumble, stage: stage.records(enc.bytes()).finish(), models, cells, land_files })", "parts: place"),
    ("land: a turn does not ask for the load task", L, "asks: cells0.has_next() }", "asks: False }"),
    ("land: a late release changes the next entry", L, "if (f.opener == opener) { ..f, users", "if (f.users > 0) { ..f, users"),
    ("land: a damaged file stays open", L, 'f.path == "" and f.users == 0', "f.users > 99"),
    ("land: a file in use is closed", L, "unused = open.keep_if(|f| f.users == 0)", "unused = open"),
    ("held: a change is lost", P, "place.put(f(value))", "place.put(value)"),
    ("held: `put` keeps the place empty", P, "item.set(0, In(value))", "item.set(1, In(value))"),
    ("net: a frame with outgoing messages does not wake the task", K, "any or (part.asks)(part.line, world)", "any"),
    ("net: the end of a line does not wake the task", K, "any or (part.asks)(part.line, world)", "(part.asks)(part.line, world)"),
    ("net: the turn does not wake a task", K, "run: if (k.told == Net) Wake else o.run", "run: o.run"),
    ("net: the clock of the game does not follow the match", K, "if (k.paused) game else Game.set_mode(game, mode_of(drive))", "game"),
    ("net: the match overrides a pause of this machine", K, "if (k.paused) game else Game.set_mode", "Game.set_mode"),
    ("net: the game gets the texts of the relay", K, "if ((part.is_own)(text)) k1 else f(k1, text)", "f(k1, text)"),
    ("net: a text of the relay refreshes the view", K, "any or !(part.is_own)(text)", "True"),
    ("net: the end of a line is no news", N, "|r| r.line_lost()), any: True", "|r| r.line_lost()), any: s.any"),
    ("net: a room that did not join yet sends", N, "room.is_joined() and room.has_outgoing()\n\t\t},", "room.has_outgoing()\n\t\t},"),
    ("net: the two halves of a byte swapped", N, "?? '0') * 16 + value", "?? '0') + 16 * value"),
    ("made: the tiles keep the heights of the spec", M, "terrain.height_or(land.height)", "land.height"),
    ("show: another ground asks no tile", H, "library, art, cells: asked, alpha: e", "library, art, cells, alpha: e"),
]


# One package or test folder, two levels below the work folder.
def copied(source, target, extra):
    shutil.copytree(source, target)
    main = os.path.join(target, "main.roc")
    text = open(main).read()
    for old, new in extra:
        text = text.replace(old, new)
    open(main, "w").write(text)


def test(m, _):
    d = os.path.join(".tmp", "rocco-mutants", str(muts.index(m)) if m else "start")
    shutil.rmtree(d, ignore_errors=True)
    copied(os.path.join("packages", "rocco"), os.path.join(d, "rocco"), [('"../core/', '"../../../../packages/core/'), ('"../devmode/', '"../../../../packages/devmode/'), ('"../../.tmp/rocconstein/', '"../../../rocconstein/')])
    copied(os.path.join("tests", "rocco", "kit"), os.path.join(d, "kit"), [('"../../../packages/rocco/', '"../rocco/'), ('"../../../packages/', '"../../../../packages/'), ('"../../../.tmp/rocconstein/', '"../../../rocconstein/')])
    if m:
        mutant.edit_file(os.path.join(d, "rocco", m[1]), m[2], m[3])
    # Only the warnings that scripts/roc-ok.sh takes may be there: with others it ends with code 2.
    code, out = mutant.run(["scripts/roc-ok.sh", roc, "test", os.path.join(d, "kit", "main.roc")], 300)
    verdict = mutant.of_roc_test(code, out)
    return (mutant.NO_RESULT if verdict == mutant.PASSED and code != 0 and not m else verdict), out


def main():
    code = mutant.check("packages/rocco", muts, test)
    shutil.rmtree(os.path.join(".tmp", "rocco-mutants"), ignore_errors=True)
    return code


if __name__ == "__main__":
    sys.exit(main())
