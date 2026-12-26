// Format 2's values checked against the fields they fill (docs/format2/README.md,
// Rules; step 4): a key's field - found by its name in the struct of the
// key's kind - gives the type and, in its `unit` tag, the unit.
//
// - a number field: a number, or [number, "unit"] - a unit that fits the
//   field's is converted (the value in the env is the plain number, in the
//   field's unit), one that doesn't is an error. A field without a unit
//   (`unit:""`: ids, counts, flags) takes no unit; one whose unit is a guess
//   (`unit_guess` not "high") takes only its own unit.
// - a whole number, true/false, a text, a date (a text), a list of numbers
//   (or [[numbers], "unit"]): checked the same way.
// - a key read into a field of another name: FIELD_ALIASES.
// - a key without a field (structure, nested parameter sets, values read
//   another way) isn't checked here.
//
// The converter writes today's values as MONICA 3 read them (conv_value_for
// below), so an old file gives the same results and its converted document
// passes these checks.
package run

import "base:runtime"
import "core:fmt"
import "core:slice"
import "core:reflect"
import "core:strconv"
import "core:strings"
import core "../core"
import nm "../names"
import p "../params"
import "../soil_params"
import clim "../../support/climate"
import d "../../support/date"
import jx "../../support/jsonx"
import tl "../../support/tools"
import un "../../support/units"

// The structs whose fields a kind's keys fill (the merges' first arguments).
kind_structs :: proc(kind: nm.Names_Kind) -> [2]typeid {
	#partial switch kind {
	case .Site:
		return {p.Site_Parameters, nil}
	case .Soil_Layer:
		return {soil_params.Soil_Parameters, nil}
	case .Simulation:
		return {p.Simulation_Parameters, nil}
	case .Auto_Irrigation:
		return {p.Automatic_Irrigation_Parameters, nil}
	case .Irrigation:
		return {p.Irrigation_Parameters, nil}
	case .NMin_Application:
		return {p.NMin_Application_Parameters, nil}
	case .Mineral_Fertilizer:
		return {p.Mineral_Fertilizer_Parameters, nil}
	case .Organic_Fertilizer:
		return {p.Organic_Fertilizer_Parameters, p.Organic_Matter_Parameters}
	case .Crop_Residue:
		return {p.Crop_Residue_Parameters, p.Organic_Matter_Parameters}
	case .Species:
		return {p.Species_Parameters, nil}
	case .Cultivar:
		return {p.Cultivar_Parameters, nil}
	case .Yield_Component:
		return {p.Yield_Component, nil}
	case .Crop_Module:
		return {p.Crop_Module_Parameters, nil}
	case .Environment:
		return {p.Environment_Parameters, nil}
	case .Soil_Moisture:
		return {p.Soil_Moisture_Module_Parameters, nil}
	case .Soil_Temperature:
		return {p.Soil_Temperature_Module_Parameters, nil}
	case .Soil_Transport:
		return {p.Soil_Transport_Module_Parameters, nil}
	case .Soil_Organic:
		return {p.Soil_Organic_Module_Parameters, nil}
	case .Stics:
		return {p.Stics_Parameters, nil}
	case .Modules:
		return {p.Modules_Config, nil}
	case .Module_Config:
		return {p.Module_Config, nil}
	case .Cultivation_Method:
		return {Cultivation_Method, nil}
	case .Workstep:
		return {Workstep, nil}
	case .Sowing:
		return {Sowing_Data, nil}
	case .Transplant:
		return {Transplant_Data, Sowing_Data}
	case .Automatic_Sowing:
		return {Automatic_Sowing_Data, Sowing_Data}
	case .Harvest:
		return {Harvest_Data, nil}
	case .Automatic_Harvest:
		return {Automatic_Harvest_Data, Harvest_Data}
	case .Cutting:
		return {Cutting_Data, nil}
	case .Mineral_Fertilization:
		return {Mineral_Fertilization_Data, nil}
	case .N_Demand_Fertilization:
		return {N_Demand_Fertilization_Data, nil}
	case .Organic_Fertilization:
		return {Organic_Fertilization_Data, nil}
	case .Tillage:
		return {Tillage_Data, nil}
	case .Irrigation_Workstep:
		return {Irrigation_Data, nil}
	case .Automatic_Irrigation:
		return {Automatic_Irrigation_Data, nil}
	case .Set_Value:
		return {Set_Value_Data, nil}
	case .Save_State:
		return {Save_State_Data, nil}
	case .Csv_Options:
		return {clim.Csv_Via_Header_Options, nil}
	case .Intercropping:
		return {p.Crop_Module_Parameters, nil}
	case .Serialized_Load, .Serialized_Save:
		return {p.Simulation_Parameters, nil}
	case .Avg_Soil_Temp:
		return {Automatic_Sowing_Data, nil}
	case .Harvest_Organ:
		return {core.Harvest_Spec_Value, nil}
	}
	return {}
}

