// Reading Cap'n Proto sturdy refs for a request (run/sturdy_refs.odin):
// climate data from a TimeSeries service, a soil profile from a Profile
// service. C++: ConnectionManager::tryConnectB + dataAccessorFromTimeSeries /
// fromCapnpSoilProfile (monica-run-main.cpp, serve-monica-zmq.cpp).
//
// A sturdy ref is capnp://[vat id@]host:port[/token]. With a token the
// service is restored from the vat's Restorer (its bootstrap,
// persistence.capnp: restore(localRef: (text: token)) -> (cap)); without, the
// bootstrap is the service. The vat id isn't checked (as the Restorer here
// doesn't: two-party Cap'n Proto over TCP can't verify it).
//
// One connection per sturdy ref, closed when the data is read: a request
// reads its climate and soil once.
package capnp

import "core:fmt"
import "core:strings"
import capnp_dyn "../../support/capnp/odin/capnp_dynamic"
import clim "../../support/climate"
import jx "../../support/jsonx"
import tl "../../support/tools"
import "../run"

Sturdy_Ref :: struct {
	host_port: string, // host:port
	token:     string, // "": the bootstrap is the service
}

parse_sturdy_ref :: proc(sr: string) -> (r: Sturdy_Ref, ok: bool) {
	if !strings.has_prefix(sr, "capnp://") {
		return
	}
	rest := sr[len("capnp://"):]
	address := rest
	if i := strings.index_byte(rest, '/'); i >= 0 {
		address, r.token = rest[:i], rest[i + 1:]
	}
	if i := strings.last_index_byte(address, '@'); i >= 0 {
		address = address[i + 1:]
	}
	if !strings.contains(address, ":") || strings.has_suffix(address, ":") {
		return
	}
	r.host_port = address
	return r, true
}

// the schemas the readers use (install_sturdy_ref_readers)
@(private = "file")
sr_schema: Schema_Paths

// Lets the run package read sturdy refs in requests (climate.capnp,
// site.soil_profile), with these schemas (embedded_schema_paths or a
// directory). Once, at startup.
install_sturdy_ref_readers :: proc(schema: Schema_Paths) {
	sr_schema = schema
	run.sturdy_ref_readers = {
		climate      = climate_from_sturdy_ref,
		soil_profile = soil_profile_from_sturdy_ref,
	}
}

// The service a sturdy ref names, as `interface_name` (of schema_path);
// release cap and disconnect conn when done.
connect_sturdy_ref :: proc(
	sr: string,
	schema_path: string,
	interface_name: string,
) -> (
	conn: capnp_dyn.Connection,
	cap: capnp_dyn.Capability,
	err: string,
	ok: bool,
) {
	ref, parsed := parse_sturdy_ref(sr)
	if !parsed {
		return nil, nil, fmt.tprintf("'%s' isn't a sturdy ref (capnp://[vat id@]host:port[/token])", sr), false
	}
	if ref.token == "" {
		conn, err, ok = capnp_dyn.connect(ref.host_port, schema_path, sr_schema.root, interface_name)
		if !ok {
			return
		}
		if cap, err, ok = capnp_dyn.bootstrap(conn); !ok {
			capnp_dyn.disconnect(conn)
			return nil, nil, err, false
		}
		return
	}
	conn, err, ok = capnp_dyn.connect(ref.host_port, sr_schema.persistence, sr_schema.root, "Restorer")
	if !ok {
		return
	}
	// every capability is released before the connection is closed (the shim's rule)
	restorer: capnp_dyn.Capability
	if restorer, err, ok = capnp_dyn.bootstrap(conn); !ok {
		capnp_dyn.disconnect(conn)
		return nil, nil, err, false
	}
	res, rerr, rok := capnp_dyn.call(
		restorer,
		"restore",
		{{"localRef", []capnp_dyn.Field{{"text", ref.token}}}},
	)
	capnp_dyn.release_capability(restorer)
	if !rok {
		capnp_dyn.disconnect(conn)
		return nil, nil, fmt.tprintf("restore: %s", rerr), false
	}
	v, _ := capnp_dyn.field_get(res, "cap")
	restored, is_cap := v.(capnp_dyn.Capability)
	if !is_cap || restored == nil {
		capnp_dyn.disconnect(conn)
		return nil, nil, "restore: no capability", false
	}
	cap, err, ok = capnp_dyn.capability_as(restored, schema_path, sr_schema.root, interface_name)
	capnp_dyn.release_capability(restored)
	if !ok {
		capnp_dyn.disconnect(conn)
		return nil, nil, err, false
	}
	return
}

@(private = "file")
climate_from_sturdy_ref :: proc(sr: string, allocator: run.Allocator) -> tl.EResult(clim.Data_Accessor) {
	r: tl.EResult(clim.Data_Accessor)
	r.allocator = allocator
	path := fmt.tprintf("%s/climate/climate.capnp", sr_schema.root)
	conn, ts, err, ok := connect_sturdy_ref(sr, path, "TimeSeries")
	if !ok {
		tl.append_errorf(&r, "climate '%s': %s", sr, err)
		return r
	}
	defer capnp_dyn.disconnect(conn)
	defer capnp_dyn.release_capability(ts)
	r.result = data_accessor_from_time_series(ts, allocator)
	if !clim.data_accessor_is_valid(&r.result) {
		tl.append_errorf(&r, "climate '%s': no data from the time series", sr)
	}
	return r
}

@(private = "file")
soil_profile_from_sturdy_ref :: proc(sr: string, allocator: run.Allocator) -> (layers: jx.Value, errs: tl.Errors) {
	errs = tl.make_errors(allocator)
	path := fmt.tprintf("%s/soil/soil.capnp", sr_schema.root)
	conn, profile, err, ok := connect_sturdy_ref(sr, path, "Profile")
	if !ok {
		tl.append_errorf(&errs, "site.soil_profile '%s': %s", sr, err)
		return
	}
	defer capnp_dyn.disconnect(conn)
	defer capnp_dyn.release_capability(profile)
	data, derr, dok := capnp_dyn.call(profile, "data", nil)
	if !dok {
		tl.append_errorf(&errs, "site.soil_profile '%s': %s", sr, derr)
		return
	}
	layers = soil_layers_from_capnp_profile_data(data, allocator)
	if len(jx.array_items(layers)) == 0 {
		tl.append_errorf(&errs, "site.soil_profile '%s': no layers", sr)
	}
	return
}
