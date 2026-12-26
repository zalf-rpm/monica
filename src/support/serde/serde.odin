// A value as JSON and back, by reflection: any struct tree, with pointers
// between its parts (used for the model state:
// docs/how-to-use.md, "Saving and loading the model state").
//
// The format follows the Odin types, with the field names as they are:
//
//   struct              object, the fields in their order
//   [N]T, [dynamic]T    array
//   [Enum]T             object keyed by the enum's names
//   map[string]V        object, keys sorted; other keys: [[key, value], ...] sorted
//   enum                its name (a value without a name: the number)
//   bit_set[Enum]       array of names; other bit sets: the number
//   f32/f64             number; NaN and the infinities as "NaN", "Infinity", "-Infinity"
//   Maybe(T)            null or the value
//   union               null or {"Variant_Type": value} (for ^T the type T)
//   ^T, []T             see below
//
// Pointers. A struct tree like MONICA's model has back-pointers (the soil
// moisture's ^Soil_Column points to the model's soil column) and cycles, which
// a plain walk would follow for ever. So encode first registers where every
// struct value and every array's first element lives, with its path from the
// root ("soil_column.layers.3"). A pointer to a registered place is written
// as {"$ref": "path"}; a slice into an array as {"$ref": "path", "len": n}.
// A pointer to a place that isn't registered owns it: the first such pointer
// in field order writes the value itself, later ones refer to it by that
// pointer's path. Decode does the same in reverse: it fills the values,
// allocating owned ones where the pointer is nil, notes where every path
// lives, and sets the references at the end.
//
// Decode writes into an existing value - in MONICA a model freshly made from
// the same run's parameters. Whatever the JSON doesn't say stays as it is
// there: the fields tagged `serde:"-"`, procedures, allocators (an allocator
// still zero gets the decode allocator), and fields the file doesn't have.
// So decoding needs no rewiring of what isn't state.
//
// Hooks: a type with a hook is written and read by it (MONICA's modules,
// whose state is a {data, type} pair or lives in a plugin library). What a
// hook writes is not registered: nothing can point into it.
//
// Not supported, an error naming the path: rawptr, multi-pointers, `any`,
// cstring, complex numbers and other exotic types - unless tagged `serde:"-"`.
// Map values are not registered: a pointer into a map owns a copy.
package serde

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:reflect"
import "core:slice"
import "core:strconv"
import "core:strings"
import jx "../jsonx"

Error :: struct {
	path:    string,
	message: string,
}

error_string :: proc(e: Error, allocator := context.allocator) -> string {
	return fmt.aprintf("%s: %s", e.path == "" ? "(root)" : e.path, e.message, allocator = allocator)
}

Hook :: struct {
	type:   typeid,
	encode: proc(data: rawptr, allocator: runtime.Allocator) -> (jx.Value, Maybe(string)),
	decode: proc(v: jx.Value, data: rawptr, allocator: runtime.Allocator) -> Maybe(string),
}

@(private)
find_hook :: proc(hooks: []Hook, id: typeid) -> ^Hook {
	for &h in hooks {
		if h.type == id {
			return &h
		}
	}
	return nil
}

// The key of a registered place: where it is and what is there (a struct and
// its first field share the address).
@(private)
Place :: struct {
	addr: uintptr,
	type: typeid,
}

// skip: a field tagged serde:"-", or a type that is never state
@(private)
skipped_field :: proc(tag: reflect.Struct_Tag) -> bool {
	v, ok := reflect.struct_tag_lookup(tag, "serde")
	return ok && v == "-"
}

@(private)
never_state :: proc(ti: ^runtime.Type_Info) -> bool {
	if ti.id == typeid_of(runtime.Allocator) {
		return true
	}
	#partial switch _ in runtime.type_info_base(ti).variant {
	case ^runtime.Type_Info_Procedure, ^runtime.Type_Info_Type_Id:
		return true
	}
	return false
}

@(private)
join :: proc(path, seg: string, allocator: runtime.Allocator) -> string {
	if path == "" {
		return strings.clone(seg, allocator)
	}
	return strings.concatenate({path, ".", seg}, allocator)
}

@(private)
join_index :: proc(path: string, i: int, allocator: runtime.Allocator) -> string {
	buf: [24]u8
	return join(path, strconv.write_int(buf[:], i64(i), 10), allocator)
}

// the name a union variant is written under: the type's name, for ^T T's
@(private)
variant_name :: proc(ti: ^runtime.Type_Info, allocator: runtime.Allocator) -> string {
	t := ti
	if p, ok := runtime.type_info_base(t).variant.(^runtime.Type_Info_Pointer); ok && p.elem != nil {
		t = p.elem
	}
	if n, ok := t.variant.(^runtime.Type_Info_Named); ok {
		return n.name
	}
	return fmt.aprintf("%v", t.id, allocator = allocator)
}

@(private)
is_maybe :: proc(u: ^runtime.Type_Info_Union) -> bool {
	return len(u.variants) == 1 && u.no_nil == false
}

// ---------------------------------------------------------------------------
// encode
// ---------------------------------------------------------------------------

