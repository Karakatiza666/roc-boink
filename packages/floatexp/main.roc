## Floating point with an `F32` mantissa and an `I32` exponent, in pure Roc, for magnitudes
## that no machine float holds, such as the deltas of a deep zoom. `FloatExp` is one real
## number, `Complex` two parts with one exponent. It depends on nothing, not even on core,
## and uses only 32-bit types, which a shader has.
package
	[Complex, FloatExp]
	{
		roc: "nightly-2026-12-16-0107675",
	}
