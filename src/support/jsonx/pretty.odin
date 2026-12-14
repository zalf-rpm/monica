// A JSON text for people: the objects' members in their order (not sorted as
// dump writes them), indented, and what fits on a line on one line. Numbers
// are the shortest text that reads back as the same double (exact, as %.17g,
// but 52.80939865112305 instead of 52.809398651123047); a Float stays a Float
// (2.0, not 2).
package jsonx

import "core:strconv"
import "core:strings"

PRETTY_LINE :: 120

// A member with this key is written as a comment: // its value (a string,
// one comment line per line). The converter puts old files' "__..." keys there.
COMMENT_KEY :: "//"

dump_pretty :: proc(v: Value, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	pretty_value(&b, v, 0)
	strings.write_byte(&b, '\n')
	return strings.to_string(b)
}

@(private)
pretty_value :: proc(b: ^strings.Builder, v: Value, indent: int) {
	#partial switch n in v {
	case Array:
		if len(n) == 0 {
			strings.write_string(b, "[]")
			return
		}
		if write_inline(b, v, PRETTY_LINE - indent) {
			return
		}
		if fill_lines(b, n, indent) {
			return
		}
		strings.write_string(b, "[\n")
		for item, i in n {
			write_indent(b, indent + 1)
			pretty_value(b, item, indent + 1)
			strings.write_string(b, i + 1 < len(n) ? ",\n" : "\n")
		}
		write_indent(b, indent)
		strings.write_byte(b, ']')
	case Object:
		if len(n) == 0 {
			strings.write_string(b, "{}")
			return
		}
		if write_inline(b, v, PRETTY_LINE - indent) {
			return
		}
		strings.write_string(b, "{\n")
		last := len(n) - 1 // the last member that isn't a comment: no comma after it
		for last > 0 && n[last].key == COMMENT_KEY {
			last -= 1
		}
		for m, i in n {
			if m.key == COMMENT_KEY {
				write_comment(b, m.value, indent + 1)
				continue
			}
			write_indent(b, indent + 1)
			write_string_json11(b, m.key)
			strings.write_string(b, ": ")
			pretty_value(b, m.value, indent + 1)
			strings.write_string(b, i < last ? ",\n" : "\n")
		}
		write_indent(b, indent)
		strings.write_byte(b, '}')
	case:
		write_scalar(b, v)
	}
}

// A long array of short items (no objects; each at most PRETTY_ITEM on one
// line), e.g. an output section's columns: as many items on a line as fit.
// Else nothing is written.
@(private)
fill_lines :: proc(b: ^strings.Builder, items: Array, indent: int) -> bool {
	PRETTY_ITEM :: 40
	start := len(b.buf)
	strings.write_string(b, "[\n")
	line_start := len(b.buf)
	write_indent(b, indent + 1)
	for item, i in items {
		if _, is_obj := item.(Object); is_obj {
			resize(&b.buf, start)
			return false
		}
		item_start := len(b.buf)
		if !compact(b, item, item_start + PRETTY_ITEM) {
			resize(&b.buf, start)
			return false
		}
		if i > 0 && len(b.buf) + 1 - line_start > PRETTY_LINE {
			// doesn't fit: on a new line
			text := strings.clone(string(b.buf[item_start:]), context.temp_allocator)
			resize(&b.buf, item_start - 1) // the blank after the comma
			strings.write_byte(b, '\n')
			line_start = len(b.buf)
			write_indent(b, indent + 1)
			strings.write_string(b, text)
		}
		if i + 1 < len(items) {
			strings.write_string(b, ", ")
		}
	}
	strings.write_byte(b, '\n')
	write_indent(b, indent)
	strings.write_byte(b, ']')
	return true
}

@(private)
write_indent :: proc(b: ^strings.Builder, indent: int) {
	for _ in 0 ..< indent {
		strings.write_string(b, "  ")
	}
}

// `v` on one line if that's at most `budget` bytes; else nothing is written.
@(private)
write_inline :: proc(b: ^strings.Builder, v: Value, budget: int) -> bool {
	start := len(b.buf)
	if compact(b, v, start + budget) {
		return true
	}
	resize(&b.buf, start)
	return false
}

// false as soon as the text goes past `limit` (the builder's length)
@(private)
compact :: proc(b: ^strings.Builder, v: Value, limit: int) -> bool {
	#partial switch n in v {
	case Array:
		strings.write_byte(b, '[')
		for item, i in n {
			if i > 0 {
				strings.write_string(b, ", ")
			}
			if !compact(b, item, limit) {
				return false
			}
		}
		strings.write_byte(b, ']')
	case Object:
		strings.write_byte(b, '{')
		for m, i in n {
			if m.key == COMMENT_KEY {
				return false // a comment needs lines of its own
			}
			if i > 0 {
				strings.write_string(b, ", ")
			}
			write_string_json11(b, m.key)
			strings.write_string(b, ": ")
			if !compact(b, m.value, limit) {
				return false
			}
		}
		strings.write_byte(b, '}')
	case:
		write_scalar(b, v)
	}
	return len(b.buf) <= limit
}

@(private)
write_scalar :: proc(b: ^strings.Builder, v: Value) {
	#partial switch n in v {
	case Float:
		write_shortest_double(b, f64(n))
	case:
		dump_value(b, v, nil)
	}
}

@(private)
write_shortest_double :: proc(b: ^strings.Builder, value: f64) {
	switch {
	case value != value, value > max(f64), value < min(f64):
		strings.write_string(b, "null")
		return
	}
	buf: [64]byte
	s := strconv.write_float(buf[:], value, 'g', -1, 64)
	if len(s) > 0 && s[0] == '+' {
		s = s[1:]
	}
	strings.write_string(b, s)
	if !strings.contains_any(s, ".eE") {
		strings.write_string(b, ".0")
	}
}

@(private)
write_comment :: proc(b: ^strings.Builder, v: Value, indent: int) {
	text, _ := v.(String)
	for line in strings.split_lines_iterator(&text) {
		write_indent(b, indent)
		strings.write_string(b, "// ")
		strings.write_string(b, line)
		strings.write_byte(b, '\n')
	}
}