@(private)
Encoder :: struct {
	allocator: runtime.Allocator,
	hooks:     []Hook,
	places:    map[Place]string,
	// the pointers found while registering: where the pointer is -> its owned path
	owners:    map[Place]string,
	pending:   [dynamic]Pending_Pointer,
	// the arrays registered: a pointer into one is "path.i"
	arrays:    [dynamic]Array_Range,
	err:       Maybe(Error),
}

@(private)
Pending_Pointer :: struct {
	path:   string,
	target: Place,
	elem:   ^runtime.Type_Info,
	n:      int, // a slice's length; -1: a pointer
}

@(private)
Array_Range :: struct {
	data, end: uintptr,
	elem:      ^runtime.Type_Info,
	path:      string,
}

// where `target` is: a registered place, an owner's path, or an element of a
// registered array
@(private)
locate :: proc(e: ^Encoder, target: Place) -> (path: string, ok: bool) {
	if p, has := e.places[target]; has {
		return p, true
	}
	if p, has := e.owners[target]; has {
		return p, true
	}
	for r in e.arrays {
		if target.addr > r.data && target.addr < r.end && r.elem.id == target.type &&
		   (target.addr - r.data) % uintptr(r.elem.size) == 0 {
			return join_index(r.path, int((target.addr - r.data) / uintptr(r.elem.size)), context.temp_allocator), true
		}
	}
	return "", false
}

// The value at `data` (of type `T`) as JSON.
encode :: proc(data: rawptr, T: typeid, allocator := context.allocator, hooks: []Hook = nil) -> (v: jx.Value, err: Maybe(Error)) {
	e := Encoder {
		allocator = allocator,
		hooks     = hooks,
		places    = make(map[Place]string, 1024, context.temp_allocator),
		owners    = make(map[Place]string, 64, context.temp_allocator),
		pending   = make([dynamic]Pending_Pointer, context.temp_allocator),
		arrays    = make([dynamic]Array_Range, context.temp_allocator),
	}
	ti := type_info_of(T)
	// 1. the places of the tree, without following pointers
	register(&e, uintptr(data), ti, "")
	// 2. pointers to places not registered own them: register what they own
	// (which may hold more pointers: the loop runs until none is left)
	for i := 0; i < len(e.pending); i += 1 {
		pp := e.pending[i]
		if _, found := locate(&e, pp.target); found {
			continue
		}
		e.owners[pp.target] = pp.path
		if pp.n < 0 {
			register(&e, pp.target.addr, pp.elem, pp.path)
		} else {
			register_elements(&e, pp.target.addr, pp.n, pp.elem, pp.path)
		}
	}
	if e.err != nil {
		return nil, e.err
	}
	v = emit(&e, uintptr(data), ti, "")
	return v, e.err
}

@(private)
fail :: proc(e: ^Encoder, path, msg: string) {
	if e.err == nil {
		e.err = Error{strings.clone(path, e.allocator), msg}
	}
}

@(private)
register :: proc(e: ^Encoder, addr: uintptr, ti: ^runtime.Type_Info, path: string) {
	if e.err != nil || never_state(ti) || find_hook(e.hooks, ti.id) != nil {
		return
	}
	base := runtime.type_info_base(ti)
	#partial switch info in base.variant {
	case ^runtime.Type_Info_Struct:
		if .raw_union in info.flags {
			fail(e, path, fmt.tprintf("%v is a #raw_union, not supported (tag it serde:\"-\")", ti.id))
			return
		}
		e.places[{addr, ti.id}] = strings.clone(path, context.temp_allocator)
		if base.id != ti.id {
			e.places[{addr, base.id}] = path
		}
		for i in 0 ..< int(info.field_count) {
			if skipped_field(reflect.Struct_Tag(info.tags[i])) {
				continue
			}
			register(e, addr + info.offsets[i], info.types[i], join(path, info.names[i], context.temp_allocator))
		}
	case ^runtime.Type_Info_Array:
		for i in 0 ..< info.count {
			register(e, addr + uintptr(i * info.elem_size), info.elem, join_index(path, i, context.temp_allocator))
		}
	case ^runtime.Type_Info_Enumerated_Array:
		for i in 0 ..< info.count {
			register(e, addr + uintptr(i * info.elem_size), info.elem, join_index(path, i, context.temp_allocator))
		}
	case ^runtime.Type_Info_Dynamic_Array:
		raw := (^runtime.Raw_Dynamic_Array)(addr)
		register_elements(e, uintptr(raw.data), raw.len, info.elem, path)
	case ^runtime.Type_Info_Slice:
		raw := (^runtime.Raw_Slice)(addr)
		if raw.len > 0 && raw.data != nil {
			append(&e.pending, Pending_Pointer{strings.clone(path, context.temp_allocator), {uintptr(raw.data), info.elem.id}, info.elem, raw.len})
		}
	case ^runtime.Type_Info_Pointer:
		p := (^rawptr)(addr)^
		if p != nil && info.elem != nil {
			append(&e.pending, Pending_Pointer{strings.clone(path, context.temp_allocator), {uintptr(p), info.elem.id}, info.elem, -1})
		}
	case ^runtime.Type_Info_Union:
		vti := union_active(addr, ti, info)
		if vti == nil {
			return
		}
		if is_maybe(info) {
			register(e, addr, vti, path)
		} else {
			register(e, addr, vti, join(path, variant_name(vti, context.temp_allocator), context.temp_allocator))
		}
	}
}

