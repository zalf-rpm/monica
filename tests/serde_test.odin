// support/serde: a struct tree as JSON and back (docs/plan-serde.md), with
// the pointer cases of MONICA's model - back-pointers, a cycle, an owned
// value, a slice into an array, pointers into an array - and the other kinds.
package tests

import "base:runtime"
import "core:math"
import "core:strings"
import "core:testing"
import jx "../src/support/jsonx"
import "../src/support/serde"

@(private = "file")
Color :: enum {
	Red,
	Green,
	Blue = 5,
}

@(private = "file")
Layer :: struct {
	moisture: f64,
	color:    Color,
	colors:   bit_set[Color],
}

@(private = "file")
Crop :: struct {
	name:   string,
	height: f64,
	column: ^Column, // a back-pointer: a cycle through the column
}

@(private = "file")
Column :: struct {
	layers: [dynamic]Layer,
	crop:   ^Crop, // owned
}

@(private = "file")
Watcher :: struct {
	column: ^Column, // a back-pointer
	layer:  ^Layer, // into the array
	view:   []Layer, // a slice of the array
	values: []f64, // owned
}

@(private = "file")
Shape :: union {
	f64,
	Layer,
	^Crop,
}

@(private = "file")
Model :: struct {
	column:   Column,
	watcher:  Watcher,
	events:   map[string]bool,
	by_color: map[Color]f64,
	per:      #sparse[Color]int,
	fixed:    [3]f64,
	maybe:    Maybe(int),
	unset:    Maybe(int),
	shape:    Shape,
	other:    Shape,
	nan:      f64,
	inf:      f64,
	skipped:  int `serde:"-"`,
	alloc:    runtime.Allocator,
	callback: proc(x: int) -> int,
	hooked:   Hooked,
}

@(private = "file")
Hooked :: struct {
	secret: int,
}

@(private = "file")
hooks := [?]serde.Hook {
	{
		Hooked,
		proc(data: rawptr, a: runtime.Allocator) -> (jx.Value, Maybe(string)) {
			return jx.i((^Hooked)(data).secret * 2), nil
		},
		proc(v: jx.Value, data: rawptr, a: runtime.Allocator) -> Maybe(string) {
			(^Hooked)(data).secret = jx.int_value_of(v) / 2
			return nil
		},
	},
}

@(private = "file")
make_model :: proc() -> ^Model {
	m := new(Model)
	m.column.layers = make([dynamic]Layer)
	for i in 0 ..< 4 {
		append(&m.column.layers, Layer{moisture = 0.1 * f64(i + 1), color = .Blue, colors = {.Red, .Blue}})
	}
	m.column.crop = new(Crop)
	m.column.crop^ = Crop{name = "wheat", height = 0.75, column = &m.column}
	m.watcher = Watcher {
		column = &m.column,
		layer  = &m.column.layers[2],
		view   = m.column.layers[1:3],
		values = make([]f64, 2),
	}
	m.watcher.values[0], m.watcher.values[1] = 1.5, -2
	m.events = make(map[string]bool)
	m.events["sowing"] = true
	m.events["harvest"] = false
	m.by_color = make(map[Color]f64)
	m.by_color[.Green] = 2.5
	m.by_color[.Red] = 1.25
	m.per = {.Red = 1, .Green = 2, .Blue = 3}
	m.fixed = {1, 2, 3}
	m.maybe = 7
	m.shape = Layer{moisture = 0.3, color = .Green}
	m.other = m.column.crop // a second pointer to the owned crop
	m.nan = math.nan_f64()
	m.inf = math.inf_f64(-1)
	m.skipped = 42
	m.callback = proc(x: int) -> int {return x + 1}
	m.hooked.secret = 21
	return m
}

