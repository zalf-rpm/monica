// The JSON parser: one pass over the bytes, everything in one allocator (the
// run's or the request's arena).
//
// What it reads beyond strict JSON (JSONC, and the parts of JSON5 that
// core:encoding/json's .JSON5 read before, so no existing file breaks):
//   - // and /* */ comments, trailing commas, a UTF-8 BOM
//   - unquoted keys, single-quoted strings, hex integers, a leading '+',
//     a leading or trailing '.', Infinity and NaN, the escapes \' \v \0 \x
//     and a line continuation
// With `strict` (a .json file, docs/format2/README.md: comments belong in .jsonc)
// all of these but the BOM are errors.
//
// Objects keep the members in the file's order (value.odin). A key twice in
// one object is an error, as before; an empty key "" is dropped, as before.
//
// Strings without escapes are slices of the text (copied once into the
// allocator unless the caller says it already is there), the rest are decoded
// into the allocator. Arrays and objects are collected on a scratch stack and
// then allocated once with their final size.
package jsonx

import "base:runtime"
import "core:fmt"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"
import tl "../tools"

@(private = "file")
Parser :: struct {
	text:      string,
	pos:       int,
	name:      string, // the file, for the messages
	allocator: runtime.Allocator,
	values:    [dynamic]Value, // scratch stack for array elements
	members:   [dynamic]Member, // scratch stack for object members
	err:       string,
	err_pos:   int,
	strict:    bool, // only JSON (a .json file)
}

@(private = "file")
MAX_DEPTH :: 512

// Parses `text`. `name` (a file path or "") goes into the messages. With
// copy_text = false the text must live as long as the values (it is in
// `allocator` already). strict: only JSON (see the top).
parse :: proc(
	text: string,
	name := "",
	allocator := context.allocator,
	copy_text := true,
	strict := false,
) -> tl.EResult(Value) {
	res: tl.EResult(Value)
	res.allocator = allocator

	p := Parser {
		text      = copy_text ? strings.clone(text, allocator) : text,
		name      = name,
		allocator = allocator,
		strict    = strict,
	}
	p.values = make([dynamic]Value, 0, 256, context.temp_allocator)
	p.members = make([dynamic]Member, 0, 256, context.temp_allocator)
	defer {
		delete(p.values)
		delete(p.members)
	}

	if strings.has_prefix(p.text, "\xEF\xBB\xBF") {
		p.pos = 3
	}
	v, ok := parse_value(&p, 0)
	if ok {
		skip_space(&p)
		if p.err == "" && p.pos < len(p.text) {
			fail(&p, "unexpected %s after the end of the document", describe_here(&p))
		}
	}
	if p.err != "" {
		line, col := line_col(p.text, p.err_pos)
		loc := len(name) > 0 ? fmt.tprintf("%s:%d:%d", name, line, col) : fmt.tprintf("line %d, column %d", line, col)
		tl.append_errorf(&res, "Error parsing JSON (%s): %s", loc, p.err)
		return res
	}
	res.result = v
	return res
}

@(private = "file")
fail :: proc(p: ^Parser, format: string, args: ..any) {
	if p.err == "" {
		p.err = fmt.tprintf(format, ..args)
		p.err_pos = p.pos
	}
}

// in strict mode: what isn't JSON
@(private = "file")
not_json :: proc(p: ^Parser, what: string) -> bool {
	if p.strict {
		fail(p, "%s isn't JSON - a .json file is strict JSON (comments, trailing commas and the like: name it .jsonc)", what)
		return true
	}
	return false
}

@(private = "file")
line_col :: proc(text: string, pos: int) -> (line, col: int) {
	line, col = 1, 1
	for i in 0 ..< min(pos, len(text)) {
		if text[i] == '\n' {
			line += 1
			col = 1
		} else if text[i] & 0xC0 != 0x80 {
			col += 1
		}
	}
	return
}

@(private = "file")
describe_here :: proc(p: ^Parser) -> string {
	if p.pos >= len(p.text) {
		return "end of the text"
	}
	end := p.pos
	for end < len(p.text) && end - p.pos < 20 && p.text[end] != '\n' && p.text[end] != '\r' {
		end += 1
	}
	return fmt.tprintf("'%s'", p.text[p.pos:max(end, p.pos + 1)])
}

