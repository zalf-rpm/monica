// Package intercropping: two crops on one field, a research extension of
// MONICA - not part of the calibrated model. Switched on by an intercrop in the
// document (format 2: `intercrops`, docs/intercropping.md), with the crop
// module parameters' intercropping settings.
//
// How far it is tested: the link between the two runs has unit tests
// (tests/intercropping_test.odin); the results are close to the C++ MONICA
// 3's, not identical, by design (see the deviation below;
// tests/check_intercropping.py compares them with tolerances in CI). Whether
// the processes give correct results has not been tested.
//
// The crop knows nothing of this package: it gets procedures to call
// (crop.Crop_Ic_Hooks, made by ic_crop_hooks); the model calls ic_day_start,
// ic_after_crop_step, ic_after_soil_step and the water hand-overs.
//
// Two crops on one field, each simulated by its own
// Monica_Model in its own thread (run_monica_ic, run/run_monica.odin). The two
// runs are the unchanged single-model run; they only meet at the exchange
// points below - the idea of the C++ MONICA 3's Cap'n Proto variant
// (Intercropping::isAsync), in memory instead of over Cap'n Proto
// (docs/intercropping.md).
//
// NOTE(deviation): MONICA 3's intercropping in use was its sequential variant
// (runMonicaIC with isSyncIC): both models stepped one after the other in one
// thread, the first seeing the second crop's height and LAI of yesterday, the
// second the first's of today. Here both see the other's of today. The
// exchange points:
//
// 1. the crop exchange, once a day: each side sends its crop's height and LAI
//    (right after canopy_growth in crop_module_step; at dev stage 0, and
//    without a crop in monica_model_step) and gets the other's - a
//    rendezvous, so the results don't depend on how the threads are
//    scheduled;
// 2. with sequential water use, the soil moisture: A takes over B's moisture
//    of yesterday at the start of its day (before the worksteps, as the C++),
//    B takes over A's of today right after the crop exchange - A needs
//    nothing more from B that day, so B can wait for A's whole day there.
//    The C++ took it over before B's whole step; so here only what B's crop
//    step does before the exchange (the oxygen deficiency stress) sees B's
//    moisture of the morning, its water and N uptake and root growth see A's
//    of today, as in the C++. One soil, as in the C++.
// 3. NOTE(deviation): with shared water use (use_shared_water_use, Odin only,
//    instead of 2) one water balance for both crops. Both runs' soils start
//    the day with the same water, so both crops compute their transpiration
//    from the same moisture. B sends its crop's transpiration per layer
//    (ic_post_water_claims, at the start of its general step); A's soil
//    moisture step takes both crops' as committed claims (soil_water_apply:
//    cut by the same factor if together they exceed the water there) and
//    sends the result (ic_post_shared_water): the moisture, the water fluxes
//    and B's actual transpiration, which B takes over after its own soil
//    moisture step (ic_take_shared_water), before its N processes. The
//    canopy side stays A's: interception and soil evaporation with A's crop
//    (B gets no rain, as with 2); B's own water step runs, but its result is
//    replaced - so B's worksteps that add water (irrigation) are lost.
package intercropping

import "base:intrinsics"
import "base:runtime"
import "core:sync"
import "../../../support/cr_math"
import p "../../params"
import "../crop"
import "../shared"
import "../soil"

// A: the document's main crop (its rotation and output), B: the intercrop.
Ic_Side :: enum u8 {
	A,
	B,
}

ic_other_side :: proc(s: Ic_Side) -> Ic_Side {
	return s == .A ? .B : .A
}

