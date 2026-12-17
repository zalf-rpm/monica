// The reference of format 2's parameters (docs/format2/README.md, step 4): every
// parameter set, every name with its value, unit and old names, and where
// the set stands in a document. Written from the same tables as the reader
// and the JSON Schema (monica/names, format2_check.odin), so it can't say
// something else than MONICA reads. `monica-run reference FILE` writes it;
// docs/format2/reference.md is that file (a test checks that it is current).
package run

import "core:fmt"
import "core:slice"
import "core:strings"
import mio "../io"
import nm "../names"
import jx "../../support/jsonx"

// the document's sections, in the order of F2_TOP_KEYS
@(private = "file")
TOP_DESCRIPTIONS := [?]struct {
	key, what: string,
}{
	{"format", "`\"monica/2\"` - required"},
	{"include_base_path", "where parameter set includes are read from (default `${MONICA_PARAMETERS}/`)"},
	{"run", "`start`, `end` (dates)"},
	{"climate", "`files` (one or a list) with `csv` (its options and `columns`), or `data` / `text`; `capnp`: Cap'n Proto sturdy refs to TimeSeries services, merged with the files' data (the servers read them); `annual_average_temperature`, `annual_temperature_amplitude` [°C]"},
	{"site", "[Site](#site), with `soil_profile` and `groundwater_information`"},
	{"parameters", "the model's parameter sets: " + "`simulation`, `crop_module`, `environment`, `soil_moisture`, `soil_organic`, `soil_temperature`, `soil_transport`; one left out is MONICA's defaults, the same as `general/crop.json`, `general/environment.json`, ..."},
	{"library", "`crops`, `mineral_fertilizers`, `organic_fertilizers` by id - what the worksteps name; `outputs`: output names (name -> definition as a column object, a file `{\"include\": \"my-outputs.jsonc\"}`, a built-in set or a list of them; always on: the readable names, `src/monica/io/outputs-named.jsonc`; `{\"include\": \"monica:monica3\"}`: MONICA 3's names, `outputs.jsonc`; `{\"include\": \"monica:icasa\"}`: the ICASA codes)"},
	{"rotation", "a list of [Cultivation Method](#cultivation-method)s"},
	{"rotations", "a list of `{start, end, rotation}`"},
	{"modules", "[Modules](#modules): which module computes what"},
	{"output", "`file`, `write_file`, `file_per_event`, `rows_as_objects`, `csv` (its options), `events`"},
	{"intercrops", "crops grown together with the one of `rotation`/`rotations` (intercropping, `docs/intercropping.md`): a list of `{rotation` or `rotations, output}`, each crop its own run and output (the servers reply with both, `{\"1\": ..., \"2\": ...}`); today one intercrop"},
	{"custom_id", "servers: any value, returned in the reply (`customId`); `{\"nodata\": true}` returns at once without running"},
	{"shared_id", "servers (ZeroMQ): a text sent ahead of the reply (a router's frame)"},
}

// the values the fields don't say (read another way than by the field's type)
@(private = "file", rodata)
VALUE_TEXTS := [?]struct {
	kind:       nm.Names_Kind,
	key, value: string,
}{
	{.Simulation, "evapotranspiration_method", "text: `\"FAO-56-Dual\"` (the dual Kc method) or `\"Penman-Monteith\"` (default)"},
	{.Environment, "atmospheric_co2_by_year", "`{\"year\": ppm, ...}`"},
	{.Environment, "atmospheric_o3_by_year", "`{\"year\": ppb, ...}`"},
	{.Environment, "rcp", "the RCP: `85`, `8.5`, `\"rcp85\"` (19, 26, 34, 45, 60, 70, 85)"},
	{.Workstep, "at", "text: an event (`after` it, `days` 1)"},
	{.Harvest, "crop_usage", "text: `\"green-manure\"` or `\"biomass-production\"` (default)"},
	{.Automatic_Harvest, "crop_usage", "text: `\"green-manure\"` or `\"biomass-production\"` (default)"},
	{.Cutting, "export", "true/false"},
	{.Cutting, "export_shares", "`{\"organ\": fraction, ...}`"},
	{.Cutting, "organs", "`{\"organ\": [value, \"unit\", \"cut\"/\"left\"], ...}`: unit `%`, `kg ha-1`, `m2 m-2` (leaf)"},
	{.Set_Value, "output_id", "an output id (as in `output.events`)"},
	{.Set_Value, "value", "a value; a list (per layer); an output id (its value); `[\"=\", a, op, b]`"},
	{.Save_State, "path", "text: the file; `{date}` is replaced by the day; ending in `.gz`: gzip"},
	{.Serialized_Save, "at", "list of texts: dates (`\"1995-06-15\"`), patterns (`\"xxxx-12-31\"`), events (`\"Harvest\"`) - saved at the end of each such day"},
	{.Csv_Options, "decimal_separator", "text: `\".\"` or `\",\"`"},
	{.Csv_Options, "missing_values", "list of texts and numbers: such a field is no value"},
}

