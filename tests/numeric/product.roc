app [run] {
	bigfloat: "https://github.com/Karakatiza666/roc-bigfloat/releases/download/0.1.1/8pNJi8Y5LVPb2xhzW3pax5EVSuKXzYfCHZqpDSMTfoUw.tar.zst",
	pf: platform "platform/main.roc",
}

import bigfloat.BigFloat

# `run("N")`: N products of two 10000-digit values, each factor the last product, and the
# first 40 digits of the last one. `run("0")` gives the cost of the reading and the printing.
run : Str -> Str
run = |arg| {
	count = U64.from_str(arg) ?? 0
	prec = BigFloat.limbs_for_digits(10000)
	a = read("1.${"1234567890".repeat(1000)}", prec)
	b = read("0.${"9876543210".repeat(1000)}", prec)
	var $x = a
	for _ in 0.U64..<count {
		$x = $x.times(b)
	}
	"${$x.to_str_digits(40)}\n"
}

read : Str, U64 -> BigFloat
read = |text, prec|
	match BigFloat.from_str(text, prec) {
		Ok(x) => x
		Err(_) => crash "bad number"
	}