// the elements of an array at data: the first one's place, the range, and
// each element if it can hold places or pointers
@(private)
register_elements :: proc(e: ^Encoder, data: uintptr, n: int, elem: ^runtime.Type_Info, path: string) {
	if n <= 0 || data == 0 {
		return
	}
	e.places[{data, elem.id}] = join_index(path, 0, context.temp_allocator)
	append(&e.arrays, Array_Range{data, data + uintptr(n * elem.size), elem, strings.clone(path, context.temp_allocator)})
	if is_plain(elem) {
		return
	}
	for i in 0 ..< n {
		register(e, data + uintptr(i * elem.size), elem, join_index(path, i, context.temp_allocator))
	}
}

// the active variant of the union at addr (nil: none)
@(private)
union_active :: proc(addr: uintptr, ti: ^runtime.Type_Info, info: ^runtime.Type_Info_Union) -> ^runtime.Type_Info {
	if len(info.variants) == 0 {
		return nil
	}
	if reflect.type_info_union_is_pure_maybe(info^) {
		// Maybe(^T): no tag, the nil pointer is "none"
		return (^rawptr)(addr)^ == nil ? nil : info.variants[0]
	}
	tag := reflect.get_union_variant_raw_tag(any{rawptr(addr), ti.id})
	idx := info.no_nil ? tag : tag - 1
	if idx < 0 || idx >= i64(len(info.variants)) {
		return nil
	}
	return info.variants[idx]
}

@(private)
set_union_variant :: proc(addr: uintptr, ti: ^runtime.Type_Info, info: ^runtime.Type_Info_Union, idx: int) {
	if reflect.type_info_union_is_pure_maybe(info^) {
		return // the pointer itself says it
	}
	reflect.set_union_variant_raw_tag(any{rawptr(addr), ti.id}, info.no_nil ? i64(idx) : i64(idx + 1))
}

// Types whose values hold nothing a pointer could point to and no pointers:
// their array elements need no path of their own.
@(private)
is_plain :: proc(ti: ^runtime.Type_Info) -> bool {
	#partial switch info in runtime.type_info_base(ti).variant {
	case ^runtime.Type_Info_Integer, ^runtime.Type_Info_Float, ^runtime.Type_Info_Boolean,
	     ^runtime.Type_Info_String, ^runtime.Type_Info_Enum, ^runtime.Type_Info_Bit_Set,
	     ^runtime.Type_Info_Rune:
		return true
	case ^runtime.Type_Info_Array:
		return is_plain(info.elem)
	case ^runtime.Type_Info_Enumerated_Array:
		return is_plain(info.elem)
	}
	return false
}

@(private)
float_value :: proc(f: f64) -> jx.Value {
	switch {
	case math.is_nan(f):
		return jx.sl("NaN")
	case math.is_inf(f, 1):
		return jx.sl("Infinity")
	case math.is_inf(f, -1):
		return jx.sl("-Infinity")
	}
	return jx.f(f)
}

@(private)
ref_value :: proc(e: ^Encoder, path: string, n := -1) -> jx.Value {
	o := jx.make_object(2, e.allocator)
	jx.obj_put(&o, "$ref", jx.s(path, e.allocator))
	if n >= 0 {
		jx.obj_put(&o, "len", jx.i(n))
	}
	return jx.Value(o)
}

