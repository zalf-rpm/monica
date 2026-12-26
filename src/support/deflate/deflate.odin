// A deflate compressor (RFC 1951) and its gzip wrapper (RFC 1952), in Odin:
// core:compress reads gzip but doesn't write it, and vendor:zlib would make
// the release binaries need a zlib library. Used for the model's state files
// (run/state.odin: a path ending in ".gz"); core:compress/deflate reads them.
//
// LZ77 over the whole input (positions chained by a hash of their next three
// bytes, at most MAX_CHAIN candidates a position, a match deferred by one
// byte when the next one is longer - zlib's "lazy" matching), then blocks of
// up to BLOCK_TOKENS tokens, each with its own Huffman codes (dynamic
// blocks), or stored as it is when that is shorter. On MONICA's state JSON
// about as small as gzip -6.
package deflate

import "core:hash"
import "core:slice"

@(private)
WINDOW :: 32768
@(private)
MIN_MATCH :: 3
@(private)
MAX_MATCH :: 258
@(private)
HASH_BITS :: 15
@(private)
MAX_CHAIN :: 128
// a match this long is taken without looking further
@(private)
NICE_MATCH :: 128
@(private)
BLOCK_TOKENS :: 1 << 16

@(private)
LEN_BASE := [29]u16{3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258}
@(private)
LEN_EXTRA := [29]u8{0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0}
@(private)
DIST_BASE := [30]u16 {
	1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769,
	1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
}
@(private)
DIST_EXTRA := [30]u8{0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13}
// the order the code length code's lengths are written in
@(private)
CLEN_ORDER := [19]u8{16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15}

// `data` as gzip (a header without a name or time, the deflate stream, the
// CRC-32 and the size).
gzip_compress :: proc(data: []byte, allocator := context.allocator) -> []byte {
	w := Bit_Writer {
		out = make([dynamic]byte, 0, len(data) / 4 + 64, allocator),
	}
	append(&w.out, 0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 255)
	deflate_into(&w, data)
	crc := hash.crc32(data)
	size := u32(len(data))
	append(&w.out, u8(crc), u8(crc >> 8), u8(crc >> 16), u8(crc >> 24))
	append(&w.out, u8(size), u8(size >> 8), u8(size >> 16), u8(size >> 24))
	return w.out[:]
}

// `data` as a raw deflate stream.
deflate_compress :: proc(data: []byte, allocator := context.allocator) -> []byte {
	w := Bit_Writer {
		out = make([dynamic]byte, 0, len(data) / 4 + 64, allocator),
	}
	deflate_into(&w, data)
	return w.out[:]
}

// ---------------------------------------------------------------------------
// bits
// ---------------------------------------------------------------------------

@(private)
Bit_Writer :: struct {
	out: [dynamic]byte,
	acc: u64,
	n:   uint,
}

// the n lowest bits of v, the first one first (deflate's order)
@(private)
put_bits :: proc(w: ^Bit_Writer, v: u32, n: uint) {
	w.acc |= u64(v) << w.n
	w.n += n
	for w.n >= 8 {
		append(&w.out, u8(w.acc))
		w.acc >>= 8
		w.n -= 8
	}
}

@(private)
align_to_byte :: proc(w: ^Bit_Writer) {
	if w.n > 0 {
		append(&w.out, u8(w.acc))
		w.acc = 0
		w.n = 0
	}
}

// a Huffman code: its bits from the first (deflate writes codes MSB first)
@(private)
put_code :: proc(w: ^Bit_Writer, code: u16, length: u8) {
	put_bits(w, u32(reverse_bits(code, length)), uint(length))
}

@(private)
reverse_bits :: proc(code: u16, length: u8) -> u16 {
	r: u16
	c := code
	for _ in 0 ..< length {
		r = (r << 1) | (c & 1)
		c >>= 1
	}
	return r
}

// ---------------------------------------------------------------------------
// LZ77
// ---------------------------------------------------------------------------

// a literal (dist 0: lit is the byte) or a match (lit: its length)
@(private)
Token :: struct {
	lit:  u16,
	dist: u16,
}

@(private)
Matcher :: struct {
	data: []byte,
	head: []i32, // per hash: the last position with it
	prev: []i32, // per position: the one before with the same hash
}

