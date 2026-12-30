import core.Io
import core.Process as CoreProcess

## Child processes, now in core: `import core.Process` has the same calls, and
## a `Process.Proc` value works with the methods of either. This module keeps the
## names for one release (deprecated in 0.0.10, removed in 0.0.11): it only passes the
## calls on.
Process :: [].{

	## The same as `core.Process.Cmd`.
	Cmd : CoreProcess.Cmd

	## The same as `core.Process.Output`.
	Output : CoreProcess.Output

	## The same as `core.Process.Err`.
	Err : CoreProcess.Err

	## The same as `core.Process.Proc`.
	Proc : CoreProcess.Proc

	## The same as `core.Process.run!`.
	run! : Io(s), CoreProcess.Cmd => Try(CoreProcess.Output, CoreProcess.Err)
	run! = CoreProcess.run!

	## The same as `core.Process.text`.
	text : CoreProcess.Output -> Str
	text = CoreProcess.text

	## The same as `core.Process.spawn!`.
	spawn! : Io(s), CoreProcess.Cmd => Try(CoreProcess.Proc, CoreProcess.Err)
	spawn! = CoreProcess.spawn!
}
