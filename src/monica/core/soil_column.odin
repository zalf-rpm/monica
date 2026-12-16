// Port of soilcolumn.{h,cpp} of the C++ MONICA 3:
// AOM_Properties, SoilLayer, SoilColumn, makeSoilLayer, makeSoilColumn (the
// Soil::SoilPMs overload; the Cap'n Proto Reader overload is dropped, like
// every capnp deserialize/serialize in this port), the soillayer:: resolved
// getters, and the handful of soilcolumn:: getters that don't depend on a
// running CropModule/worksteps; further below the mutators the worksteps
// and MonicaModel call - applyMineralFertiliser*, applyIrrigation*,
// applyTillage, the delayed-N-min machinery, clearTopDressingParams,
// deleteAOMPool. The C++'s `cropModule` field and
// putCrop/removeCrop are not ported: the soil reads the crop through
// Crop_To_Soil and Irrigation_Crop_Window (crop_to_soil.odin).
package core

import "../../support/cr_math"
import tl "../../support/tools"
import p "../params"
import "../soil"
import libc "core:c/libc"

// C++: struct monica::AOM_Properties
Aom_Properties :: struct {
	aom_slow:                                f64 `unit:"kgC m-3"`, // C in slowly decomposing AOM pool
	aom_fast:                                f64 `unit:"kgC m-3"`, // C in rapidly decomposing AOM pool
	aom_slow_decomposition_rate_to_smb_slow: f64 `unit:"kgC m-3 d-1" unit_guess:"high"`,
	aom_slow_decomposition_rate_to_smb_fast: f64 `unit:"kgC m-3 d-1" unit_guess:"high"`,
	aom_fast_decomposition_rate_to_smb_slow: f64 `unit:"kgC m-3 d-1" unit_guess:"low"`,
	aom_fast_decomposition_rate_to_smb_fast: f64 `unit:"kgC m-3 d-1" unit_guess:"high"`,
	aom_slow_decomposition_coeff:            f64 `unit:"d-1" unit_guess:"high"`,
	aom_fast_decomposition_coeff:            f64 `unit:"d-1" unit_guess:"high"`,
	aom_slow_decomposition_coeff_standard:   f64 `unit:"d-1" unit_guess:"high"`,
	aom_fast_decomposition_coeff_standard:   f64 `unit:"d-1" unit_guess:"high"`,
	part_aom_slow_to_smb_slow:               f64 `unit:"0-1" unit_guess:"high"`,
	part_aom_slow_to_smb_fast:               f64 `unit:"0-1" unit_guess:"high"`,
	cn_ratio_aom_slow:                       f64 `unit:"1"`,
	cn_ratio_aom_fast:                       f64 `unit:"1"`,
	days_after_application:                  int `unit:"d" unit_guess:"high"`,
	aom_dry_matter_content:                  f64 `unit:"kgDM kgFM-1" unit_guess:"high"`,
	aom_nh4_content:                         f64 `unit:"kgN kgDM-1" unit_guess:"high"`,
	aom_slow_delta:                          f64 `unit:"kgC m-3" unit_guess:"high"`,
	aom_fast_delta:                          f64 `unit:"kgC m-3" unit_guess:"high"`,
	incorporation:                           bool,
	no_volatilization:                       bool,
}

// C++ in-class initialisers
make_aom_properties :: proc() -> Aom_Properties {
	return Aom_Properties {
		aom_slow_decomposition_coeff_standard = 1.0,
		aom_fast_decomposition_coeff_standard = 1.0,
		cn_ratio_aom_slow = 1.0,
		cn_ratio_aom_fast = 1.0,
		no_volatilization = true,
	}
}

// C++: struct monica::SoilLayer (formerly composed via `Soil::SoilParameters
// sps;`, flattened directly - see the C++ comment at soilcolumn.h:139)
// The fields are grouped by the component that writes them during the day
// (plan B4); `using` keeps `layer.nh4` etc. and the output paths unchanged.
// Tillage (apply_tillage) mixes the top layers' pools, moisture and temperature.
Soil_Layer :: struct {
	using properties: Soil_Layer_Properties,
	using water:      Soil_Layer_Water,
	temperature:      f64 `unit:"°C"`, // soil temperature
	using mineral_n:  Soil_Layer_Mineral_N,
	using organic:    Soil_Layer_Organic,
}

