// Port of src/core/frost-component.{h,cpp}: FrostComponent and every
// frostcomponent:: proc. Fully self-contained, like snow_component.odin - no
// MonicaModel/CropModule dependency anywhere in the C++ file.
package core

import libc "core:c/libc"
import "../../support/cr_math"

// C++: struct monica::FrostComponent
Frost_Component :: struct {
	soil_column:                          ^Soil_Column,
	frost_depth:                          f64 `unit:"m"`,
	accumulated_frost_depth:              f64 `unit:"m" unit_guess:"medium"`,
	negative_degree_days:                 f64 `unit:"°C d" unit_guess:"high"`, // negative degree-days under snow
	thaw_depth:                           f64 `unit:"m"`,
	frost_days:                           int `unit:"d" unit_guess:"high"`,
	lambda_reduction:                     [dynamic]f64 `unit:"0-1" unit_guess:"high"`, // reduction factor for Lambda []
	temperature_under_snow:               f64 `unit:"°C" unit_guess:"high"`,
	hydraulic_conductivity_reduction:     f64 `unit:"0-1" unit_guess:"high"`,
	time_step:                            f64 `unit:"d" unit_guess:"high"`,
	initial_hydraulic_conductivity_redux: f64 `unit:"0-1" unit_guess:"high"`,
}

// C++: void monica::frostcomponent::initialize(FrostComponent*, SoilColumn*,
//        double, double)
initialize_frost_component :: proc(
	fc: ^Frost_Component,
	soil_column: ^Soil_Column,
	initial_hydraulic_conductivity_redux, time_step: f64,
	allocator := context.allocator,
) {
	fc.soil_column = soil_column
	fc.frost_depth = 0.0
	fc.accumulated_frost_depth = 0.0
	fc.negative_degree_days = 0.0
	fc.thaw_depth = 0.0
	fc.frost_days = 0
	resize(&fc.lambda_reduction, number_of_layers(soil_column) + 1)
	for i in 0 ..< len(fc.lambda_reduction) {
		fc.lambda_reduction[i] = 1.0
	}
	fc.temperature_under_snow = 0.0
	fc.hydraulic_conductivity_reduction = initial_hydraulic_conductivity_redux
	fc.time_step = time_step
	fc.initial_hydraulic_conductivity_redux = initial_hydraulic_conductivity_redux
}

// C++: void monica::frostcomponent::calcSoilFrost(FrostComponent*, double, double)
calc_soil_frost :: proc(fc: ^Frost_Component, mean_air_temperature, snow_depth: f64) {
	mean_field_capacity := get_mean_field_capacity(fc)
	mean_bulk_density := get_mean_bulk_density(fc)

	sii := calc_sii(mean_field_capacity)
	heat_conductivity_frozen := calc_heat_conductivity_frozen(fc, mean_bulk_density, sii)
	heat_conductivity_unfrozen := calc_heat_conductivity_unfrozen(
		fc,
		mean_bulk_density,
		mean_field_capacity,
	)

	fc.temperature_under_snow = calc_temperature_under_snow(fc, mean_air_temperature, snow_depth)

	fc.frost_depth = calc_frost_depth(
		fc,
		mean_field_capacity,
		heat_conductivity_frozen,
		fc.temperature_under_snow,
	)
	fc.accumulated_frost_depth += fc.frost_depth

	fc.thaw_depth = calc_thaw_depth(
		fc,
		fc.temperature_under_snow,
		heat_conductivity_unfrozen,
		mean_field_capacity,
	)

	update_lambda_redux(fc)
}

// C++: double monica::frostcomponent::getMeanBulkDensity(const FrostComponent*)
get_mean_bulk_density :: proc(fc: ^Frost_Component) -> f64 {
	sc := fc.soil_column
	nols := number_of_layers(sc)
	bulk_density_accu := 0.0
	for i in 0 ..< nols {
		bulk_density_accu += soil_bulk_density(&sc.layers[i])
	}
	return bulk_density_accu / f64(nols) / 1000.0 // [Mg m-3]
}

