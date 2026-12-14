// Forgiving json11-compatible layer over core:encoding/json.
//
// Replaces mas_cpp_misc/json11/json11.{hpp,cpp}. json11 itself is NOT ported;
// this package supplies the semantics MONICA's merge/to_json code relies on:
//
//  1. Forgiving indexing. json11's `j["a"]["b"]` on a missing or mismatched
//     value returns a static null Json rather than failing. The whole merge()
//     codebase depends on that. `get` / `at` below reproduce it.
//  2. Number access that ignores the Integer/Float split. json11's own header
//     claims "all numbers are double", but its parse_number actually returns a
//     JsonInt when the token has no '.'/exponent and <= 9 digits. Reading is
//     transparent there (JsonInt::number_value widens, JsonDouble::int_value
//     truncates), so every accessor here MUST accept both variants. This is the
//     single biggest silent-regression risk in the port - see CONVENTIONS §1.
//  3. json11-compatible `dump`, needed for the phase 1 env_to_json oracle.
//
// Memory: parse into an arena and never free individual values (CONVENTIONS §3).
package jsonx

import "base:runtime"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import tl "../tools"

// Own value types (no longer core:encoding/json's): an object is a list of
// members in the order of the file, not a hash map, so nothing is reordered
// between reading and writing a document. `dump` still sorts the keys, like
// json11's std::map, wherever the C++'s output is to be reproduced.
Null :: distinct rawptr
Integer :: i64
Float :: f64
Boolean :: bool
String :: string
Array :: distinct [dynamic]Value
Member :: struct {
	key:   string,
	value: Value,
}
Object :: distinct [dynamic]Member

Value :: union {
	Null,
	Integer,
	Float,
	Boolean,
	String,
	Array,
	Object,
}

// ---------------------------------------------------------------------------
// arena
// ---------------------------------------------------------------------------

// All config JSON for one run lives here and dies at once. json.Value owns its
// Array/Object, and the C++ copies Json values freely (see
// findAndReplaceReferences in create-env-from-json-config.cpp), so individual
// frees are not safe.
Arena :: struct {
	arena: virtual.Arena,
}

arena_init :: proc(a: ^Arena) -> bool {
	return virtual.arena_init_growing(&a.arena) == nil
}

arena_allocator :: proc(a: ^Arena) -> runtime.Allocator {
	return virtual.arena_allocator(&a.arena)
}

arena_destroy :: proc(a: ^Arena) {
	virtual.arena_destroy(&a.arena)
}

// ---------------------------------------------------------------------------
// parsing
// ---------------------------------------------------------------------------

// C++: EResult<Json> Tools::parseJsonString(string jsonString)
//
// The parser in parse.odin: JSON plus comments, trailing commas and the rest
// of JSON5. Integer literals stay integers (json11's JsonInt). Strings point
// into a copy of the text in `allocator`, so the caller's text may go away.
parse_json_string :: proc(
	json_string: string,
	allocator := context.allocator,
) -> tl.EResult(Value) {
	return parse(json_string, "", allocator)
}

// C++: EResult<Json> Tools::readAndParseJsonFile(string path)
//
// A file ending in .json must be strict JSON; any other (.jsonc, ...) may have
// comments, trailing commas and the other extras the parser reads.
//
// Reads the bytes as they are - not through tools.read_file, which drops the
// line breaks like the C++ (a // comment would then run to the end of the
// file, and the messages would have no line numbers).
read_and_parse_json_file :: proc(path: string, allocator := context.allocator) -> tl.EResult(Value) {
	fixed := tl.fix_system_separator(path, context.temp_allocator)
	data, err := os.read_entire_file(fixed, allocator)
	if err != nil {
		res: tl.EResult(Value)
		res.allocator = allocator
		tl.append_errorf(&res, "Couldn't open file: '%s'", fixed)
		return res
	}
	// the text is in `allocator` already: no second copy. A .json file is
	// strict JSON, comments and the like are for .jsonc (plan-format2.md).
	strict := strings.has_suffix(strings.to_lower(fixed, context.temp_allocator), ".json")
	return parse(string(data), fixed, allocator, copy_text = false, strict = strict)
}

// ---------------------------------------------------------------------------
// type predicates - C++: Json::is_null() etc.
// ---------------------------------------------------------------------------

// A zero-valued Value (no union variant set) is also null, matching a
// default-constructed json11::Json.
is_null :: proc(v: Value) -> bool {
	switch _ in v {
	case Null:
		return true
	case Integer, Float, Boolean, String, Array, Object:
		return false
	}
	return true
}

is_number :: proc(v: Value) -> bool {
	switch _ in v {
	case Integer, Float:
		return true
	case Null, Boolean, String, Array, Object:
		return false
	}
	return false
}