@(private)
hash3 :: #force_inline proc(d: []byte, p: int) -> u32 {
	v := u32(d[p]) << 16 | u32(d[p + 1]) << 8 | u32(d[p + 2])
	return (v * 2654435761) >> (32 - HASH_BITS)
}

@(private)
insert :: #force_inline proc(m: ^Matcher, p: int) {
	if p + MIN_MATCH > len(m.data) {
		return
	}
	h := hash3(m.data, p)
	m.prev[p] = m.head[h]
	m.head[h] = i32(p)
}

// the longest earlier match at p (length 0: none), before p is inserted
@(private)
find :: proc(m: ^Matcher, p: int) -> (length, dist: int) {
	d := m.data
	if p + MIN_MATCH > len(d) {
		return 0, 0
	}
	max_len := min(MAX_MATCH, len(d) - p)
	cand := int(m.head[hash3(d, p)])
	for chain := MAX_CHAIN; cand >= 0 && p - cand <= WINDOW && chain > 0; chain -= 1 {
		if length < max_len && d[cand + length] == d[p + length] && d[cand] == d[p] {
			k := 0
			for k < max_len && d[cand + k] == d[p + k] {
				k += 1
			}
			if k > length {
				length, dist = k, p - cand
				if k >= NICE_MATCH || k == max_len {
					break
				}
			}
		}
		cand = int(m.prev[cand])
	}
	if length < MIN_MATCH {
		return 0, 0
	}
	return
}

@(private)
deflate_into :: proc(w: ^Bit_Writer, data: []byte) {
	m := Matcher {
		data = data,
		head = make([]i32, 1 << HASH_BITS, context.temp_allocator),
		prev = make([]i32, len(data), context.temp_allocator),
	}
	slice.fill(m.head, -1)
	tokens := make([dynamic]Token, 0, BLOCK_TOKENS, context.temp_allocator)

	block_start := 0 // the block's first byte
	cached_pos, cached_len, cached_dist := -1, 0, 0
	i := 0
	for i < len(data) {
		length, dist: int
		if cached_pos == i {
			length, dist = cached_len, cached_dist
		} else {
			length, dist = find(&m, i)
			insert(&m, i)
		}
		// lazy: a longer match at the next byte wins
		if length >= MIN_MATCH && length < NICE_MATCH && i + 1 < len(data) {
			l2, d2 := find(&m, i + 1)
			insert(&m, i + 1)
			cached_pos, cached_len, cached_dist = i + 1, l2, d2
			if l2 > length {
				length = 0
			}
		}
		if length >= MIN_MATCH {
			append(&tokens, Token{u16(length), u16(dist)})
			for q := i + 1; q < i + length; q += 1 {
				if q != cached_pos {
					insert(&m, q)
				}
			}
			i += length
		} else {
			append(&tokens, Token{u16(data[i]), 0})
			i += 1
		}
		if len(tokens) >= BLOCK_TOKENS {
			write_block(w, tokens[:], data[block_start:i], false)
			clear(&tokens)
			block_start = i
		}
	}
	write_block(w, tokens[:], data[block_start:], true)
	align_to_byte(w)
}

// ---------------------------------------------------------------------------
// blocks
// ---------------------------------------------------------------------------

@(private)
length_code :: proc(length: int) -> int {
	for c := 28; c >= 0; c -= 1 {
		if int(LEN_BASE[c]) <= length {
			return c
		}
	}
	return 0
}

@(private)
dist_code :: proc(dist: int) -> int {
	for c := 29; c >= 0; c -= 1 {
		if int(DIST_BASE[c]) <= dist {
			return c
		}
	}
	return 0
}

// a code length code symbol: 0-15 a length, 16 the last one 3-6 times, 17
// zeros 3-10 times, 18 zeros 11-138 times
@(private)
Clen_Symbol :: struct {
	sym:   u8,
	extra: u8,
}

