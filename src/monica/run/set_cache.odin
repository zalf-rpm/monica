// Parameter sets by content hash (docs/format2/README.md, "Servers: content hashes").
//
// A server request may give a parameter set - or a list of them, a soil
// profile - as {"sha256": hash} (with an "override" if wanted) instead of in
// full: hash is the sha256 of the set's canonical dump (set_hash). The server
// keeps every set it got in full by that hash, in one cache for all requests,
// bounded in bytes, the least recently used out first. A hash it doesn't have
// is an error, and the reply lists it ("unknown_hashes"): the client sends the
// request again with those sets in full.
//
// The same hash is always the same content - the server hashes what it got
// itself, it never takes a client's word for it - so the cache is shared by
// everyone without one user seeing another's parameters, and the server may
// empty it at any time: it is only an optimization.
//
// The canonical dump is jsonx's `dump` of the set as sent: object keys sorted
// (by their UTF-8 bytes), ", " between items, ": " after a key, integers as
// "%d", other numbers as "%.17g", strings with \\ \" \b \f \n \r \t escaped,
// the other bytes below 0x20 as \u00xx, everything else as it is (UTF-8).
// tests/set_hash.py is the same in Python.
package run

import "base:runtime"
import "core:crypto/hash"
import "core:strings"
import "core:sync"
import jx "../../support/jsonx"
import tl "../../support/tools"

SET_CACHE_DEFAULT_MB :: 64

Set_Cache :: struct {
	lock:    sync.Mutex,
	budget:  int, // bytes; 0: nothing is kept
	size:    int,
	entries: map[string]^Set_Entry,
	// least recently used last
	first:   ^Set_Entry,
	last:    ^Set_Entry,
	a:       runtime.Allocator,
}

@(private = "file")
Set_Entry :: struct {
	hash:        string,
	text:        string, // the canonical dump
	prev, next: ^Set_Entry,
}

// bookkeeping per entry, besides the hash and the text
@(private = "file")
SET_ENTRY_OVERHEAD :: 64

// A server's cache, for as long as the process runs (the heap, not a request's arena).
set_cache_make :: proc(budget_bytes: int) -> ^Set_Cache {
	a := tl.process_cache_allocator()
	c := new(Set_Cache, a)
	c.budget = max(budget_bytes, 0)
	c.entries = make(map[string]^Set_Entry, allocator = a)
	c.a = a
	return c
}

// A set's hash: the sha256 (lower case hex) of its canonical dump, and the dump.
set_hash :: proc(v: jx.Value, allocator := context.allocator) -> (hex, text: string) {
	text = jx.dump(v, allocator)
	digest: [32]byte
	hash.hash_string_to_buffer(.SHA256, text, digest[:])
	HEX := "0123456789abcdef"
	b := make([]byte, 64, allocator)
	for d, i in digest {
		b[2 * i] = HEX[d >> 4]
		b[2 * i + 1] = HEX[d & 0xf]
	}
	return string(b), text
}

// Whether s can be a hash: 64 lower case hex digits.
is_set_hash :: proc(s: string) -> bool {
	if len(s) != 64 {
		return false
	}
	for ch in transmute([]byte)s {
		if !(ch >= '0' && ch <= '9' || ch >= 'a' && ch <= 'f') {
			return false
		}
	}
	return true
}

// Keeps text (a canonical dump) by its hash; one that is there already is
// only marked as used.
set_cache_put :: proc(c: ^Set_Cache, hex, text: string) {
	need := len(hex) + len(text) + SET_ENTRY_OVERHEAD
	sync.mutex_lock(&c.lock)
	defer sync.mutex_unlock(&c.lock)
	if e, ok := c.entries[hex]; ok {
		move_to_front(c, e)
		return
	}
	if need > c.budget {
		return
	}
	for c.size + need > c.budget && c.last != nil {
		drop(c, c.last)
	}
	e := new(Set_Entry, c.a)
	e.hash = strings.clone(hex, c.a)
	e.text = strings.clone(text, c.a)
	c.entries[e.hash] = e
	c.size += need
	link_front(c, e)
}

// The set with this hash, parsed into allocator - or false: not (any more) here.
set_cache_get :: proc(c: ^Set_Cache, hex: string, allocator := context.allocator) -> (v: jx.Value, ok: bool) {
	text: string
	{
		sync.mutex_lock(&c.lock)
		defer sync.mutex_unlock(&c.lock)
		e, found := c.entries[hex]
		if !found {
			return nil, false
		}
		move_to_front(c, e)
		// a copy: the entry may go while it is parsed
		text = strings.clone(e.text, allocator)
	}
	r := jx.parse(text, allocator = allocator, copy_text = false)
	if tl.failure(r.errs) {
		return nil, false
	}
	return r.result, true
}

// How many sets the cache has, and their bytes (tests, diagnostics).
set_cache_stats :: proc(c: ^Set_Cache) -> (count, size: int) {
	sync.mutex_lock(&c.lock)
	defer sync.mutex_unlock(&c.lock)
	return len(c.entries), c.size
}

@(private = "file")
link_front :: proc(c: ^Set_Cache, e: ^Set_Entry) {
	e.prev = nil
	e.next = c.first
	if c.first != nil {
		c.first.prev = e
	}
	c.first = e
	if c.last == nil {
		c.last = e
	}
}

@(private = "file")
unlink :: proc(c: ^Set_Cache, e: ^Set_Entry) {
	if e.prev != nil {
		e.prev.next = e.next
	} else {
		c.first = e.next
	}
	if e.next != nil {
		e.next.prev = e.prev
	} else {
		c.last = e.prev
	}
	e.prev, e.next = nil, nil
}

@(private = "file")
move_to_front :: proc(c: ^Set_Cache, e: ^Set_Entry) {
	if c.first != e {
		unlink(c, e)
		link_front(c, e)
	}
}

@(private = "file")
drop :: proc(c: ^Set_Cache, e: ^Set_Entry) {
	unlink(c, e)
	delete_key(&c.entries, e.hash)
	c.size -= len(e.hash) + len(e.text) + SET_ENTRY_OVERHEAD
	delete(e.hash, c.a)
	delete(e.text, c.a)
	free(e, c.a)
}

// A request's sets by hash: the server's cache (nil: no sets by hash, e.g.
// monica-run) and the hashes the request gave that the cache didn't have.
Request_Sets :: struct {
	cache:   ^Set_Cache,
	unknown: [dynamic]string,
}