// The keys whose field has another name (the merges read them so).
@(rodata)
FIELD_ALIASES := [?]struct {
	kind:       nm.Names_Kind,
	key, field: string,
}{
	{.Csv_Options, "header_lines", "no_of_header_lines"},
	{.Csv_Options, "header_line", "line_no_of_header_line"},
	{.Csv_Options, "data_start_line", "line_no_of_data_start"},
	{.Csv_Options, "data_end_line", "line_no_of_data_end"},
	{.Csv_Options, "units_line", "line_no_of_units_line"},
	{.Intercropping, "k_s", "intercropping_k_s"},
	{.Intercropping, "k_t", "intercropping_k_t"},
	{.Intercropping, "ph_reduction", "intercropping_ph_reduction"},
	{.Intercropping, "dvs_ph_reduction", "intercropping_dvs_ph_reduction"},
	{.Intercropping, "use_auto_ph_reduction", "intercropping_auto_ph_reduction"},
	{.Intercropping, "reader_sr", "intercropping_reader_sr"},
	{.Intercropping, "writer_sr", "intercropping_writer_sr"},
	{.Serialized_Load, "at_start", "load_serialized_monica_state_at_start"},
	{.Serialized_Load, "from_json", "deserialized_monica_state_from_json"},
	{.Serialized_Load, "path", "path_to_load_serialization_file"},
	{.Serialized_Load, "model_only", "load_serialized_model_only"},
	{.Serialized_Save, "at_end", "serialize_monica_state_at_end"},
	{.Serialized_Save, "to_json", "serialize_monica_state_at_end_to_json"},
	{.Serialized_Save, "path", "path_to_serialization_at_end_file"},
	{.Serialized_Save, "at", "serialize_monica_state_at"},
	{.Save_State, "no_of_previous_days_serialized_climate_data", "climate_days"},
	{.Avg_Soil_Temp, "depth", "soil_depth_for_averaging"},
	{.Avg_Soil_Temp, "days", "days_in_soil_temp_window"},
	{.Avg_Soil_Temp, "min_temperature", "sowing_if_above_avg_soil_temp"},
}

// What a key's field says about its value.
Field_Spec :: struct {
	type:     ^runtime.Type_Info,
	unit:     string,
	has_unit: bool, // a unit tag (unit "" too: no unit)
	sure:     bool, // the unit isn't a guess
}

// The field of `key` in a kind's structs: a field of that name, also in the
// structs it embeds (`using`) and - if none - in its struct fields.
field_spec :: proc(kind: nm.Names_Kind, key: string) -> (fs: Field_Spec, ok: bool) {
	key := key
	for al in FIELD_ALIASES {
		if al.kind == kind && al.key == key {
			key = al.field
			break
		}
	}
	for T in kind_structs(kind) {
		if T == nil {
			continue
		}
		if fs, ok = field_in(type_info_of(T), key, 0); ok {
			return
		}
	}
	return
}

@(private = "file")
field_in :: proc(ti: ^runtime.Type_Info, key: string, depth: int) -> (fs: Field_Spec, ok: bool) {
	base := runtime.type_info_base(ti)
	st, is_struct := base.variant.(^runtime.Type_Info_Struct)
	if !is_struct {
		return
	}
	n := int(st.field_count)
	for i in 0 ..< n {
		if st.names[i] == key && .Using not_in st.field_flags[i] {
			tag := reflect.Struct_Tag(st.tags[i])
			fs.type = st.types[i]
			fs.unit, fs.has_unit = reflect.struct_tag_lookup(tag, "unit")
			guess, has_guess := reflect.struct_tag_lookup(tag, "unit_guess")
			fs.sure = !has_guess || guess == "high"
			return fs, true
		}
	}
	for i in 0 ..< n {
		if .Using in st.field_flags[i] {
			if fs, ok = field_in(st.types[i], key, depth); ok {
				return
			}
		}
	}
	if depth == 0 {
		for i in 0 ..< n {
			if .Using not_in st.field_flags[i] && is_plain_struct(st.types[i]) {
				if fs, ok = field_in(st.types[i], key, depth + 1); ok {
					return
				}
			}
		}
	}
	return
}

