package monica_evapotranspiration

import "core:slice"
import cr_math "../../support/cr_math"

// - Name: ActualEvapotranspiration -Version: 1, -Time step: 1
// - Description:
//             * Title: MONICA actual evapotranspiration model
//             * Authors: Claas Nendel (transcription into Crop2ML by Michael Berg-Mohnicke)
//             * Reference: None
//             * Institution: ZALF e.V.
//             * ExtendedDescription: None
//             * ShortDescription: Calculates MONICA's actual evaporation and transpiration and takes them out of the soil water
Actual_Evapotranspiration :: struct {
	evaporation_zeta: f64 `unit:"dimensionless"`, // shape factor
	maximum_evaporation_impact_depth: f64 `unit:"dm"`, // maximumEvaporationImpactDepth
	evaporation_reduction_method: int `unit:"dimensionless"`, // THESEUS (0) or HERMES (1) evaporation reduction method
	xsa_critical_soil_moisture: f64 `unit:"m3/m3"`, // XSACriticalSoilMoisture
	no_of_soil_layers: int `unit:"dimensionless"`, // number of soil layers
	no_of_soil_moisture_layers: int `unit:"dimensionless"`, // number of soil layers + 1
	layer_thickness: [dynamic]f64 `unit:"m"`, // layer thickness array
	permanent_wilting_point: [dynamic]f64 `unit:"m3/m3"`, // permanent wilting point array
	field_capacity: [dynamic]f64 `unit:"m3/m3"`, // field capacity array
	initial_moisture_of_fc: f64 `unit:"dimensionless"`, // initial soil moisture as a fraction of the field capacity (above 1 up to saturation)
}

make_actual_evapotranspiration :: proc(allocator := context.allocator) -> (m: Actual_Evapotranspiration) {
	context.allocator = allocator
	m.evaporation_zeta = 40
	m.maximum_evaporation_impact_depth = 5
	m.evaporation_reduction_method = 1
	m.xsa_critical_soil_moisture = 0.1
	m.no_of_soil_layers = 20
	m.no_of_soil_moisture_layers = 21
	m.initial_moisture_of_fc = 1
	return
}

destroy_actual_evapotranspiration :: proc(m: ^Actual_Evapotranspiration) {
	delete(m.layer_thickness)
	delete(m.permanent_wilting_point)
	delete(m.field_capacity)
}

actual_evapotranspiration_init :: proc(m: ^Actual_Evapotranspiration, s: ^Evapotranspiration_State, s1: ^Evapotranspiration_State, r: ^Evapotranspiration_Rate, a: ^Evapotranspiration_Auxiliary, ex: ^Evapotranspiration_Exogenous, allocator := context.allocator) {
	context.allocator = allocator
	s.surface_water_storage = 0.0
	resize(&s.soil_moisture, m.no_of_soil_moisture_layers)
	resize(&s.soil_moisture, m.no_of_soil_moisture_layers)
	slice.fill(s.soil_moisture[:], 0.0)
	i: int
	s.surface_water_storage = 0.0
	for i = 0; i < m.no_of_soil_moisture_layers; i += 1 {
		s.soil_moisture[i] = m.field_capacity[i] * m.initial_moisture_of_fc
	}
}

