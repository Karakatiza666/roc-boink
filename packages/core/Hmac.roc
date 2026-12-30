import Io

## Message authentication (HMAC, RFC 2104) on top of the digest of the host (`Io.digest!`).
## Its name is not `Crypto`: that is a module of Roc's builtins.
Hmac :: [].{

	## The MAC of `message` with `key`. It is two digests, so it needs no host work.
	## A host that cannot hash gives no bytes: check the length before you compare.
	sign! : Io(s), [Sha1, Sha256, Sha384, Sha512], List(U8), List(U8) => List(U8)
	sign! = |io, alg, key, message| {
		block_len = match alg {
			Sha1 | Sha256 => 64
			Sha384 | Sha512 => 128
		}
		short_key = if (key.len() > block_len) io.digest!(alg, key) else key
		block = short_key.concat(List.repeat(0, block_len - short_key.len()))
		inner = io.digest!(alg, block.map(|b| b.bitwise_xor(0x36)).concat(message))
		io.digest!(alg, block.map(|b| b.bitwise_xor(0x5c)).concat(inner))
	}

	## True when the two lists are equal. For equal lengths the time does not depend on
	## where they differ, so an attacker cannot find a MAC byte by byte.
	same : List(U8), List(U8) -> Bool
	same = |a, b|
		a.len() == b.len() and a.map_with_index(|x, i| x.bitwise_xor(b.get(i) ?? 0)).fold(0.U8, |acc, d| acc.bitwise_or(d)) == 0
}