@(private = "file")
is_plain_struct :: proc(ti: ^runtime.Type_Info) -> bool {
	if ti.id == d.Date {
		return false
	}
	_, ok := runtime.type_info_base(ti).variant.(^runtime.Type_Info_Struct)
	return ok
}

Value_Shape :: enum u8 {
	Other, // not checked
	Number,
	Integer,
	Bool,
	Text,
	Date,
	Numbers, // a list (of lists ...) of numbers
	Texts,
	Bools,
}

shape_of :: proc(ti: ^runtime.Type_Info) -> Value_Shape {
	if ti == nil {
		return .Other
	}
	if ti.id == d.Date {
		return .Date
	}
	#partial switch v in runtime.type_info_base(ti).variant {
	case ^runtime.Type_Info_Float:
		return .Number
	case ^runtime.Type_Info_Integer:
		return .Integer
	case ^runtime.Type_Info_Boolean:
		return .Bool
	case ^runtime.Type_Info_String:
		return .Text
	case ^runtime.Type_Info_Dynamic_Array:
		return elems_shape(v.elem)
	case ^runtime.Type_Info_Slice:
		return elems_shape(v.elem)
	case ^runtime.Type_Info_Array:
		return elems_shape(v.elem)
	}
	return .Other
}

@(private = "file")
elems_shape :: proc(elem: ^runtime.Type_Info) -> Value_Shape {
	#partial switch shape_of(elem) {
	case .Number, .Integer, .Numbers:
		return .Numbers
	case .Text:
		return .Texts
	case .Bool:
		return .Bools
	}
	return .Other
}

// A value of a kind's key, checked; converted into the field's unit. `errs`
// gets what doesn't fit (with `where_` and the key).
check_value :: proc(
	kind: nm.Names_Kind,
	key: string,
	v: jx.Value,
	where_: string,
	errs: ^tl.Errors,
	a: Allocator,
) -> jx.Value {
	fs, ok := field_spec(kind, key)
	if !ok {
		return v
	}
	shape := shape_of(fs.type)
	if shape == .Other || jx.is_null(v) {
		return v
	}
	err :: proc(errs: ^tl.Errors, where_, key, msg: string) {
		tl.append_errorf(errs, "format 2: %s.%s: %s", where_, key, msg)
	}
	switch shape {
	case .Other:
	case .Bool:
		if !jx.is_bool(v) {
			err(errs, where_, key, fmt.tprintf("true or false, not %s", jx.dump(v, context.temp_allocator)))
		}
	case .Text:
		if !jx.is_string(v) {
			err(errs, where_, key, fmt.tprintf("a text, not %s", jx.dump(v, context.temp_allocator)))
		}
	case .Date:
		if !jx.is_string(v) {
			err(errs, where_, key, fmt.tprintf("a date (\"YYYY-MM-DD\"), not %s", jx.dump(v, context.temp_allocator)))
		} else if dt := d.from_iso_date_string(jx.string_value_of(v)); !d.is_valid(dt) {
			err(errs, where_, key, fmt.tprintf("a date (\"YYYY-MM-DD\"), not \"%s\"", jx.string_value_of(v)))
		}
	case .Texts:
		for x in jx.array_items(v) {
			if !jx.is_string(x) {
				err(errs, where_, key, fmt.tprintf("a list of texts, not %s", jx.dump(v, context.temp_allocator)))
				break
			}
		}
		if !jx.is_array(v) {
			err(errs, where_, key, fmt.tprintf("a list of texts, not %s", jx.dump(v, context.temp_allocator)))
		}
	case .Bools:
		ok := jx.is_array(v)
		for x in jx.array_items(v) {
			ok = ok && jx.is_bool(x)
		}
		if !ok {
			err(errs, where_, key, fmt.tprintf("a list of true/false, not %s", jx.dump(v, context.temp_allocator)))
		}
	case .Number, .Integer, .Numbers:
		val, unit, has_unit := split_unit(v, shape == .Numbers)
		if !numbers_ok(val, shape) {
			what := shape == .Number ? "a number" : shape == .Integer ? "a whole number" : "a list of numbers"
			err(errs, where_, key, fmt.tprintf("%s or [%s, \"unit\"], not %s", what, shape == .Numbers ? "[...]" : "value", jx.dump(v, context.temp_allocator)))
			return v
		}
		if !has_unit || strings.trim_space(unit) == "" {
			return val
		}
		if !fs.has_unit {
			return v // unknown: as written
		}
		if fs.unit == "" {
			err(errs, where_, key, fmt.tprintf("has no unit, not '%s'", unit))
			return val
		}
		c, cerr := un.conversion(unit, fs.unit)
		if cerr != "" {
			err(errs, where_, key, cerr)
			return val
		}
		if c.op == .NONE && c.offset_from == 0 {
			return val
		}
		if !fs.sure {
			err(errs, where_, key, fmt.tprintf("'%s' would be converted to '%s', but that unit is a guess - give the value in %s (without a unit) or tell the MONICA team", unit, fs.unit, fs.unit))
			return val
		}
		if shape == .Integer {
			err(errs, where_, key, fmt.tprintf("a whole number in %s, not in '%s'", fs.unit, unit))
			return val
		}
		return convert_numbers(val, c, a)
	}
	return v
}