// Texture and hydraulics, set up from the soil profile and constant
// during the run.
Soil_Layer_Properties :: struct {
	thickness:               f64 `unit:"m"`,
	sand:                    f64 `unit:"kg kg-1"`,
	clay:                    f64 `unit:"kg kg-1"`,
	ph:                      f64 `unit:"1"`,
	stone_content:           f64 `unit:"m3 m-3"`,
	lambda:                  f64 `unit:"1"`,
	field_capacity:          f64 `unit:"m3 m-3"`,
	pore_volume:             f64 `unit:"m3 m-3"`,
	permanent_wilting_point: f64 `unit:"m3 m-3"`,
	ka5_texture_class:       string,
	cn_ratio:                f64 `unit:"1" unit_guess:"high"`,
	// Raw/override values; -1 means "unset" and the resolved value has to be
	// computed via the corresponding soil_xyz() proc below.
	raw_density:             f64 `unit:"kg m-3"`,
	bulk_density:            f64 `unit:"kg m-3"`,
	organic_matter:          f64 `unit:"kg kg-1"`,
}

// The water balance (soil_moisture.odin; frozen: the frost component).
Soil_Layer_Water :: struct {
	moisture:   f64 `unit:"m3 m-3"`,
	water_flux: f64 `unit:"mm"`, // water flux at the upper boundary [l m-2]
	frozen:     bool,
}

// Mineral N, changed through the mineral N owner (soil_mineral_n.odin), by
// transport and by fertilisation.
Soil_Layer_Mineral_N :: struct {
	urea: f64 `unit:"kgN m-3"`,
	nh4:  f64 `unit:"kgN m-3"`,
	no2:  f64 `unit:"kgN m-3"`,
	no3:  f64 `unit:"kgN m-3"`,
}

// The organic pools (soil_organic.odin, soil_organic_matter.odin); organic_carbon
// is the soil profile's value at the start and the pools' sum later.
Soil_Layer_Organic :: struct {
	aom_pool:       [dynamic]Aom_Properties,
	som_slow:       f64 `unit:"kgC m-3"`,
	som_fast:       f64 `unit:"kgC m-3"`,
	smb_slow:       f64 `unit:"kgC m-3"`,
	smb_fast:       f64 `unit:"kgC m-3"`,
	organic_carbon: f64 `unit:"kg kg-1"`,
}

// C++ in-class initialisers
// Water in a layer: an amount [mm] (l m-2) as a share of the layer's volume
// [m3 m-3], and back.
mm_to_moisture :: #force_inline proc "contextless" (mm, thickness: f64) -> f64 {
	return mm / 1000.0 / thickness
}

moisture_to_mm :: #force_inline proc "contextless" (moisture, thickness: f64) -> f64 {
	return moisture * thickness * 1000.0
}

make_default_soil_layer :: proc(allocator := context.allocator) -> Soil_Layer {
	return Soil_Layer {
		thickness = 0.1,
		nh4 = 0.0001,
		no2 = 0.001,
		no3 = 0.0001,
		sand = -1.0,
		clay = -1.0,
		ph = 6.9,
		lambda = -1.0,
		field_capacity = -1.0,
		pore_volume = -1.0,
		permanent_wilting_point = -1.0,
		cn_ratio = 10.0,
		raw_density = -1.0,
		bulk_density = -1.0,
		organic_carbon = -1.0,
		organic_matter = -1.0,
		moisture = 0.25,
	}
}

// C++: SoilLayer monica::makeSoilLayer(double layer_thickness, const
//        SoilParameters& sps)
//
// NOTE: no2 is NOT set from sps here (SoilParameters has no matching
// field) - it keeps make_default_soil_layer's 0.001 in-class default, exactly
// like the C++ (which default-constructs `SoilLayer sl;` and never touches
// sl.no2 in this function body).
make_soil_layer :: proc(layer_thickness: f64, sps: ^soil.Soil_Parameters) -> Soil_Layer {
	sl := make_default_soil_layer()
	sl.thickness = layer_thickness
	sl.nh4 = sps.nh4
	sl.no3 = sps.no3
	sl.sand = sps.sand
	sl.clay = sps.clay
	sl.ph = sps.ph
	sl.stone_content = sps.stone_content
	sl.lambda = sps.lambda
	sl.field_capacity = sps.field_capacity
	sl.pore_volume = sps.pore_volume
	sl.permanent_wilting_point = sps.permanent_wilting_point
	sl.ka5_texture_class = sps.ka5_texture_class
	sl.cn_ratio = sps.cn_ratio
	sl.raw_density = sps.raw_density
	sl.bulk_density = sps.bulk_density
	sl.organic_carbon = sps.organic_carbon
	sl.organic_matter = sps.organic_matter
	sl.moisture = sps.field_capacity * sps.initial_moisture_of_fc
	return sl
}

