// Guard for CONVENTIONS.md §1 "Constant expressions: in double, like the C++".
//
// Odin folds untyped constant expressions exactly (as rationals, since
// dev-2026-10/11: odin-lang/Odin#7666, #7880) and rounds once at the end; the
// C++ - and Odin up to dev-2026-08 - computes every step in double. So
// `1.0 - 0.33` is 0.67000000000000004 in Odin but 0.66999999999999993 in the
// C++, and one such last bit moves MONICA's results. A typed operand makes
// Odin fold in f64, step by step, like the C++: `f64(1.0) - 0.33`.
//
// This finds every constant expression in the given directories that is built
// only from numeric literals, untyped named constants of the same package
// (`X :: 0.9`), parentheses, unary +/- and + - * /, and writes a probe program
// that compiles each one twice - as written, and with every float literal
// typed f64 (the C++'s double arithmetic) - and reports those whose bits
// differ. `python tools/odinw.py check-const-folding` builds and runs both.
//
// Not covered: constants from other packages (`pkg.X`) and those whose name is
// declared twice in a package with different values - both are treated as
// non-constant, so an expression using them is not checked.
//
//     check_const_folding PROBE_DIR DIR...
package check_const_folding

import "core:fmt"
import "core:odin/ast"
import "core:odin/parser"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"

// generated code: a difference there is reported, but doesn't fail the check -
// it has to be fixed in the generator (PyCrop2ML's Odin target), not by hand
GENERATED_PREFIXES :: []string{"src/amei/"}

Parsed :: struct {
	path: string,
	pkg:  string, // the directory
	file: ^ast.File,
}

Const_Def :: struct {
	expr:      ^ast.Expr,
	ambiguous: bool,
}

Found :: struct {
	path:   string,
	line:   int,
	source: string,
	folded: string, // as Odin folds it
	double: string, // every float literal typed f64: as the C++
}

consts: map[string]map[string]Const_Def // package dir -> name -> definition
found: [dynamic]Found
cur_pkg: string
cur_src: string
cur_path: string

collect_files :: proc(dir: string, out: ^[dynamic]string) {
	entries, err := os.read_all_directory_by_path(dir, context.allocator)
	if err != nil {
		fmt.eprintfln("cannot read %s: %v", dir, err)
		os.exit(2)
	}
	slice.sort_by(entries, proc(a, b: os.File_Info) -> bool {return a.name < b.name})
	for e in entries {
		if strings.has_prefix(e.name, ".") {
			continue
		}
		path := strings.concatenate({dir, "/", e.name})
		if e.type == .Directory {
			collect_files(path, out)
		} else if strings.has_suffix(e.name, ".odin") {
			append(out, path)
		}
	}
}

const_def :: proc(name: string) -> (^ast.Expr, bool) {
	pkg_consts, ok := consts[cur_pkg]
	if !ok {
		return nil, false
	}
	def, has := pkg_consts[name]
	if !has || def.ambiguous {
		return nil, false
	}
	return def.expr, true
}

// literals, untyped named constants and + - * / only
is_const_tree :: proc(n: ^ast.Expr, depth := 0) -> bool {
	if n == nil || depth > 32 {
		return false
	}
	#partial switch v in n.derived_expr {
	case ^ast.Basic_Lit:
		return v.tok.kind == .Float || v.tok.kind == .Integer
	case ^ast.Ident:
		def, ok := const_def(v.name)
		return ok && is_const_tree(def, depth + 1)
	case ^ast.Paren_Expr:
		return is_const_tree(v.expr, depth)
	case ^ast.Unary_Expr:
		return (v.op.kind == .Sub || v.op.kind == .Add) && is_const_tree(v.expr, depth)
	case ^ast.Binary_Expr:
		#partial switch v.op.kind {
		case .Add, .Sub, .Mul, .Quo:
			return is_const_tree(v.left, depth) && is_const_tree(v.right, depth)
		}
	}
	return false
}