@(private)
write_block :: proc(w: ^Bit_Writer, tokens: []Token, raw: []byte, final: bool) {
	lit_freq: [286]u32
	dist_freq: [30]u32
	for t in tokens {
		if t.dist == 0 {
			lit_freq[t.lit] += 1
		} else {
			lit_freq[257 + length_code(int(t.lit))] += 1
			dist_freq[dist_code(int(t.dist))] += 1
		}
	}
	lit_freq[256] = 1 // the end of the block
	// at least two codes in each tree: complete codes for every inflater
	ensure_two(lit_freq[:])
	ensure_two(dist_freq[:])

	lit_len: [286]u8
	dist_len: [30]u8
	code_lengths(lit_freq[:], 15, lit_len[:])
	code_lengths(dist_freq[:], 15, dist_len[:])

	hlit := 286
	for hlit > 257 && lit_len[hlit - 1] == 0 {
		hlit -= 1
	}
	hdist := 30
	for hdist > 1 && dist_len[hdist - 1] == 0 {
		hdist -= 1
	}

	// the code lengths, run-length coded
	all := make([dynamic]u8, 0, hlit + hdist, context.temp_allocator)
	append(&all, ..lit_len[:hlit])
	append(&all, ..dist_len[:hdist])
	clens := make([dynamic]Clen_Symbol, 0, len(all), context.temp_allocator)
	for k := 0; k < len(all); {
		v := all[k]
		run := 1
		for k + run < len(all) && all[k + run] == v {
			run += 1
		}
		k += run
		if v == 0 {
			for run >= 11 {
				r := min(run, 138)
				append(&clens, Clen_Symbol{18, u8(r - 11)})
				run -= r
			}
			if run >= 3 {
				append(&clens, Clen_Symbol{17, u8(run - 3)})
				run = 0
			}
		} else {
			append(&clens, Clen_Symbol{v, 0})
			run -= 1
			for run >= 3 {
				r := min(run, 6)
				append(&clens, Clen_Symbol{16, u8(r - 3)})
				run -= r
			}
		}
		for _ in 0 ..< run {
			append(&clens, Clen_Symbol{v, 0})
		}
	}
	clen_freq: [19]u32
	for c in clens {
		clen_freq[c.sym] += 1
	}
	ensure_two(clen_freq[:])
	clen_len: [19]u8
	code_lengths(clen_freq[:], 7, clen_len[:])
	hclen := 19
	for hclen > 4 && clen_len[CLEN_ORDER[hclen - 1]] == 0 {
		hclen -= 1
	}

	// the dynamic block's size, against the stored one's
	bits := 3 + 5 + 5 + 4 + 3 * hclen
	for c in clens {
		bits += int(clen_len[c.sym])
		switch c.sym {
		case 16:
			bits += 2
		case 17:
			bits += 3
		case 18:
			bits += 7
		}
	}
	for f, s in lit_freq {
		bits += int(f) * int(lit_len[s])
		if s >= 257 {
			bits += int(f) * int(LEN_EXTRA[s - 257])
		}
	}
	for f, s in dist_freq {
		bits += int(f) * (int(dist_len[s]) + int(DIST_EXTRA[s]))
	}
	stored_bits := (len(raw) / 65535 + 1) * (3 + 7 + 32) + 8 * len(raw)
	if stored_bits < bits {
		write_stored(w, raw, final)
		return
	}

	lit_code: [286]u16
	dist_code_: [30]u16
	clen_code: [19]u16
	canonical_codes(lit_len[:], lit_code[:])
	canonical_codes(dist_len[:], dist_code_[:])
	canonical_codes(clen_len[:], clen_code[:])

	put_bits(w, final ? 1 : 0, 1)
	put_bits(w, 2, 2)
	put_bits(w, u32(hlit - 257), 5)
	put_bits(w, u32(hdist - 1), 5)
	put_bits(w, u32(hclen - 4), 4)
	for k in 0 ..< hclen {
		put_bits(w, u32(clen_len[CLEN_ORDER[k]]), 3)
	}
	for c in clens {
		put_code(w, clen_code[c.sym], clen_len[c.sym])
		switch c.sym {
		case 16:
			put_bits(w, u32(c.extra), 2)
		case 17:
			put_bits(w, u32(c.extra), 3)
		case 18:
			put_bits(w, u32(c.extra), 7)
		}
	}
	for t in tokens {
		if t.dist == 0 {
			put_code(w, lit_code[t.lit], lit_len[t.lit])
		} else {
			lc := length_code(int(t.lit))
			put_code(w, lit_code[257 + lc], lit_len[257 + lc])
			put_bits(w, u32(int(t.lit) - int(LEN_BASE[lc])), uint(LEN_EXTRA[lc]))
			dc := dist_code(int(t.dist))
			put_code(w, dist_code_[dc], dist_len[dc])
			put_bits(w, u32(int(t.dist) - int(DIST_BASE[dc])), uint(DIST_EXTRA[dc]))
		}
	}
	put_code(w, lit_code[256], lit_len[256])
}

