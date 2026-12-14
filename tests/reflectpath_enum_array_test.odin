// reflectpath on an enumerated array (support/reflectpath): a segment naming
// an enum value is a fixed index - what climate_data.#last.tavg reads since a
// day's climate data is [ACD]f64 (docs/performance.md O5).
package tests

import "core:testing"
import rp "../src/support/reflectpath"

@(private = "file")
Element :: enum {
	alpha = 2,
	beta  = 3,
	gamma = 4,
}

@(private = "file")
Days :: struct {
	days: [dynamic][Element]f64,
}

@(test)
test_reflectpath_enumerated_array :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	m: Days
	m.days = make([dynamic][Element]f64, context.temp_allocator)
	append(&m.days, [Element]f64{.alpha = 1, .beta = 2, .gamma = 3})
	append(&m.days, [Element]f64{.alpha = 10, .beta = 20, .gamma = 30})

	for c in ([?]struct {
			path: string,
			want: f64,
		}{{"days.#last.alpha", 10}, {"days.#last.gamma", 30}, {"days.#first.beta", 2}, {"days.0.gamma", 3}}) {
		plan, err := rp.compile(typeid_of(Days), c.path, context.temp_allocator)
		if !testing.expect(t, !rp.failed(err), c.path) {
			continue
		}
		v, ok := rp.resolve_f64(&plan, m)
		testing.expectf(t, ok && v == c.want, "%s: %v %v, want %v", c.path, v, ok, c.want)
	}

	// the index step remembers the enum type (for the units of ACDs)
	plan, _ := rp.compile(typeid_of(Days), "days.#last.beta", context.temp_allocator)
	last := plan.steps[len(plan.steps) - 1]
	testing.expect(t, last.kind == .INDEX && last.key_type == typeid_of(Element) && last.index == 1)

	_, err := rp.compile(typeid_of(Days), "days.#last.delta", context.temp_allocator)
	testing.expect(t, rp.failed(err), "an unknown enum value is a compile error")
}
