import core.Io
import core.Worker
import phys_worker.Port
import phys_worker.Service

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

	## The CPU physics world of `phys-worker`, for `main.services`.
	phys : Worker.Service
	phys = Worker.service(Service.name, Service.start, Service.step)

	## Start `service` with the start bytes `bytes`. `Ok` has the number of its port
	## (`Port.new`, `Encoder.post`), `Err` the reason as a line for people. A service stays
	## open until the app ends.
	open! : Io(s), Worker.Service, List(U8) => Try(U32, Str)
	open! = |io, service, bytes|
		match Worker.open!(io, service, bytes) {
			Ok(port) => Ok(Worker.port_id(port))
			Err(e) => Err(Worker.message(e))
		}

	## `open!` of `phys` with no collision meshes, as the backend that `phys.Sim.start` takes.
	## Each call starts one more world. A game with meshes calls `open!` with
	## `Service.start_bytes(meshes)`.
	open_phys! : Io(s) => Try(Port, Str)
	open_phys! = |io| {
		id = RoccoWorker.open!(io, RoccoWorker.phys, Service.start_bytes([]))?
		Ok(Port.new(id))
	}
}

expect RoccoWorker.phys.name == "phys"

expect Worker.start_message([RoccoWorker.phys], "phys\u(0)".to_utf8()).is_ok()

expect Worker.start_message([RoccoWorker.phys], "phys\u(0)x".to_utf8()).is_err()