is_bool :: proc(v: Value) -> bool {
	_, ok := v.(Boolean)
	return ok
}

is_string :: proc(v: Value) -> bool {
	_, ok := v.(String)
	return ok
}

is_array :: proc(v: Value) -> bool {
	_, ok := v.(Array)
	return ok
}

is_object :: proc(v: Value) -> bool {
	_, ok := v.(Object)
	return ok
}

// ---------------------------------------------------------------------------
// forgiving access - C++: Json::operator[](key) / operator[](size_t)
// ---------------------------------------------------------------------------

// C++: const Json& Json::operator[](const std::string& key) const
//
// Returns a null Value if `v` is not an object or the key is absent. Chainable:
// get(get(v, "a"), "b") never faults, exactly like json11.
get :: proc(v: Value, key: string) -> Value {
	o, ok := v.(Object)
	if !ok {
		return Value{}
	}
	for &m in o {
		if m.key == key {
			return m.value
		}
	}
	return Value{}
}

// Convenience for the common j["a"]["b"]["c"] chain.
get_path :: proc(v: Value, keys: ..string) -> Value {
	cur := v
	for k in keys {
		cur = get(cur, k)
	}
	return cur
}

// C++: const Json& Json::operator[](size_t i) const
at :: proc(v: Value, i: int) -> Value {
	a, ok := v.(Array)
	if !ok {
		return Value{}
	}
	if i < 0 || i >= len(a) {
		return Value{}
	}
	return a[i]
}

// C++: const array& Json::array_items() const - empty when not an array
array_items :: proc(v: Value) -> []Value {
	a, ok := v.(Array)
	if !ok {
		return nil
	}
	return a[:]
}

// C++: const object& Json::object_items() const - empty when not an object
object_items :: proc(v: Value) -> Object {
	o, ok := v.(Object)
	if !ok {
		return nil
	}
	return o
}

// json11's object is a std::map, i.e. iteration is sorted by key; here it is
// the file's order. Where the C++'s order is observable, go through this.
object_keys_sorted :: proc(v: Value, allocator := context.allocator) -> []string {
	o, ok := v.(Object)
	if !ok {
		return nil
	}
	keys := make([]string, len(o), allocator)
	for m, i in o {
		keys[i] = m.key
	}
	slice.sort(keys)
	return keys
}

// ---------------------------------------------------------------------------
// raw value extraction - C++: Json::number_value() etc.
// ---------------------------------------------------------------------------

// C++: double Json::number_value() const - 0 when not a number.
// Accepts BOTH Integer and Float (see the header note).
number_value :: proc(v: Value) -> f64 {
	switch n in v {
	case Integer:
		return f64(n)
	case Float:
		return f64(n)
	case Null, Boolean, String, Array, Object:
		return 0
	}
	return 0
}

// C++: int Json::int_value() const - 0 when not a number.
// JsonDouble::int_value is static_cast<int>, i.e. truncation toward zero, which
// is what Odin's f64 -> int conversion does too.
int_value_of :: proc(v: Value) -> int {
	switch n in v {
	case Integer:
		return int(n)
	case Float:
		return int(n)
	case Null, Boolean, String, Array, Object:
		return 0
	}
	return 0
}

// C++: bool Json::bool_value() const - false when not a bool
bool_value_of :: proc(v: Value) -> bool {
	b, ok := v.(Boolean)
	return ok ? bool(b) : false
}

// C++: const std::string& Json::string_value() const - "" when not a string
string_value_of :: proc(v: Value) -> string {
	s, ok := v.(String)
	return ok ? string(s) : ""
}

// ---------------------------------------------------------------------------
// dump - C++: void Json::dump(string& out) const
// ---------------------------------------------------------------------------

// Reproduces json11's serialisation exactly, which is what makes the phase 1
// env_to_json diff possible:
//   - doubles via "%.17g", non-finite -> null
//   - ints via "%d"
//   - array separator ", ", object "key": value with ", "
//   - object keys sorted (json11's object is a std::map)
dump :: proc(v: Value, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	dump_to(&b, v)
	out := strings.clone(strings.to_string(b), allocator)
	strings.builder_destroy(&b)
	return out
}

dump_to :: proc(b: ^strings.Builder, v: Value) {
	cache: Key_Order_Cache
	dump_value(b, v, &cache)
}

// The key orders of the objects written so far, as (keys in the object's
// order, the sorting permutation): an output's rows (obj-outputs) and its
// output ids are many objects built with the same keys in the same order, so
// the sort is done once instead of once per object (PERFORMANCE.md).
@(private)
Key_Order_Cache :: struct {
	lists: [dynamic]Key_Order,
}

@(private)
Key_Order :: struct {
	keys:  []string,
	order: []int,
}