// C++: double soillayer::soilMoisturePF(const SoilLayer*)
//
// Soil layer's moisture content, expressed as the common logarithm of the
// matric head in cm water column (Van Genuchten / Vereecken 1989).
soil_moisture_pf :: proc(sl: ^Soil_Layer) -> f64 {
	ps := soil.calc_van_genuchten_vereecken_params(
		sl.permanent_wilting_point,
		sl.pore_volume,
		sl.sand,
		sl.clay,
		soil_bulk_density(sl),
		soil_organic_carbon(sl),
	)

	sm := sl.moisture
	matric_head: f64
	if sm <= ps.theta_r {
		matric_head = 5.0e7
	} else {
		// cr_math, not core:math or libc: this nested pow(pow(...)-1,...) chain
		// is where the port first diverged from the C++ (last 2 ULP on the
		// Hohenfinow2 fixture) - core:math and each platform's libm
		// round differently. cr_math is correctly rounded, and the C++ calls
		// the same library. See CONVENTIONS.md §1.
		matric_head =
			(1.0 / ps.alpha) *
			cr_math.pow(
				cr_math.pow((ps.theta_s - ps.theta_r) / (sm - ps.theta_r), 1 / ps.m) - 1,
				1 / ps.n,
			)
	}
	pf := cr_math.log10(matric_head)

	// set to a "small" number when the moisture is close to saturation
	// (matric_head < 1 -> log10(matric_head) < 0)
	return pf < 0.0 ? 5.0e-7 : pf
}

// C++: double soillayer::soilNmin(const SoilLayer*) - soil mineral N content [kg m-3]
soil_nmin :: proc(sl: ^Soil_Layer) -> f64 {
	return sl.no3 + sl.no2 + sl.nh4
}

// C++: double soillayer::soilSiltContent(const SoilLayer*) - (Schluff)
soil_silt_content :: proc(sl: ^Soil_Layer) -> f64 {
	return 1.0 - sl.sand - sl.clay
}

// C++: double soillayer::soilRawDensity(const SoilLayer*)
soil_raw_density :: proc(sl: ^Soil_Layer) -> f64 {
	if sl.raw_density < 0 {
		return ((sl.bulk_density / 1000.0) - (0.009 * 100.0 * sl.clay)) * 1000.0
	}
	return sl.raw_density
}

// C++: double soillayer::soilBulkDensity(const SoilLayer*)
soil_bulk_density :: proc(sl: ^Soil_Layer) -> f64 {
	if sl.bulk_density < 0 {
		return ((sl.raw_density / 1000.0) + (0.009 * 100.0 * sl.clay)) * 1000.0
	}
	return sl.bulk_density
}

// C++: double soillayer::soilOrganicCarbon(const SoilLayer*)
soil_organic_carbon :: proc(sl: ^Soil_Layer) -> f64 {
	if sl.organic_carbon < 0 {
		return sl.organic_matter * soil.SOM_TO_C
	}
	return sl.organic_carbon
}

// C++: double soillayer::soilOrganicMatter(const SoilLayer*)
soil_organic_matter :: proc(sl: ^Soil_Layer) -> f64 {
	if sl.organic_matter < 0 {
		return sl.organic_carbon / soil.SOM_TO_C
	}
	return sl.organic_matter
}

// C++: struct monica::SoilColumn::DelayedNMinApplicationParams
Delayed_N_Min_Application_Params :: struct {
	fertilizer:                 p.Mineral_Fertilizer_Parameters,
	sampling_depth:             f64 `unit:"m" unit_guess:"high"`,
	crop_n_target:              f64 `unit:"kgN ha-1" unit_guess:"high"`,
	crop_n_target_30:           f64 `unit:"kgN ha-1" unit_guess:"high"`,
	fertilizer_min_application: f64 `unit:"kgN ha-1" unit_guess:"high"`,
	fertilizer_max_application: f64 `unit:"kgN ha-1" unit_guess:"high"`,
	top_dressing_delay:         int `unit:"d" unit_guess:"high"`,
}