has_float :: proc(n: ^ast.Expr) -> bool {
	#partial switch v in n.derived_expr {
	case ^ast.Basic_Lit:
		return v.tok.kind == .Float
	case ^ast.Ident:
		def, _ := const_def(v.name)
		return has_float(def)
	case ^ast.Paren_Expr:
		return has_float(v.expr)
	case ^ast.Unary_Expr:
		return has_float(v.expr)
	case ^ast.Binary_Expr:
		return has_float(v.left) || has_float(v.right)
	}
	return false
}

has_op :: proc(n: ^ast.Expr) -> bool {
	#partial switch v in n.derived_expr {
	case ^ast.Ident:
		def, _ := const_def(v.name)
		return has_op(def)
	case ^ast.Paren_Expr:
		return has_op(v.expr)
	case ^ast.Unary_Expr:
		return has_op(v.expr)
	case ^ast.Binary_Expr:
		return true
	}
	return false
}

// fully parenthesized, so the probe keeps the source's grouping; named
// constants inlined (a C++ `const double X = 0.9 * 0.2` is double, too)
print_expr :: proc(sb: ^strings.Builder, n: ^ast.Expr, as_double: bool) {
	#partial switch v in n.derived_expr {
	case ^ast.Basic_Lit:
		if as_double && v.tok.kind == .Float {
			fmt.sbprintf(sb, "f64(%s)", v.tok.text)
		} else {
			strings.write_string(sb, v.tok.text)
		}
	case ^ast.Ident:
		def, _ := const_def(v.name)
		strings.write_byte(sb, '(')
		print_expr(sb, def, as_double)
		strings.write_byte(sb, ')')
	case ^ast.Paren_Expr:
		print_expr(sb, v.expr, as_double)
	case ^ast.Unary_Expr:
		strings.write_string(sb, v.op.text)
		strings.write_byte(sb, '(')
		print_expr(sb, v.expr, as_double)
		strings.write_byte(sb, ')')
	case ^ast.Binary_Expr:
		strings.write_byte(sb, '(')
		print_expr(sb, v.left, as_double)
		fmt.sbprintf(sb, " %s ", v.op.text)
		print_expr(sb, v.right, as_double)
		strings.write_byte(sb, ')')
	}
}

visit :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	if node == nil {
		return nil
	}
	e, is_expr := node.derived.(^ast.Binary_Expr)
	if !is_expr {
		// `X :: 0.9` on its own is a single rounding, like the C++'s - only
		// expressions with an operation can differ
		return visitor
	}
	if is_const_tree(e) && has_float(e) && has_op(e) {
		folded := strings.builder_make()
		double := strings.builder_make()
		print_expr(&folded, e, false)
		print_expr(&double, e, true)
		append(&found, Found {
			path   = cur_path,
			line   = e.pos.line,
			source = strings.clone(cur_src[e.pos.offset:e.end.offset]),
			folded = strings.to_string(folded),
			double = strings.to_string(double),
		})
		return nil // the largest constant subtree; don't report its parts again
	}
	return visitor
}

collect_consts :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	if node == nil {
		return nil
	}
	if vd, ok := node.derived.(^ast.Value_Decl); ok && !vd.is_mutable && vd.type == nil &&
	   len(vd.names) == len(vd.values) {
		pkg_consts := &consts[cur_pkg]
		for name_expr, i in vd.names {
			ident, is_ident := name_expr.derived_expr.(^ast.Ident)
			if !is_ident {
				continue
			}
			value := vd.values[i]
			if prev, has := pkg_consts[ident.name]; has {
				// the same name twice (procedure-local constants): only if equal
				if prev.ambiguous || expr_text(prev.expr) != expr_text(value) {
					pkg_consts[ident.name] = {nil, true}
				}
				continue
			}
			pkg_consts[ident.name] = {value, false}
		}
	}
	return visitor
}

expr_text :: proc(e: ^ast.Expr) -> string {
	if e == nil {
		return ""
	}
	sb := strings.builder_make(context.temp_allocator)
	print_ast_source(&sb, e)
	return strings.to_string(sb)
}

