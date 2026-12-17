// Intercropping's link between the two crops' runs (src/monica/core/
// intercropping.odin, docs/intercropping.md): the daily exchange, a side that
// stops, the soil moisture hand-overs - with two threads and no model - and
// the light interception of two crops.
package tests

import "../src/support/cr_math"
import mcore "../src/monica/core"
import mintercropping "../src/monica/core/intercropping"
import mcrop "../src/monica/core/crop"
import mshared "../src/monica/core/shared"
import msoil "../src/monica/core/soil"
import msoil_params "../src/monica/soil_params"
import run "../src/monica/run"
import "core:strings"
import "core:testing"
import "core:thread"

@(private = "file")
Side_Test :: struct {
	ep:           mintercropping.Ic_Endpoint,
	days:         int, // how many days this side runs before it closes
	// what it got: the other side's crop_height per day, -1: no crop / gone
	got:          [dynamic]f64,
	moisture_got: [dynamic]f64, // layer 0 of the other side's moisture per day
	use_moisture: bool,
}

// One side's days: exchanges a crop height of side*1000 + day; with moisture
// A posts its moisture after the exchange and B takes it over (as the runs).
@(private = "file")
side_days :: proc(t: ^thread.Thread) {
	s := (^Side_Test)(t.data)
	layers := make([dynamic]mshared.Soil_Layer, 3)
	defer delete(layers)
	sc := mshared.Soil_Column {
		layers = layers,
	}
	for day in 0 ..< s.days {
		s.ep.day = day
		own := mintercropping.Ic_Crop_Info {
			day         = day,
			has_crop    = true,
			crop_height = f64(int(s.ep.side) * 1000 + day),
		}
		other, ok := mintercropping.ic_exchange(&s.ep, own)
		append(&s.got, ok && other.has_crop ? other.crop_height : -1)
		if s.use_moisture {
			if s.ep.side == .A {
				for &l, i in sc.layers {
					l.moisture = f64(day) + 0.1 * f64(i)
				}
				mintercropping.ic_post_moisture(&s.ep, &sc)
			} else {
				if mintercropping.ic_take_moisture(&s.ep, &sc, day) {
					append(&s.moisture_got, sc.layers[0].moisture)
				} else {
					append(&s.moisture_got, -1)
				}
			}
		}
	}
	mintercropping.ic_close(s.ep.link, s.ep.side)
}

@(private = "file")
run_sides :: proc(days_a, days_b: int, use_moisture := false) -> (a, b: Side_Test) {
	link := mintercropping.make_ic_link()
	defer mintercropping.destroy_ic_link(link)
	a = Side_Test {
		ep = {link = link, side = .A},
		days = days_a,
		use_moisture = use_moisture,
	}
	b = Side_Test {
		ep = {link = link, side = .B},
		days = days_b,
		use_moisture = use_moisture,
	}
	ta := thread.create(side_days)
	ta.data = &a
	tb := thread.create(side_days)
	tb.data = &b
	thread.start(ta)
	thread.start(tb)
	thread.join(ta)
	thread.join(tb)
	thread.destroy(ta)
	thread.destroy(tb)
	return
}

// Each side gets the other's value of the same day, every day.
@(test)
test_ic_exchange_pairs_the_days :: proc(t: ^testing.T) {
	DAYS :: 2000
	a, b := run_sides(DAYS, DAYS)
	defer delete(a.got)
	defer delete(b.got)
	testing.expect_value(t, len(a.got), DAYS)
	testing.expect_value(t, len(b.got), DAYS)
	for day in 0 ..< DAYS {
		if !testing.expect_value(t, a.got[day], f64(1000 + day)) {
			return
		}
		if !testing.expect_value(t, b.got[day], f64(day)) {
			return
		}
	}
}

// A side that stops early: the other one doesn't wait for it, it gets no crop
// from then on.
@(test)
test_ic_exchange_other_side_gone :: proc(t: ^testing.T) {
	a, b := run_sides(5, 50)
	defer delete(a.got)
	defer delete(b.got)
	testing.expect_value(t, len(b.got), 50)
	for day in 0 ..< 5 {
		testing.expect_value(t, b.got[day], f64(day))
	}
	for day in 5 ..< 50 {
		if !testing.expect_value(t, b.got[day], -1.0) {
			return
		}
	}
}