@(private)
emit :: proc(e: ^Encoder, addr: uintptr, ti: ^runtime.Type_Info, path: string) -> jx.Value {
	if e.err != nil {
		return nil
	}
	a := e.allocator
	if h := find_hook(e.hooks, ti.id); h != nil {
		v, herr := h.encode(rawptr(addr), a)
		if msg, failed := herr.?; failed {
			fail(e, path, msg)
		}
		return v
	}
	base := runtime.type_info_base(ti)
	switch info in base.variant {
	case ^runtime.Type_Info_Named, ^runtime.Type_Info_Parameters:
		unreachable()
	case ^runtime.Type_Info_Integer:
		return jx.Value(jx.Integer(read_int(addr, base.size, info.signed)))
	case ^runtime.Type_Info_Rune:
		return jx.Value(jx.Integer((^rune)(addr)^))
	case ^runtime.Type_Info_Float:
		switch base.size {
		case 4: return float_value(f64((^f32)(addr)^))
		case 8: return float_value((^f64)(addr)^)
		}
	case ^runtime.Type_Info_Boolean:
		switch base.size {
		case 1: return jx.b((^b8)(addr)^ != false)
		case 2: return jx.b((^b16)(addr)^ != false)
		case 4: return jx.b((^b32)(addr)^ != false)
		case 8: return jx.b((^b64)(addr)^ != false)
		}
	case ^runtime.Type_Info_String:
		if info.is_cstring {
			fail(e, path, "cstring is not supported")
			return nil
		}
		return jx.s((^string)(addr)^, a)
	case ^runtime.Type_Info_Enum:
		n := read_int(addr, base.size, reflect.is_signed(info.base))
		for v, i in info.values {
			if i64(v) == n {
				return jx.s(info.names[i], a)
			}
		}
		return jx.Value(jx.Integer(n))
	case ^runtime.Type_Info_Bit_Set:
		bits := read_bits(addr, base.size)
		if info.elem != nil {
			if en, ok := runtime.type_info_base(info.elem).variant.(^runtime.Type_Info_Enum); ok {
				arr := make(jx.Array, 0, 8, a)
				for v, i in en.values {
					bit := i64(v) - info.lower
					if bit >= 0 && bit < 64 && bits & (1 << u64(bit)) != 0 {
						append(&arr, jx.s(en.names[i], a))
					}
				}
				return jx.Value(arr)
			}
		}
		return jx.Value(jx.Integer(i64(bits)))
	case ^runtime.Type_Info_Struct:
		o := jx.make_object(int(info.field_count), a)
		for i in 0 ..< int(info.field_count) {
			fti := info.types[i]
			if skipped_field(reflect.Struct_Tag(info.tags[i])) || never_state(fti) {
				continue
			}
			fp := join(path, info.names[i], context.temp_allocator)
			jx.obj_put(&o, info.names[i], emit(e, addr + info.offsets[i], fti, fp))
		}
		return jx.Value(o)
	case ^runtime.Type_Info_Array:
		arr := make(jx.Array, 0, info.count, a)
		plain := is_plain(info.elem)
		for i in 0 ..< info.count {
			ep := plain ? path : join_index(path, i, context.temp_allocator)
			append(&arr, emit(e, addr + uintptr(i * info.elem_size), info.elem, ep))
		}
		return jx.Value(arr)
	case ^runtime.Type_Info_Enumerated_Array:
		en := runtime.type_info_base(info.index).variant.(^runtime.Type_Info_Enum)
		o := jx.make_object(info.count, a)
		for i in 0 ..< info.count {
			name := fmt.aprintf("%d", i64(info.min_value) + i64(i), allocator = a)
			for v, k in en.values {
				if i64(v) == i64(info.min_value) + i64(i) {
					name = en.names[k]
				}
			}
			ep := is_plain(info.elem) ? path : join_index(path, i, context.temp_allocator)
			jx.obj_put(&o, name, emit(e, addr + uintptr(i * info.elem_size), info.elem, ep))
		}
		return jx.Value(o)
	case ^runtime.Type_Info_Dynamic_Array:
		raw := (^runtime.Raw_Dynamic_Array)(addr)
		return emit_elements(e, uintptr(raw.data), raw.len, info.elem, path)
	case ^runtime.Type_Info_Slice:
		raw := (^runtime.Raw_Slice)(addr)
		if raw.data == nil {
			return jx.Value(jx.Null(nil))
		}
		target := Place{uintptr(raw.data), info.elem.id}
		if op, ok := e.owners[target]; ok && op == path {
			return emit_elements(e, uintptr(raw.data), raw.len, info.elem, path)
		}
		if p, ok := locate(e, target); ok {
			return ref_value(e, p, raw.len)
		}
		return emit_elements(e, uintptr(raw.data), raw.len, info.elem, path)
	case ^runtime.Type_Info_Pointer:
		p := (^rawptr)(addr)^
		if p == nil {
			return jx.Value(jx.Null(nil))
		}
		if info.elem == nil {
			fail(e, path, "rawptr is not supported (tag it serde:\"-\")")
			return nil
		}
		target := Place{uintptr(p), info.elem.id}
		if op, ok := e.owners[target]; ok && op == path {
			return emit(e, uintptr(p), info.elem, path)
		}
		if tp, ok := locate(e, target); ok {
			return ref_value(e, tp)
		}
		return emit(e, uintptr(p), info.elem, path)
	case ^runtime.Type_Info_Union:
		vti := union_active(addr, ti, info)
		if vti == nil {
			return jx.Value(jx.Null(nil))
		}
		if is_maybe(info) {
			return emit(e, addr, vti, path)
		}
		name := variant_name(vti, a)
		o := jx.make_object(1, a)
		jx.obj_put(&o, name, emit(e, addr, vti, join(path, name, context.temp_allocator)))
		return jx.Value(o)
	case ^runtime.Type_Info_Map:
		return emit_map(e, addr, ti, info, path)
	case ^runtime.Type_Info_Procedure, ^runtime.Type_Info_Type_Id:
		return nil // never_state: not reached
	case ^runtime.Type_Info_Complex, ^runtime.Type_Info_Quaternion, ^runtime.Type_Info_Any,
	     ^runtime.Type_Info_Multi_Pointer, ^runtime.Type_Info_Simd_Vector, ^runtime.Type_Info_Matrix,
	     ^runtime.Type_Info_Soa_Pointer, ^runtime.Type_Info_Bit_Field, ^runtime.Type_Info_Fixed_Capacity_Dynamic_Array:
		fail(e, path, fmt.tprintf("%v is not supported (tag it serde:\"-\")", ti.id))
	}
	return nil
}

@(private)
emit_elements :: proc(e: ^Encoder, data: uintptr, n: int, elem: ^runtime.Type_Info, path: string) -> jx.Value {
	arr := make(jx.Array, 0, n, e.allocator)
	plain := is_plain(elem)
	for i in 0 ..< n {
		ep := plain ? path : join_index(path, i, context.temp_allocator)
		append(&arr, emit(e, data + uintptr(i * elem.size), elem, ep))
	}
	return jx.Value(arr)
}