// Whitespace and comments.
@(private = "file")
skip_space :: proc(p: ^Parser) {
	t := p.text
	for p.pos < len(t) {
		switch t[p.pos] {
		case ' ', '\t', '\n', '\r', '\v', '\f':
			p.pos += 1
		case '/':
			if p.pos + 1 < len(t) && (t[p.pos + 1] == '/' || t[p.pos + 1] == '*') && not_json(p, "a comment") {
				return
			}
			if p.pos + 1 < len(t) && t[p.pos + 1] == '/' {
				for p.pos < len(t) && t[p.pos] != '\n' {
					p.pos += 1
				}
			} else if p.pos + 1 < len(t) && t[p.pos + 1] == '*' {
				start := p.pos
				end := strings.index(t[p.pos + 2:], "*/")
				if end < 0 {
					p.pos = start
					fail(p, "a /* comment without its */")
					p.pos = len(t)
					return
				}
				p.pos += 2 + end + 2
			} else {
				return
			}
		case 0xC2:
			// U+00A0 no-break space
			if p.pos + 1 < len(t) && t[p.pos + 1] == 0xA0 {
				p.pos += 2
			} else {
				return
			}
		case:
			return
		}
	}
}

@(private = "file")
parse_value :: proc(p: ^Parser, depth: int) -> (v: Value, ok: bool) {
	skip_space(p)
	if p.err != "" {
		return
	}
	if p.pos >= len(p.text) {
		fail(p, "a value is missing at the end of the text")
		return
	}
	if depth > MAX_DEPTH {
		fail(p, "nested deeper than %d levels", MAX_DEPTH)
		return
	}
	switch c := p.text[p.pos]; c {
	case '{':
		return parse_object(p, depth)
	case '[':
		return parse_array(p, depth)
	case '"', '\'':
		if c == '\'' && not_json(p, "a string in single quotes") {
			return
		}
		s := parse_string(p) or_return
		return String(s), true
	case '-', '+', '.', '0' ..= '9':
		return parse_number(p)
	case:
		word := ident(p)
		switch word {
		case "true":
			return Boolean(true), true
		case "false":
			return Boolean(false), true
		case "null":
			return Null{}, true
		case "Infinity", "NaN":
			if p.strict {
				p.pos -= len(word)
				not_json(p, word)
				return
			}
			return Float(transmute(f64)(word == "NaN" ? u64(0x7ff7ffffffffffff) : u64(0x7ff0000000000000))), true
		}
		p.pos -= len(word)
		fail(p, "expected a value, found %s", describe_here(p))
		return
	}
}

@(private = "file")
is_ident_byte :: #force_inline proc(c: byte, first: bool) -> bool {
	switch c {
	case 'A' ..= 'Z', 'a' ..= 'z', '_', '$':
		return true
	case '0' ..= '9':
		return !first
	}
	return c >= 0x80 // letters beyond ASCII
}

@(private = "file")
ident :: proc(p: ^Parser) -> string {
	start := p.pos
	for p.pos < len(p.text) && is_ident_byte(p.text[p.pos], p.pos == start) {
		p.pos += 1
	}
	return p.text[start:p.pos]
}

@(private = "file")
parse_number :: proc(p: ^Parser) -> (v: Value, ok: bool) {
	t := p.text
	start := p.pos
	neg := false
	if t[p.pos] == '+' && not_json(p, "a number with a '+'") {
		return
	}
	if t[p.pos] == '-' || t[p.pos] == '+' {
		neg = t[p.pos] == '-'
		p.pos += 1
	}
	if p.pos < len(t) && (t[p.pos] == 'I' || t[p.pos] == 'N') {
		if not_json(p, "Infinity/NaN") {
			return
		}
		word := ident(p)
		switch word {
		case "Infinity":
			return Float(transmute(f64)(neg ? u64(0xfff0000000000000) : u64(0x7ff0000000000000))), true
		case "NaN":
			return Float(transmute(f64)(neg ? u64(0xfff7ffffffffffff) : u64(0x7ff7ffffffffffff))), true
		}
		p.pos = start
		fail(p, "expected a number, found %s", describe_here(p))
		return
	}
	// hex integer
	if p.pos + 1 < len(t) && t[p.pos] == '0' && (t[p.pos + 1] == 'x' || t[p.pos + 1] == 'X') {
		if not_json(p, "a hex number") {
			return
		}
		p.pos += 2
		for p.pos < len(t) && strings.index_byte("0123456789abcdefABCDEF", t[p.pos]) >= 0 {
			p.pos += 1
		}
		if i, iok := strconv.parse_i64(t[start:p.pos]); iok {
			return Integer(i), true
		}
		p.pos = start
		fail(p, "can't read the number %s", describe_here(p))
		return
	}
	is_float := false
	digits := 0
	for p.pos < len(t) {
		c := t[p.pos]
		if c >= '0' && c <= '9' {
			digits += 1
		} else if c == '.' {
			is_float = true
		} else if c == 'e' || c == 'E' {
			is_float = true
			if p.pos + 1 < len(t) && (t[p.pos + 1] == '+' || t[p.pos + 1] == '-') {
				p.pos += 1
			}
		} else {
			break
		}
		p.pos += 1
	}
	tok := t[start:p.pos]
	if p.strict && digits > 0 {
		mant := strings.trim_left(tok, "-")
		if e := strings.index_any(mant, "eE"); e >= 0 {
			mant = mant[:e]
		}
		if strings.has_prefix(mant, ".") || strings.has_suffix(mant, ".") {
			p.pos = start
			not_json(p, "a number starting or ending with '.'")
			return
		}
	}
	if digits > 0 && p.pos < len(t) && is_ident_byte(t[p.pos], false) {
		digits = 0
	}
	if digits > 0 {
		if !is_float {
			// strconv.parse_i64 wraps around silently beyond i64: those
			// (and longer) become a double, like a literal with a '.'
			if digits <= 18 {
				if i, iok := strconv.parse_i64(tok); iok {
					return Integer(i), true
				}
			} else if digits <= 30 {
				if i, iok := strconv.parse_i128(tok); iok && i >= i128(min(i64)) && i <= i128(max(i64)) {
					return Integer(i64(i)), true
				}
			}
		}
		if f, fok := strconv.parse_f64(tok); fok {
			return Float(f), true
		}
	}
	p.pos = start
	fail(p, "can't read the number %s", describe_here(p))
	return
}