// [value, "unit"] -> value, unit; a list field: [[...], "unit"] (a plain list
// has no unit)
split_unit :: proc(v: jx.Value, is_list: bool) -> (val: jx.Value, unit: string, has_unit: bool) {
	arr, is_arr := v.(jx.Array)
	if !is_arr || len(arr) != 2 || !jx.is_string(arr[1]) {
		return v, "", false
	}
	if is_list && !jx.is_array(arr[0]) {
		return v, "", false
	}
	return arr[0], jx.string_value_of(arr[1]), true
}

@(private = "file")
numbers_ok :: proc(v: jx.Value, shape: Value_Shape) -> bool {
	#partial switch shape {
	case .Number:
		return jx.is_number(v)
	case .Integer:
		if !jx.is_number(v) {
			return false
		}
		x := jx.number_value(v)
		return x == f64(i64(x))
	case .Numbers:
		arr, ok := v.(jx.Array)
		if !ok {
			return false
		}
		for x in arr {
			if !jx.is_number(x) && !numbers_ok(x, .Numbers) {
				return false
			}
		}
		return true
	}
	return false
}

@(private = "file")
convert_numbers :: proc(v: jx.Value, c: un.Conversion, a: Allocator) -> jx.Value {
	if jx.is_number(v) {
		return jx.f(un.apply(c, jx.number_value(v)))
	}
	arr, ok := v.(jx.Array)
	if !ok {
		return v
	}
	out := make(jx.Array, len(arr), a)
	for x, i in arr {
		out[i] = convert_numbers(x, c, a)
	}
	return jx.Value(out)
}

// ---------------------------------------------------------------------------
// the converter: today's values as MONICA 3 read them

// The merges that convert a unit themselves (transform_if_percent,
// transform_if_not_meters): MONICA 3 converted [v, "%"] (and [v, "cm"], ...)
// for these keys and ignored the unit everywhere else. tools/
// check_format2_names.py checks the list against the merges.
MERGE_UNIT_TRANSFORMS :: [?]struct {
	kind:   nm.Names_Kind,
	key:    string,
	meters: bool, // transform_if_not_meters (mm, cm, dm); else transform_if_percent (%)
}{
	{.Stics, "organic_carbon_min_pdenit", false},
	{.Stics, "organic_carbon_max_pdenit", false},
	{.Auto_Irrigation, "fill_to_nfc", false},
	{.Auto_Irrigation, "trigger_below_nfc", false},
	{.Auto_Irrigation, "critical_moisture_depth", true},
	{.Automatic_Sowing, "min_asw", false},
	{.Automatic_Sowing, "max_asw", false},
	{.Automatic_Harvest, "min_asw", false},
	{.Automatic_Harvest, "max_asw", false},
	{.Harvest_Organ, "export_share", false},
	{.Cutting, "max_assimilation_rate_after_cut", false},
	{.Soil_Layer, "sand", false},
	{.Soil_Layer, "clay", false},
	{.Soil_Layer, "stone_content", false},
	{.Soil_Layer, "field_capacity", false},
	{.Soil_Layer, "pore_volume", false},
	{.Soil_Layer, "permanent_wilting_point", false},
	{.Soil_Layer, "initial_moisture_of_fc", false},
	{.Soil_Layer, "organic_carbon", false},
	{.Soil_Layer, "organic_matter", false},
	{.Soil_Layer, "thickness", true},
}

@(private = "file")
merge_converts :: proc(kind: nm.Names_Kind, key, unit: string) -> bool {
	u := strings.trim_space(unit)
	for t in MERGE_UNIT_TRANSFORMS {
		if t.kind != kind || t.key != key {
			continue
		}
		return t.meters ? (u == "mm" || u == "cm" || u == "dm") : u == "%"
	}
	return false
}