// What one side tells the other once a day.
Ic_Crop_Info :: struct {
	day:         int, // the run's day (0: the first), to catch a protocol error
	has_crop:    bool,
	crop_height: f64 `unit:"m"`,
	lai:         f64 `unit:"m2 m-2"`,
	// A's crop at the start of its day, for B's automatic height reduction
	// (use_auto_ph_reduction; the C++ computed it in the run loop, before the
	// steps)
	developmental_stage:           int,
	anthesis_stage:                int,
	current_total_temperature_sum: f64 `unit:"°C d"`,
	temperature_sum_at_anthesis:   f64 `unit:"°C d"`,
	total_temperature_sum:         f64 `unit:"°C d"`,
	// B -> A: the height reduction B computed on its crop's first day
	has_ph_reduction: bool,
	ph_reduction:     f64 `unit:"0-1"`,
}

// How long a side waiting for the other one spins before it sleeps on the
// condition variable: the other run is mostly only microseconds away, and
// waking a sleeping thread takes longer than that (sim-min-ic: 204 ms
// without, 123 ms with). About 0.1-0.5 ms, depending on the CPU's pause.
IC_SPIN :: 4000

// Shared by the two sides (one per intercropping run).
Ic_Link :: struct {
	mutex:        sync.Mutex,
	cond:         sync.Cond,
	// the crop exchange: a rendezvous. The slots alternate by round, so that a
	// side already in the next round can't overwrite what the other hasn't
	// read yet (it can't get further: the next round needs the other side).
	slots:        [2][Ic_Side]Ic_Crop_Info,
	arrived:      int,
	round:        int,
	// the soil moisture hand-overs: each side's moisture per layer after its
	// soil step, and the day it is of (-1: none yet)
	moisture:     [Ic_Side][dynamic]f64,
	moisture_day: [Ic_Side]int,
	// shared water use: B's transpiration claims per layer of the day
	// (B -> A), and A's water after its soil moisture step (A -> B)
	claims:              [dynamic]f64,
	claims_day:          int,
	shared_moisture:     [dynamic]f64,
	shared_water_flux:   [dynamic]f64,
	shared_b_transpiration: [dynamic]f64,
	shared_flux_at_lower_boundary: f64,
	shared_day:          int,
	// a side that has finished (or stopped) doesn't come anymore: the other
	// one doesn't wait for it
	closed:       [Ic_Side]bool,
	// for the moisture arrays (used under the mutex only)
	allocator:    runtime.Allocator,
}

make_ic_link :: proc(allocator := context.allocator) -> ^Ic_Link {
	l := new(Ic_Link, allocator)
	l.allocator = allocator
	l.moisture_day = {.A = -1, .B = -1}
	for s in Ic_Side {
		l.moisture[s] = make([dynamic]f64, allocator)
	}
	l.claims_day = -1
	l.shared_day = -1
	l.claims = make([dynamic]f64, allocator)
	l.shared_moisture = make([dynamic]f64, allocator)
	l.shared_water_flux = make([dynamic]f64, allocator)
	l.shared_b_transpiration = make([dynamic]f64, allocator)
	return l
}

destroy_ic_link :: proc(l: ^Ic_Link) {
	for s in Ic_Side {
		delete(l.moisture[s])
	}
	delete(l.claims)
	delete(l.shared_moisture)
	delete(l.shared_water_flux)
	delete(l.shared_b_transpiration)
	free(l, l.allocator)
}

// One side's end of the link; the model has it (Monica_Model.intercropping)
// and gives it to each crop it sows (Crop_Module.intercropping).
Ic_Endpoint :: struct {
	link:                 ^Ic_Link,
	side:                 Ic_Side,
	use_sequential_water_use: bool,
	use_two_way_sync:     bool,
	use_shared_water_use: bool,
	// A: B's transpiration claims of today (ic_take_water_claims)
	other_claims:         [dynamic]f64,
	day:                  int, // today, set by ic_day_start
	exchanged:            bool, // today's crop exchange done
	// the model's crop module parameters (each model has its own copy): the
	// height reduction the automatic one sets, as the C++ set it in both
	// models' crop parameters
	crop_mod_params:      ^p.Crop_Module_Parameters,
	// the model's soil column: the moisture hand-overs
	soil_column:          ^shared.Soil_Column,
	// B: the height reduction it computed, to send to A with the next exchange
	has_ph_reduction_for_a: bool,
	ph_reduction_for_a:   f64,
	// A: its crop at the start of its day (ic_crop_day_start)
	day_start:            Ic_Crop_Info,
}