@(private)
Map_Entry :: struct {
	key:    jx.Value,
	sort:   string,
	value:  jx.Value,
}

@(private)
emit_map :: proc(e: ^Encoder, addr: uintptr, ti: ^runtime.Type_Info, info: ^runtime.Type_Info_Map, path: string) -> jx.Value {
	a := e.allocator
	entries := make([dynamic]Map_Entry, context.temp_allocator)
	m := any{rawptr(addr), ti.id}
	it := 0
	string_keys := reflect.is_string(info.key)
	for {
		k, v, ok := reflect.iterate_map(m, &it)
		if !ok {
			break
		}
		kv := emit(e, uintptr(k.data), info.key, path)
		sort_key := string_keys ? (^string)(k.data)^ : sort_string(kv)
		vp := join(path, sort_key, context.temp_allocator)
		append(&entries, Map_Entry{kv, sort_key, emit(e, uintptr(v.data), info.value, vp)})
	}
	slice.sort_by(entries[:], proc(x, y: Map_Entry) -> bool {return x.sort < y.sort})
	if string_keys {
		o := jx.make_object(len(entries), a)
		for en in entries {
			jx.obj_put(&o, en.sort, en.value)
		}
		return jx.Value(o)
	}
	arr := make(jx.Array, 0, len(entries), a)
	for en in entries {
		append(&arr, jx.arr(a, en.key, en.value))
	}
	return jx.Value(arr)
}

// a key's text, for sorting: numbers sort by value (zero-padded)
@(private)
sort_string :: proc(v: jx.Value) -> string {
	#partial switch x in v {
	case jx.Integer:
		return fmt.tprintf("%020d", i64(x) + (1 << 62))
	case jx.String:
		return x
	case jx.Boolean:
		return x ? "1" : "0"
	}
	return jx.dump(v, context.temp_allocator)
}

@(private)
read_int :: proc(addr: uintptr, size: int, signed: bool) -> i64 {
	switch size {
	case 1: return signed ? i64((^i8)(addr)^) : i64((^u8)(addr)^)
	case 2: return signed ? i64((^i16)(addr)^) : i64((^u16)(addr)^)
	case 4: return signed ? i64((^i32)(addr)^) : i64((^u32)(addr)^)
	case 8: return i64((^i64)(addr)^)
	case 16: return i64((^i128)(addr)^)
	}
	return 0
}

@(private)
write_int :: proc(addr: uintptr, size: int, v: i64) {
	switch size {
	case 1: (^i8)(addr)^ = i8(v)
	case 2: (^i16)(addr)^ = i16(v)
	case 4: (^i32)(addr)^ = i32(v)
	case 8: (^i64)(addr)^ = v
	case 16: (^i128)(addr)^ = i128(v)
	}
}

@(private)
read_bits :: proc(addr: uintptr, size: int) -> u64 {
	switch size {
	case 1: return u64((^u8)(addr)^)
	case 2: return u64((^u16)(addr)^)
	case 4: return u64((^u32)(addr)^)
	case 8: return (^u64)(addr)^
	}
	return 0
}

@(private)
write_bits :: proc(addr: uintptr, size: int, v: u64) {
	switch size {
	case 1: (^u8)(addr)^ = u8(v)
	case 2: (^u16)(addr)^ = u16(v)
	case 4: (^u32)(addr)^ = u32(v)
	case 8: (^u64)(addr)^ = v
	}
}

// ---------------------------------------------------------------------------
// decode
// ---------------------------------------------------------------------------

@(private)
Decoder :: struct {
	allocator: runtime.Allocator,
	hooks:     []Hook,
	places:    map[string]Place,
	fixups:    [dynamic]Fixup,
	err:       Maybe(Error),
}

@(private)
Fixup :: struct {
	addr:   uintptr, // the pointer or slice to set
	path:   string, // where it points to
	n:      int, // a slice's length; -1: a pointer
	elem:   typeid,
	from:   string, // the path of the pointer, for errors
}

// Fills the value at `data` (of type `T`) from JSON `v`, see the file header.
// Allocations (strings, arrays, owned values) come from `allocator`.
decode :: proc(v: jx.Value, data: rawptr, T: typeid, allocator := context.allocator, hooks: []Hook = nil) -> Maybe(Error) {
	context.allocator = allocator
	d := Decoder {
		allocator = allocator,
		hooks     = hooks,
		places    = make(map[string]Place, 1024, context.temp_allocator),
		fixups    = make([dynamic]Fixup, context.temp_allocator),
	}
	fill(&d, v, uintptr(data), type_info_of(T), "")
	if d.err != nil {
		return d.err
	}
	for f in d.fixups {
		p, ok := find_place(&d, f.path, f.elem)
		if !ok {
			return Error{strings.clone(f.from, allocator), fmt.aprintf("\"$ref\": %q is not in the state", f.path, allocator = allocator)}
		}
		if runtime.type_info_base(type_info_of(p.type)).id != runtime.type_info_base(type_info_of(f.elem)).id {
			return Error {
				strings.clone(f.from, allocator),
				fmt.aprintf("\"$ref\": %q is a %v, not a %v", f.path, p.type, f.elem, allocator = allocator),
			}
		}
		if f.n < 0 {
			(^rawptr)(f.addr)^ = rawptr(p.addr)
		} else {
			raw := (^runtime.Raw_Slice)(f.addr)
			raw.data = rawptr(p.addr)
			raw.len = f.n
		}
	}
	return nil
}