// C++: struct monica::SoilColumn
Soil_Column :: struct {
	layers:                [dynamic]Soil_Layer,
	surface_water_storage: f64 `unit:"mm"`,
	// vs_InterceptionStorage:    f64, // [mm]
	groundwater_table_layer:    int `unit:"layer#" unit_guess:"high"`,
	flux_at_lower_boundary:     f64 `unit:"mm"`,
	crop_n_uptake:              f64 `unit:"kgN m-2"`,
	surface_temperature:        f64 `unit:"°C"`,
	snow_depth:                 f64 `unit:"mm" unit_guess:"high"`,
	max_mineralization_depth:   f64 `unit:"m" unit_guess:"high"`,
	number_of_organic_layers:   int `unit:"layer#" unit_guess:"high"`,
	top_dressing:               f64 `unit:"kgN ha-1" unit_guess:"high"`,
	top_dressing_fertilizer:    p.Mineral_Fertilizer_Parameters,
	top_dressing_delay:         int `unit:"d" unit_guess:"high"`,
	delayed_n_min_applications: [dynamic]Delayed_N_Min_Application_Params,
}

// C++ in-class initialisers
make_default_soil_column :: proc(allocator := context.allocator) -> Soil_Column {
	sc: Soil_Column
	sc.layers = make([dynamic]Soil_Layer, 0, allocator)
	sc.max_mineralization_depth = 0.4
	return sc
}

// C++: kj::Own<SoilColumn> monica::makeSoilColumn(double layerThickness,
//        double maxMineralisationDepth, const Soil::SoilPMs& soilParams)
//
// Returns by value rather than a heap-owned pointer (kj::Own<T>); the
// caller (make_monica_model) stores it in Monica_Model, which owns it.
make_soil_column :: proc(
	layer_thickness: f64,
	max_mineralisation_depth: f64,
	soil_params: []soil.Soil_Parameters,
	allocator := context.allocator,
) -> Soil_Column {
	sc := make_default_soil_column(allocator)
	sc.max_mineralization_depth = max_mineralisation_depth
	for sp_in in soil_params {
		sp := sp_in
		append(&sc.layers, make_soil_layer(layer_thickness, &sp))
	}
	sc.number_of_organic_layers = calculate_number_of_organic_layers(&sc)
	return sc
}

// C++: int monica::soilcolumn::calculateNumberOfOrganicLayers(const SoilColumn*)
//
// Number of organic layers, usually the number of layers in the first
// max_mineralisation_depth of soil.
calculate_number_of_organic_layers :: proc(sc: ^Soil_Column) -> int {
	lsum := 0.0
	count := 0
	for i := 0; i < len(sc.layers); i += 1 {
		count += 1
		lsum += sc.layers[i].thickness
		if lsum >= sc.max_mineralization_depth {
			break
		}
	}
	return count
}

// C++: inline size_t monica::soilcolumn::numberOfLayers(const SoilColumn*)
number_of_layers :: proc(sc: ^Soil_Column) -> int {
	return len(sc.layers)
}

// C++: inline size_t monica::soilcolumn::numberOfOrganicLayers(const SoilColumn*)
number_of_organic_layers :: proc(sc: ^Soil_Column) -> int {
	return sc.number_of_organic_layers
}

// C++: inline double monica::soilcolumn::layerThickness(const SoilColumn*)
//
// By definition all layers have the same size, so only the first layer's
// thickness is returned.
soil_column_layer_thickness :: proc(sc: ^Soil_Column) -> f64 {
	return sc.layers[0].thickness
}

// C++: inline double monica::soilcolumn::dailyCropNUptake(const SoilColumn*)
// [kg N ha-1 d-1]
daily_crop_n_uptake :: proc(sc: ^Soil_Column) -> f64 {
	return sc.crop_n_uptake * 10000.0
}

// C++: size_t monica::soilcolumn::getLayerNumberForDepth(const SoilColumn*, double)
//
// Index of the layer that lies at the given depth [m].
get_layer_number_for_depth :: proc(sc: ^Soil_Column, depth: f64) -> int {
	layer := 0
	accu_depth := 0.0
	lt := sc.layers[0].thickness
	for i := 0; i < len(sc.layers); i += 1 {
		accu_depth += lt
		if depth <= accu_depth {
			break
		}
		layer += 1
	}
	return layer
}

