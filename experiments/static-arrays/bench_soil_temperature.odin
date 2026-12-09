// Benchmark of core.soil_temperature_step: the same code compiled against two
// trees via the collection "monica" (-collection:monica=<tree>/odin/monica).
// Prints ns per step for 20 x 10 cm and 40 x 5 cm, and a checksum of the
// temperatures (must be equal across the trees: same results).
package main

import "core:fmt"
import "core:math"
import "core:time"
import core "monica:core"
import p "monica:params"

STEPS :: 2_000_000

main :: proc() {
	for n in ([]int{20, 40, 60}) {
		sc: core.Soil_Column
		for i in 0 ..< n {
			sl := core.make_default_soil_layer()
			sl.thickness = 2.0 / f64(n)
			sl.bulk_density = 1400 + 10 * f64(i % 7)
			sl.pore_volume = 0.42
			sl.organic_matter = 0.02
			append(&sc.layers, sl)
		}
		ps := p.make_soil_temperature_module_parameters()
		ps.base_temperature = 9.5
		ps.initial_surface_temperature = 10
		ps.air_density = 1.25
		ps.specific_heat_capacity_air = 1005
		ps.humus_density = 1300
		ps.specific_heat_capacity_humus = 1920
		ps.water_density = 1000
		ps.specific_heat_capacity_water = 4192
		ps.quartz_density = 2650
		ps.specific_heat_capacity_quartz = 750
		ps.n_tau = 0.65

		st := core.make_soil_temperature(&sc, ps, 1.0)
		best := max(f64)
		checksum := 0.0
		for rep in 0 ..< 5 {
			start := time.tick_now()
			for d in 0 ..< STEPS {
				day := f64(d % 365)
				tmin := 5 + 10 * math.sin(day / 365 * 2 * math.PI)
				core.soil_temperature_step(&st, tmin, tmin + 8, 15, 0.3, 0, 0)
			}
			ns := f64(time.tick_since(start)) / STEPS
			best = min(best, ns)
			if rep == 0 {
				for l in sc.layers {
					checksum += l.temperature
				}
			}
		}
		fmt.printfln("%d layers: %.1f ns/step (best of 5), checksum %.17g", n, best, checksum)
	}
}