// a path's place; "array.i" also as the array's first element + i
@(private)
find_place :: proc(d: ^Decoder, path: string, elem: typeid) -> (Place, bool) {
	if p, ok := d.places[path]; ok {
		return p, true
	}
	dot := strings.last_index_byte(path, '.')
	if dot < 0 {
		return {}, false
	}
	i, is_int := strconv.parse_int(path[dot + 1:], 10)
	if !is_int {
		return {}, false
	}
	first, ok := d.places[strings.concatenate({path[:dot], ".0"}, context.temp_allocator)]
	if !ok {
		return {}, false
	}
	return {first.addr + uintptr(i * type_info_of(first.type).size), first.type}, true
}

@(private)
dfail :: proc(d: ^Decoder, path, msg: string) {
	if d.err == nil {
		d.err = Error{strings.clone(path, d.allocator), strings.clone(msg, d.allocator)}
	}
}

@(private)
expect :: proc(d: ^Decoder, ok: bool, path: string, what: string, v: jx.Value) -> bool {
	if !ok {
		dfail(d, path, fmt.tprintf("expected %s, not %s", what, jx.dump(v, context.temp_allocator)))
	}
	return ok
}

@(private)
number_of :: proc(v: jx.Value) -> (f: f64, ok: bool) {
	#partial switch x in v {
	case jx.Integer:
		return f64(x), true
	case jx.Float:
		return x, true
	case jx.String:
		switch x {
		case "NaN": return math.nan_f64(), true
		case "Infinity": return math.inf_f64(1), true
		case "-Infinity": return math.inf_f64(-1), true
		}
	}
	return 0, false
}

@(private)
ref_of :: proc(v: jx.Value) -> (path: string, n: int, ok: bool) {
	o, is_obj := v.(jx.Object)
	if !is_obj {
		return
	}
	r, has := jx.obj_get(o, "$ref")
	if !has {
		return
	}
	path, ok = r.(jx.String)
	n = -1
	if l, has_len := jx.obj_get(o, "len"); has_len {
		n = int(jx.int_value_of(l))
	}
	return
}