// C++: double monica::frostcomponent::getMeanFieldCapacity(const FrostComponent*)
get_mean_field_capacity :: proc(fc: ^Frost_Component) -> f64 {
	sc := fc.soil_column
	nols := number_of_layers(sc)
	mean_field_capacity_accu := 0.0
	for i in 0 ..< nols {
		mean_field_capacity_accu += sc.layers[i].field_capacity
	}
	return mean_field_capacity_accu / f64(nols)
}

// C++: double monica::frostcomponent::calcSii(double)
calc_sii :: proc(mean_field_capacity: f64) -> f64 {
	f1 := 13.05 // Hansson et al. 2004
	f2 := 1.06 // Hansson et al. 2004

	sii :=
		(mean_field_capacity +
			(1.0 + (f1 * cr_math.pow(mean_field_capacity, f2)) * mean_field_capacity)) *
		100.0
	return sii
}

// C++: double monica::frostcomponent::calcHeatConductivityFrozen(const
//        FrostComponent*, double, double)
calc_heat_conductivity_frozen :: proc(fc: ^Frost_Component, mean_bulk_density, sii: f64) -> f64 {
	cond_frozen :=
		((3.0 * mean_bulk_density - 1.7) * 0.001) /
		(1.0 +
				(11.5 - 5.0 * mean_bulk_density) *
					cr_math.exp((-50.0) * cr_math.pow((sii / mean_bulk_density), 1.5))) *
		86400.0 *
		fc.time_step *
		4.184 /
		1000000.0 *
		100

	return cond_frozen
}

// C++: double monica::frostcomponent::calcHeatConductivityUnfrozen(const
//        FrostComponent*, double, double)
calc_heat_conductivity_unfrozen :: proc(
	fc: ^Frost_Component,
	mean_bulk_density, mean_field_capacity: f64,
) -> f64 {
	cond_unfrozen :=
		((3.0 * mean_bulk_density - 1.7) * 0.001) /
		(1.0 +
				(11.5 - 5.0 * mean_bulk_density) *
					cr_math.exp(
						(-50.0) *
						cr_math.pow(((mean_field_capacity * 100.0) / mean_bulk_density), 1.5),
					)) *
		fc.time_step *
		4.184 *
		100.0

	return cond_unfrozen
}

// C++: double monica::frostcomponent::calcThawDepth(const FrostComponent*,
//        double, double, double)
calc_thaw_depth :: proc(
	fc: ^Frost_Component,
	temperature_under_snow, heat_conductivity_unfrozen, mean_field_capacity: f64,
) -> f64 {
	thaw_helper1 := 0.0
	thaw_helper2 := 0.0
	thaw_helper3 := 0.0
	thaw_helper4 := 0.0

	thaw_depth := 0.0

	if temperature_under_snow < 0.0 {
		thaw_helper1 = temperature_under_snow * -1.0
	} else {
		thaw_helper1 = temperature_under_snow
	}

	if fc.frost_depth == 0.0 {
		thaw_helper2 = 0.0
	} else {
		thaw_helper2 = libc.sqrt(
			2.0 *
			heat_conductivity_unfrozen *
			thaw_helper1 /
			(1000.0 * 79.0 * (mean_field_capacity * 100.0) / 100.0),
		)
	}

	if temperature_under_snow < 0.0 {
		thaw_helper3 = thaw_helper2 * -1.0
	} else {
		thaw_helper3 = thaw_helper2
	}

	thaw_helper4 = fc.thaw_depth + thaw_helper3

	if thaw_helper4 < 0.0 {
		thaw_depth = 0.0
	} else {
		thaw_depth = thaw_helper4
	}
	return thaw_depth
}

