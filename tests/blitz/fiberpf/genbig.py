# Writes Big.roc for app.roc (mode 3): usage genbig.py K [out]. K U64s per frame.
import sys
K=int(sys.argv[1])
def tree(terms):
    while len(terms)>1:
        terms=[f"{terms[i]}.bitwise_xor({terms[i+1]})" if i+1<len(terms) else terms[i] for i in range(0,len(terms),2)]
    return terms[0]
init=", ".join(f"x.times_wrap({i+3})" for i in range(K))
step=", ".join(f"t.{i}.plus_wrap({i+1}.U64)" for i in range(K))
src=f"""## A big frame: each level builds a new tuple of {K} U64s ({K*8} bytes) to
## pass to the next level, and uses its own tuple after the call returns.
## (A list literal of 5 or more tuple-field reads crashes the compiler, so
## the fields are combined with a balanced tree of xors.)
Big :: [].{{
	big : U64, U64 -> U64
	big = |n, x| go(n, ({init}))

	go = |n, t|
		if n == 0 {{
			t.0
		}} else {{
			below = go(n - 1, ({step}))
			below.bitwise_xor({tree([f"t.{i}" for i in range(K)])})
		}}
}}
"""
open(sys.argv[2] if len(sys.argv) > 2 else "Big.roc","w").write(src)
