/*
Generates docs/api.html, the API reference, from the doc comments.

	./build.sh docs

A symbol is listed once, in the package that defines it, under the name
callers use: `hnoss.list` if the root package re-exports it, `pen.begin` if
not. Files of one package are one group each, in source order.

The page links to files, not lines, so it only changes when the API or its
comments do. CI fails when it is out of date.
*/
package apidoc

import "core:fmt"
import "core:odin/ast"
import "core:odin/parser"
import "core:odin/tokenizer"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"

// In the order of the page. "." is the root package.
PACKAGES := [?]string{".", "widgets", "input", "layout", "pen", "style", "anim", "text", "graphics", "buffer", "backend"}

OUT :: "docs/api.html"
SOURCE_URL :: "https://github.com/Huseynteymurzade28/hnoss/blob/main/"

// Values longer than this many lines (themes, tables) are cut to {...}.
MAX_VALUE_LINES :: 12

Kind :: enum {
	Proc,
	Type,
	Const,
	Var,
}

Symbol :: struct {
	pkg:     ^Package,
	group:   ^Group,
	name:    string,
	kind:    Kind,
	code:    string, // the declaration, without a procedure's body
	docs:    [dynamic]string, // comment blocks, markers stripped
	params:  map[string]bool, // names of parameters and fields: not links in the docs
	is_enum: bool,
	public:  string, // "hnoss.list"; also its anchor
}

// A file of a package.
Group :: struct {
	name:    string, // without .odin
	path:    string, // from the root of the repository
	imports: map[string]string, // local name -> package of ours
	symbols: [dynamic]^Symbol,
}

Package :: struct {
	dir:     string,
	name:    string,
	docs:    string,
	groups:  [dynamic]^Group,
	symbols: map[string]^Symbol,
	aliases: map[string]Alias, // X :: other.Y
}

Alias :: struct {
	pkg, name: string,
	docs:      string,
}

packages: [dynamic]^Package
by_name: map[string]^Package

main :: proc() {
	for dir in PACKAGES {
		pkg := load(dir)
		append(&packages, pkg)
		by_name[pkg.name] = pkg
	}
	publish()

	sb: strings.Builder
	write_page(&sb)
	if err := os.write_entire_file(OUT, sb.buf[:]); err != nil {
		fmt.eprintfln("%s: %v", OUT, err)
		os.exit(1)
	}
	total, documented := 0, 0
	for pkg in packages {
		for _, s in pkg.symbols {
			total += 1
			documented += 1 if len(s.docs) > 0 else 0
		}
	}
	fmt.printfln("%s: %d symbols, %d with a doc comment", OUT, total, documented)
}

// ---------------------------------------------------------------- reading

load :: proc(dir: string) -> ^Package {
	parsed, ok := parser.parse_package_from_path(dir)
	if !ok {
		fmt.eprintfln("cannot parse package %q", dir)
		os.exit(1)
	}
	pkg := new(Package)
	pkg.dir = dir
	pkg.name = parsed.name

	paths := make([dynamic]string)
	for path in parsed.files {
		append(&paths, path)
	}
	slice.sort(paths[:])
	for path in paths {
		file := parsed.files[path]
		base := filepath.base(path)
		if file.docs != nil && pkg.docs == "" {
			pkg.docs = comment_text(file.docs)
		}
		if !documented_file(file, base) {
			continue
		}
		load_file(pkg, file, base)
	}
	return pkg
}

// Platform files define the same procedures once per system: Linux speaks
// for all of them.
documented_file :: proc(file: ^ast.File, base: string) -> bool {
	for suffix in ([?]string{"_darwin.odin", "_freebsd.odin", "_windows.odin"}) {
		if strings.has_suffix(base, suffix) {
			return false
		}
	}
	return parser.parse_file_tags(file^).private == .Public
}

