package core

import "base:runtime"
import "core:fmt"

// The events of a crop step (crop_module_step's result), instead of the
// C++'s `fireEvent` callback into the model. Their names in the model's
// current events: crop_event_names.
Crop_Events :: struct {
	emergence:              bool,
	anthesis:               bool,
	maturity:               bool,
	cereal_stem_elongation: bool,
	stage:                  int `unit:"" unit_guess:"high"`, // "Stage-<stage>" (1-based) on a stage change or right after sowing; 0: none
}

// The C++ event names, in the order the C++ step fires them. They stay in the
// model's event maps until the next day, so they must outlive the day's temp
// allocations: "Stage-<n>" comes from a table (formatted onto the heap beyond
// it, a few bytes per stage change).
crop_event_names :: proc(e: Crop_Events) -> (names: [5]string, n: int) {
	if e.emergence {names[n] = "emergence"; n += 1}
	if e.anthesis {names[n] = "anthesis"; n += 1}
	if e.maturity {names[n] = "maturity"; n += 1}
	if e.cereal_stem_elongation {names[n] = "cereal-stem-elongation"; n += 1}
	if e.stage > 0 {
		names[n] = e.stage < len(STAGE_EVENT_NAMES) ? STAGE_EVENT_NAMES[e.stage] : fmt.aprintf("Stage-%d", e.stage, allocator = runtime.heap_allocator())
		n += 1
	}
	return
}

@(private = "file", rodata)
STAGE_EVENT_NAMES := [?]string {
	"", "Stage-1", "Stage-2", "Stage-3", "Stage-4", "Stage-5", "Stage-6", "Stage-7", "Stage-8",
	"Stage-9", "Stage-10", "Stage-11", "Stage-12", "Stage-13", "Stage-14", "Stage-15", "Stage-16",
}