format2_reference :: proc(allocator := context.allocator) -> string {
	top_keys := F2_TOP_KEYS
	assert(len(TOP_DESCRIPTIONS) == len(top_keys))
	b := strings.builder_make(allocator)

	strings.write_string(&b, "# MONICA format 2: reference\n\n")
	strings.write_string(&b, "Written by `monica-run reference FILE` from the names and fields MONICA reads - don't edit it.\n")
	strings.write_string(&b, "How documents are built: `docs/how-to-use.md`; the design: `docs/format2/README.md`.\n\n")
	strings.write_string(&b, "Values:\n\n")
	strings.write_string(&b, "- a number is in the unit shown; `[value, \"unit\"]` is converted into it if the unit fits, an error if it doesn't\n")
	strings.write_string(&b, "- unit *(guess)*: the unit isn't documented in the code; only that unit is taken, not converted\n")
	strings.write_string(&b, "- shares are fractions (0.8); `[80, \"%\"]` is percent\n")
	strings.write_string(&b, "- a parameter set may also be `{\"include\": \"file\", \"override\": {...}}` (relative to `include_base_path`), in a server's requests `{\"sha256\": \"...\"}` (also a soil profile; `docs/how-to-use.md`, \"Parameter sets by hash\")\n")
	strings.write_string(&b, "- old names are read with a warning; `monica-run convert` writes the new ones\n\n")

	strings.write_string(&b, "## Document\n\n| key | |\n|---|---|\n")
	for t, i in TOP_DESCRIPTIONS {
		assert(t.key == top_keys[i])
		fmt.sbprintf(&b, "| `%s` | %s |\n", t.key, t.what)
	}
	strings.write_string(&b, "\nEvery section but `format` and `include_base_path` may be `{\"include\": \"file.jsonc\"}` (relative to the document).\n")

	where_ := kind_places()
	for kind in nm.Names_Kind {
		if kind == .None || len(nm.names_of(kind)) == 0 {
			continue
		}
		write_kind(&b, kind, where_[kind][:])
	}
	write_derived_values(&b)
	write_output_shortcuts(&b)
	return strings.to_string(b)
}

// the output shortcuts (monica/io/output-events.jsonc): what each writes
@(private = "file")
write_output_shortcuts :: proc(b: ^strings.Builder) {
	strings.write_string(b, "\n## Output shortcuts (output.events)\n\n")
	strings.write_string(b, "A whole output event by name: `\"monica:<name>\"` in `output.events`, or `{\"include\": \"monica:<name>\", \"event\": ..., \"file\": ..., \"name\": ...}` to replace its event, file or section name. ")
	strings.write_string(b, "The section (with `file_per_event` the file) is named after the shortcut. The columns are output names (`library.outputs`); a file of one's own holding an event is included the same way, `{\"include\": \"my-event.jsonc\"}`.\n")
	r := jx.parse(mio.BUILTIN_OUTPUT_EVENTS_JSONC, "output-events.jsonc", context.temp_allocator)
	for m in jx.object_items(r.result) {
		fmt.sbprintf(b, "\n### `monica:%s`\n\n%s\n\n", m.key, jx.string_value_of(jx.get(m.value, "description")))
		fmt.sbprintf(b, "Event: `%s`. Columns:\n\n", jx.dump(jx.get(m.value, "event"), context.temp_allocator))
		for c in jx.array_items(jx.get(m.value, "columns")) {
			fmt.sbprintf(b, "- `%s`\n", jx.dump(c, context.temp_allocator))
		}
	}
}

// the output paths `derived.*` (monica/io/derived.odin)
@(private = "file")
write_derived_values :: proc(b: ^strings.Builder) {
	strings.write_string(b, "\n## Derived values (output paths)\n\n")
	strings.write_string(b, "Values computed by MONICA's code, for outputs: a path `derived.<name>` (in a column object, a definition of `library.outputs`, a `calc`). ")
	strings.write_string(b, "Without a crop the crop's values aren't there (written as the column's `missing` says, 0 by default). Not rounded.\n\n")
	strings.write_string(b, "| path | value | unit | |\n|---|---|---|---|\n")
	for dv in mio.DERIVED_VALUES {
		kind := "number"
		switch dv.kind {
		case .TEXT:
			kind = "text"
		case .PER_LAYER:
			kind = "number per soil layer"
		case .PER_ORGAN:
			kind = "number per organ (`\"organ\": \"leaf\"`)"
		case .NUMBER:
		}
		fmt.sbprintf(b, "| `derived.%s` | %s | %s | %s |\n", dv.name, kind, dv.unit, dv.description)
	}
}

@(private = "file")
kind_title :: proc(kind: nm.Names_Kind) -> string {
	s, _ := strings.replace_all(fmt.tprintf("%v", kind), "_", " ", context.temp_allocator)
	return s
}

// GitHub's anchor of a heading: lower case, spaces become '-'
@(private = "file")
kind_anchor :: proc(kind: nm.Names_Kind) -> string {
	s, _ := strings.replace_all(strings.to_lower(kind_title(kind), context.temp_allocator), " ", "-", context.temp_allocator)
	return s
}