// crop_mod_params, soil_column: the model's (Monica_Model.crop_mod_params,
// soil_column)
make_ic_endpoint :: proc(
	link: ^Ic_Link,
	side: Ic_Side,
	crop_mod_params: ^p.Crop_Module_Parameters,
	soil_column: ^shared.Soil_Column,
	allocator := context.allocator,
) -> ^Ic_Endpoint {
	ep := new(Ic_Endpoint, allocator)
	ep.link = link
	ep.side = side
	ep.crop_mod_params = crop_mod_params
	ep.soil_column = soil_column
	ep.use_shared_water_use = crop_mod_params.use_shared_water_use
	// shared water use replaces the sequential one
	ep.use_sequential_water_use =
		crop_mod_params.use_sequential_water_use && !ep.use_shared_water_use
	ep.use_two_way_sync = crop_mod_params.use_two_way_sync
	ep.other_claims = make([dynamic]f64, allocator)
	return ep
}

// This side has finished (or stopped early): the other side gets no crop from
// now on and doesn't wait for moisture.
ic_close :: proc(l: ^Ic_Link, side: Ic_Side) {
	sync.mutex_lock(&l.mutex)
	defer sync.mutex_unlock(&l.mutex)
	sync.atomic_store(&l.closed[side], true)
	sync.cond_broadcast(&l.cond)
}

// The crop exchange: sends own, waits for the other side's of the same day.
// ok false: the other side has finished (no crop from it).
ic_exchange :: proc(ep: ^Ic_Endpoint, own: Ic_Crop_Info) -> (other: Ic_Crop_Info, ok: bool) {
	l := ep.link
	other_side := ic_other_side(ep.side)
	sync.mutex_lock(&l.mutex)
	defer sync.mutex_unlock(&l.mutex)
	if l.closed[other_side] {
		return {}, false
	}
	round := l.round
	l.slots[round & 1][ep.side] = own
	l.arrived += 1
	if l.arrived == 2 {
		l.arrived = 0
		sync.atomic_store(&l.round, round + 1)
		sync.cond_broadcast(&l.cond)
	} else {
		sync.mutex_unlock(&l.mutex)
		for _ in 0 ..< IC_SPIN {
			if sync.atomic_load(&l.round) != round || sync.atomic_load(&l.closed[other_side]) {
				break
			}
			intrinsics.cpu_relax()
		}
		sync.mutex_lock(&l.mutex)
		for l.round == round && !l.closed[other_side] {
			sync.cond_wait(&l.cond, &l.mutex)
		}
		if l.round == round {
			// the other side has finished without coming
			l.arrived -= 1
			return {}, false
		}
	}
	other = l.slots[round & 1][other_side]
	assert(other.day == own.day, "intercropping: the two crops' exchanges are of different days")
	return other, true
}

// Sequential water use: this side's moisture after its soil step today, for
// the other side.
ic_post_moisture :: proc(ep: ^Ic_Endpoint, sc: ^shared.Soil_Column) {
	l := ep.link
	sync.mutex_lock(&l.mutex)
	defer sync.mutex_unlock(&l.mutex)
	m := &l.moisture[ep.side]
	resize(m, len(sc.layers))
	for layer, i in sc.layers {
		m[i] = layer.moisture
	}
	sync.atomic_store(&l.moisture_day[ep.side], ep.day)
	sync.cond_broadcast(&l.cond)
}

