// support/deflate: what gzip_compress writes, core:compress/gzip reads back
// exactly - empty, tiny, runs, text, incompressible bytes (stored blocks),
// several blocks, stored blocks over 64 KB.
package tests

import "core:bytes"
import "core:compress/gzip"
import "core:math/rand"
import "core:strings"
import "core:testing"
import "../src/support/deflate"

@(private = "file")
round_trip :: proc(t: ^testing.T, name: string, data: []byte) -> (packed: int) {
	z := deflate.gzip_compress(data, context.temp_allocator)
	buf: bytes.Buffer
	defer bytes.buffer_destroy(&buf)
	err := gzip.load(z, &buf)
	testing.expectf(t, err == nil, "%s: gzip can't read it: %v", name, err)
	got := bytes.buffer_to_bytes(&buf)
	testing.expectf(t, len(got) == len(data), "%s: %d bytes back, not %d", name, len(got), len(data))
	if len(got) == len(data) {
		for i in 0 ..< len(data) {
			if got[i] != data[i] {
				testing.expectf(t, false, "%s: byte %d differs", name, i)
				break
			}
		}
	}
	return len(z)
}

@(test)
test_deflate_round_trips :: proc(t: ^testing.T) {
	round_trip(t, "empty", {})
	round_trip(t, "one byte", {42})
	round_trip(t, "two bytes", {1, 2})

	run := make([]byte, 100_000, context.temp_allocator)
	for &b in run {
		b = 'a'
	}
	n := round_trip(t, "a run", run)
	testing.expectf(t, n < 1000, "a run of 100000 bytes packed into %d", n)

	sb := strings.builder_make(context.temp_allocator)
	for i in 0 ..< 20_000 {
		strings.write_string(&sb, `{"layer": `)
		strings.write_int(&sb, i % 20)
		strings.write_string(&sb, `, "moisture": 0.`)
		strings.write_int(&sb, (i * 7919) % 100000)
		strings.write_string(&sb, "},\n")
	}
	text := transmute([]byte)strings.to_string(sb)
	n = round_trip(t, "json-like text", text)
	testing.expectf(t, n * 3 < len(text), "text of %d bytes packed into %d", len(text), n)

	// incompressible: stored blocks, also over 64 KB
	r := rand.create(7)
	noise := make([]byte, 200_000, context.temp_allocator)
	for &b in noise {
		b = byte(rand.uint32(rand.default_random_generator(&r)))
	}
	n = round_trip(t, "random bytes", noise)
	testing.expectf(t, n < len(noise) + 100, "random bytes grew to %d", n)

	// random bytes from a small alphabet: many short matches, many blocks
	small := make([]byte, 400_000, context.temp_allocator)
	for &b in small {
		b = 'a' + byte(rand.uint32(rand.default_random_generator(&r)) % 4)
	}
	round_trip(t, "four letters", small)

	// a mix: text, noise, text (blocks switching between dynamic and stored)
	mix := make([dynamic]byte, 0, len(text) + len(noise), context.temp_allocator)
	append(&mix, ..text[:100_000])
	append(&mix, ..noise[:80_000])
	append(&mix, ..text[100_000:])
	round_trip(t, "mixed", mix[:])
}
