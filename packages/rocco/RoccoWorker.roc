import core.Io
import core.Worker
import phys_worker.Port
import phys_worker.Service
import stream.Lane

## The services of rocconstein as `core.Worker` services, and how a load task opens them.
##
## ```roc
## main = App.{ init!, view, game: game_loop, services: [RoccoWorker.phys] }
##
## open! = |io| {
##     match RoccoWorker.open_phys!(io) {
##         Ok(port) => io.write!(|m| on_open(m, port))
##         Err(message) => io.write!(|m| { ..m, note: message })
##     }
##     Ok({})
## }
## ```
RoccoWorker :: [].{

	## The CPU physics world of `phys-worker`, for `main.services`. A large step runs in parts
	## on the host pool (`Worker.forking`, docs/design/perf/worker-fork-join.md): the narrow
	## phase, then the solve island by island, with the answers in part order. A small step
	## makes no part. The bits are those of `Service.step` for any pool size.
	phys : Worker.Service
	phys = Worker.forking(Service.name, Service.start, phys_turn, [Worker.kernel(Service.kernel, Service.lane, Service.work)])

	## Start `service` with the start bytes `bytes`. `Ok` has the number of its port
	## (`Port.new`, `Encoder.post`), `Err` the reason as a line for people. A service stays
	## open until `close!` or the end of the app.
	open! : Io(s), Worker.Service, List(U8) => Try(U32, Str)
	open! = |io, service, bytes|
		match Worker.open!(io, service, bytes) {
			Ok(port) => Ok(Worker.port_id(port))
			Err(e) => Err(Worker.message(e))
		}

	## Stop the service with this port number and free its thread and memory, when the game goes on
	## with another one, such as a physics service with the meshes of the next level. Start the new
	## world before you close the old service: a world without one gets `Lost` steps. A load of a
	## save needs no new service: the loaded world takes the backend of the running one
	## (`Reload.game` does it).
	close! : Io(s), U32 => {}
	close! = |io, port| {
		# The operation of `Worker.close!`, which takes a port that only `Worker.open!` gives.
		_ = io.op!(151, port.to_u64(), "", [])
		{}
	}

	## `open!` of `phys` with no collision meshes, as the backend that `phys.Sim.start` takes.
	## Each call starts one more world. A game with meshes calls `open!` with
	## `Service.start_bytes(meshes)`.
	open_phys! : Io(s) => Try(Port, Str)
	open_phys! = |io| {
		id = RoccoWorker.open!(io, RoccoWorker.phys, Service.start_bytes([]))?
		Ok(Port.new(id))
	}

	## A maker of the cells of a streamed world, for `main.services`. `scratch` is its first context.
	##
	## ```roc
	## hills = RoccoWorker.cells("hills", Terrain.scratch, Terrain.tile({ edge: 32, height, material }))
	## ```
	cells : Str, c, Lane.Maker(c) -> Worker.Service
	cells = |name, scratch, make| Worker.service(name, |_| Ok(Lane.new(scratch, make)), |lane, job| lane.step(job))

	## Start `count` services of `cells`, for the field `lanes!` of `stream`. `Ok` has their ports.
	open_cells! : Io(s), Worker.Service, U64 => Try(List(U32), Str)
	open_cells! = |io, service, count|
		if count == 0 {
			Ok([])
		} else {
			ports = RoccoWorker.open_cells!(io, service, count - 1)?
			Ok(ports.append(RoccoWorker.open!(io, service, [])?))
		}
}

# The turn of a physics batch: the parts of `Service.begin`, then of each `Service.resume`,
# until the batch ends. The service state and the pending step go in arguments, not in a
# record (`Service.Pending` holds only numbers): see phys-cpu `CpuWorld.Pending`.
phys_turn : Service, List(U8) -> Worker.Turn(Service)
phys_turn = |s, batch| {
	(s1, k, parts) = Service.begin(s, batch)
	phys_next(s1, k, parts)
}

phys_next : Service, Service.Pending, List(List(U8)) -> Worker.Turn(Service)
phys_next = |s, k, parts|
	if Service.ended(k) {
		answer = Service.answer(s)
		Done(s, answer)
	} else {
		consts = Service.consts(s)
		# The constant bytes (the meshes) never change in the life of a service: stamp 1.
		Fork({
			kernel: Service.kernel,
			stamp: 1,
			consts,
			shared: [],
			chunks: parts,
			state: s,
			join: |s2, joined| {
				(s3, k3, p3) = Service.resume(s2, k, joined.results)
				phys_next(s3, k3, p3)
			},
		})
	}

expect RoccoWorker.phys.name == "phys"

expect RoccoWorker.phys.kernels.map(|k| k.name) == ["phys.part"]

expect Worker.start_message([RoccoWorker.phys], "phys\u(0)".to_utf8()).is_ok()

expect Worker.start_message([RoccoWorker.phys], "phys\u(0)x".to_utf8()).is_err()
