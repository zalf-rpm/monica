// Cap'n Proto sturdy refs in a request: climate data from a TimeSeries
// service (climate.capnp, or a "capnp://..." among climate.files as in
// today's env) and the soil profile from a Profile service
// (site.soil_profile: "capnp://..."). C++: monica-run-main.cpp and
// serve-monica-zmq.cpp (INCLUDE_SR_SUPPORT), climate merged with the CSV
// files' (the sturdy refs' data wins where both have a day).
//
// The `run` package doesn't link Cap'n Proto: a program that does
// (monica/capnp.install_sturdy_ref_readers - the servers, monica-run unless
// built with -define:MONICA_CAPNP=false) sets sturdy_ref_readers; without, a
// sturdy ref is an error.
package run

import "core:strings"
import clim "../../support/climate"
import jx "../../support/jsonx"
import tl "../../support/tools"

Sturdy_Ref_Readers :: struct {
	climate:      proc(sturdy_ref: string, allocator: Allocator) -> tl.EResult(clim.Data_Accessor),
	soil_profile: proc(sturdy_ref: string, allocator: Allocator) -> (layers: jx.Value, errs: tl.Errors),
}

// set by a program with Cap'n Proto (once, at startup)
sturdy_ref_readers: Sturdy_Ref_Readers

NO_STURDY_REFS :: "this program reads no Cap'n Proto sturdy refs (built without Cap'n Proto: -define:MONICA_CAPNP=false)"

is_sturdy_ref :: proc(s: string) -> bool {
	return strings.has_prefix(s, "capnp://")
}

// the climate's sturdy refs: climate.capnp and the capnp:// among climate.files
climate_sturdy_refs :: proc(climate: jx.Value, allocator := context.allocator) -> []string {
	srs := make([dynamic]string, 0, allocator)
	for v in jx.array_items(jx.get(climate, "capnp")) {
		append(&srs, jx.string_value_of(v))
	}
	for v in jx.array_items(jx.get(climate, "files")) {
		if s := jx.string_value_of(v); is_sturdy_ref(s) {
			append(&srs, s)
		}
	}
	return srs[:]
}

// the data of the climate's sturdy refs merged into da (C++: mergeClimateData(da, true))
read_climate_sturdy_refs :: proc(da: ^clim.Data_Accessor, srs: []string, errs: ^tl.Errors, allocator := context.allocator) {
	for sr in srs {
		if sturdy_ref_readers.climate == nil {
			tl.append_errorf(errs, "climate '%s': %s", sr, NO_STURDY_REFS)
			return
		}
		r := sturdy_ref_readers.climate(sr, allocator)
		tl.append_errors(errs, r.errs)
		if tl.failure(r.errs) {
			continue
		}
		if !clim.data_accessor_is_valid(da) {
			da^ = r.result
		} else {
			clim.data_accessor_merge_climate_data(da, r.result, true, allocator)
		}
	}
}

// site with its soil profile read from the sturdy ref, if it is one
site_with_soil_from_sturdy_ref :: proc(site: jx.Value, errs: ^tl.Errors, allocator := context.allocator) -> jx.Value {
	sr := jx.string_value_of(jx.get(site, "soil_profile"))
	if !is_sturdy_ref(sr) {
		return site
	}
	if sturdy_ref_readers.soil_profile == nil {
		tl.append_errorf(errs, "site.soil_profile '%s': %s", sr, NO_STURDY_REFS)
		return site
	}
	layers, lerrs := sturdy_ref_readers.soil_profile(sr, allocator)
	tl.append_errors(errs, lerrs)
	if tl.failure(lerrs) {
		return site
	}
	o := make(jx.Object, 0, allocator)
	for m in jx.object_items(site) {
		append(&o, m)
	}
	jx.obj_set(&o, "soil_profile", layers, allocator)
	return jx.Value(o)
}