// A value of today's files as MONICA 3 read it, in format 2's form: its unit
// stays (documentation), as the field's unit if MONICA 3 ignored another one
// (with a warning), a description (a third element) is left out; a text with
// a number in it is a number, ... - so the converted
// document gives the same results and passes check_value.
conv_value_for :: proc(
	kind: nm.Names_Kind,
	key: string, // the new name
	v_: jx.Value,
	where_: string,
	errs: ^tl.Errors,
	a: Allocator,
) -> jx.Value {
	v := v_
	fs, ok := field_spec(kind, key)
	if !ok {
		return v
	}
	shape := shape_of(fs.type)
	if shape == .Other || jx.is_null(v) {
		return v
	}
	// {"value": x}: x
	if o, is_obj := v.(jx.Object); is_obj {
		if x := jx.get(v, "value"); !jx.is_null(x) && len(o) <= 2 {
			return conv_value_for(kind, key, x, where_, errs, a)
		}
		return v
	}
	warn :: proc(errs: ^tl.Errors, where_, key: string, v: jx.Value, msg: string) {
		tl.append_warningf(errs, "convert: %s.%s: %s: %s", where_, key, jx.dump(v, context.temp_allocator), msg)
	}
	switch shape {
	case .Other, .Date, .Texts:
	case .Bool:
		if s, is_str := v.(jx.String); is_str {
			u := strings.to_upper(string(s), context.temp_allocator)
			if u == "TRUE" || u == "FALSE" {
				return jx.b(u == "TRUE")
			}
		}
		if arr, is_arr := v.(jx.Array); is_arr && len(arr) > 0 && jx.is_bool(arr[0]) {
			return arr[0]
		}
	case .Text:
		if arr, is_arr := v.(jx.Array); is_arr && len(arr) > 0 && jx.is_string(arr[0]) {
			return arr[0]
		}
	case .Bools:
		// [[bools], "unit"]: MONICA 3 read the list
		if arr, is_arr := v.(jx.Array); is_arr && len(arr) > 1 && jx.is_array(arr[0]) && jx.is_string(arr[1]) {
			return arr[0]
		}
	case .Number, .Integer, .Numbers:
		if s, is_str := v.(jx.String); is_str && shape != .Numbers {
			if x, pok := strconv.parse_f64(string(s)); pok {
				return jx.f(shape == .Integer ? f64(i64(x)) : x)
			}
			return v
		}
		// [v, "unit", "description"]: the description was documentation only
		if arr, is_arr := v.(jx.Array); is_arr && len(arr) > 2 && jx.is_string(arr[1]) && !jx.is_string(arr[0]) {
			v = jx.Value(jx.Array(slice.clone_to_dynamic(arr[:2], a)))
		}
		val, unit, has_unit := split_unit(v, shape == .Numbers)
		if !has_unit {
			// [v, x, ...] with something else than a unit: MONICA 3 read v
			if arr, is_arr := v.(jx.Array); is_arr && shape != .Numbers && len(arr) > 0 && jx.is_number(arr[0]) {
				return arr[0]
			}
			return v
		}
		u := strings.trim_space(unit)
		if u == "" {
			return val
		}
		if merge_converts(kind, key, u) {
			return v // the reader converts it as the merge did
		}
		if !fs.has_unit || fs.unit == "" {
			return val
		}
		// the unit stays: it documents the value
		c, cerr := un.conversion(u, fs.unit)
		if cerr == "" && c.op == .NONE && c.offset_from == 0 {
			return v // the same unit
		}
		with_field_unit := [2]jx.Value{val, jx.s(fs.unit, a)}
		// today's amounts leave out the "per ha" ([70, "kg N"]): meant so
		if strings.has_suffix(fs.unit, " ha-1") {
			c2, cerr2 := un.conversion(strings.concatenate({u, " ha-1"}, context.temp_allocator), fs.unit)
			if cerr2 == "" && c2.op == .NONE {
				return jx.Value(jx.Array(slice.clone_to_dynamic(with_field_unit[:], a)))
			}
		}
		warn(errs, where_, key, v, fmt.tprintf("MONICA 3 ignored the unit and read the value in %s - written with that unit", fs.unit))
		return jx.Value(jx.Array(slice.clone_to_dynamic(with_field_unit[:], a)))
	}
	return v
}

// check_value with the first of `kinds` that has a field of the key (a
// workstep's own keys, then the common ones)
check_value_in :: proc(
	kinds: []nm.Names_Kind,
	key: string,
	v: jx.Value,
	where_: string,
	errs: ^tl.Errors,
	a: Allocator,
) -> jx.Value {
	for k in kinds {
		if _, ok := field_spec(k, key); ok {
			return check_value(k, key, v, where_, errs, a)
		}
	}
	return v
}
