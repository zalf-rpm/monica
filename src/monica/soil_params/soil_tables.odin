// Port of the three JSON-table readers in soil/soil.cpp (C++ MONICA 3): CapillaryRiseRates
// (public), and the two anonymous-namespace (file-local in the C++) readers
// readPrincipalSoilCharacteristicData / readSoilCharacteristicModifier.
//
// The C++ tries a `.sercapnp` (binary Cap'n Proto) file first, falling back to
// `.json` (decoded via capnp::JsonCodec) only if that's missing. Only the
// `.json` path is ported - `.sercapnp` is ignored entirely.
//
// Each reader caches its parsed table for the process, matching the C++'s
// `static bool initialized` + `static map<...> m` pattern. Like the C++, a
// mutex guards them (g_tables_lock): a server's runs are serialized today
// (Run_Monica.lock), but the tables shouldn't depend on that. The caches live
// in tools.process_cache_allocator, never in a run's allocator - for a server
// that is one request's arena, freed after the request.
package soil_params

import "core:os"
import "core:strings"
import "core:sync"
import jx "../../support/jsonx"
import tl "../../support/tools"

// The three tables are built in (tables/, monica-parameters/soil/ as of
// 2fffb48, tests/general_defaults_test.odin checks they are the same): MONICA
// needs no monica-parameters for them. A file of the same name in the soil
// directory (${MONICA_PARAMETERS}/soil/) is read instead, as the C++ does.
built_in_table :: proc(name: string) -> string {
	switch name {
	case "CapillaryRiseRates.json":
		return #load("tables/CapillaryRiseRates.json", string)
	case "SoilCharacteristicData.json":
		return #load("tables/SoilCharacteristicData.json", string)
	case "SoilCharacteristicModifier.json":
		return #load("tables/SoilCharacteristicModifier.json", string)
	}
	return ""
}

// a table: the file in soil_dir if there is one, else the built-in one
@(private)
read_table :: proc(soil_dir, name: string, allocator := context.allocator) -> tl.EResult(jx.Value) {
	path := strings.concatenate({soil_dir, name}, context.temp_allocator)
	if os.is_file(tl.fix_system_separator(path, context.temp_allocator)) {
		return jx.read_and_parse_json_file(path, allocator)
	}
	return jx.parse_json_string(built_in_table(name), allocator)
}

// C++: class Soil::CapillaryRiseRates
Capillary_Rise_Rates :: struct {
	rates: map[string]map[int]f64, // uppercased soil type -> distance -> rate
}

// C++: void CapillaryRiseRates::addRate(const string&, size_t, double)
capillary_rise_rates_add_rate :: proc(
	cr: ^Capillary_Rise_Rates,
	soil_type: string,
	distance: int,
	value: f64,
	allocator := context.allocator,
) {
	if cr.rates == nil {
		cr.rates = make(map[string]map[int]f64, allocator)
	}
	if soil_type not_in cr.rates {
		cr.rates[soil_type] = make(map[int]f64, allocator)
	}
	inner := cr.rates[soil_type]
	inner[distance] = value
	cr.rates[soil_type] = inner
}

// C++: double CapillaryRiseRates::getRate(const string&, size_t) const
//
// Falls back to the 3- then 2-character prefix of soilType if the full name
// isn't found, then to 0.0.
capillary_rise_rates_get_rate :: proc(
	cr: ^Capillary_Rise_Rates,
	soil_type: string,
	distance: int,
) -> f64 {
	inner, ok := cr.rates[soil_type]
	if !ok && len(soil_type) >= 3 {
		inner, ok = cr.rates[soil_type[:3]]
	}
	if !ok && len(soil_type) >= 2 {
		inner, ok = cr.rates[soil_type[:2]]
	}
	if !ok {
		return 0.0
	}
	v, vok := inner[distance]
	return vok ? v : 0.0
}

@(private)
g_tables_lock: sync.Mutex

@(private)
g_capillary_rise_rates: Capillary_Rise_Rates
@(private)
g_capillary_rise_rates_initialized: bool

// C++: const CapillaryRiseRates& Soil::readCapillaryRiseRates()
//
// `allocator` is for the temporaries; the table itself is process-lifetime
// (tools.process_cache_allocator) - see the top of this file.
read_capillary_rise_rates :: proc(allocator := context.allocator) -> ^Capillary_Rise_Rates {
	sync.guard(&g_tables_lock)
	if !g_capillary_rise_rates_initialized {
		cache_allocator := tl.process_cache_allocator()
		soil_dir := tl.replace_env_vars("${MONICA_PARAMETERS}/soil/", allocator)
		r := read_table(soil_dir, "CapillaryRiseRates.json", cache_allocator)
		if tl.success(r.errs) {
			for item in jx.array_items(jx.get(r.result, "list")) {
				soil_type := strings.to_upper(jx.string_value(item, "soilType"), cache_allocator)
				distance := jx.int_value(item, "distance")
				rate := jx.double_value(item, "rate")
				capillary_rise_rates_add_rate(
					&g_capillary_rise_rates,
					soil_type,
					distance,
					rate,
					cache_allocator,
				)
			}
		}
		g_capillary_rise_rates_initialized = true
	}
	return &g_capillary_rise_rates
}

// C++: (anonymous namespace) struct RPSCDRes
//
// `unset` defaults to `false` here vs the C++'s `bool unset{true}`; harmless,
// nothing ever reads this field (not fcSatPwpFromKA5textureClass, not its
// callers).
Rpscd_Res :: struct {
	sat: f64 `unit:"%" unit_guess:"high"`, // [vol%]
	fc:  f64 `unit:"%" unit_guess:"high"`, // [vol%]
	pwp: f64 `unit:"%" unit_guess:"high"`, // [vol%]
}