// stored blocks of at most 65535 bytes each
@(private)
write_stored :: proc(w: ^Bit_Writer, raw: []byte, final: bool) {
	rest := raw
	for {
		n := min(len(rest), 65535)
		last := n == len(rest)
		put_bits(w, final && last ? 1 : 0, 1)
		put_bits(w, 0, 2)
		align_to_byte(w)
		append(&w.out, u8(n), u8(n >> 8), u8(~u16(n)), u8(~u16(n) >> 8))
		append(&w.out, ..rest[:n])
		rest = rest[n:]
		if last {
			break
		}
	}
}

@(private)
ensure_two :: proc(freq: []u32) {
	used := 0
	for f in freq {
		if f > 0 {
			used += 1
		}
	}
	for s := 0; used < 2 && s < len(freq); s += 1 {
		if freq[s] == 0 {
			freq[s] = 1
			used += 1
		}
	}
}

// Huffman code lengths of at most `limit` bits: a Huffman code of the
// frequencies, made flatter (halved frequencies) until it fits.
@(private)
code_lengths :: proc(freq: []u32, limit: int, lengths: []u8) {
	f := make([]u32, len(freq), context.temp_allocator)
	copy(f, freq)
	for {
		if huffman_lengths(f, lengths) <= limit {
			return
		}
		for &x in f {
			if x > 0 {
				x = max(1, x >> 1)
			}
		}
	}
}

// the Huffman code lengths of the (nonzero) frequencies; their maximum
@(private)
huffman_lengths :: proc(freq: []u32, lengths: []u8) -> int {
	slice.zero(lengths)
	syms := make([dynamic]int, 0, len(freq), context.temp_allocator)
	for x, s in freq {
		if x > 0 {
			append(&syms, s)
		}
	}
	n := len(syms)
	if n == 0 {
		return 0
	}
	if n == 1 {
		lengths[syms[0]] = 1
		return 1
	}
	// the leaves by weight (stable: ties by symbol)
	Leaf :: struct {
		w:   u32,
		sym: int,
	}
	leaves := make([]Leaf, n, context.temp_allocator)
	for s, k in syms {
		leaves[k] = {freq[s], s}
	}
	slice.stable_sort_by(leaves, proc(a, b: Leaf) -> bool {return a.w < b.w})
	// two queues: the leaves and the internal nodes (made in order of weight)
	weight := make([]u64, 2 * n - 1, context.temp_allocator)
	parent := make([]int, 2 * n - 1, context.temp_allocator)
	for l, k in leaves {
		weight[k] = u64(l.w)
	}
	li, ii := 0, n
	take :: proc(weight: []u64, li, ii: ^int, n, next: int) -> int {
		if li^ < n && (ii^ >= next || weight[li^] <= weight[ii^]) {
			li^ += 1
			return li^ - 1
		}
		ii^ += 1
		return ii^ - 1
	}
	for next := n; next < 2 * n - 1; next += 1 {
		a := take(weight, &li, &ii, n, next)
		b := take(weight, &li, &ii, n, next)
		weight[next] = weight[a] + weight[b]
		parent[a] = next
		parent[b] = next
	}
	depth := make([]int, 2 * n - 1, context.temp_allocator)
	max_depth := 0
	for k := 2 * n - 3; k >= 0; k -= 1 {
		depth[k] = depth[parent[k]] + 1
		if k < n {
			lengths[leaves[k].sym] = u8(min(depth[k], 255))
			max_depth = max(max_depth, depth[k])
		}
	}
	return max_depth
}

// the canonical codes of the lengths (RFC 1951 3.2.2)
@(private)
canonical_codes :: proc(lengths: []u8, codes: []u16) {
	count: [16]u16
	for l in lengths {
		count[l] += 1
	}
	count[0] = 0
	next: [16]u16
	code: u16 = 0
	for b in 1 ..< 16 {
		code = (code + count[b - 1]) << 1
		next[b] = code
	}
	for l, s in lengths {
		if l > 0 {
			codes[s] = next[l]
			next[l] += 1
		}
	}
}