// source text of an expression, for comparing two definitions
print_ast_source :: proc(sb: ^strings.Builder, e: ^ast.Expr) {
	src_of: string
	for p in parsed {
		if p.path == e.pos.file {
			src_of = p.file.src
			break
		}
	}
	if src_of != "" && e.end.offset <= len(src_of) {
		strings.write_string(sb, src_of[e.pos.offset:e.end.offset])
	}
}

parsed: [dynamic]Parsed

is_generated :: proc(path: string) -> bool {
	for p in GENERATED_PREFIXES {
		if strings.has_prefix(path, p) {
			return true
		}
	}
	return false
}

main :: proc() {
	if len(os.args) < 3 {
		fmt.eprintln("usage: check_const_folding PROBE_DIR DIR...")
		os.exit(2)
	}
	probe_dir := os.args[1]

	files: [dynamic]string
	for dir in os.args[2:] {
		collect_files(dir, &files)
	}
	for path in files {
		data, err := os.read_entire_file(path, context.allocator)
		if err != nil {
			fmt.eprintfln("cannot read %s: %v", path, err)
			os.exit(2)
		}
		file := new(ast.File)
		file.src = string(data)
		file.fullpath = path
		p := parser.default_parser()
		if !parser.parse_file(&p, file) {
			fmt.eprintfln("cannot parse %s", path)
			os.exit(2)
		}
		dir, _ := filepath.split(path)
		append(&parsed, Parsed{path, dir, file})
	}

	// pass 1: the untyped constants of each package
	for p in parsed {
		cur_pkg = p.pkg
		if p.pkg not_in consts {
			consts[p.pkg] = {}
		}
		v := ast.Visitor{visit = collect_consts}
		for d in p.file.decls {
			ast.walk(&v, d)
		}
	}
	// pass 2: the constant expressions
	for p in parsed {
		cur_pkg = p.pkg
		cur_src = p.file.src
		cur_path = p.path
		v := ast.Visitor{visit = visit}
		for d in p.file.decls {
			ast.walk(&v, d)
		}
	}

	sb := strings.builder_make()
	strings.write_string(&sb, "// generated by tools/check_const_folding - do not edit\n")
	strings.write_string(&sb, "package const_folding_probe\n\nimport \"core:fmt\"\nimport \"core:os\"\n\n")
	strings.write_string(&sb, "main :: proc() {\n\tbad, generated := 0, 0\n")
	for f in found {
		gen := is_generated(f.path)
		fmt.sbprintf(&sb, "\t{{\n\t\ta := f64(%s)\n\t\tb := f64(%s)\n", f.folded, f.double)
		fmt.sbprintf(&sb, "\t\tif transmute(u64)a != transmute(u64)b {{\n")
		fmt.sbprintf(
			&sb,
			"\t\t\tfmt.printfln(\"%%s:%%d: %%s is %%.17g in Odin, %%.17g in double (C++)%s\", %q, %d, %q, a, b)\n",
			gen ? " - generated code, fix the generator" : "",
			f.path,
			f.line,
			f.source,
		)
		strings.write_string(&sb, gen ? "\t\t\tgenerated += 1\n" : "\t\t\tbad += 1\n")
		strings.write_string(&sb, "\t\t}\n\t}\n")
	}
	fmt.sbprintf(&sb, "\tfmt.printfln(\"%%d constant expressions checked, %%d fold differently from double%%s\", %d, bad + generated, generated > 0 ? fmt.tprintf(\" (%%d in generated code)\", generated) : \"\")\n", len(found))
	strings.write_string(&sb, "\tif bad > 0 {\n\t\tfmt.println(\"type an operand, e.g. f64(1.0) - 0.33 - see CONVENTIONS.md §1\")\n\t\tos.exit(1)\n\t}\n}\n")

	os.make_directory_all(probe_dir)
	probe := strings.concatenate({probe_dir, "/main.odin"})
	if err := os.write_entire_file(probe, transmute([]byte)strings.to_string(sb)); err != nil {
		fmt.eprintfln("cannot write %s: %v", probe, err)
		os.exit(2)
	}
}