// Sequential water use: B gets A's moisture of the same day.
@(test)
test_ic_moisture_hand_over :: proc(t: ^testing.T) {
	DAYS :: 500
	a, b := run_sides(DAYS, DAYS, use_moisture = true)
	defer delete(a.got)
	defer delete(b.got)
	defer delete(b.moisture_got)
	testing.expect_value(t, len(b.moisture_got), DAYS)
	for day in 0 ..< DAYS {
		if !testing.expect_value(t, b.moisture_got[day], f64(day)) {
			return
		}
	}
}

@(private = "file")
Shared_Side :: struct {
	ep:   mintercropping.Ic_Endpoint,
	days: int,
	got:  [dynamic][2]f64, // A: B's claim of layer 1; B: the moisture and its transpiration of layer 1
}

// Shared water use, one day as the runs do it: B posts its claims, A takes
// them, "applies" them (moisture day + 0.5, B's actual transpiration half its
// claim) and posts the water, B takes it over.
@(private = "file")
shared_days :: proc(t: ^thread.Thread) {
	s := (^Shared_Side)(t.data)
	N :: 3
	layers := make([dynamic]mshared.Soil_Layer, N)
	defer delete(layers)
	sc := mshared.Soil_Column {
		layers = layers,
	}
	sm := msoil.Soil_Moisture {
		soil_column = &sc,
	}
	resize(&sm.transpiration, N)
	resize(&sm.evaporation, N)
	resize(&sm.evapotranspiration, N)
	resize(&sm.shared_transpiration, N)
	defer {
		delete(sm.transpiration)
		delete(sm.evaporation)
		delete(sm.evapotranspiration)
		delete(sm.shared_transpiration)
		delete(s.ep.other_claims)
	}
	transpiration := make([]f64, N)
	defer delete(transpiration)
	for day in 0 ..< s.days {
		s.ep.day = day
		if s.ep.side == .B {
			for &x, i in transpiration {
				x = f64(day) + f64(i)
			}
			mintercropping.ic_post_water_claims(
				&s.ep,
				mshared.Crop_To_Soil{has_crop = true, developmental_stage = 1, transpiration = transpiration},
				N,
			)
			if mintercropping.ic_take_shared_water(&s.ep, &sm) {
				append(&s.got, [2]f64{sc.layers[1].moisture, sm.transpiration[1]})
			} else {
				append(&s.got, [2]f64{-1, -1})
			}
		} else {
			claims := mintercropping.ic_take_water_claims(&s.ep, N)
			append(&s.got, [2]f64{claims[1], 0})
			for &l, i in sc.layers {
				l.moisture = f64(day) + 0.5
				sm.shared_transpiration[i] = claims[i] / 2
			}
			mintercropping.ic_post_shared_water(&s.ep, &sm)
		}
	}
	mintercropping.ic_close(s.ep.link, s.ep.side)
}

// Shared water use: A gets B's claims of the same day, B A's water of the
// same day; a side that has finished isn't waited for.
@(test)
test_ic_shared_water_hand_over :: proc(t: ^testing.T) {
	for days_b in ([]int{400, 7}) {
		DAYS :: 400
		link := mintercropping.make_ic_link()
		defer mintercropping.destroy_ic_link(link)
		a := Shared_Side {
			ep = {link = link, side = .A},
			days = DAYS,
		}
		b := Shared_Side {
			ep = {link = link, side = .B},
			days = days_b,
		}
		defer delete(a.got)
		defer delete(b.got)
		ta := thread.create(shared_days)
		ta.data = &a
		tb := thread.create(shared_days)
		tb.data = &b
		thread.start(ta)
		thread.start(tb)
		thread.join(ta)
		thread.join(tb)
		thread.destroy(ta)
		thread.destroy(tb)
		testing.expect_value(t, len(a.got), DAYS)
		testing.expect_value(t, len(b.got), days_b)
		for day in 0 ..< days_b {
			testing.expect_value(t, a.got[day][0], f64(day) + 1)
			testing.expect_value(t, b.got[day], [2]f64{f64(day) + 0.5, (f64(day) + 1) / 2})
		}
		// B gone: no claims
		for day in days_b ..< DAYS {
			if !testing.expect_value(t, a.got[day][0], 0.0) {
				break
			}
		}
	}
}