// The indices of `o`'s members in key order - from the cache if an object
// with the same keys in the same order was written before.
@(private)
sorted_order :: proc(o: Object, cache: ^Key_Order_Cache) -> []int {
	list_loop: for ko in cache.lists {
		if len(ko.keys) != len(o) {
			continue
		}
		for k, i in ko.keys {
			if k != o[i].key {
				continue list_loop
			}
		}
		return ko.order
	}
	Key_Index :: struct {
		key: string,
		i:   int,
	}
	keys := make([]string, len(o), context.temp_allocator)
	by_key := make([]Key_Index, len(o), context.temp_allocator)
	for m, i in o {
		keys[i] = m.key
		by_key[i] = {m.key, i}
	}
	slice.sort_by(by_key, proc(a, b: Key_Index) -> bool {return a.key < b.key})
	order := make([]int, len(o), context.temp_allocator)
	for ki, i in by_key {
		order[i] = ki.i
	}
	if cache.lists == nil {
		cache.lists = make([dynamic]Key_Order, 0, 8, context.temp_allocator)
	}
	if len(cache.lists) < 16 {
		append(&cache.lists, Key_Order{keys, order})
	}
	return order
}

@(private)
dump_value :: proc(b: ^strings.Builder, v: Value, cache: ^Key_Order_Cache) {
	switch n in v {
	case Null:
		strings.write_string(b, "null")
	case Integer:
		strings.write_i64(b, i64(n))
	case Float:
		write_double_json11(b, f64(n))
	case Boolean:
		strings.write_string(b, bool(n) ? "true" : "false")
	case String:
		write_string_json11(b, string(n))
	case Array:
		strings.write_string(b, "[")
		for item, i in n {
			if i > 0 {
				strings.write_string(b, ", ")
			}
			dump_value(b, item, cache)
		}
		strings.write_string(b, "]")
	case Object:
		strings.write_string(b, "{")
		for mi, idx in sorted_order(n, cache) {
			if idx > 0 {
				strings.write_string(b, ", ")
			}
			write_string_json11(b, n[mi].key)
			strings.write_string(b, ": ")
			dump_value(b, n[mi].value, cache)
		}
		strings.write_string(b, "}")
	case:
		strings.write_string(b, "null")
	}
}

// C++: static void dump(double value, string& out) - snprintf("%.17g")
//
// Odin's generic_ftoa with 'g'/precision 17 emits the same digits and exponent
// form as MSVC's %.17g; the only difference is a leading '+' on non-negative
// values, which is stripped here. Verified against a C reference over a range
// of values including 0.1, 1/3, 1e17, 1e20 and 9.9999999999999995e-08.
@(private)
write_double_json11 :: proc(b: ^strings.Builder, value: f64) {
	if value != value || value == INF || value == -INF { 	// !isfinite -> "null"
		strings.write_string(b, "null")
		return
	}
	buf: [64]byte
	// exact integer path for most doubles (tools.format_g17_fast), strconv's
	// arbitrary-precision decimal for the rest - the same text either way
	if s, ok := tl.format_g17_fast(buf[:], value); ok {
		strings.write_string(b, s)
		return
	}
	strings.write_string(b, format_double_g17_exact(buf[:], value))
}

// %.17g through strconv (exact for every double), without the leading '+'.
format_double_g17_exact :: proc(buf: []byte, value: f64) -> string {
	s := strconv.write_float(buf, value, 'g', 17, 64)
	if len(s) > 0 && s[0] == '+' {
		s = s[1:]
	}
	return s
}

@(private)
INF :: 0h7FF0000000000000

// C++: static void dump(const string& value, string& out)
@(private)
write_string_json11 :: proc(b: ^strings.Builder, value: string) {
	strings.write_byte(b, '"')
	for i := 0; i < len(value); i += 1 {
		ch := value[i]
		switch {
		case ch == '\\':
			strings.write_string(b, "\\\\")
		case ch == '"':
			strings.write_string(b, "\\\"")
		case ch == '\b':
			strings.write_string(b, "\\b")
		case ch == '\f':
			strings.write_string(b, "\\f")
		case ch == '\n':
			strings.write_string(b, "\\n")
		case ch == '\r':
			strings.write_string(b, "\\r")
		case ch == '\t':
			strings.write_string(b, "\\t")
		case ch <= 0x1f:
			hex := "0123456789abcdef"
			strings.write_string(b, "\\u")
			strings.write_string(b, "00")
			strings.write_byte(b, hex[(ch >> 4) & 0xf])
			strings.write_byte(b, hex[ch & 0xf])
		case:
			// json11 also escapes U+2028/U+2029; those cannot appear in MONICA's
			// parameter files, so the 3-byte lookahead is skipped here.
			strings.write_byte(b, ch)
		}
	}
	strings.write_byte(b, '"')
}