load_file :: proc(pkg: ^Package, file: ^ast.File, base: string) {
	group := new(Group)
	group.name = strings.trim_suffix(base, ".odin")
	group.path = base if pkg.dir == "." else fmt.aprintf("%s/%s", pkg.dir, base)
	for imp in file.imports {
		rel := strings.trim(imp.relpath.text, "\"")
		if strings.contains(rel, ":") {
			continue // core:, base:
		}
		target := filepath.base(rel)
		group.imports[imp.name.text if imp.name.text != "" else target] = target
	}
	append(&pkg.groups, group)

	for stmt in file.decls {
		d := stmt.derived.(^ast.Value_Decl) or_continue
		if len(d.names) == 0 || is_private(d) {
			continue
		}
		value := d.values[0] if len(d.values) > 0 else nil
		for name_expr, i in d.names {
			ident := name_expr.derived.(^ast.Ident) or_continue
			if i < len(d.values) {
				value = d.values[i]
			}
			if alias, is_alias := alias_of(group, d, value); is_alias {
				pkg.aliases[ident.name] = alias
				continue
			}
			s := new(Symbol)
			s.pkg = pkg
			s.group = group
			s.name = ident.name
			s.kind = kind_of(d, value)
			s.code = declaration(file.src, d, value)
			if d.docs != nil {
				append(&s.docs, comment_text(d.docs))
			}
			note_names(s, value)
			append(&group.symbols, s)
			pkg.symbols[s.name] = s
		}
	}
}

is_private :: proc(d: ^ast.Value_Decl) -> bool {
	for attr in d.attributes {
		for elem in attr.elems {
			e := elem
			if fv, ok := e.derived.(^ast.Field_Value); ok {
				e = fv.field
			}
			if id, ok := e.derived.(^ast.Ident); ok && id.name == "private" {
				return true
			}
		}
	}
	return false
}

// `X :: pkg.Y`, where pkg is one of ours.
alias_of :: proc(group: ^Group, d: ^ast.Value_Decl, value: ^ast.Expr) -> (alias: Alias, ok: bool) {
	if d.is_mutable || value == nil {
		return
	}
	sel := value.derived.(^ast.Selector_Expr) or_return
	from := sel.expr.derived.(^ast.Ident) or_return
	target := group.imports[from.name] or_return
	docs := comment_text(d.docs) if d.docs != nil else ""
	return {target, sel.field.name, docs}, true
}

kind_of :: proc(d: ^ast.Value_Decl, value: ^ast.Expr) -> Kind {
	if d.is_mutable || value == nil {
		return .Var
	}
	#partial switch v in value.derived {
	case ^ast.Proc_Lit, ^ast.Proc_Group:
		return .Proc
	case ^ast.Struct_Type, ^ast.Union_Type, ^ast.Enum_Type, ^ast.Bit_Set_Type, ^ast.Distinct_Type, ^ast.Proc_Type,
	     ^ast.Array_Type, ^ast.Dynamic_Array_Type, ^ast.Map_Type, ^ast.Pointer_Type, ^ast.Bit_Field_Type:
		return .Type
	}
	return .Const
}

declaration :: proc(src: string, d: ^ast.Value_Decl, value: ^ast.Expr) -> string {
	start := d.names[0].pos.offset
	end := d.end.offset
	if value != nil {
		end = value.end.offset
		#partial switch v in value.derived {
		case ^ast.Proc_Lit:
			if v.body != nil {
				return strings.trim_space(src[start:v.body.pos.offset])
			}
		case ^ast.Comp_Lit:
			if strings.count(src[v.open.offset:end], "\n") > MAX_VALUE_LINES {
				return fmt.aprintf("%s{{...}}", src[start:v.open.offset])
			}
		}
	}
	// A comment after it, on the same line.
	rest := src[end:]
	if nl := strings.index_byte(rest, '\n'); nl >= 0 {
		rest = rest[:nl]
	}
	if strings.has_prefix(strings.trim_left(rest, " \t"), "//") {
		end += len(rest)
	}
	return strings.trim_space(src[start:end])
}

note_names :: proc(s: ^Symbol, value: ^ast.Expr) {
	note :: proc(s: ^Symbol, list: ^ast.Field_List) {
		if list == nil {
			return
		}
		for field in list.list {
			for name in field.names {
				if id, ok := name.derived.(^ast.Ident); ok {
					s.params[id.name] = true
				}
			}
		}
	}
	if value == nil {
		return
	}
	#partial switch v in value.derived {
	case ^ast.Proc_Lit:
		note(s, v.type.params)
		note(s, v.type.results)
	case ^ast.Struct_Type:
		note(s, v.fields)
	case ^ast.Enum_Type:
		s.is_enum = true
	}
}

