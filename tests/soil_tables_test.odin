package tests

import "core:testing"
import "../src/monica/soil_params"
import jx "../src/support/jsonx"

// The soil tables are process-lifetime caches, built on first use. A server
// runs each request with its own arena as the allocator and destroys it
// afterwards, so a table must not live in the allocator of the run that
// happened to build it: the next request would read freed memory.
@(test)
test_capillary_rise_rates_outlive_the_first_runs_arena :: proc(t: ^testing.T) {
	arena: jx.Arena
	jx.arena_init(&arena)
	cr := soil_params.read_capillary_rise_rates(jx.arena_allocator(&arena))
	want := soil_params.capillary_rise_rates_get_rate(cr, "LS2", 1)
	jx.arena_destroy(&arena)

	// a second request, another arena
	arena2: jx.Arena
	jx.arena_init(&arena2)
	defer jx.arena_destroy(&arena2)
	cr2 := soil_params.read_capillary_rise_rates(jx.arena_allocator(&arena2))
	testing.expect_value(t, soil_params.capillary_rise_rates_get_rate(cr2, "LS2", 1), want)
	testing.expect(t, want > 0.005 && want < 0.006)
}