// C++: double monica::soilcolumn::sumSoilTemperature(const SoilColumn*, int)
//
// Sum of soil temperature over the first `layers` layers.
sum_soil_temperature :: proc(sc: ^Soil_Column, layers: int) -> f64 {
	accu := 0.0
	for i := 0; i < layers; i += 1 {
		accu += sc.layers[i].temperature
	}
	return accu
}

// ---------------------------------------------------------------------------
// Workstep/orchestration-facing SoilColumn mutators.
// ---------------------------------------------------------------------------

// C++: void monica::soilcolumn::clearTopDressingParams(SoilColumn*)
clear_top_dressing_params :: proc(sc: ^Soil_Column) {
	sc.top_dressing = 0.0
	sc.top_dressing_delay = 0
}

// C++: void monica::soilcolumn::deleteAOMPool(SoilColumn*)
//
// Checks the content of each AOM pool; if the sum over all organic layers of
// a given pool is negligible, the pool is dropped from every organic layer's
// vo_AOM_Pool list.
delete_aom_pool :: proc(sc: ^Soil_Column) {
	i_aom_pool := 0
	for i_aom_pool < len(sc.layers[0].aom_pool) {
		sum_aom_slow := 0.0
		sum_aom_fast := 0.0

		for i_layer := 0; i_layer < sc.number_of_organic_layers; i_layer += 1 {
			sum_aom_slow += sc.layers[i_layer].aom_pool[i_aom_pool].aom_slow
			sum_aom_fast += sc.layers[i_layer].aom_pool[i_aom_pool].aom_fast
		}

		if (sum_aom_slow + sum_aom_fast) < 0.00001 {
			for i_layer := 0; i_layer < sc.number_of_organic_layers; i_layer += 1 {
				ordered_remove(&sc.layers[i_layer].aom_pool, i_aom_pool)
			}
		} else {
			i_aom_pool += 1
		}
	}
}

// C++: void monica::soilcolumn::applyMineralFertiliser(SoilColumn*,
//        MineralFertilizerParameters, double)
apply_mineral_fertiliser :: proc(
	sc: ^Soil_Column,
	fp: p.Mineral_Fertilizer_Parameters,
	amount: f64,
	layer := 0, // NOTE(deviation): the C++ always uses the top layer
) {
	l := &sc.layers[layer]
	// [kg N ha-1 -> kg m-3]
	kg_ha_to_kg_m3 := 10000.0 * l.thickness
	l.no3 += amount * fp.no3 / kg_ha_to_kg_m3
	l.nh4 += amount * fp.nh4 / kg_ha_to_kg_m3
	l.urea += amount * fp.urea / kg_ha_to_kg_m3
}

// C++: double monica::soilcolumn::applyMineralFertiliserViaNMinMethod(...)
//
// Parameter order (..., min, max, ...) and conditions as in the original C++
// (SoilColumn::applyMineralFertiliserViaNMinMethod): below the minimum -> no
// fertilisation; above the maximum -> apply the maximum, the rest later as
// top dressing. The C-style refactoring of the C++ this was ported from had
// min and max swapped in both conditions (commit d740453), so it
// never fertilised less than the maximum and capped everything at the
// minimum.
apply_mineral_fertiliser_via_n_min_method :: proc(
	sc: ^Soil_Column,
	fertiliser_partition: p.Mineral_Fertilizer_Parameters,
	sampling_depth: f64,
	crop_n_target_value: f64,
	crop_n_target_value30: f64,
	fertiliser_min_application: f64,
	fertiliser_max_application: f64,
	top_dressing_delay: int,
) -> f64 {
	if sc.layers[0].moisture > sc.layers[0].field_capacity {
		append(
			&sc.delayed_n_min_applications,
			Delayed_N_Min_Application_Params {
				fertilizer = fertiliser_partition,
				sampling_depth = sampling_depth,
				crop_n_target = crop_n_target_value,
				crop_n_target_30 = crop_n_target_value30,
				fertilizer_min_application = fertiliser_min_application,
				fertilizer_max_application = fertiliser_max_application,
				top_dressing_delay = top_dressing_delay,
			},
		)
		return 0.0
	}

	layer30cm := get_layer_number_for_depth(sc, 0.3)
	layer_sampling_depth := get_layer_number_for_depth(sc, sampling_depth)

	soil_no3_sum := 0.0
	soil_nh4_sum := 0.0
	for i_layer := 0; i_layer < layer_sampling_depth; i_layer += 1 {
		soil_no3_sum += sc.layers[i_layer].no3
		soil_nh4_sum += sc.layers[i_layer].nh4
	}

	soil_no3_sum30 := 0.0
	soil_nh4_sum30 := 0.0
	for i_layer := 0; i_layer < layer30cm; i_layer += 1 {
		soil_no3_sum30 += sc.layers[i_layer].no3
		soil_nh4_sum30 += sc.layers[i_layer].nh4
	}

	// Converts [kg N ha-1] to [kg N m-3]
	crop_n_target_vol := crop_n_target_value / 10000.0 / sc.layers[0].thickness
	crop_n_target_vol30 := crop_n_target_value30 / 10000.0 / sc.layers[0].thickness

	fertiliser_demand_vol := crop_n_target_vol - (soil_no3_sum + soil_nh4_sum)
	fertiliser_demand_vol30 := crop_n_target_vol30 - (soil_no3_sum30 + soil_nh4_sum30)

	// Converts fertiliser demand back from [kg N m-3] to [kg N ha-1]
	fertiliser_demand := fertiliser_demand_vol * 10000.0 * sc.layers[0].thickness
	fertiliser_demand30 := fertiliser_demand_vol30 * 10000.0 * sc.layers[0].thickness

	fertiliser_recommendation := max(fertiliser_demand, fertiliser_demand30)

	if fertiliser_recommendation < fertiliser_min_application {
		fertiliser_recommendation = 0.0
	}

	if fertiliser_recommendation > fertiliser_max_application {
		sc.top_dressing = fertiliser_recommendation - fertiliser_max_application
		sc.top_dressing_fertilizer = fertiliser_partition
		sc.top_dressing_delay = top_dressing_delay
		fertiliser_recommendation = fertiliser_max_application
	}

	apply_mineral_fertiliser(sc, fertiliser_partition, fertiliser_recommendation)

	return fertiliser_recommendation
}

