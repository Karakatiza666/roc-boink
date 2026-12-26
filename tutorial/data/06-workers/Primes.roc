import core.Codec
import core.Worker

Primes :: [].{

	## How many primes there are below `n`, found the slow way.
	count : U64 -> U64
	count = |n| {
		var $count = 0.U64
		var $i = 2.U64
		while $i < n {
			var $d = 2.U64
			while $d * $d <= $i and $i % $d != 0 {
				$d = $d + 1
			}
			if $d * $d > $i {
				$count = $count + 1
			}
			$i = $i + 1
		}
		$count
	}

	job : Worker.Job(U64, U64)
	job = Worker.job("primes", Codec.json({}), Codec.json({}), Primes.count)
}
