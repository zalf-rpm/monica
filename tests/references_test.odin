// find_and_replace_references (monica/run/create_env.odin): copy on write,
// the members' order, the include cache.
package tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import run "../src/monica/run"
import jx "../src/support/jsonx"
import tl "../src/support/tools"

@(test)
test_references_copy_on_write :: proc(t: ^testing.T) {
	// the ref cache's maps: in the temp allocator, not left as a leak
	context.allocator = context.temp_allocator
	run.reset_caches()
	defer run.reset_caches()
	a := context.temp_allocator
	v := jx.parse_json_string(`{"b": 1, "a": ["ref", "x", "y"], "x": {"y": {"z": 2}}, "c": {"d": [1, 2]}}`, a).result
	r := run.find_and_replace_references(v, v, a)
	testing.expect(t, tl.success(r.errs))
	o := jx.object_items(r.result)
	testing.expect_value(t, len(o), 4)
	// the file's order, not sorted
	testing.expect_value(t, o[0].key, "b")
	testing.expect_value(t, o[1].key, "a")
	testing.expect_value(t, o[2].key, "x")
	testing.expect_value(t, o[3].key, "c")
	testing.expect_value(t, jx.int_value_of(jx.get(o[1].value, "z")), 2)
	// "c" has no pattern below it: the same object, not a copy
	before := jx.get(v, "c").(jx.Object)
	after := o[3].value.(jx.Object)
	testing.expect(t, raw_data(before) == raw_data(after))
	// the document had a pattern: a new top level, the original unchanged
	testing.expect(t, raw_data(v.(jx.Object)) != raw_data(r.result.(jx.Object)))
	testing.expect(t, jx.is_array(jx.get(v, "a")))

	// nothing to resolve: the value itself
	w := jx.parse_json_string(`{"k": [1, {"m": "n"}]}`, a).result
	rw := run.find_and_replace_references(w, w, a)
	testing.expect(t, raw_data(w.(jx.Object)) == raw_data(rw.result.(jx.Object)))
}

// An included file is parsed once, and again when it changes.
@(test)
test_references_include_cache :: proc(t: ^testing.T) {
	a := context.temp_allocator
	dir, derr := os.temp_directory(a)
	testing.expect(t, derr == nil)
	// forward slashes: a Windows path's backslashes are escapes in JSON
	path, _ := strings.replace_all(fmt.tprintf("%s/monica-include-test-%d.jsonc", dir, os.get_pid()), "\\", "/", a)
	defer os.remove(path)
	testing.expect(t, os.write_entire_file(path, transmute([]byte)string(`{"p": 1} // comment`)) == nil)

	doc := strings.concatenate({`{"one": ["include-from-file", "`, path, `"], "two": ["include-from-file", "`, path, `"]}`}, a)
	pr := jx.parse_json_string(doc, a)
	testing.expectf(t, tl.success(pr.errs), "%v", pr.errors)
	v := pr.result
	r := run.find_and_replace_references(v, v, a)
	testing.expectf(t, tl.success(r.errs), "%v / %s", r.errors, jx.dump(v, a))
	if !tl.success(pr.errs) || !tl.success(r.errs) {return}
	one, ok1 := jx.get(r.result, "one").(jx.Object)
	two, ok2 := jx.get(r.result, "two").(jx.Object)
	testing.expect(t, ok1 && ok2)
	testing.expect_value(t, jx.int_value_of(jx.get(jx.Value(one), "p")), 1)
	testing.expect(t, raw_data(one) == raw_data(two))

	// a different size: read again
	testing.expect(t, os.write_entire_file(path, transmute([]byte)string(`{"p": 22}`)) == nil)
	r2 := run.find_and_replace_references(v, v, a)
	testing.expect_value(t, jx.int_value_of(jx.get(jx.get(r2.result, "one"), "p")), 22)
}
