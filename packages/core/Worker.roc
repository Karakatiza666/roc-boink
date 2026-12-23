import Io
import Codec

## Roc jobs off the UI thread (docs/design/gpu-worker-design.md 7.1): a job is a pure
## function with a name, bytes in and bytes out, over `Io.op!` kinds 140 to 142. The host
## runs it away from the UI thread: the web host on a dedicated worker with its own wasm
## instance, the macOS, iOS, Android and DVUI hosts on a thread of their pool. A host with no pool
## answers `Unsupported`.
##
## The app lists its jobs in `main`, so a worker finds them by name:
##
## ```roc
## total : Worker.Job(List(U64), U64)
## total = Worker.job("total", Codec.msgpack({}), Codec.msgpack({}), |ns| ns.fold(0, |a, b| a + b))
##
## main = App.{ init!, view, jobs: [Worker.entry(total)] }
## ```
##
## and a task asks for it with `Worker.ask!(io, {}, total, numbers)`.
##
## A job sees only its input: it never sees the model, and it calls no effect. When the task
## that asked for it is canceled or ends, its jobs are canceled with it. `on_cancel: Stop`
## (the default) stops a running job; `Finish` lets it run to its end and drops the answer.
## A job past its `timeout_ms` (from the request) is stopped and answered `Timeout`. A job
## that crashes is answered `Lost` with the message, and the other jobs go on.
Worker :: [].{

	## A job as `main` lists it. `run` is pure.
	Entry : { name : Str, run : List(U8) -> Try(List(U8), Str) }

	## A typed job: a name, two codecs and the function.
	Job(i, a) :: { name : Str, input : Codec(i), output : Codec(a), entry : Worker.Entry }

	## A job that was asked for: wait for it with `await!`.
	Pending(a) :: { id : U64, output : Codec(a) }

	## `timeout_ms` 0 or left out: none.
	Spec : { timeout_ms ?: U64, on_cancel ?: [Stop, Finish] }

	## Why a job has no answer: `Canceled` when the job or the asking task was canceled.
	Error : [Unsupported(Str), Timeout, Lost(Str), Refused, Encode(Str), Decode(Str), Canceled]

	## The job `name`: `f` between the two codecs.
	job : Str, Codec(i), Codec(a), (i -> a) -> Worker.Job(i, a)
	job = |name, input, output, f| {
		run = |bytes|
			match Codec.decode(input, bytes) {
				Ok(v) => Codec.encode(output, f(v)).map_err(|Unencodable(why)| "encode: ${why}")
				Err(Invalid(why)) => Err("decode: ${why}")
			}
		{ name, input, output, entry: { name, run } }
	}

	## What `main.jobs` lists for this job.
	entry : Worker.Job(i, a) -> Worker.Entry
	entry = |j| j.entry

	## Ask for a job and go on: wait for it later with `await!`.
	submit! : Io(s), Worker.Spec, Worker.Job(i, a), i => Try(Worker.Pending(a), Worker.Error)
	submit! = |io, spec, j, input| {
		bytes = Codec.encode(j.input, input) ? |Unencodable(why)| Encode(why)
		timeout = spec.?timeout_ms ?? 0
		cancel = match spec.?on_cancel {
			Ok(Finish) => "1"
			_ => "0"
		}
		# The last field is the mark that `boink build` finds in the wasm: then the site gets jobs.js.
		a = io.op!(140, 0, "${j.name}\t${timeout.to_str()}\t${cancel}\t${submit_mark}", bytes)
		if (a.status == 200) Ok({ id: a.num, output: j.output }) else Err(error_of(a))
	}

	## Wait for a job's answer. A cancellation point: `Err(Canceled)` when this task is
	## canceled (the job is canceled too).
	await! : Io(s), Worker.Pending(a) => Try(a, Worker.Error)
	await! = |io, p| {
		a = io.op!(141, p.id, "", [])
		if a.status == 200 {
			Codec.decode(p.output, a.body).map_err(|Invalid(why)| Decode(why))
		} else {
			Err(error_of(a))
		}
	}

	## Ask for a job and wait for its answer. A cancellation point.
	ask! : Io(s), Worker.Spec, Worker.Job(i, a), i => Try(a, Worker.Error)
	ask! = |io, spec, j, input| {
		p = Worker.submit!(io, spec, j, input)?
		Worker.await!(io, p)
	}

	## Cancel a job: a later `await!` gives `Err(Canceled)`.
	cancel! : Io(s), Worker.Pending(a) => {}
	cancel! = |io, p| {
		_ = io.op!(142, p.id, "", [])
		{}
	}

	## Why a job has no answer, for people.
	message : Worker.Error -> Str
	message = |e|
		match e {
			Unsupported(why) => "unsupported: ${why}"
			Timeout => "timed out"
			Lost(why) => "lost: ${why}"
			Refused => "refused"
			Encode(why) => "input not encodable: ${why}"
			Decode(why) => "answer not readable: ${why}"
			Canceled => "canceled"
		}

	## For platforms (`roc_job`): the message is the job's name, a 0 byte and the input. The
	## answer is 1 and the output, or 0 and the error text.
	run_message : List(Worker.Entry), List(U8) -> List(U8)
	run_message = |entries, msg| {
		var $at = 0
		while $at < msg.len() and msg.get($at) != Ok(0) {
			$at = $at + 1
		}
		name = Str.from_utf8(msg.take_first($at)) ?? ""
		out =
			match entries.find_first(|e| e.name == name) {
				Ok(e) => (e.run)(msg.drop_first($at + 1))
				Err(_) => Err("no job ${name}")
			}
		match out {
			Ok(bytes) => [1].concat(bytes)
			Err(why) => [0].concat(why.to_utf8())
		}
	}
}

# In the text of kind 140: `boink build` (zig/boink/src/site.zig `jobs_mark`) puts jobs.js in a
# web site only when the wasm holds it. Longer than 11 bytes, so that it is not a small string.
submit_mark : Str
submit_mark = "boink:core.Worker.submit!"

# An answer as an error (the statuses of kinds 140 to 142).
error_of : Io.Answer -> Worker.Error
error_of = |a|
	match a.status {
		2 => Canceled
		3 => Unsupported(a.text)
		7 => Timeout
		11 => Lost(a.text)
		12 => Refused
		n => Lost("status ${n.to_str()}: ${a.text}")
	}

expect error_of({ status: 7, num: 0, text: "", body: [] }) == Timeout

expect Worker.run_message([], "sum\u(0)".to_utf8()) == [0].concat("no job sum".to_utf8())

expect {
	double = Worker.job("double", Codec.text, Codec.text, |s| "${s}${s}")
	Worker.run_message([Worker.entry(double)], "double\u(0)ab".to_utf8()) == [1].concat("abab".to_utf8())
}