@(private)
g_soil_characteristic_data: map[string]map[int]Rpscd_Res
@(private)
g_soil_characteristic_data_initialized: bool
@(private)
g_soil_characteristic_data_file_errors: tl.Errors

// C++: (anonymous namespace) EResult<RPSCDRes> readPrincipalSoilCharacteristicData(
//        const string& pathToSoilDir, const string& soilType, double rawDensity)
read_principal_soil_characteristic_data :: proc(
	path_to_soil_dir: string,
	soil_type: string,
	raw_density: f64,
	allocator := context.allocator,
) -> tl.EResult(Rpscd_Res) {
	sync.guard(&g_tables_lock)
	if !g_soil_characteristic_data_initialized {
		// Process-lifetime, like the C++ function-local static this stands in for -
		// NOT `allocator`, which for a server is one request's arena. See
		// tools.process_cache_allocator.
		cache_allocator := tl.process_cache_allocator()
		r := read_table(path_to_soil_dir, "SoilCharacteristicData.json", cache_allocator)
		if tl.success(r.errs) {
			if g_soil_characteristic_data == nil {
				g_soil_characteristic_data = make(map[string]map[int]Rpscd_Res, cache_allocator)
			}
			for item in jx.array_items(jx.get(r.result, "list")) {
				ac := jx.double_value(item, "airCapacity")
				fc := jx.double_value(item, "fieldCapacity")
				nfc := jx.double_value(item, "nFieldCapacity")
				res := Rpscd_Res {
					sat = ac + fc,
					fc  = fc,
					pwp = fc - nfc,
				}
				key := strings.to_upper(jx.string_value(item, "soilType"), cache_allocator)
				if key not_in g_soil_characteristic_data {
					g_soil_characteristic_data[key] = make(map[int]Rpscd_Res, cache_allocator)
				}
				inner := g_soil_characteristic_data[key]
				inner[int(jx.double_value(item, "soilRawDensity") / 100.0)] = res
				g_soil_characteristic_data[key] = inner
			}
		} else {
			tl.append_errors(&g_soil_characteristic_data_file_errors, r.errs)
		}
		g_soil_characteristic_data_initialized = true
	}

	res: tl.EResult(Rpscd_Res)
	res.allocator = allocator

	inner, ok := g_soil_characteristic_data[soil_type]
	if ok {
		rd10 := int(raw_density * 10)
		delta := rd10 < 15 ? 2 : -2

		v, vok := inner[rd10]
		for !vok && rd10 >= 11 && rd10 <= 19 {
			rd10 += delta
			v, vok = inner[rd10]
		}
		if vok {
			res.result = v
		} else {
			tl.append_errorf(
				&res,
				"Couldn't find soil characteristic data for soil type %s and raw density %g",
				soil_type,
				raw_density,
			)
		}
		return res
	}

	tl.append_errors(&res, g_soil_characteristic_data_file_errors)
	return res
}

@(private)
g_soil_characteristic_modifier: map[string]map[int]Rpscd_Res
@(private)
g_soil_characteristic_modifier_initialized: bool
@(private)
g_soil_characteristic_modifier_file_errors: tl.Errors

// C++: (anonymous namespace) EResult<RPSCDRes> readSoilCharacteristicModifier(
//        const string& pathToSoilDir, const string& soilType, double organicMatter)
read_soil_characteristic_modifier :: proc(
	path_to_soil_dir: string,
	soil_type: string,
	organic_matter: f64,
	allocator := context.allocator,
) -> tl.EResult(Rpscd_Res) {
	sync.guard(&g_tables_lock)
	if !g_soil_characteristic_modifier_initialized {
		// Process-lifetime - see read_principal_soil_characteristic_data above.
		cache_allocator := tl.process_cache_allocator()
		r := read_table(path_to_soil_dir, "SoilCharacteristicModifier.json", cache_allocator)
		if tl.success(r.errs) {
			if g_soil_characteristic_modifier == nil {
				g_soil_characteristic_modifier = make(map[string]map[int]Rpscd_Res, cache_allocator)
			}
			for item in jx.array_items(jx.get(r.result, "list")) {
				ac := jx.double_value(item, "airCapacity")
				fc := jx.double_value(item, "fieldCapacity")
				nfc := jx.double_value(item, "nFieldCapacity")
				res := Rpscd_Res {
					sat = ac + fc,
					fc  = fc,
					pwp = fc - nfc,
				}
				key := strings.to_upper(jx.string_value(item, "soilType"), cache_allocator)
				if key not_in g_soil_characteristic_modifier {
					g_soil_characteristic_modifier[key] = make(map[int]Rpscd_Res, cache_allocator)
				}
				inner := g_soil_characteristic_modifier[key]
				inner[int(jx.double_value(item, "organicMatter") * 10)] = res
				g_soil_characteristic_modifier[key] = inner
			}
		} else {
			tl.append_errors(&g_soil_characteristic_modifier_file_errors, r.errs)
		}
		g_soil_characteristic_modifier_initialized = true
	}

	res: tl.EResult(Rpscd_Res)
	res.allocator = allocator

	inner, ok := g_soil_characteristic_modifier[strings.to_upper(soil_type, allocator)]
	if ok {
		v, vok := inner[int(organic_matter * 10)]
		if vok {
			res.result = v
		} else {
			tl.append_errorf(
				&res,
				"Couldn't find soil characteristic data for soil type %s and organic matter %g",
				soil_type,
				organic_matter,
			)
		}
		return res
	}

	tl.append_errors(&res, g_soil_characteristic_modifier_file_errors)
	return res
}
