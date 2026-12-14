// Not in the C++: the arithmetic of a "calc" - a list of steps applied left to
// right, without precedence, each [op, operand] or, for a function, [op].
// Shared by the output columns (monica/io/output_calc.odin) and the climate
// CSV reader's columns (support/climate/climate_file_io.odin), so a sim.json
// writes the same operators in both places.
//
// Arithmetic is IEEE: x / 0 is ±Inf, ln of a negative number is NaN.
package calc

import cr "../cr_math"
import "core:math"

Op :: enum {
	// binary: [op, operand]
	ADD,
	SUB,
	MUL,
	DIV,
	POW,
	MOD,
	MIN,
	MAX,
	LT,
	LE,
	GT,
	GE,
	EQ,
	NE,
	// unary: [op]
	NEG,
	ABS,
	SQRT,
	EXP,
	LN,
	LOG10,
	FLOOR,
	CEIL,
}

// The names a sim.json writes. Comparisons give 1 or 0, so that "agg": "SUM"
// counts the days a condition holds.
@(rodata)
OP_NAMES := [Op]string {
	.ADD   = "+",
	.SUB   = "-",
	.MUL   = "*",
	.DIV   = "/",
	.POW   = "^",
	.MOD   = "%", // remainder with the sign of the dividend, like C's fmod
	.MIN   = "min",
	.MAX   = "max",
	.LT    = "<",
	.LE    = "<=",
	.GT    = ">",
	.GE    = ">=",
	.EQ    = "==",
	.NE    = "!=",
	.NEG   = "neg",
	.ABS   = "abs",
	.SQRT  = "sqrt",
	.EXP   = "exp",
	.LN    = "ln",
	.LOG10 = "log10",
	.FLOOR = "floor",
	.CEIL  = "ceil",
}

op_is_unary :: proc(op: Op) -> bool {
	return op >= .NEG
}

op_by_name :: proc(name: string) -> (Op, bool) {
	for n, op in OP_NAMES {
		if n == name {
			return op, true
		}
	}
	return {}, false
}

apply :: proc(op: Op, l, r: f64) -> f64 {
	b :: proc(c: bool) -> f64 {return c ? 1 : 0}
	switch op {
	case .ADD:
		return l + r
	case .SUB:
		return l - r
	case .MUL:
		return l * r
	case .DIV:
		return l / r
	case .POW:
		return cr.pow(l, r)
	case .MOD:
		return math.mod(l, r)
	case .MIN:
		return min(l, r)
	case .MAX:
		return max(l, r)
	case .LT:
		return b(l < r)
	case .LE:
		return b(l <= r)
	case .GT:
		return b(l > r)
	case .GE:
		return b(l >= r)
	case .EQ:
		return b(l == r)
	case .NE:
		return b(l != r)
	case .NEG:
		return -l
	case .ABS:
		return abs(l)
	case .SQRT:
		return math.sqrt(l)
	case .EXP:
		return cr.exp(l)
	case .LN:
		return cr.log(l)
	case .LOG10:
		return cr.log10(l)
	case .FLOOR:
		return math.floor(l)
	case .CEIL:
		return math.ceil(l)
	}
	return math.nan_f64()
}
