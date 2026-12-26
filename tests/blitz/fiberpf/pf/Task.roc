import Host

Task :: [].{

	## A running child that gives an `a`.
	Fut(a) :: [Running(U64), Done(a)].{
		await! : Task.Fut(a) => Try(a, [Crashed])
		await! = |fut|
			match fut {
				Done(a) => Ok(a)
				Running(id) =>
					if Host.join!(id) == 3 {
						thunk = Box.unbox(Host.take!(Host.Child.Child(id)))
						Ok(thunk({}))
					} else {
						Err(Crashed)
					}
			}
	}

	## Variant B: the child's result crosses as a Box(a).
	BFut(a) :: [BRunning(U64), BDone(a)].{
		await! : Task.BFut(a) => Try(a, [Crashed])
		await! = |fut|
			match fut {
				BDone(a) => Ok(a)
				BRunning(id) =>
					if Host.join!(id) == 3 {
						Ok(Box.unbox(Host.take_box!(Host.Child.Child(id))))
					} else {
						Err(Crashed)
					}
			}
	}

	spawn! : ({} => a) => Task.Fut(a)
	spawn! = |child!| Running(Host.spawn!(Box.box(|{}| {
		r = child!({})
		Box.box(|{}| r)
	})))

	spawn_box! : ({} => a) => Task.BFut(a)
	spawn_box! = |child!| BRunning(Host.spawn_box!(Box.box(|{}| Box.box(child!({})))))

	sleep! : U64 => {}
	sleep! = |ms| Host.sleep!(ms)

	log! : Str => {}
	log! = |s| Host.log!(s)
}
