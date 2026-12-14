package names

import "base:runtime"
import jx "../../support/jsonx"

// old name -> new name, per kind (built once, read by every thread)
@(private = "file")
old_to_new: [Names_Kind]map[string]string

// every name (old and new) -> its new name and the kind of its value
@(private = "file")
Info :: struct {
	new: string,
	sub: Names_Kind,
}
@(private = "file")
infos: [Names_Kind]map[string]Info

@(init, private = "file")
init_old_to_new :: proc "contextless" () {
	context = runtime.default_context()
	for kind in Names_Kind {
		m := make(map[string]string)
		for n in names_of(kind) {
			if n.old != n.new {
				m[n.old] = n.new
			}
		}
		old_to_new[kind] = m
		im := make(map[string]Info)
		for n in names_of(kind) {
			if n.new not_in im {
				im[n.new] = {n.new, n.sub}
			}
		}
		// an old name: the new name of its field (an alias's is the first)
		for n in names_of(kind) {
			if n.old not_in im {
				im[n.old] = im[n.new]
			}
		}
		infos[kind] = im
	}
}

// The new name of a key of an object of this kind - the key itself if it isn't
// an old name.
new_name_of :: proc(kind: Names_Kind, key: string) -> (string, bool) {
	new, ok := old_to_new[kind][key]
	return ok ? new : key, ok
}

// The object with its old names renamed to the new ones (shallow: nested
// objects are renamed by the merge that reads them). An object without old
// names is returned as it is. Both names in one object: the new name's value.
//
// Until every input is format 2 (docs/format2/README.md), this is how the merges,
// which read the new names, read the old files and requests.
to_new :: proc(kind: Names_Kind, j: jx.Value, allocator := context.allocator) -> jx.Value {
	o, is_obj := j.(jx.Object)
	if !is_obj {
		return j
	}
	m := old_to_new[kind]
	has_old := false
	for mem in o {
		if mem.key in m {
			has_old = true
			break
		}
	}
	if !has_old {
		return j
	}
	out := make(jx.Object, 0, len(o), allocator)
	for mem in o {
		new, is_old := m[mem.key]
		if !is_old {
			append(&out, mem)
			continue
		}
		if jx.get(j, new) != nil {
			continue
		}
		append(&out, jx.Member{key = new, value = old_value(kind, mem.key, mem.value, allocator)})
	}
	return out
}

// An old name's value as the new name has it: true/false inverted for a
// negative old name (OLD_NAMES_INVERTED); a number in percent where the
// new name's is a fraction becomes [number, "%"] (which the merges read as
// percent) - also [number, "unit"] with another unit (the C++ read it as
// percent whatever the unit); anything else stays as it is.
old_value :: proc(kind: Names_Kind, key: string, v: jx.Value, allocator := context.allocator) -> jx.Value {
	for o in OLD_NAMES_INVERTED {
		if o.kind == kind && o.old == key {
			if b, is_bool := v.(jx.Boolean); is_bool {
				return jx.b(!bool(b))
			}
			if s, is_str := v.(jx.String); is_str {
				switch string(s) {
				case "true", "TRUE", "True":
					return jx.b(false)
				case "false", "FALSE", "False":
					return jx.b(true)
				}
			}
		}
	}
	for o in OLD_NAMES_IN_PERCENT {
		if o.kind != kind || o.old != key {
			continue
		}
		if jx.is_number(v) {
			return jx.Value(jx.arr(allocator, v, jx.s("%", allocator)))
		}
		if arr, ok := v.(jx.Array); ok && len(arr) >= 1 && jx.is_number(arr[0]) {
			return jx.Value(jx.arr(allocator, arr[0], jx.s("%", allocator)))
		}
	}
	return v
}

// A key of an object of this kind: its new name, the kind of its value (a
// nested parameter set) - ok: it's a name (new or old) of the kind; is_old:
// an old name.
name_info :: proc(kind: Names_Kind, key: string) -> (new: string, sub: Names_Kind, ok: bool, is_old: bool) {
	i, found := infos[kind][key]
	if !found {
		return key, .None, false, false
	}
	return i.new, i.sub, true, i.new != key
}