// The light of two crops: what the taller crop's upper part (F_t1), its
// lower part (F_t2) and the smaller crop (F_s) intercept is what one canopy of
// all three would - nothing lost, nothing counted twice.
@(test)
test_interception_of_two_crops_adds_up :: proc(t: ^testing.T) {
	k_t, k_s := 0.8, 0.6
	lai_t1, lai_t2, lai_s := 2.1, 0.9, 1.4
	upper := mcrop.Interception {
		kind = .Upper,
		k_t  = k_t,
	}
	f_t1 := mcrop.interception_fraction(upper, 0, lai_t1)
	one_minus := 1 - f_t1
	lower_t := mcrop.Interception {
		kind               = .Taller_Lower,
		k_t                = k_t,
		k_s                = k_s,
		other_lai          = lai_s,
		one_minus_f_t1_val = one_minus,
	}
	smaller := mcrop.Interception {
		kind               = .Smaller,
		k_t                = k_t,
		k_s                = k_s,
		other_lai          = lai_t2,
		one_minus_f_t1_val = one_minus,
	}
	f_t2 := mcrop.interception_fraction(lower_t, 0, lai_t2)
	f_s := mcrop.interception_fraction(smaller, 0, lai_s)
	all := 1 - cr_math.exp(-k_t * lai_t1) * cr_math.exp(-k_t * lai_t2 - k_s * lai_s)
	testing.expectf(t, abs(f_t1 + f_t2 + f_s - all) < 1e-12, "F_t1 + F_t2 + F_s = %v, one canopy: %v", f_t1 + f_t2 + f_s, all)

	single := mcrop.Interception {
		kind = .Single,
	}
	testing.expect_value(t, mcrop.interception_fraction(single, 0.6, 2.0), 1.0 - cr_math.exp(-0.6 * 2.0))
}

// The automatic height reduction (C++ runMonicaIC): before the first crop's
// anthesis log10(T)/DVS_PHr, after it falling linearly to 0 at maturity.
@(test)
test_ic_auto_ph_reduction :: proc(t: ^testing.T) {
	dvs :: 5.791262
	before := mintercropping.Ic_Crop_Info {
		developmental_stage           = 2,
		anthesis_stage                = 4,
		current_total_temperature_sum = 800,
	}
	testing.expect_value(t, mintercropping.ic_auto_ph_reduction(before, dvs), cr_math.log10(800.0) / dvs)
	after := mintercropping.Ic_Crop_Info {
		developmental_stage           = 5,
		anthesis_stage                = 4,
		temperature_sum_at_anthesis   = 1200,
		total_temperature_sum         = 2000,
		current_total_temperature_sum = 2000,
	}
	testing.expect(t, abs(mintercropping.ic_auto_ph_reduction(after, dvs)) < 1e-12, "at maturity the reduction is 0")
	after.current_total_temperature_sum = 1200
	testing.expect_value(t, mintercropping.ic_auto_ph_reduction(after, dvs), cr_math.log10(1200.0) / dvs)
}

// An env with intercrops run on its own (the servers): refused, not silently
// the first crop alone.
@(test)
test_run_monica_refuses_intercrops_alone :: proc(t: ^testing.T) {
	env: run.Env
	append(&env.params.site_params.soil_parameters, msoil_params.Soil_Parameters{})
	defer delete(env.params.site_params.soil_parameters)
	append(&env.intercrops, run.Intercrop{})
	defer delete(env.intercrops)
	out := run.run_monica(&env, context.temp_allocator)
	testing.expect_value(t, len(out.errors), 1)
	if len(out.errors) == 1 {
		testing.expect(t, strings.contains(out.errors[0], "intercropping"), out.errors[0])
	}
}