// - inputs:
//             * name: evaporation_zeta
//                           ** description : shape factor
//                           ** inputtype : parameter
//                           ** parametercategory : constant
//                           ** datatype : DOUBLE
//                           ** max : 40
//                           ** min : 0
//                           ** default : 40
//                           ** unit : dimensionless
//             * name: maximum_evaporation_impact_depth
//                           ** description : maximumEvaporationImpactDepth
//                           ** inputtype : parameter
//                           ** parametercategory : constant
//                           ** datatype : DOUBLE
//                           ** max :
//                           ** min : 0
//                           ** default : 5
//                           ** unit : dm
//             * name: evaporation_reduction_method
//                           ** description : THESEUS (0) or HERMES (1) evaporation reduction method
//                           ** inputtype : parameter
//                           ** parametercategory : constant
//                           ** datatype : INT
//                           ** max : 1
//                           ** min : 0
//                           ** default : 1
//                           ** unit : dimensionless
//             * name: xsa_critical_soil_moisture
//                           ** description : XSACriticalSoilMoisture
//                           ** inputtype : parameter
//                           ** parametercategory : constant
//                           ** datatype : DOUBLE
//                           ** max : 1.5
//                           ** min : 0
//                           ** default : 0.1
//                           ** unit : m3/m3
//             * name: no_of_soil_layers
//                           ** description : number of soil layers
//                           ** inputtype : parameter
//                           ** parametercategory : constant
//                           ** datatype : INT
//                           ** max :
//                           ** min : 0
//                           ** default : 20
//                           ** unit : dimensionless
//             * name: no_of_soil_moisture_layers
//                           ** description : number of soil layers + 1
//                           ** inputtype : parameter
//                           ** parametercategory : constant
//                           ** datatype : INT
//                           ** max :
//                           ** min : 0
//                           ** default : 21
//                           ** unit : dimensionless
//             * name: layer_thickness
//                           ** description : layer thickness array
//                           ** inputtype : parameter
//                           ** parametercategory : constant
//                           ** datatype : DOUBLEARRAY
//                           ** len : no_of_soil_moisture_layers
//                           ** max :
//                           ** min :
//                           ** default :
//                           ** unit : m
//             * name: permanent_wilting_point
//                           ** description : permanent wilting point array
//                           ** inputtype : parameter
//                           ** parametercategory : constant
//                           ** datatype : DOUBLEARRAY
//                           ** len : no_of_soil_moisture_layers
//                           ** max :
//                           ** min :
//                           ** default :
//                           ** unit : m3/m3
//             * name: field_capacity
//                           ** description : field capacity array
//                           ** inputtype : parameter
//                           ** parametercategory : constant
//                           ** datatype : DOUBLEARRAY
//                           ** len : no_of_soil_moisture_layers
//                           ** max :
//                           ** min :
//                           ** default :
//                           ** unit : m3/m3
//             * name: initial_moisture_of_fc
//                           ** description : initial soil moisture as a fraction of the field capacity (above 1 up to saturation)
//                           ** inputtype : parameter
//                           ** parametercategory : constant
//                           ** datatype : DOUBLE
//                           ** max :
//                           ** min : 0
//                           ** default : 1
//                           ** unit : dimensionless
//             * name: kc_factor
//                           ** description : crop coefficient ETc/ET0
//                           ** inputtype : variable
//                           ** variablecategory : exogenous
//                           ** datatype : DOUBLE
//                           ** max :
//                           ** min : 0
//                           ** default : 0.75
//                           ** unit : dimensionless
//             * name: has_snow_cover
//                           ** description : is the soil covered by snow
//                           ** inputtype : variable
//                           ** variablecategory : exogenous
//                           ** datatype : BOOLEAN
//                           ** default : false
//                           ** unit : dimensionless
//             * name: developmental_stage
//                           ** description : MONICA crop developmental stage
//                           ** inputtype : variable
//                           ** variablecategory : exogenous
//                           ** datatype : INT
//                           ** max : 6
//                           ** min : 0
//                           ** default : 0
//                           ** unit : dimensionless
//             * name: crop_transpiration
//                           ** description : crop transpiration array
//                           ** inputtype : variable
//                           ** variablecategory : exogenous
//                           ** datatype : DOUBLEARRAY
//                           ** len : no_of_soil_moisture_layers
//                           ** max :
//                           ** min :
//                           ** default :
//                           ** unit : mm
//             * name: crop_evaporated_from_intercepted
//                           ** description : crop evaporated water from intercepted water
//                           ** inputtype : variable
//                           ** variablecategory : exogenous
//                           ** datatype : DOUBLE
//                           ** max :
//                           ** min :
//                           ** default :
//                           ** unit : mm
//             * name: percentage_soil_coverage
//                           ** description : fraction of soil covered by crop
//                           ** inputtype : variable
//                           ** variablecategory : exogenous
//                           ** datatype : DOUBLE
//                           ** max : 1
//                           ** min : 0
//                           ** default : 0
//                           ** unit : m2/m2
//             * name: potential_evapotranspiration
//                           ** description : the potential evapotranspiration
//                           ** inputtype : variable
//                           ** variablecategory : auxiliary
//                           ** datatype : DOUBLE
//                           ** max :
//                           ** min : 0
//                           ** default : 0
//                           ** unit : mm
//             * name: surface_water_storage
//                           ** description : Simulates a virtual layer that contains the surface water
//                           ** inputtype : variable
//                           ** variablecategory : state
//                           ** datatype : DOUBLE
//                           ** max :
//                           ** min : 0
//                           ** default : 0
//                           ** unit : mm
//             * name: soil_moisture
//                           ** description : soil moisture array
//                           ** inputtype : variable
//                           ** variablecategory : state
//                           ** datatype : DOUBLEARRAY
//                           ** len : no_of_soil_moisture_layers
//                           ** max :
//                           ** min :
//                           ** default :
//                           ** unit : m3/m3
// - outputs:
//             * name: surface_water_storage
//                           ** description : Simulates a virtual layer that contains the surface water
//                           ** variablecategory : state
//                           ** datatype : DOUBLE
//                           ** max :
//                           ** min : 0
//                           ** unit : mm
//             * name: soil_moisture
//                           ** description : soil moisture array
//                           ** variablecategory : state
//                           ** datatype : DOUBLEARRAY
//                           ** len : no_of_soil_moisture_layers
//                           ** max :
//                           ** min :
//                           ** unit : m3/m3
//             * name: evaporated_from_surface
//                           ** description : water evaporated from the surface water storage
//                           ** variablecategory : auxiliary
//                           ** datatype : DOUBLE
//                           ** max :
//                           ** min : 0
//                           ** unit : mm
//             * name: actual_evaporation
//                           ** description : actual evaporation
//                           ** variablecategory : auxiliary
//                           ** datatype : DOUBLE
//                           ** max :
//                           ** min : 0
//                           ** unit : mm
//             * name: actual_transpiration
//                           ** description : actual transpiration
//                           ** variablecategory : auxiliary
//                           ** datatype : DOUBLE
//                           ** max :
//                           ** min : 0
//                           ** unit : mm
//             * name: actual_evapotranspiration
//                           ** description : actual evapotranspiration
//                           ** variablecategory : auxiliary
//                           ** datatype : DOUBLE
//                           ** max : 200
//                           ** min : 0
//                           ** unit : mm
//             * name: evaporation
//                           ** description : evaporation array
//                           ** variablecategory : auxiliary
//                           ** datatype : DOUBLEARRAY
//                           ** len : no_of_soil_moisture_layers
//                           ** max :
//                           ** min :
//                           ** unit : mm
//             * name: transpiration
//                           ** description : transpiration array
//                           ** variablecategory : auxiliary
//                           ** datatype : DOUBLEARRAY
//                           ** len : no_of_soil_moisture_layers
//                           ** max :
//                           ** min :
//                           ** unit : mm
//             * name: evapotranspiration
//                           ** description : evapotranspiration array
//                           ** variablecategory : auxiliary
//                           ** datatype : DOUBLEARRAY
//                           ** len : no_of_soil_moisture_layers
//                           ** max :
//                           ** min :
//                           ** unit : mm
actual_evapotranspiration_calculate_model :: proc(m: ^Actual_Evapotranspiration, s: ^Evapotranspiration_State, s1: ^Evapotranspiration_State, r: ^Evapotranspiration_Rate, a: ^Evapotranspiration_Auxiliary, ex: ^Evapotranspiration_Exogenous, allocator := context.allocator) {
	context.allocator = allocator
	resize(&a.evaporation, m.no_of_soil_moisture_layers)
	resize(&a.transpiration, m.no_of_soil_moisture_layers)
	resize(&a.evapotranspiration, m.no_of_soil_moisture_layers)
	evaporated_from_intercept: f64
	if ex.developmental_stage > 0 {
		evaporated_from_intercept = ex.crop_evaporated_from_intercepted
	} else {
		evaporated_from_intercept = 0.0
	}
	a.evaporated_from_surface = 0.0
	a.actual_evaporation = 0.0
	a.actual_transpiration = 0.0
	i: int
	for i = 0; i < m.no_of_soil_moisture_layers; i += 1 {
		a.evaporation[i] = 0.0
		a.transpiration[i] = 0.0
		a.evapotranspiration[i] = 0.0
	}
	pot_et: f64
	pot_et = a.potential_evapotranspiration
	evaporation_from_surface: bool = false
	e_red1: f64
	e_red2: f64
	e_red3: f64
	e_reducer: f64
	if pot_et > 0.0 {
		evaporation_from_surface = false
		if s.surface_water_storage > 0.0 {
			evaporation_from_surface = true
			pot_et = pot_et * (1.1 / ex.kc_factor)
			if ex.has_snow_cover {
				a.evaporated_from_surface = 0.0
			} else if s.surface_water_storage < pot_et {
				pot_et = pot_et - s.surface_water_storage
				a.evaporated_from_surface = s.surface_water_storage
				s.surface_water_storage = 0.0
			} else {
				s.surface_water_storage = s.surface_water_storage - pot_et
				a.evaporated_from_surface = pot_et
				pot_et = 0.0
			}
			pot_et = pot_et * (ex.kc_factor / 1.1)
		}
		if pot_et > 0.0 {
			for i = 0; i < m.no_of_soil_layers; i += 1 {
				e_red1 = e_reducer_1(m.permanent_wilting_point[i], m.field_capacity[i], s.soil_moisture[i], ex.percentage_soil_coverage, pot_et, m.evaporation_reduction_method, m.xsa_critical_soil_moisture)
				e_red2 = 0.0
				if f64(i) >= m.maximum_evaporation_impact_depth {
					e_red2 = 0.0
				} else {
					e_red2 = get_deprivation_factor(i + 1, m.maximum_evaporation_impact_depth, m.evaporation_zeta, m.layer_thickness[i])
				}
				e_red3 = 0.0
				if i > 0 && s.soil_moisture[i] < s.soil_moisture[i - 1] {
					e_red3 = 0.1
				} else {
					e_red3 = 1.0
				}
				e_reducer = e_red1 * e_red2 * e_red3
				if ex.developmental_stage > 0 {
					if ex.percentage_soil_coverage >= 0.0 && ex.percentage_soil_coverage < 1.0 {
						a.evaporation[i] = (1.0 - ex.percentage_soil_coverage) * e_reducer * pot_et
					} else if ex.percentage_soil_coverage >= 1.0 {
						a.evaporation[i] = 0.0
					}
					if ex.has_snow_cover {
						a.evaporation[i] = 0.0
					}
					a.transpiration[i] = ex.crop_transpiration[i]
					if evaporation_from_surface {
						a.transpiration[i] = ex.percentage_soil_coverage * e_reducer * pot_et
					}
				} else {
					if ex.has_snow_cover {
						a.evaporation[i] = 0.0
					} else {
						a.evaporation[i] = pot_et * e_reducer
					}
					a.transpiration[i] = 0.0
				}
				a.evapotranspiration[i] = a.evaporation[i] + a.transpiration[i]
				s.soil_moisture[i] = s.soil_moisture[i] - a.evapotranspiration[i] / 1000.0 / m.layer_thickness[i]
				if s.soil_moisture[i] < 0.01 {
					s.soil_moisture[i] = 0.01
				}
				a.actual_transpiration = a.actual_transpiration + a.transpiration[i]
				a.actual_evaporation = a.actual_evaporation + a.evaporation[i]
			}
		}
	}
	a.actual_evapotranspiration = a.actual_transpiration + a.actual_evaporation + evaporated_from_intercept + a.evaporated_from_surface
}