// Sequential water use: takes over the other side's moisture of `day` (waits
// for it). false: the other side has finished, nothing taken over.
ic_take_moisture :: proc(ep: ^Ic_Endpoint, sc: ^shared.Soil_Column, day: int) -> bool {
	l := ep.link
	other_side := ic_other_side(ep.side)
	for _ in 0 ..< IC_SPIN {
		if sync.atomic_load(&l.moisture_day[other_side]) >= day || sync.atomic_load(&l.closed[other_side]) {
			break
		}
		intrinsics.cpu_relax()
	}
	sync.mutex_lock(&l.mutex)
	defer sync.mutex_unlock(&l.mutex)
	for l.moisture_day[other_side] < day && !l.closed[other_side] {
		sync.cond_wait(&l.cond, &l.mutex)
	}
	if l.moisture_day[other_side] != day {
		return false
	}
	m := l.moisture[other_side]
	assert(len(m) == len(sc.layers), "intercropping: the two soil columns have different numbers of layers")
	for &layer, i in sc.layers {
		layer.moisture = m[i]
	}
	return true
}

// Waits (under l.mutex) until the other side has posted `day` at *posted_day
// or has finished; true: posted.
@(private = "file")
ic_wait_for_day :: proc(l: ^Ic_Link, other_side: Ic_Side, posted_day: ^int, day: int) -> bool {
	for _ in 0 ..< IC_SPIN {
		if sync.atomic_load(posted_day) >= day || sync.atomic_load(&l.closed[other_side]) {
			break
		}
		intrinsics.cpu_relax()
	}
	sync.mutex_lock(&l.mutex)
	for posted_day^ < day && !l.closed[other_side] {
		sync.cond_wait(&l.cond, &l.mutex)
	}
	return posted_day^ == day
}

// Shared water use, B: its crop's transpiration per layer today as A's soil
// takes it (the crop's when it is there, not being cleared and emerged -
// soil_moisture_step's condition - else none).
ic_post_water_claims :: proc(ep: ^Ic_Endpoint, crop: shared.Crop_To_Soil, number_of_layers: int) {
	l := ep.link
	sync.mutex_lock(&l.mutex)
	defer sync.mutex_unlock(&l.mutex)
	resize(&l.claims, number_of_layers)
	takes := crop.has_crop && !crop.being_cleared && crop.developmental_stage > 0
	for i in 0 ..< number_of_layers {
		l.claims[i] = takes && i < len(crop.transpiration) ? crop.transpiration[i] : 0.0
	}
	sync.atomic_store(&l.claims_day, ep.day)
	sync.cond_broadcast(&l.cond)
}

// Shared water use, A: B's transpiration claims of today (none if B has
// finished), for its soil moisture step.
ic_take_water_claims :: proc(ep: ^Ic_Endpoint, number_of_layers: int) -> []f64 {
	l := ep.link
	resize(&ep.other_claims, number_of_layers)
	posted := ic_wait_for_day(l, .B, &l.claims_day, ep.day)
	defer sync.mutex_unlock(&l.mutex)
	for i in 0 ..< number_of_layers {
		ep.other_claims[i] = posted && i < len(l.claims) ? l.claims[i] : 0.0
	}
	return ep.other_claims[:]
}

// Shared water use, A: the water after its soil moisture step, for B.
ic_post_shared_water :: proc(ep: ^Ic_Endpoint, sm: ^soil.Soil_Moisture) {
	l := ep.link
	sc := sm.soil_column
	sync.mutex_lock(&l.mutex)
	defer sync.mutex_unlock(&l.mutex)
	n := len(sc.layers)
	resize(&l.shared_moisture, n)
	resize(&l.shared_water_flux, n)
	resize(&l.shared_b_transpiration, n)
	for layer, i in sc.layers {
		l.shared_moisture[i] = layer.moisture
		l.shared_water_flux[i] = layer.water_flux
		l.shared_b_transpiration[i] = i < len(sm.shared_transpiration) ? sm.shared_transpiration[i] : 0.0
	}
	l.shared_flux_at_lower_boundary = sc.flux_at_lower_boundary
	sync.atomic_store(&l.shared_day, ep.day)
	sync.cond_broadcast(&l.cond)
}