// C++: double monica::soilcolumn::applyMineralFertiliserViaNDemand(...)
apply_mineral_fertiliser_via_n_demand :: proc(
	sc: ^Soil_Column,
	fp: p.Mineral_Fertilizer_Parameters,
	demand_depth: f64,
	ndemand_kg_ha: f64,
) -> f64 {
	sum_soil_nkg_ha := 0.0
	depth_cm := 0
	i := 0
	for &layer in sc.layers {
		layer_size := layer.thickness
		depth_cm += int(layer_size * 100.0)

		// convert [kg N m-3] to [kg N ha-1]
		sum_soil_nkg_ha += (sc.layers[i].no3 + sc.layers[i].nh4) * 10000.0 * layer_size

		if depth_cm >= int(demand_depth * 100) {
			break
		}

		i += 1
	}

	fertilizer_recommendation := max(0.0, ndemand_kg_ha - sum_soil_nkg_ha)
	if fertilizer_recommendation > 0 {
		apply_mineral_fertiliser(sc, fp, fertilizer_recommendation)
	}

	return fertilizer_recommendation
}

// C++: double monica::soilcolumn::applyPossibleDelayedFerilizer(SoilColumn*)
//
// NOTE(c++-quirk): the C++ takes `auto delayedApps = sc->_delayedNMinApplications;`
// - a full copy of the list - and loops `while (!delayedApps.empty())`,
// popping from *both* the copy and the real list once per iteration. Since
// apply_mineral_fertiliser_via_n_min_method can itself re-append to the real
// list (still-too-wet re-delay), looping on the real list's own length
// directly is not equivalent - it can loop forever (each iteration removes
// one entry and, if still too wet, adds one back, net zero). The C++ avoids
// this by bounding the loop on the copy's size instead, which only shrinks:
// re-appended entries land on the real list and simply roll over to the next
// day's call, never extending *this* call's iteration count. Reproduced by
// snapshotting the original length up front instead of copying the list.
apply_possible_delayed_fertilizer :: proc(sc: ^Soil_Column) -> f64 {
	n_amount := 0.0
	original_len := len(sc.delayed_n_min_applications)
	for _ in 0 ..< original_len {
		da := sc.delayed_n_min_applications[0]
		n_amount += apply_mineral_fertiliser_via_n_min_method(
			sc,
			da.fertilizer,
			da.sampling_depth,
			da.crop_n_target,
			da.crop_n_target_30,
			da.fertilizer_min_application,
			da.fertilizer_max_application,
			da.top_dressing_delay,
		)
		ordered_remove(&sc.delayed_n_min_applications, 0)
	}
	return n_amount
}

