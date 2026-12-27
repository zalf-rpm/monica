// MONICA's general parameter sets (monica-parameters/general/*.json) are the
// structs' defaults: a format 2 document that leaves a set out gets exactly
// them, nothing is read. Checked against ${MONICA_PARAMETERS}/general (both
// the old and the format 2 names are read): each file merged onto the
// defaults changes no field. Without MONICA_PARAMETERS the test does nothing
// (CI sets it, odin.yml "General parameters").
package tests

import "core:fmt"
import "core:os"
import "core:reflect"
import "core:strings"
import "core:testing"
import p "../src/monica/params"
import "../src/monica/soil_params"
import jx "../src/support/jsonx"
import tl "../src/support/tools"

// the fields of a and b (the same struct type) that differ, "name: a -> b"
@(private = "file")
diff_fields :: proc(a, b: any, prefix: string, out: ^[dynamic]string) {
	ti := reflect.type_info_base(type_info_of(a.id))
	if _, is_map := ti.variant.(^reflect.Type_Info_Map); is_map {
		// reflect.equal doesn't compare maps
		if fmt.tprint(a) != fmt.tprint(b) {
			append(out, fmt.tprintf("%s: %v -> %v", prefix, a, b))
		}
		return
	}
	if _, is_struct := ti.variant.(^reflect.Type_Info_Struct); !is_struct {
		if !reflect.equal(a, b, true) {
			append(out, fmt.tprintf("%s: %v -> %v", prefix, a, b))
		}
		return
	}
	for f in reflect.struct_fields_zipped(a.id) {
		name := prefix == "" ? f.name : strings.concatenate({prefix, ".", f.name}, context.temp_allocator)
		fa := reflect.struct_field_value(a, f)
		fb := reflect.struct_field_value(b, f)
		diff_fields(fa, fb, name, out)
	}
}

@(private = "file")
general_file :: proc(t: ^testing.T, dir, name: string) -> (jx.Value, bool) {
	r := jx.read_and_parse_json_file(strings.concatenate({dir, "/general/", name}, context.temp_allocator), context.temp_allocator)
	testing.expectf(t, tl.success(r.errs), "%s: %v", name, r.errors)
	return r.result, tl.success(r.errs)
}

@(test)
test_general_parameters_are_the_defaults :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	dir, found := os.lookup_env("MONICA_PARAMETERS", context.temp_allocator)
	if !found || !os.is_dir(strings.concatenate({dir, "/general"}, context.temp_allocator)) {
		return
	}
	check :: proc(t: ^testing.T, name: string, d, m: any) {
		diffs: [dynamic]string
		diff_fields(d, m, "", &diffs)
		for x in diffs {
			testing.expectf(t, false, "general/%s: %s", name, x)
		}
	}
	if j, ok := general_file(t, dir, "crop.json"); ok {
		d := p.make_crop_module_parameters(context.allocator)
		m := p.make_crop_module_parameters(context.allocator)
		p.crop_module_parameters_merge(&m, j)
		check(t, "crop.json", d, m)
	}
	if j, ok := general_file(t, dir, "environment.json"); ok {
		d := p.make_environment_parameters()
		m := p.make_environment_parameters()
		p.environment_parameters_merge(&m, j, context.allocator)
		check(t, "environment.json", d, m)
	}
	if j, ok := general_file(t, dir, "soil-moisture.json"); ok {
		d := p.make_soil_moisture_module_parameters()
		m := p.make_soil_moisture_module_parameters()
		p.soil_moisture_module_parameters_merge(&m, j)
		check(t, "soil-moisture.json", d, m)
	}
	if j, ok := general_file(t, dir, "soil-organic.json"); ok {
		d := p.make_soil_organic_module_parameters()
		m := p.make_soil_organic_module_parameters()
		p.soil_organic_module_parameters_merge(&m, j)
		check(t, "soil-organic.json", d, m)
	}
	if j, ok := general_file(t, dir, "soil-temperature.json"); ok {
		d := p.make_soil_temperature_module_parameters()
		m := p.make_soil_temperature_module_parameters()
		p.soil_temperature_module_parameters_merge(&m, j)
		check(t, "soil-temperature.json", d, m)
	}
	if j, ok := general_file(t, dir, "soil-transport.json"); ok {
		d := p.make_soil_transport_module_parameters()
		m := p.make_soil_transport_module_parameters()
		p.soil_transport_module_parameters_merge(&m, j)
		check(t, "soil-transport.json", d, m)
	}
}

// The soil tables built in (monica/soil_params/tables) are monica-parameters/soil's.
@(test)
test_built_in_soil_tables :: proc(t: ^testing.T) {
	dir, found := os.lookup_env("MONICA_PARAMETERS", context.temp_allocator)
	if !found || !os.is_dir(strings.concatenate({dir, "/soil"}, context.temp_allocator)) {
		return
	}
	for name in ([]string{"CapillaryRiseRates.json", "SoilCharacteristicData.json", "SoilCharacteristicModifier.json"}) {
		data, err := os.read_entire_file(strings.concatenate({dir, "/soil/", name}, context.temp_allocator), context.temp_allocator)
		testing.expectf(t, err == nil, "%s: %v", name, err)
		testing.expectf(t, string(data) == soil_params.built_in_table(name), "monica/soil_params/tables/%s isn't monica-parameters/soil/%s", name, name)
	}
}