@(private)
fill :: proc(d: ^Decoder, v: jx.Value, addr: uintptr, ti: ^runtime.Type_Info, path: string) {
	if d.err != nil || never_state(ti) {
		return
	}
	if h := find_hook(d.hooks, ti.id); h != nil {
		if msg, failed := h.decode(v, rawptr(addr), d.allocator).?; failed {
			dfail(d, path, msg)
		}
		return
	}
	base := runtime.type_info_base(ti)
	switch info in base.variant {
	case ^runtime.Type_Info_Named, ^runtime.Type_Info_Parameters:
		unreachable()
	case ^runtime.Type_Info_Integer:
		n, ok := v.(jx.Integer)
		if !ok {
			if f, is_f := v.(jx.Float); is_f && f == math.trunc(f) {
				n, ok = jx.Integer(f), true
			}
		}
		if expect(d, ok, path, "an integer", v) {
			write_int(addr, base.size, i64(n))
		}
	case ^runtime.Type_Info_Rune:
		n, ok := v.(jx.Integer)
		if expect(d, ok, path, "an integer", v) {
			(^rune)(addr)^ = rune(n)
		}
	case ^runtime.Type_Info_Float:
		f, ok := number_of(v)
		if expect(d, ok, path, "a number", v) {
			switch base.size {
			case 4: (^f32)(addr)^ = f32(f)
			case 8: (^f64)(addr)^ = f
			}
		}
	case ^runtime.Type_Info_Boolean:
		b, ok := v.(jx.Boolean)
		if expect(d, ok, path, "true or false", v) {
			switch base.size {
			case 1: (^b8)(addr)^ = b8(b)
			case 2: (^b16)(addr)^ = b16(b)
			case 4: (^b32)(addr)^ = b32(b)
			case 8: (^b64)(addr)^ = b64(b)
			}
		}
	case ^runtime.Type_Info_String:
		s, ok := v.(jx.String)
		if expect(d, ok && !info.is_cstring, path, "a string", v) {
			(^string)(addr)^ = strings.clone(s, d.allocator)
		}
	case ^runtime.Type_Info_Enum:
		switch x in v {
		case jx.String:
			for name, i in info.names {
				if name == x {
					write_int(addr, base.size, i64(info.values[i]))
					return
				}
			}
			dfail(d, path, fmt.tprintf("%q is not a %v", x, ti.id))
		case jx.Integer:
			write_int(addr, base.size, i64(x))
		case jx.Null, jx.Float, jx.Boolean, jx.Array, jx.Object:
			expect(d, false, path, "a name", v)
		}
	case ^runtime.Type_Info_Bit_Set:
		bits: u64
		if arr, ok := v.(jx.Array); ok {
			en, is_enum := runtime.type_info_base(info.elem).variant.(^runtime.Type_Info_Enum)
			if !expect(d, is_enum, path, "a number", v) {
				return
			}
			outer: for item in arr {
				name, _ := item.(jx.String)
				for n, i in en.names {
					if n == name {
						bits |= 1 << u64(i64(en.values[i]) - info.lower)
						continue outer
					}
				}
				dfail(d, path, fmt.tprintf("%q is not a %v", name, info.elem.id))
				return
			}
		} else if n, is_int := v.(jx.Integer); expect(d, is_int, path, "an array of names", v) {
			bits = u64(n)
		} else {
			return
		}
		write_bits(addr, base.size, bits)
	case ^runtime.Type_Info_Struct:
		o, ok := v.(jx.Object)
		if !expect(d, ok, path, "an object", v) {
			return
		}
		if .raw_union in info.flags {
			dfail(d, path, fmt.tprintf("%v is a #raw_union, not supported", ti.id))
			return
		}
		d.places[strings.clone(path, context.temp_allocator)] = {addr, ti.id}
		for i in 0 ..< int(info.field_count) {
			fti := info.types[i]
			if skipped_field(reflect.Struct_Tag(info.tags[i])) || never_state(fti) {
				if fti.id == typeid_of(runtime.Allocator) {
					al := (^runtime.Allocator)(addr + info.offsets[i])
					if al.procedure == nil {
						al^ = d.allocator
					}
				}
				continue
			}
			fv, has := jx.obj_get_at(o, info.names[i], i)
			if !has {
				continue // not in the file: as it is
			}
			fill(d, fv, addr + info.offsets[i], fti, join(path, info.names[i], context.temp_allocator))
		}
	case ^runtime.Type_Info_Array:
		arr, ok := v.(jx.Array)
		if !expect(d, ok && len(arr) == info.count, path, fmt.tprintf("an array of %d", info.count), v) {
			return
		}
		plain := is_plain(info.elem)
		for i in 0 ..< info.count {
			ep := plain ? path : join_index(path, i, context.temp_allocator)
			fill(d, arr[i], addr + uintptr(i * info.elem_size), info.elem, ep)
		}
	case ^runtime.Type_Info_Enumerated_Array:
		o, ok := v.(jx.Object)
		if !expect(d, ok, path, "an object", v) {
			return
		}
		en := runtime.type_info_base(info.index).variant.(^runtime.Type_Info_Enum)
		for i in 0 ..< info.count {
			name := fmt.tprintf("%d", i64(info.min_value) + i64(i))
			for ev, k in en.values {
				if i64(ev) == i64(info.min_value) + i64(i) {
					name = en.names[k]
				}
			}
			if fv, has := jx.obj_get(o, name); has {
				ep := is_plain(info.elem) ? path : join_index(path, i, context.temp_allocator)
				fill(d, fv, addr + uintptr(i * info.elem_size), info.elem, ep)
			}
		}
	case ^runtime.Type_Info_Dynamic_Array:
		arr, ok := v.(jx.Array)
		if !expect(d, ok, path, "an array", v) {
			return
		}
		raw := (^runtime.Raw_Dynamic_Array)(addr)
		resize_dynamic(raw, info, len(arr), d.allocator)
		fill_elements(d, arr, uintptr(raw.data), info.elem, path)
	case ^runtime.Type_Info_Slice:
		raw := (^runtime.Raw_Slice)(addr)
		if _, is_null := v.(jx.Null); is_null || v == nil {
			raw^ = {}
			return
		}
		if rp, n, is_ref := ref_of(v); is_ref {
			append(&d.fixups, Fixup{addr, strings.clone(rp, context.temp_allocator), n, info.elem.id, strings.clone(path, context.temp_allocator)})
			return
		}
		arr, ok := v.(jx.Array)
		if !expect(d, ok, path, "an array", v) {
			return
		}
		if raw.len != len(arr) || raw.data == nil {
			data, _ := runtime.mem_alloc(info.elem_size * len(arr), info.elem.align, d.allocator)
			raw.data = raw_data(data)
			raw.len = len(arr)
		}
		fill_elements(d, arr, uintptr(raw.data), info.elem, path)
	case ^runtime.Type_Info_Pointer:
		pp := (^rawptr)(addr)
		if _, is_null := v.(jx.Null); is_null || v == nil {
			pp^ = nil
			return
		}
		if info.elem == nil {
			dfail(d, path, "rawptr is not supported")
			return
		}
		if rp, _, is_ref := ref_of(v); is_ref {
			append(&d.fixups, Fixup{addr, strings.clone(rp, context.temp_allocator), -1, info.elem.id, strings.clone(path, context.temp_allocator)})
			return
		}
		if pp^ == nil {
			data, _ := runtime.mem_alloc(info.elem.size, info.elem.align, d.allocator)
			pp^ = raw_data(data)
		}
		d.places[strings.clone(path, context.temp_allocator)] = {uintptr(pp^), info.elem.id}
		fill(d, v, uintptr(pp^), info.elem, path)
	case ^runtime.Type_Info_Union:
		if _, is_null := v.(jx.Null); is_null || v == nil {
			runtime.mem_zero(rawptr(addr), base.size)
			return
		}
		if is_maybe(info) {
			vti := info.variants[0]
			if union_active(addr, ti, info) == nil {
				runtime.mem_zero(rawptr(addr), base.size)
				set_union_variant(addr, ti, info, 0)
			}
			fill(d, v, addr, vti, path)
			return
		}
		o, ok := v.(jx.Object)
		if !expect(d, ok && len(o) == 1, path, "{\"Variant\": value}", v) {
			return
		}
		name := o[0].key
		for vti, i in info.variants {
			if variant_name(vti, context.temp_allocator) != name {
				continue
			}
			if union_active(addr, ti, info) != vti {
				runtime.mem_zero(rawptr(addr), base.size)
				set_union_variant(addr, ti, info, i)
			}
			fill(d, o[0].value, addr, vti, join(path, name, context.temp_allocator))
			return
		}
		dfail(d, path, fmt.tprintf("%q is not a variant of %v", name, ti.id))
	case ^runtime.Type_Info_Map:
		fill_map(d, v, addr, ti, info, path)
	case ^runtime.Type_Info_Procedure, ^runtime.Type_Info_Type_Id:
	case ^runtime.Type_Info_Complex, ^runtime.Type_Info_Quaternion, ^runtime.Type_Info_Any,
	     ^runtime.Type_Info_Multi_Pointer, ^runtime.Type_Info_Simd_Vector, ^runtime.Type_Info_Matrix,
	     ^runtime.Type_Info_Soa_Pointer, ^runtime.Type_Info_Bit_Field, ^runtime.Type_Info_Fixed_Capacity_Dynamic_Array:
		dfail(d, path, fmt.tprintf("%v is not supported", ti.id))
	}
}