// C++: double monica::soilcolumn::applyPossibleTopDressing(SoilColumn*)
apply_possible_top_dressing :: proc(sc: ^Soil_Column) -> f64 {
	amount := 0.0

	if sc.top_dressing_delay > 0 {
		sc.top_dressing_delay -= 1
	} else if sc.top_dressing_delay == 0 && sc.top_dressing > 0.0 {
		amount = sc.top_dressing
		apply_mineral_fertiliser(sc, sc.top_dressing_fertilizer, amount)
		sc.top_dressing = 0
	}
	return amount
}

// C++: std::pair<bool,double> monica::soilcolumn::applyIrrigationViaTrigger(
//        SoilColumn*, const AutomaticIrrigationParameters&)
//
// `crop`: the crop's temperature sum and irrigation window
// (crop_to_soil.odin), instead of the C++'s read through the crop module.
apply_irrigation_via_trigger :: proc(
	sc: ^Soil_Column,
	aips: ^p.Automatic_Irrigation_Parameters,
	crop: Irrigation_Crop_Window,
) -> (
	triggered: bool,
	amount: f64,
) {
	if !crop.has_crop {
		return false, 0
	}

	s := crop.heat_sum_irrigation_start
	e := crop.heat_sum_irrigation_end
	cts := crop.current_total_temperature_sum
	if cts < s || cts > e || aips.trigger_below_nfc < 0.0 {
		return false, 0
	}

	act_paw := 0.0 // actualPlantAvailableWater
	max_paw := 0.0 // maxPlantAvailableWater
	layer_depth_m := 0.0
	for i := 0; i < len(sc.layers) && layer_depth_m < aips.critical_moisture_depth; i += 1 {
		li := &sc.layers[i]
		smi := li.moisture
		fci := li.field_capacity
		pwpi := li.permanent_wilting_point
		lti := li.thickness

		act_paw += (smi - pwpi) * lti * 1000.0 // [mm]
		max_paw += (fci - pwpi) * lti * 1000.0 // [mm]

		layer_depth_m += lti
	}
	if tl.flt_equal_zero(max_paw) {
		return false, 0
	}
	fract_paw := act_paw / max_paw
	if fract_paw <= aips.trigger_below_nfc {
		added_irrigation_water := 0.0
		if aips.amount > 0.0 {
			apply_irrigation(sc, aips.amount, aips.nitrate_concentration)
			added_irrigation_water = aips.amount
		} else if aips.fill_to_nfc > 0.0 {
			layer_depth_m = 0.0
			for i := 0;
			    i < len(sc.layers) && layer_depth_m < aips.critical_moisture_depth;
			    i += 1 {
				li := &sc.layers[i]
				smi := li.moisture
				fci := li.field_capacity
				pwpi := li.permanent_wilting_point
				lti := li.thickness

				percent_nfc_i := (fci - pwpi) * aips.fill_to_nfc
				pawi := smi - pwpi
				added_irrigation_water_at_layer := max(0.0, percent_nfc_i - pawi)
				added_irrigation_water += added_irrigation_water_at_layer
				li.moisture = percent_nfc_i + pwpi
				// [kg m-3] = [mg dm-3] * [dm3 m-2] / [m]
				nitrate_added_via_irrigation :=
					aips.nitrate_concentration *
					added_irrigation_water_at_layer /
					li.thickness /
					1000000.0
				li.no3 += nitrate_added_via_irrigation

				layer_depth_m += lti
			}
		} else {
			return false, 0
		}

		return true, added_irrigation_water
	}

	return false, 0
}

// C++: void monica::soilcolumn::applyIrrigation(SoilColumn*, double, double)
apply_irrigation :: proc(sc: ^Soil_Column, amount: f64, nitrate_concentration: f64 = 0) {
	// Adding irrigation water amount to surface water storage
	sc.surface_water_storage += amount // [mm]
	nitrate_added_via_irrigation :=
		nitrate_concentration * amount / sc.layers[0].thickness / 1000000.0 // -> //[kg m-3]// [mg dm-3]//[dm3 m-2]// [m]

	// adding N from irrigation water to top soil nitrate pool
	sc.layers[0].no3 += nitrate_added_via_irrigation
}