// The string at p.pos (starting with " or '); a slice of the text if there
// is no escape in it.
@(private = "file")
parse_string :: proc(p: ^Parser) -> (s: string, ok: bool) {
	t := p.text
	quote := t[p.pos]
	start := p.pos
	p.pos += 1
	first := p.pos
	for p.pos < len(t) {
		c := t[p.pos]
		if c == quote {
			s = t[first:p.pos]
			p.pos += 1
			return s, true
		}
		if c == '\\' {
			break
		}
		if c == '\n' {
			fail(p, "a string with a line break in it (or a missing %c)", rune(quote))
			return
		}
		p.pos += 1
	}
	if p.pos >= len(t) {
		p.pos = start
		fail(p, "a string without its closing %c", rune(quote))
		return
	}
	// with escapes: decode
	b := strings.builder_make(0, p.pos - first + 16, p.allocator)
	strings.write_string(&b, t[first:p.pos])
	for p.pos < len(t) {
		c := t[p.pos]
		if c == quote {
			p.pos += 1
			return strings.to_string(b), true
		}
		if c == '\n' {
			fail(p, "a string with a line break in it (or a missing %c)", rune(quote))
			return
		}
		if c != '\\' {
			strings.write_byte(&b, c)
			p.pos += 1
			continue
		}
		if p.pos + 1 >= len(t) {
			break
		}
		e := t[p.pos + 1]
		p.pos += 2
		if p.strict && strings.index_byte("\"\\/bfnrtu", e) < 0 {
			p.pos -= 2
			not_json(p, fmt.tprintf("the escape '\\%c'", rune(e)))
			return
		}
		switch e {
		case '"', '\'', '\\', '/':
			strings.write_byte(&b, e)
		case 'b':
			strings.write_byte(&b, '\b')
		case 'f':
			strings.write_byte(&b, '\f')
		case 'n':
			strings.write_byte(&b, '\n')
		case 'r':
			strings.write_byte(&b, '\r')
		case 't':
			strings.write_byte(&b, '\t')
		case 'v':
			strings.write_byte(&b, '\v')
		case '0':
			strings.write_byte(&b, 0)
		case '\n':
		// a line continuation
		case '\r':
			if p.pos < len(t) && t[p.pos] == '\n' {
				p.pos += 1
			}
		case 'x':
			h, hok := hex_value(t, p.pos, 2)
			if !hok {
				p.pos -= 2
				fail(p, "a \\x escape needs 2 hex digits")
				return
			}
			p.pos += 2
			strings.write_rune(&b, rune(h))
		case 'u':
			h, hok := hex_value(t, p.pos, 4)
			if !hok {
				p.pos -= 2
				fail(p, "a \\u escape needs 4 hex digits")
				return
			}
			p.pos += 4
			r := rune(h)
			// a surrogate pair
			if r >= 0xD800 && r < 0xDC00 && p.pos + 6 <= len(t) && t[p.pos] == '\\' && t[p.pos + 1] == 'u' {
				if lo, lok := hex_value(t, p.pos + 2, 4); lok && lo >= 0xDC00 && lo < 0xE000 {
					r = 0x10000 + ((r - 0xD800) << 10) + (rune(lo) - 0xDC00)
					p.pos += 6
				}
			}
			if r >= 0xD800 && r < 0xE000 {
				r = utf8.RUNE_ERROR
			}
			strings.write_rune(&b, r)
		case:
			p.pos -= 2
			fail(p, "unknown escape '\\%c' in a string", rune(e))
			return
		}
	}
	p.pos = start
	fail(p, "a string without its closing %c", rune(quote))
	return
}