// Shared water use, B: takes over A's water of today after its own soil
// moisture step (its own result is replaced), and its crop's actual
// transpiration. false: A has finished, B keeps its own.
ic_take_shared_water :: proc(ep: ^Ic_Endpoint, sm: ^soil.Soil_Moisture) -> bool {
	l := ep.link
	sc := sm.soil_column
	posted := ic_wait_for_day(l, .A, &l.shared_day, ep.day)
	defer sync.mutex_unlock(&l.mutex)
	if !posted {
		return false
	}
	assert(len(l.shared_moisture) == len(sc.layers), "intercropping: the two soil columns have different numbers of layers")
	// B's soil reports its crop's actual transpiration; the evaporation is
	// A's soil's
	sm.actual_transpiration = 0.0
	sm.actual_evaporation = 0.0
	for &layer, i in sc.layers {
		layer.moisture = l.shared_moisture[i]
		layer.water_flux = l.shared_water_flux[i]
		if i < len(sm.transpiration) {
			sm.transpiration[i] = l.shared_b_transpiration[i]
			sm.evaporation[i] = 0.0
			sm.evapotranspiration[i] = sm.transpiration[i]
			sm.actual_transpiration += sm.transpiration[i]
		}
	}
	sm.actual_evapotranspiration = sm.actual_transpiration
	sc.flux_at_lower_boundary = l.shared_flux_at_lower_boundary
	return true
}

// The start of the model's day (run loop, after daily_reset, before the
// worksteps). C++ runMonicaIC: monica takes over monica2's moisture of
// yesterday (twoWaySync && sequentialWaterUse).
ic_day_start :: proc(ep: ^Ic_Endpoint, day: int) {
	ep.day = day
	ep.exchanged = false
	if ep.side == .A && ep.use_two_way_sync && ep.use_sequential_water_use && day > 0 {
		ic_take_moisture(ep, ep.soil_column, day - 1)
	}
}

// After the crop step, before the soil step (monica_model_step): the day's
// crop exchange if the crop didn't do it (no crop, a crop cleared today).
ic_after_crop_step :: proc(ep: ^Ic_Endpoint) {
	if !ep.exchanged {
		// C++ MonicaModel::step, Intercropping-async branch: "tell other side
		// that there is currently no crop"
		ic_crop_exchange(ep, nil)
	}
}

// After the soil step (monica_model_step): the moisture for the other side.
ic_after_soil_step :: proc(ep: ^Ic_Endpoint) {
	if ep.use_sequential_water_use {
		ic_post_moisture(ep, ep.soil_column)
	}
}

// The crop's hooks (Crop_Ic_Hooks) to this side's end of the link; zero
// without intercropping (ep nil).
ic_crop_hooks :: proc(ep: ^Ic_Endpoint) -> crop.Crop_Ic_Hooks {
	if ep == nil {
		return {}
	}
	day_start :: proc(endpoint: rawptr, cm: ^crop.Crop_Module) {
		ic_crop_day_start((^Ic_Endpoint)(endpoint), cm)
	}
	exchange :: proc(endpoint: rawptr, cm: ^crop.Crop_Module) {
		ic_crop_exchange((^Ic_Endpoint)(endpoint), cm)
	}
	return {endpoint = ep, is_second_crop = ep.side == .B, day_start = day_start, exchange = exchange}
}

// A's crop at the start of its day (crop_module_step, before anything
// changes it): what B's automatic height reduction reads, as the C++ read
// monica's crop in the run loop before the steps.
ic_crop_day_start :: proc(ep: ^Ic_Endpoint, cm: ^crop.Crop_Module) {
	if ep.side != .A {
		return
	}
	_, anthesis_stage := crop.anthesis_between_stages(cm)
	ep.day_start = Ic_Crop_Info {
		developmental_stage           = cm.developmental_stage,
		anthesis_stage                = anthesis_stage,
		current_total_temperature_sum = cm.current_total_temperature_sum,
		temperature_sum_at_anthesis   = crop.sum_stage_temperature_sums(cm, 0, anthesis_stage),
		total_temperature_sum         = crop.sum_stage_temperature_sums(cm, 0, -1),
	}
}

