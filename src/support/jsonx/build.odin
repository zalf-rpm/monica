// Construction helpers for building json11-compatible values.
//
// The C++ writes `json11::Json::object{{"key", doubleField}, ...}` and relies on
// json11's implicit constructors to pick JsonDouble/JsonInt/JsonBoolean/JsonString.
// Odin has no implicit conversions, so the type must be stated - and stating it
// is a feature here: it keeps the Integer/Float distinction (which `dump`
// formats differently, %d vs %.17g) explicit at every call site.
package jsonx

import "base:runtime"
import "core:strings"

// C++: json11::Json(double)
f :: proc(v: f64) -> Value {return Value(Float(v))}

// C++: json11::Json(int)
i :: proc(v: int) -> Value {return Value(Integer(i64(v)))}

// C++: json11::Json(bool)
b :: proc(v: bool) -> Value {return Value(Boolean(v))}

// C++: json11::Json(const std::string&) - clones into the allocator
s :: proc(v: string, allocator := context.allocator) -> Value {
	return Value(String(strings.clone(v, allocator)))
}

// A string that is known to outlive the value (a literal), stored without cloning.
sl :: proc(v: string) -> Value {return Value(String(v))}

// C++: Tools::J11Array{...}
arr :: proc(allocator: Allocator, items: ..Value) -> Value {
	a := make(Array, 0, len(items), allocator)
	append(&a, ..items)
	return Value(a)
}

// The pervasive MONICA [value, "unit"] pair, e.g. J11Array{sop->po_Denit1, ""}.
vu :: proc(v: f64, unit: string, allocator: Allocator) -> Value {
	return arr(allocator, f(v), sl(unit))
}

// The integer flavour, e.g. J11Array{sp->code_vnit, ""}.
vu_int :: proc(v: int, unit: string, allocator: Allocator) -> Value {
	return arr(allocator, i(v), sl(unit))
}

Allocator :: runtime.Allocator

// Builds an object from key/value pairs, in this order. Keys are cloned.
Pair :: struct {
	key: string,
	val: Value,
}

obj :: proc(allocator: Allocator, pairs: ..Pair) -> Value {
	o := make(Object, 0, len(pairs), allocator)
	for p in pairs {
		obj_set(&o, p.key, p.val, allocator)
	}
	return Value(o)
}

// An empty object with room for `capacity` members.
make_object :: proc(capacity: int, allocator: Allocator) -> Object {
	return make(Object, 0, capacity, allocator)
}

// Sets one key on an existing object: replaces the value if the key is there
// (in its place), appends it otherwise. The key is cloned.
obj_set :: proc(o: ^Object, key: string, v: Value, allocator: Allocator) {
	for &m in o {
		if m.key == key {
			m.value = v
			return
		}
	}
	append(o, Member{strings.clone(key, allocator), v})
}

// obj_set without cloning the key - for keys that outlive the object
// (literals, keys of a parsed document in the same allocator).
obj_put :: proc(o: ^Object, key: string, v: Value) {
	for &m in o {
		if m.key == key {
			m.value = v
			return
		}
	}
	append(o, Member{key, v})
}

// The value of `key` in `o` and whether it's there.
obj_get :: proc(o: Object, key: string) -> (Value, bool) {
	for &m in o {
		if m.key == key {
			return m.value, true
		}
	}
	return nil, false
}

// obj_get, trying member `hint` first - for objects built in a known order
// (an output row has its columns in the order of the output ids).
obj_get_at :: proc(o: Object, key: string, hint: int) -> (Value, bool) {
	if hint >= 0 && hint < len(o) && o[hint].key == key {
		return o[hint].value, true
	}
	return obj_get(o, key)
}

obj_has :: proc(o: Object, key: string) -> bool {
	_, ok := obj_get(o, key)
	return ok
}

// Removes `key` (keeping the order of the others); false if it wasn't there.
obj_remove :: proc(o: ^Object, key: string) -> bool {
	for m, i in o {
		if m.key == key {
			ordered_remove(o, i)
			return true
		}
	}
	return false
}

// A deep copy of v, all of it in `allocator`.
clone :: proc(v: Value, allocator := context.allocator) -> Value {
	#partial switch x in v {
	case String:
		return Value(String(strings.clone(string(x), allocator)))
	case Array:
		arr := make(Array, 0, len(x), allocator)
		for it in x {
			append(&arr, clone(it, allocator))
		}
		return Value(arr)
	case Object:
		obj := make(Object, len(x), len(x), allocator)
		for m, i in x {
			obj[i] = Member{strings.clone(m.key, allocator), clone(m.value, allocator)}
		}
		return Value(obj)
	}
	return v
}