@(private)
fill_elements :: proc(d: ^Decoder, arr: jx.Array, data: uintptr, elem: ^runtime.Type_Info, path: string) {
	if len(arr) == 0 {
		return
	}
	d.places[join_index(path, 0, context.temp_allocator)] = {data, elem.id}
	plain := is_plain(elem)
	for item, i in arr {
		ep := plain ? path : join_index(path, i, context.temp_allocator)
		fill(d, item, data + uintptr(i * elem.size), elem, ep)
	}
}

// resizes a dynamic array of any type, keeping its allocator (or giving it one)
@(private)
resize_dynamic :: proc(raw: ^runtime.Raw_Dynamic_Array, info: ^runtime.Type_Info_Dynamic_Array, n: int, allocator: runtime.Allocator) {
	if raw.allocator.procedure == nil {
		raw.allocator = allocator
	}
	if n > raw.cap {
		old_size := raw.cap * info.elem_size
		data, _ := runtime.mem_resize(raw.data, old_size, n * info.elem_size, info.elem.align, raw.allocator)
		raw.data = raw_data(data)
		// mem_resize doesn't promise zeroed memory beyond the old size
		runtime.mem_zero(rawptr(uintptr(raw.data) + uintptr(old_size)), (n - raw.cap) * info.elem_size)
		raw.cap = n
	} else if n > raw.len {
		runtime.mem_zero(rawptr(uintptr(raw.data) + uintptr(raw.len * info.elem_size)), (n - raw.len) * info.elem_size)
	}
	raw.len = n
}

// All keys first, then the values in place in the map: a value's references
// are set at the end, so its slot must not move any more.
@(private)
fill_map :: proc(d: ^Decoder, v: jx.Value, addr: uintptr, ti: ^runtime.Type_Info, info: ^runtime.Type_Info_Map, path: string) {
	raw := (^runtime.Raw_Map)(addr)
	if raw.allocator.procedure == nil {
		raw.allocator = d.allocator
	}
	runtime.map_clear_dynamic(raw, info.map_info)
	keys := make([dynamic]jx.Value, context.temp_allocator)
	values := make([dynamic]jx.Value, context.temp_allocator)
	if reflect.is_string(info.key) {
		o, ok := v.(jx.Object)
		if !expect(d, ok, path, "an object", v) {
			return
		}
		for m in o {
			append(&keys, jx.Value(jx.String(m.key)))
			append(&values, m.value)
		}
	} else {
		arr, ok := v.(jx.Array)
		if !expect(d, ok, path, "an array of [key, value]", v) {
			return
		}
		for item in arr {
			pair, is_pair := item.(jx.Array)
			if !expect(d, is_pair && len(pair) == 2, path, "[key, value]", item) {
				return
			}
			append(&keys, pair[0])
			append(&values, pair[1])
		}
	}
	key_bytes := make([]byte, info.key.size * len(keys), context.temp_allocator)
	zero := make([]byte, info.value.size, context.temp_allocator)
	for k, i in keys {
		kp := uintptr(raw_data(key_bytes)) + uintptr(i * info.key.size)
		fill(d, k, kp, info.key, path)
		if d.err != nil {
			return
		}
		runtime.__dynamic_map_set_without_hash(raw, info.map_info, rawptr(kp), raw_data(zero))
	}
	for val, i in values {
		kp := rawptr(uintptr(raw_data(key_bytes)) + uintptr(i * info.key.size))
		h := info.map_info.key_hasher(kp, runtime.map_seed(raw^))
		slot := runtime.__dynamic_map_get(raw, info.map_info, h, kp)
		vp := path
		if s, is_s := keys[i].(jx.String); is_s {
			vp = join(path, s, context.temp_allocator)
		}
		fill(d, val, uintptr(slot), info.value, vp)
	}
}