// The day's crop exchange (cm nil: no crop today): sends this side's crop,
// stores the other's in the crop (C++: setOtherCropHeightAndLAIt / icSendRcv)
// and handles the automatic height reduction.
ic_crop_exchange :: proc(ep: ^Ic_Endpoint, cm: ^crop.Crop_Module) {
	if ep.exchanged {
		return
	}
	ep.exchanged = true

	own := Ic_Crop_Info {
		day = ep.day,
	}
	if cm != nil {
		own.has_crop = true
		own.crop_height = cm.crop_height
		own.lai = cm.leaf_area_index
		if ep.side == .A {
			own.developmental_stage = ep.day_start.developmental_stage
			own.anthesis_stage = ep.day_start.anthesis_stage
			own.current_total_temperature_sum = ep.day_start.current_total_temperature_sum
			own.temperature_sum_at_anthesis = ep.day_start.temperature_sum_at_anthesis
			own.total_temperature_sum = ep.day_start.total_temperature_sum
		}
	}
	if ep.side == .B && ep.has_ph_reduction_for_a {
		own.has_ph_reduction = true
		own.ph_reduction = ep.ph_reduction_for_a
		ep.has_ph_reduction_for_a = false
	}

	other, ok := ic_exchange(ep, own)

	// B takes over A's moisture of today (C++ runMonicaIC: before monica2's
	// step, sequentialWaterUse): A needs nothing more from B today
	if ep.side == .B && ep.use_sequential_water_use {
		ic_take_moisture(ep, ep.soil_column, ep.day)
	}

	if cm != nil {
		// C++: setOtherCropHeightAndLAIt(-1, -1) without the other crop
		if ok && other.has_crop {
			crop.set_other_crop_height_and_lait(cm, other.crop_height, other.lai)
		} else {
			crop.set_other_crop_height_and_lait(cm, -1, -1)
		}
	}
	if !ok {
		return
	}

	// A: the height reduction B computed (the C++ set it in both models)
	if ep.side == .A && other.has_ph_reduction {
		ep.crop_mod_params.intercropping_ph_reduction = other.ph_reduction
	}

	// B, on its crop's first day: the automatic height reduction from A's crop
	// (C++ runMonicaIC: on monica2's Sowing day, if monica has a crop)
	if ep.side == .B &&
	   cm != nil &&
	   cm.no_of_crop_steps == 0 &&
	   ep.crop_mod_params.intercropping_auto_ph_reduction &&
	   other.has_crop {
		ph_reduction := ic_auto_ph_reduction(other, ep.crop_mod_params.intercropping_dvs_ph_reduction)
		ep.crop_mod_params.intercropping_ph_reduction = ph_reduction
		ep.has_ph_reduction_for_a = true
		ep.ph_reduction_for_a = ph_reduction
	}
}

// C++ runMonicaIC: the automatic plant height reduction from the first crop
// (a: its crop at the start of the day). Crop 1 (wheat) not yet at anthesis:
// the first part of the curve.
ic_auto_ph_reduction :: proc(a: Ic_Crop_Info, dvs_phr: f64) -> f64 {
	if a.developmental_stage < a.anthesis_stage {
		return cr_math.log10(a.current_total_temperature_sum) / dvs_phr
	}
	temp_sum_at_anthesis := a.temperature_sum_at_anthesis
	tot_temp_sum := a.total_temperature_sum
	return(
		(cr_math.log10(temp_sum_at_anthesis) / dvs_phr) -
		(cr_math.log10(temp_sum_at_anthesis) / dvs_phr / (tot_temp_sum - temp_sum_at_anthesis) *
				(a.current_total_temperature_sum - temp_sum_at_anthesis)) \
	)
}