@(private = "file")
hex_value :: proc(t: string, pos, n: int) -> (v: int, ok: bool) {
	if pos + n > len(t) {
		return
	}
	for i in pos ..< pos + n {
		c := t[i]
		d: int
		switch c {
		case '0' ..= '9':
			d = int(c - '0')
		case 'a' ..= 'f':
			d = int(c - 'a') + 10
		case 'A' ..= 'F':
			d = int(c - 'A') + 10
		case:
			return
		}
		v = v * 16 + d
	}
	return v, true
}

@(private = "file")
parse_array :: proc(p: ^Parser, depth: int) -> (v: Value, ok: bool) {
	open := p.pos
	p.pos += 1 // [
	base := len(p.values)
	defer resize(&p.values, base)
	for {
		skip_space(p)
		if p.err != "" {
			return
		}
		if p.pos < len(p.text) && p.text[p.pos] == ']' {
			if len(p.values) > base && not_json(p, "a trailing comma") {
				return
			}
			p.pos += 1
			break
		}
		elem := parse_value(p, depth + 1) or_return
		append(&p.values, elem)
		skip_space(p)
		if p.pos < len(p.text) && p.text[p.pos] == ',' {
			p.pos += 1
			continue
		}
		if p.pos < len(p.text) && p.text[p.pos] == ']' {
			p.pos += 1
			break
		}
		if p.pos >= len(p.text) {
			p.pos = open
			fail(p, "a [ without its ]")
		} else {
			fail(p, "expected ',' or ']' in an array, found %s", describe_here(p))
		}
		return
	}
	n := len(p.values) - base
	arr := make(Array, n, n, p.allocator)
	copy(arr[:], p.values[base:])
	return arr, true
}

@(private = "file")
parse_object :: proc(p: ^Parser, depth: int) -> (v: Value, ok: bool) {
	open := p.pos
	p.pos += 1 // {
	base := len(p.members)
	defer resize(&p.members, base)
	for {
		skip_space(p)
		if p.err != "" {
			return
		}
		if p.pos >= len(p.text) {
			p.pos = open
			fail(p, "a { without its }")
			return
		}
		c := p.text[p.pos]
		if c == '}' {
			if len(p.members) > base && not_json(p, "a trailing comma") {
				return
			}
			p.pos += 1
			break
		}
		key_pos := p.pos
		key: string
		if c == '"' || (c == '\'' && !not_json(p, "a key in single quotes")) {
			key = parse_string(p) or_return
		} else if p.err != "" {
			return
		} else if is_ident_byte(c, true) && !not_json(p, "a key without quotes") {
			key = ident(p)
		} else {
			fail(p, "expected a key (in quotes) or '}', found %s", describe_here(p))
			return
		}
		skip_space(p)
		if p.pos >= len(p.text) || p.text[p.pos] != ':' {
			fail(p, "expected ':' after the key \"%s\", found %s", key, describe_here(p))
			return
		}
		p.pos += 1
		val := parse_value(p, depth + 1) or_return
		if len(key) > 0 {
			for m in p.members[base:] {
				if m.key == key {
					p.pos = key_pos
					fail(p, "the key \"%s\" is twice in this object", key)
					return
				}
			}
			append(&p.members, Member{key, val})
		}
		skip_space(p)
		if p.pos < len(p.text) && p.text[p.pos] == ',' {
			p.pos += 1
			continue
		}
		if p.pos < len(p.text) && p.text[p.pos] == '}' {
			p.pos += 1
			break
		}
		if p.pos >= len(p.text) {
			p.pos = open
			fail(p, "a { without its }")
		} else {
			fail(p, "expected ',' or '}' after the value of \"%s\", found %s", key, describe_here(p))
		}
		return
	}
	n := len(p.members) - base
	obj := make(Object, n, n, p.allocator)
	copy(obj[:], p.members[base:])
	return obj, true
}