// C++: double monica::frostcomponent::calcFrostDepth(FrostComponent*, double,
//        double, double)
calc_frost_depth :: proc(
	fc: ^Frost_Component,
	mean_field_capacity, heat_conductivity_frozen, temperature_under_snow: f64,
) -> f64 {
	frost_depth := 0.0

	latent_heat := 1000.0 * (mean_field_capacity * 100.0) / 100.0 * 0.335

	if fc.frost_depth > 0.0 {
		fc.frost_days += 1
	}

	latent_heat_transfer := 0.3 * f64(fc.frost_days) / latent_heat

	if temperature_under_snow < 0.0 {
		fc.negative_degree_days -= temperature_under_snow
	}

	if fc.negative_degree_days < 0.01 {
		frost_depth = 0.0
	} else {
		frost_depth =
			libc.sqrt(
				((latent_heat_transfer / 2.0) * (latent_heat_transfer / 2.0)) +
				(2.0 * heat_conductivity_frozen * fc.negative_degree_days / latent_heat),
			) -
			(latent_heat_transfer / 2.0)
	}
	return frost_depth
}

// C++: double monica::frostcomponent::calcTemperatureUnderSnow(const
//        FrostComponent*, double, double)
calc_temperature_under_snow :: proc(
	fc: ^Frost_Component,
	mean_air_temperature, snow_depth: f64,
) -> f64 {
	return temperature_under_snow(mean_air_temperature, snow_depth, fc.frost_depth)
}

// calc_temperature_under_snow on values, for the crop's frost kill
// (Snow_For_Crop), which has no Frost_Component.
temperature_under_snow :: proc(mean_air_temperature, snow_depth, frost_depth: f64) -> f64 {
	temperature_under_snow := 0.0
	if snow_depth / 100.0 < 0.01 {
		temperature_under_snow = mean_air_temperature
	} else if frost_depth < 0.01 {
		temperature_under_snow = mean_air_temperature
	} else {
		temperature_under_snow =
			mean_air_temperature / (1.0 + (10.0 * snow_depth / 100.0) / frost_depth)
	}
	return temperature_under_snow
}

// C++: void monica::frostcomponent::updateLambdaRedux(FrostComponent*)
update_lambda_redux :: proc(fc: ^Frost_Component) {
	sc := fc.soil_column
	nols := number_of_layers(sc)

	for i in 0 ..< nols {
		if f64(i) < libc.floor((fc.frost_depth / sc.layers[i].thickness) + 0.5) {
			// soil layer is frozen
			sc.layers[i].frozen = true
			fc.lambda_reduction[i] = 0.0

			if i == 0 {
				fc.hydraulic_conductivity_reduction = 0.0
			}
		}

		if f64(i) < libc.floor((fc.thaw_depth / sc.layers[i].thickness) + 0.5) {
			// soil layer is thawing
			if fc.thaw_depth < (f64(i + 1) * sc.layers[i].thickness) &&
			   (fc.thaw_depth < fc.frost_depth) {
				// soil layer is thawing but there is more frost than thaw
				sc.layers[i].frozen = true
				fc.lambda_reduction[i] = 0.0
				if i == 0 {
					fc.hydraulic_conductivity_reduction = 0.0
				}
			} else {
				// soil is thawing
				sc.layers[i].frozen = false
				fc.lambda_reduction[i] = 1.0
				if i == 0 {
					fc.hydraulic_conductivity_reduction = 0.1
				}
			}
		}

		// no more frost, because all layers are thawing
		if fc.thaw_depth >= fc.frost_depth {
			fc.thaw_depth = 0.0
			fc.frost_depth = 0.0
			fc.negative_degree_days = 0.0
			fc.frost_days = 0

			fc.hydraulic_conductivity_reduction = fc.initial_hydraulic_conductivity_redux
			for j in 0 ..< nols {
				sc.layers[j].frozen = false
				fc.lambda_reduction[j] = 1.0
			}
		}
	}
}