// NOT in the C++ master: subsurface irrigation (buried drip lines). The water
// goes straight into the layer's soil moisture - no surface water storage, so
// no infiltration limit, runoff or evaporation from the surface - and the
// nitrate into the same layer. Water above saturation goes on to the layers
// below, then to those above, and what is still left to the surface water
// storage. The soil moisture step redistributes it like any other water.
apply_irrigation_at_layer :: proc(
	sc: ^Soil_Column,
	amount: f64,
	nitrate_concentration: f64,
	layer: int,
) {
	l := &sc.layers[layer]
	l.moisture += amount / 1000.0 / l.thickness // [mm] -> [m3 m-3]
	l.no3 += nitrate_concentration * amount / l.thickness / 1000000.0 // [mg dm-3] * [dm3 m-2] -> [kg m-3]

	// moves the water above saturation [mm] in `excess` into layer k, returns what is still too much
	spill :: proc(lk: ^Soil_Layer, excess: f64) -> f64 {
		lk.moisture += excess / 1000.0 / lk.thickness
		over := max(0.0, lk.moisture - lk.pore_volume)
		lk.moisture -= over
		return over * 1000.0 * lk.thickness
	}
	excess := spill(l, 0)
	for k := layer + 1; k < len(sc.layers) && excess > 0; k += 1 {
		excess = spill(&sc.layers[k], excess)
	}
	for k := layer - 1; k >= 0 && excess > 0; k -= 1 {
		excess = spill(&sc.layers[k], excess)
	}
	sc.surface_water_storage += excess
}

// C++: void monica::soilcolumn::applyTillage(SoilColumn*, double)
//
// Averages every affected layer's mutable soil parameters (tillage mixes the
// soil down to `depth`).
apply_tillage :: proc(sc: ^Soil_Column, depth: f64) {
	layer_index := get_layer_number_for_depth(sc, depth) + 1

	// C++ local var is named soil_organic_carbon too; renamed vs_soc here only
	// to avoid shadowing the soil_organic_carbon(sl) resolved-getter proc this
	// same package already defines (C++ has separate namespaces for the two).
	soc := 0.0
	soil_temperature := 0.0
	soil_moisture := 0.0
	som_slow := 0.0
	som_fast := 0.0
	smb_slow := 0.0
	smb_fast := 0.0
	carbamid := 0.0
	nh4 := 0.0
	no2 := 0.0
	no3 := 0.0

	for i := 0; i < layer_index; i += 1 {
		soc += soil_organic_carbon(&sc.layers[i])
		soil_temperature += sc.layers[i].temperature
		soil_moisture += sc.layers[i].moisture
		som_slow += sc.layers[i].som_slow
		som_fast += sc.layers[i].som_fast
		smb_slow += sc.layers[i].smb_slow
		smb_fast += sc.layers[i].smb_fast
		carbamid += sc.layers[i].urea
		nh4 += sc.layers[i].nh4
		no2 += sc.layers[i].no2
		no3 += sc.layers[i].no3
	}

	li := f64(layer_index)

	soc /= li
	soil_temperature /= li
	soil_moisture /= li
	som_slow /= li
	som_fast /= li
	smb_slow /= li
	smb_fast /= li
	carbamid /= li
	nh4 /= li
	no2 /= li
	no3 /= li

	for i := 0; i < layer_index; i += 1 {
		sc.layers[i].organic_carbon = soc
		sc.layers[i].temperature = soil_temperature
		sc.layers[i].moisture = soil_moisture
		sc.layers[i].som_slow = som_slow
		sc.layers[i].som_fast = som_fast
		sc.layers[i].smb_slow = smb_slow
		sc.layers[i].smb_fast = smb_fast
		sc.layers[i].urea = carbamid
		sc.layers[i].nh4 = nh4
		sc.layers[i].no2 = no2
		sc.layers[i].no3 = no3
	}

	// NOTE(c++-quirk): the C++ "merge aom pool" block (computes per-pool-index
	// mean aom_slow/aom_fast across the affected layers, then tries to
	// write the means back) uses `for (auto aomp : layer.vo_AOM_Pool)` for the
	// write-back loop - a by-value range-for copy, not `auto &aomp`. Every
	// `aomp.aom_slow = ...` mutates only that loop-local copy, never
	// `layer.vo_AOM_Pool[pool_index]` itself, so the entire block is a provable
	// no-op: it computes averages and then discards them without touching any
	// SoilColumn state (no debug output either - that block's cout lines are
	// all commented out in the reference source). Omitted here rather than
	// reproduced as dead computation with an unreachable write-back.
}