@(test)
test_serde_round_trip :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	m := make_model()

	v, err := serde.encode(m, Model, context.temp_allocator, hooks[:])
	testing.expect(t, err == nil, "encode")
	text := jx.dump_pretty(v)

	// the pointers as references
	testing.expect(t, strings.contains(text, `"column": {"$ref": "column"}`), "back-pointer of the crop")
	testing.expect(t, strings.contains(text, `"layer": {"$ref": "column.layers.2"}`), "pointer into the array")
	testing.expect(t, strings.contains(text, `"view": {"$ref": "column.layers.1", "len": 2}`), "slice of the array")
	testing.expect(t, strings.contains(text, `"Crop": {"$ref": "column.crop"}`), "second pointer to the owned crop")
	testing.expect(t, strings.contains(text, `"name": "wheat"`), "the owned crop is written")
	testing.expect(t, strings.contains(text, `"colors": ["Red", "Blue"]`), "bit_set as names")
	testing.expect(t, strings.contains(text, `"nan": "NaN"`) && strings.contains(text, `"inf": "-Infinity"`), "non-finite")
	testing.expect(t, strings.contains(text, `"unset": null`) && strings.contains(text, `"maybe": 7`), "Maybe")
	testing.expect(t, strings.contains(text, `"hooked": 42`), "hook")
	testing.expect(t, !strings.contains(text, "skipped") && !strings.contains(text, "callback") && !strings.contains(text, "alloc"), "not state")

	// into a fresh model with the same structure, but other values and no crop
	n := new(Model)
	n.column.layers = make([dynamic]Layer)
	append(&n.column.layers, Layer{})
	n.skipped = -1
	derr := serde.decode(v, n, Model, context.temp_allocator, hooks[:])
	testing.expectf(t, derr == nil, "decode: %v", derr)

	testing.expect_value(t, len(n.column.layers), 4)
	testing.expect_value(t, n.column.layers[3].moisture, 0.4)
	testing.expect_value(t, n.column.layers[0].colors, bit_set[Color]{.Red, .Blue})
	testing.expect(t, n.column.crop != nil && n.column.crop.name == "wheat")
	testing.expect(t, n.column.crop.column == &n.column, "the crop's back-pointer is the new column")
	testing.expect(t, n.watcher.column == &n.column)
	testing.expect(t, n.watcher.layer == &n.column.layers[2], "pointer into the new array")
	testing.expect(t, raw_data(n.watcher.view) == &n.column.layers[1] && len(n.watcher.view) == 2, "slice of the new array")
	testing.expect(t, len(n.watcher.values) == 2 && n.watcher.values[1] == -2)
	testing.expect(t, n.events["sowing"] && !n.events["harvest"] && len(n.events) == 2)
	testing.expect_value(t, n.by_color[.Green], 2.5)
	testing.expect_value(t, n.per[.Blue], 3)
	testing.expect_value(t, n.fixed[2], 3.0)
	testing.expect_value(t, n.maybe.? or_else -1, 7)
	testing.expect(t, n.unset == nil)
	sh, is_layer := n.shape.(Layer)
	testing.expect(t, is_layer && sh.color == .Green)
	cp, is_crop := n.other.(^Crop)
	testing.expect(t, is_crop && cp == n.column.crop, "the union's pointer is the owned crop")
	testing.expect(t, math.is_nan(n.nan) && math.is_inf(n.inf, -1))
	testing.expect_value(t, n.skipped, -1)
	testing.expect_value(t, n.hooked.secret, 21)
	testing.expect(t, n.alloc.procedure != nil, "a zero allocator gets the decode allocator")

	// and again: the same text
	v2, _ := serde.encode(n, Model, context.temp_allocator, hooks[:])
	testing.expect_value(t, jx.dump_pretty(v2), text)
}

@(test)
test_serde_errors :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	m := make_model()
	v, _ := serde.encode(m, Model, context.temp_allocator, hooks[:])

	// a reference to nowhere
	o := v.(jx.Object)
	w, _ := jx.obj_get(o, "watcher")
	wo := w.(jx.Object)
	jx.obj_set(&wo, "layer", jx.obj(context.temp_allocator, {"$ref", jx.sl("column.nowhere")}), context.temp_allocator)
	jx.obj_set(&o, "watcher", jx.Value(wo), context.temp_allocator)
	n := new(Model)
	err := serde.decode(jx.Value(o), n, Model, context.temp_allocator, hooks[:])
	e, failed := err.?
	testing.expect(t, failed && e.path == "watcher.layer", "a reference to nowhere")

	// a wrong type, with the path
	bad, _ := jx.parse_json_string(`{"column": {"layers": [{"moisture": "wet"}]}}`, context.temp_allocator).result.(jx.Object)
	err = serde.decode(jx.Value(bad), new(Model), Model, context.temp_allocator)
	e, failed = err.?
	testing.expect(t, failed && e.path == "column.layers.0.moisture", "the path of a wrong value")

	// rawptr isn't state
	Raw :: struct {
		p: rawptr,
	}
	x := 1
	r := Raw{&x}
	_, rerr := serde.encode(&r, Raw, context.temp_allocator)
	testing.expect(t, rerr != nil, "rawptr")
}