@(private = "file")
kind_link :: proc(kind: nm.Names_Kind) -> string {
	return fmt.tprintf("[%s](#%s)", kind_title(kind), kind_anchor(kind))
}

// where each kind stands: the document's sections, the worksteps and the
// parameter sets that hold it
@(private = "file")
kind_places :: proc() -> (where_: [nm.Names_Kind][dynamic]string) {
	for kind in nm.Names_Kind {
		where_[kind] = make([dynamic]string, 0, 4, context.temp_allocator)
	}
	add :: proc(w: ^[nm.Names_Kind][dynamic]string, kind: nm.Names_Kind, place: string) {
		if !slice.contains(w[kind][:], place) {
			append(&w[kind], place)
		}
	}
	add(&where_, .Site, "`site`")
	for p in F2_PARAMS {
		add(&where_, p.kind, fmt.tprintf("`parameters.%s`", p.key))
	}
	add(&where_, .Modules, "`modules`")
	add(&where_, .Csv_Options, "`climate.csv`, `output.csv`")
	add(&where_, .Cultivation_Method, "`rotation`, `rotations[].rotation`")
	add(&where_, .Workstep, "every workstep (a [Cultivation Method](#cultivation-method)'s `worksteps`)")
	add(&where_, .Species, "`library.crops.ID.species`, a sowing's `crop`")
	add(&where_, .Cultivar, "`library.crops.ID.cultivar`, a sowing's `crop`")
	add(&where_, .Crop_Residue, "`library.crops.ID.residue`, a sowing's `crop`")
	add(&where_, .Mineral_Fertilizer, "`library.mineral_fertilizers.ID`")
	add(&where_, .Organic_Fertilizer, "`library.organic_fertilizers.ID`")
	for t in nm.WORKSTEP_TYPES {
		add(&where_, t.kind, fmt.tprintf("a workstep `\"type\": \"%s\"`", t.type))
	}
	for kind in nm.Names_Kind {
		for n in nm.names_of(kind) {
			if n.sub != .None {
				add(&where_, n.sub, fmt.tprintf("%s `%s`", kind_link(kind), n.new))
			}
		}
	}
	return
}

@(private = "file")
write_kind :: proc(b: ^strings.Builder, kind: nm.Names_Kind, places: []string) {
	fmt.sbprintf(b, "\n## %s\n\n", kind_title(kind))
	if len(places) > 0 {
		strings.write_string(b, "In: ")
		for p, i in places {
			if i > 0 {
				strings.write_string(b, "; ")
			}
			strings.write_string(b, p)
		}
		strings.write_string(b, "\n\n")
	}
	for t in nm.WORKSTEP_TYPES {
		if t.kind == kind {
			strings.write_string(b, "With the keys of every [Workstep](#workstep).\n\n")
			break
		}
	}
	names := nm.names_of(kind)
	news := make([dynamic]string, 0, len(names), context.temp_allocator)
	for n in names {
		if !slice.contains(news[:], n.new) {
			append(&news, n.new)
		}
	}
	slice.sort(news[:])
	strings.write_string(b, "| name | value | unit | old names |\n|---|---|---|---|\n")
	for new in news {
		sub := nm.Names_Kind.None
		olds := make([dynamic]string, 0, 2, context.temp_allocator)
		for n in names {
			if n.new != new {
				continue
			}
			if n.sub != .None {
				sub = n.sub
			}
			if n.old != n.new && !slice.contains(olds[:], n.old) {
				inverted := false
				for o in nm.OLD_NAMES_INVERTED {
					inverted ||= o.kind == kind && o.old == n.old
				}
				append(&olds, fmt.tprintf(inverted ? "`%s` (inverted)" : "`%s`", n.old))
			}
		}
		value, unit := "", ""
		if sub != .None {
			value = kind_link(sub)
			if sub == .Soil_Layer || sub == .Yield_Component {
				value = fmt.tprintf("list of %s", value)
			}
		} else if fs, ok := field_spec(kind, new); ok {
			value = shape_text(shape_of(fs.type))
			if fs.has_unit && fs.unit != "" {
				unit = fs.sure ? fmt.tprintf("%s", fs.unit) : fmt.tprintf("%s *(guess)*", fs.unit)
			}
		}
		for vt in VALUE_TEXTS {
			if vt.kind == kind && vt.key == new {
				value = vt.value
			}
		}
		assert(value != "", fmt.tprintf("format2_reference: no value text for %v.%s - add it to VALUE_TEXTS", kind, new))
		fmt.sbprintf(b, "| `%s` | %s | %s | %s |\n", new, value, unit, strings.join(olds[:], ", ", context.temp_allocator))
	}
}

@(private = "file")
shape_text :: proc(s: Value_Shape) -> string {
	switch s {
	case .Other:
		return ""
	case .Number:
		return "number"
	case .Integer:
		return "whole number"
	case .Bool:
		return "true/false"
	case .Text:
		return "text"
	case .Date:
		return "date"
	case .Numbers:
		return "list of numbers"
	case .Texts:
		return "list of texts"
	case .Bools:
		return "list of true/false"
	}
	return ""
}