@(private="file")
bound :: proc(lower: f64, value: f64, upper: f64) -> f64 {
	if value < lower {
		return lower
	}
	if value > upper {
		return upper
	}
	return value
}

@(private="file")
get_deprivation_factor :: proc(layer_no: int, deprivation_depth: f64, zeta: f64, layer_thickness: f64) -> f64 {
	ltf: f64
	ltf = deprivation_depth / (layer_thickness * 10.0)
	deprivation_factor: f64
	c2: f64
	c3: f64
	if abs(zeta) < 0.0003 {
		deprivation_factor = 2.0 / ltf - 1.0 / (ltf * ltf) * f64(2 * layer_no - 1)
	} else {
		c2 = cr_math.log((ltf + zeta * f64(layer_no)) / (ltf + zeta * f64(layer_no - 1)))
		c3 = zeta / (ltf * (zeta + 1.0))
		deprivation_factor = (c2 - c3) / (cr_math.log(zeta + 1.0) - zeta / (zeta + 1.0))
	}
	return deprivation_factor
}

@(private="file")
e_reducer_1 :: proc(pwp: f64, fc: f64, sm: f64, percentage_soil_coverage: f64, reference_evapotranspiration: f64, evaporation_reduction_method: int, xsa_critical_soil_moisture: f64) -> f64 {
	moisture: f64
	moisture = max(0.33 * pwp, sm)
	relative_evaporable_water: f64
	relative_evaporable_water = min(1.0, (moisture - 0.33 * pwp) / (fc - 0.33 * pwp))
	e_reduction_factor: f64 = 0.0
	critical_soil_moisture: f64
	reducer: f64
	xsa: f64
	if evaporation_reduction_method == 0 {
		critical_soil_moisture = 0.65 * fc
		if percentage_soil_coverage > 0.0 {
			reducer = 1.0
			if reference_evapotranspiration > 2.5 {
				xsa = (0.65 * fc - pwp) * (fc - pwp)
				reducer = xsa + (1 - xsa) / 17.5 * (reference_evapotranspiration - 2.5)
			} else {
				reducer = xsa_critical_soil_moisture / 2.5 * reference_evapotranspiration
			}
			critical_soil_moisture = fc * reducer
		}
		if moisture > critical_soil_moisture {
			e_reduction_factor = 1.0
		} else if moisture > 0.33 * pwp {
			e_reduction_factor = relative_evaporable_water
		} else {
			e_reduction_factor = 0.0
		}
	} else {
		if relative_evaporable_water > 0.33 {
			e_reduction_factor = 1.0 - 0.1 * (1.0 - relative_evaporable_water) / (1.0 - 0.33)
		} else if relative_evaporable_water > 0.22 {
			e_reduction_factor = 0.9 - 0.625 * (0.33 - relative_evaporable_water) / (0.33 - 0.22)
		} else if relative_evaporable_water > 0.2 {
			e_reduction_factor = 0.275 - 0.225 * (0.22 - relative_evaporable_water) / (0.22 - 0.2)
		} else {
			e_reduction_factor = 0.05 - 0.05 * (0.2 - relative_evaporable_water) / 0.2
		}
	}
	return e_reduction_factor
}