comment_text :: proc(group: ^ast.Comment_Group) -> string {
	sb: strings.Builder
	for tok in group.list {
		text := tok.text
		if strings.has_prefix(text, "/*") {
			text = strings.trim_suffix(text[2:], "*/")
			strings.write_string(&sb, text)
		} else {
			text = strings.trim_prefix(text, "//")
			text = strings.trim_prefix(text, " ")
			strings.write_string(&sb, text)
		}
		strings.write_byte(&sb, '\n')
	}
	return strings.trim(strings.to_string(sb), "\r\n")
}

// ---------------------------------------------------------------- names

// Follows aliases to the symbol `name` stands for in `pkg`; nil if it is not ours.
lookup :: proc(pkg: ^Package, name: string) -> ^Symbol {
	pkg, name := pkg, name
	for pkg != nil {
		if s, ok := pkg.symbols[name]; ok {
			return s
		}
		alias := pkg.aliases[name] or_break
		pkg, name = by_name[alias.pkg], alias.name
	}
	return nil
}

// Decides every symbol's public name, and gives it its re-export's comment.
publish :: proc() {
	for pkg in packages {
		for _, s in pkg.symbols {
			s.public = fmt.aprintf("%s.%s", pkg.name, s.name)
		}
	}
	root := packages[0]
	names := make([dynamic]string)
	for name in root.aliases {
		append(&names, name)
	}
	slice.sort(names[:])
	for name in names {
		s := lookup(root, name)
		if s == nil || s.pkg == root {
			continue
		}
		s.public = fmt.aprintf("%s.%s", root.name, name)
		if docs := root.aliases[name].docs; docs != "" {
			append(&s.docs, docs)
		}
	}
}

// ---------------------------------------------------------------- HTML

