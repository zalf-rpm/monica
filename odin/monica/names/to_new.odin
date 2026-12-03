package names

import "base:runtime"
import jx "../../support/jsonx"

// old name -> new name, per kind (built once, read by every thread)
@(private = "file")
old_to_new: [Names_Kind]map[string]string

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
// Until every input is format 2 (plan-format2.md), this is how the merges,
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
		append(&out, jx.Member{key = new, value = mem.value})
	}
	return out
}