write_page :: proc(sb: ^strings.Builder) {
	strings.write_string(sb, #load("head.html", string))

	strings.write_string(sb, "<div class=\"layout\">\n<aside class=\"side\">\n")
	for pkg in packages {
		fmt.sbprintfln(sb, "\t<h4><a href=\"#%s\">%s</a></h4>", pkg.name, pkg.name)
		for g in pkg.groups {
			if len(g.symbols) > 0 {
				fmt.sbprintfln(sb, "\t<a href=\"#%s/%s\">%s</a>", pkg.name, g.name, g.name)
			}
		}
	}
	strings.write_string(sb, "</aside>\n\n<main class=\"doc api\">\n")
	strings.write_string(sb, #load("intro.html", string))

	for pkg in packages {
		fmt.sbprintfln(sb, "\n<section class=\"pkg\">\n<h2 id=\"%s\">package %s</h2>", pkg.name, pkg.name)
		write_docs(sb, pkg.docs, pkg, nil)
		for g in pkg.groups {
			if len(g.symbols) == 0 {
				continue
			}
			fmt.sbprintf(sb, "<section class=\"file\">\n<h3 id=\"%s/%s\">%s", pkg.name, g.name, g.name)
			fmt.sbprintfln(sb, "<a class=\"src\" href=\"%s%s\">%s</a></h3>", SOURCE_URL, g.path, g.path)
			for s in g.symbols {
				write_symbol(sb, s)
			}
			strings.write_string(sb, "</section>\n")
		}
		strings.write_string(sb, "</section>\n")
	}
	strings.write_string(sb, "</main>\n</div>\n\n")
	strings.write_string(sb, #load("foot.html", string))
}

KIND_NAME := [Kind]string {
	.Proc  = "proc",
	.Type  = "type",
	.Const = "const",
	.Var   = "var",
}

write_symbol :: proc(sb: ^strings.Builder, s: ^Symbol) {
	fmt.sbprintf(sb, "<div class=\"sym\" id=\"%s\">\n", s.public)
	fmt.sbprintfln(sb, "<h4><a href=\"#%s\">%s</a><span>%s</span></h4>", s.public, s.public, KIND_NAME[s.kind])
	strings.write_string(sb, "<pre><code>")
	write_code(sb, s)
	strings.write_string(sb, "</code></pre>\n")
	for d in s.docs {
		write_docs(sb, d, s.pkg, s)
	}
	strings.write_string(sb, "</div>\n")
}

escape :: proc(sb: ^strings.Builder, text: string) {
	for i in 0 ..< len(text) {
		switch text[i] {
		case '&': strings.write_string(sb, "&amp;")
		case '<': strings.write_string(sb, "&lt;")
		case '>': strings.write_string(sb, "&gt;")
		case '"': strings.write_string(sb, "&quot;")
		case:     strings.write_byte(sb, text[i])
		}
	}
}

// The declaration with comments, strings and keywords colored and the names
// of our types linked.
write_code :: proc(sb: ^strings.Builder, s: ^Symbol) {
	tokens := make([dynamic]tokenizer.Token)
	t: tokenizer.Tokenizer
	tokenizer.init(&t, s.code, s.group.path)
	for {
		tok := tokenizer.scan(&t)
		if tok.kind == .EOF {
			break
		}
		if tok.kind != .Semicolon || tok.text == ";" { // not those inserted at line ends
			append(&tokens, tok)
		}
	}
	is_group := s.kind == .Proc && strings.contains(s.code, "proc{")

	done := 0
	for tok, i in tokens {
		escape(sb, s.code[done:tok.pos.offset])
		done = tok.pos.offset + len(tok.text)

		target: ^Symbol
		if tok.kind == .Ident && i > 0 {
			prev := tokens[i - 1]
			if prev.kind == .Period {
				// pkg.Name; `.Name` alone is an enum value
				if i >= 2 && tokens[i - 2].kind == .Ident {
					if name, ok := s.group.imports[tokens[i - 2].text]; ok && by_name[name] != nil {
						target = lookup(by_name[name], tok.text)
					}
				}
			} else if !s.is_enum && (is_group || tok.text[0] >= 'A' && tok.text[0] <= 'Z') {
				// Types start with a capital, parameters and fields don't.
				target = lookup(s.pkg, tok.text)
			}
		}
		class := ""
		#partial switch tok.kind {
		case .Comment:
			class = "c"
		case .String, .Rune:
			class = "s"
		case:
			if tok.kind > .B_Keyword_Begin && tok.kind < .B_Keyword_End {
				class = "k"
			}
		}
		switch {
		case target != nil && target != s:
			fmt.sbprintf(sb, "<a href=\"#%s\">", target.public)
			escape(sb, tok.text)
			strings.write_string(sb, "</a>")
		case class != "":
			fmt.sbprintf(sb, "<span class=\"%s\">", class)
			escape(sb, tok.text)
			strings.write_string(sb, "</span>")
		case:
			escape(sb, tok.text)
		}
	}
	escape(sb, s.code[done:])
}

// A doc comment: paragraphs, lists ("- x", "1. x") and code (indented by a tab).
write_docs :: proc(sb: ^strings.Builder, docs: string, pkg: ^Package, s: ^Symbol) {
	Block :: enum {
		None,
		Paragraph,
		List,
		Numbered,
		Code,
	}
	close :: proc(sb: ^strings.Builder, block: ^Block) {
		switch block^ {
		case .None:
		case .Paragraph: strings.write_string(sb, "</p>\n")
		case .List:      strings.write_string(sb, "</li></ul>\n")
		case .Numbered:  strings.write_string(sb, "</li></ol>\n")
		case .Code:      strings.write_string(sb, "</code></pre>\n")
		}
		block^ = .None
	}

	block := Block.None
	text: strings.Builder // of the paragraph or item being read, for links across lines
	flush :: proc(sb, text: ^strings.Builder, pkg: ^Package, s: ^Symbol) {
		write_inline(sb, strings.to_string(text^), pkg, s)
		strings.builder_reset(text)
	}

	lines := strings.split_lines(docs)
	for line, i in lines {
		trimmed := strings.trim_space(line)
		if trimmed == "" {
			if block == .Code {
				// Only between two lines of code.
				if i + 1 < len(lines) && strings.has_prefix(lines[i + 1], "\t") {
					strings.write_byte(sb, '\n')
				}
				continue
			}
			flush(sb, &text, pkg, s)
			close(sb, &block)
			continue
		}
		if strings.has_prefix(line, "\t") {
			if block != .Code {
				flush(sb, &text, pkg, s)
				close(sb, &block)
				strings.write_string(sb, "<pre><code>")
				block = .Code
			}
			escape(sb, line[1:])
			strings.write_byte(sb, '\n')
			continue
		}
		if block == .Code {
			close(sb, &block)
		}

		item, numbered, is_item := list_item(trimmed)
		// "- " in the middle of a paragraph is a dash, unless it is indented.
		if is_item && (block != .Paragraph || line[0] == ' ') {
			flush(sb, &text, pkg, s)
			want := Block.Numbered if numbered else Block.List
			if block == want {
				strings.write_string(sb, "</li>\n<li>")
			} else {
				close(sb, &block)
				strings.write_string(sb, "<ol><li>" if numbered else "<ul><li>")
				block = want
			}
			strings.write_string(&text, item)
			continue
		}
		// Back at the margin after an indented list: a new paragraph.
		if (block == .List || block == .Numbered) && line[0] != ' ' {
			flush(sb, &text, pkg, s)
			close(sb, &block)
		}
		if block == .None {
			strings.write_string(sb, "<p>")
			block = .Paragraph
		}
		if strings.builder_len(text) > 0 {
			strings.write_byte(&text, '\n')
		}
		strings.write_string(&text, trimmed)
	}
	flush(sb, &text, pkg, s)
	close(sb, &block)
}

list_item :: proc(line: string) -> (item: string, numbered, ok: bool) {
	if strings.has_prefix(line, "- ") || strings.has_prefix(line, "* ") {
		return line[2:], false, true
	}
	n := 0
	for n < len(line) && line[n] >= '0' && line[n] <= '9' {
		n += 1
	}
	if n > 0 && strings.has_prefix(line[n:], ". ") {
		return line[n + 2:], true, true
	}
	return
}

// Running text: `code`, linked if it names a symbol.
write_inline :: proc(sb: ^strings.Builder, text: string, pkg: ^Package, s: ^Symbol) {
	rest := text
	for {
		open := strings.index_byte(rest, '`')
		if open < 0 {
			break
		}
		length := strings.index_byte(rest[open + 1:], '`')
		if length < 0 {
			break
		}
		write_text(sb, rest[:open])
		code := rest[open + 1:][:length]
		rest = rest[open + 1 + length + 1:]

		target := mentioned(code, pkg, s)
		if target != nil {
			fmt.sbprintf(sb, "<a href=\"#%s\">", target.public)
		}
		strings.write_string(sb, "<code>")
		escape(sb, code)
		strings.write_string(sb, "</code>")
		if target != nil {
			strings.write_string(sb, "</a>")
		}
	}
	write_text(sb, rest)
}

// Text with its URLs linked.
write_text :: proc(sb: ^strings.Builder, text: string) {
	rest := text
	for {
		start := strings.index(rest, "https://")
		if start < 0 {
			break
		}
		escape(sb, rest[:start])
		rest = rest[start:]
		end := strings.index_any(rest, " \t\n)]\"")
		if end < 0 {
			end = len(rest)
		}
		url := strings.trim_right(rest[:end], ".,;:")
		rest = rest[len(url):]
		strings.write_string(sb, "<a href=\"")
		escape(sb, url)
		strings.write_string(sb, "\">")
		escape(sb, url)
		strings.write_string(sb, "</a>")
	}
	escape(sb, rest)
}

// The symbol a `name` or `pkg.name` in the docs of `s` stands for, if any.
mentioned :: proc(code: string, pkg: ^Package, s: ^Symbol) -> ^Symbol {
	target: ^Symbol
	if dot := strings.index_byte(code, '.'); dot >= 0 {
		target = lookup(by_name[code[:dot]], code[dot + 1:])
	} else if s == nil || !s.params[code] {
		target = lookup(pkg, code)
	}
	return target if target != s else nil
}
