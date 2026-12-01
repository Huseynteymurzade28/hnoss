package widgets

import "core:fmt"
import "core:strings"
import "../buffer"
import "../style"
import "../layout"
import "../text"

// A language for code_view's highlighter: plain data, so adding one is
// filling in a struct.
Language :: struct {
	name:          string,
	keywords:      []string,
	types:         []string,  // built-in types and constants, in theme.code_type
	line_comment:  string,    // "//", "#"; "" for none
	block_comment: [2]string, // {"/*", "*/"}; {} for none
	quotes:        string,    // the characters that open (and close) a string, e.g. "\"'`"
	escape:        u8,        // escapes a quote inside a string ('\\'), 0 for none
}

Code_State :: struct {
	line:     int, // the current line (0-based), highlighted
	offset:   int, // first line shown
	scroll_x: int, // cells scrolled to the right
}

Code_Options :: struct {
	language:        ^Language, // nil: no highlighting
	diff:            bool, // a unified diff: + and - lines in theme.diff_add / diff_remove, @@ in accent
	no_line_numbers: bool,
	first_number:    int,  // the number of the first line (default 1)
	tab_width:       int,  // default 4
	scrollbar:       bool, // when the lines don't fit
}

// How far ← → scroll a code_view.
CODE_SCROLL_STEP :: 4

// Read-only code with a line-number gutter, the current line highlighted
// and a simple highlighter (keywords, types, strings, comments, numbers;
// see Language and LANG_ODIN etc.). Long lines are cut, not wrapped: the
// view scrolls sideways. While focused, ↑ ↓ (k j) move the current line,
// PgUp PgDn by a page, Home End (g G) to the ends, ← → (h l) scroll
// sideways. A click focuses it and picks a line, the wheel scrolls
// (Shift+wheel sideways). Returns true when the current line changed.
//
// With `opts.diff`, `code` is a unified diff and the lines are colored by
// their first character instead.
//
//	hnoss.code_view(ui, inner, source, &st, {language = &hnoss.LANG_ODIN})
code_view :: proc(ui: ^Ui, area: Rect, code: string, state: ^Code_State, opts := Code_Options{}) -> (changed: bool) {
	if area.width <= 0 || area.height <= 0 {
		return false
	}
	lines := strings.split_lines(code, context.temp_allocator)
	if len(lines) > 1 && lines[len(lines) - 1] == "" {
		lines = lines[:len(lines) - 1] // the text's final newline
	}
	n := len(lines)
	tab := opts.tab_width if opts.tab_width > 0 else 4
	first := opts.first_number if opts.first_number != 0 else 1

	body := area
	bar: Rect
	if opts.scrollbar && n > area.height {
		bar = layout.cut_right(&body, 1)
	}
	gutter: Rect
	if !opts.no_line_numbers {
		digits := len(fmt.tprint(first + max(n - 1, 0)))
		gutter = layout.cut_left(&body, min(digits + 1, max(body.width - 1, 0)))
	}
	h := body.height
	longest := 0
	for l in lines { longest = max(longest, line_width(l, tab)) }
	max_x := max(longest - body.width + 1, 0) // one cell past the end, for a caret-free look
	old := state.line

	keep := proc(state: ^Code_State, n, h: int) {
		state.line = clamp(state.line, 0, max(n - 1, 0))
		if state.line < state.offset { state.offset = state.line }
		if state.line >= state.offset + h { state.offset = state.line - h + 1 }
		state.offset = clamp(state.offset, 0, max(n - h, 0))
	}
	state.line = clamp(state.line, 0, max(n - 1, 0))
	state.offset = clamp(state.offset, 0, max(n - h, 0))
	state.scroll_x = clamp(state.scroll_x, 0, max_x)

	it: Key_Iter
	for k, i in next_key(ui, state, &it) {
		used := true
		page := max(h - 1, 1)
		#partial switch k.code {
		case .Up:        state.line -= 1
		case .Down:      state.line += 1
		case .Page_Up:   state.line -= page
		case .Page_Down: state.line += page
		case .Home:      state.line = 0
		case .End:       state.line = n - 1
		case .Left:      state.scroll_x -= CODE_SCROLL_STEP
		case .Right:     state.scroll_x += CODE_SCROLL_STEP
		case .Char:
			if k.mods != {} && k.mods != {.Shift} {
				used = false
				break
			}
			switch k.char {
			case 'k': state.line -= 1
			case 'j': state.line += 1
			case 'g': state.line = 0
			case 'G': state.line = n - 1
			case 'h': state.scroll_x -= CODE_SCROLL_STEP
			case 'l': state.scroll_x += CODE_SCROLL_STEP
			case:     used = false
			}
		case:
			used = false
		}
		if used {
			consume(ui, i)
			keep(state, n, h)
			state.scroll_x = clamp(state.scroll_x, 0, max_x)
		}
	}
	mit: Key_Iter
	for m, i in next_mouse(ui, nil, Rect{gutter.x if gutter.width > 0 else body.x, body.y, body.width + gutter.width, h}, &mit) {
		#partial switch m.kind {
		case .Press:
			ui.mem.focus = state
			if m.button == .Left && state.offset + m.y - body.y < n {
				state.line = state.offset + m.y - body.y
			}
		case .Scroll:
			sideways := m.button == .Wheel_Left || m.button == .Wheel_Right || .Shift in m.mods
			back := m.button == .Wheel_Up || m.button == .Wheel_Left
			step := -3 if back else 3
			if sideways {
				state.scroll_x = clamp(state.scroll_x + step / 3 * CODE_SCROLL_STEP, 0, max_x)
			} else {
				state.offset = clamp(state.offset + step, 0, max(n - h, 0))
			}
		case:
			continue
		}
		consume(ui, i)
	}

	// Whether a block comment is open at the start of each shown line
	// needs the lines before them.
	in_comment := false
	if lang := opts.language; lang != nil && !opts.diff && lang.block_comment[0] != "" {
		for l in lines[:state.offset] {
			in_comment = highlight_line(l, lang, in_comment, nil)
		}
	}

	kinds := make([dynamic]Token_Kind, context.temp_allocator)
	for r in state.offset ..< min(state.offset + h, n) {
		y := body.y + r - state.offset
		l := lines[r]
		current := r == state.line
		row_base := ui.theme.text
		if current {
			buffer.fill(ui.buf, {body.x, y, body.width, 1}, ui.theme.current_line)
			row_base = style.patch(row_base, ui.theme.current_line)
		}
		if gutter.width > 0 {
			num := fmt.tprint(first + r)
			st := ui.theme.text if current else ui.theme.line_number
			w := min(len(num), gutter.width - 1)
			buffer.set_string(ui.buf, gutter.x + gutter.width - 1 - w, y, num[len(num) - w:], st, w)
		}

		resize(&kinds, len(l))
		for &k in kinds { k = .Plain }
		switch {
		case opts.diff:
			kind := Token_Kind.Plain
			switch {
			case strings.has_prefix(l, "+++"), strings.has_prefix(l, "---"): kind = .Diff_Header
			case strings.has_prefix(l, "@@"):  kind = .Diff_Hunk
			case strings.has_prefix(l, "+"):   kind = .Diff_Add
			case strings.has_prefix(l, "-"):   kind = .Diff_Remove
			}
			for &k in kinds { k = kind }
		case opts.language != nil:
			in_comment = highlight_line(l, opts.language, in_comment, kinds[:])
		}

		col := 0
		for pos := 0; pos < len(l); {
			cluster, w, _ := text.next_grapheme(l[pos:])
			at := pos
			pos += len(cluster)
			if cluster == "\t" {
				w = tab - col % tab
				cluster = " "
			}
			x := col - state.scroll_x
			col += w
			if x < 0 { continue }
			if x + w > body.width { break }
			st := token_style(ui, kinds[at], row_base)
			if cluster == " " && w > 1 {
				for j in 0 ..< w { buffer.set_symbol(ui.buf, body.x + x + j, y, " ", 1, st) }
			} else if w > 0 {
				buffer.set_symbol(ui.buf, body.x + x, y, cluster, w, st)
			}
		}
	}

	if bar.width > 0 {
		scrollbar(ui, {bar.x, body.y, 1, h}, n, h, &state.offset)
	}
	return state.line != old
}

// The lines of `code` (without a final empty one): to know how far to go
// or to set Code_State.line.
code_line_count :: proc(code: string) -> int {
	n := strings.count(code, "\n") + 1
	if strings.has_suffix(code, "\n") { n -= 1 }
	return max(n, 1)
}

@(private)
Token_Kind :: enum u8 {
	Plain,
	Keyword,
	Type,
	String,
	Number,
	Comment,
	Diff_Add,
	Diff_Remove,
	Diff_Hunk,
	Diff_Header,
}

@(private)
token_style :: proc(ui: ^Ui, k: Token_Kind, base: Style) -> Style {
	t := &ui.theme
	add: Style
	switch k {
	case .Plain:       return base
	case .Keyword:     add = t.code_keyword
	case .Type:        add = t.code_type
	case .String:      add = t.code_string
	case .Number:      add = t.code_number
	case .Comment:     add = t.code_comment
	case .Diff_Add:    add = t.diff_add
	case .Diff_Remove: add = t.diff_remove
	case .Diff_Hunk:   add = t.accent
	case .Diff_Header: add = t.title
	}
	return style.patch(base, add)
}

// Marks the tokens of one line in `kinds` (len(line), if given). `in_comment`:
// a block comment is open at its start. Returns whether one is open at its end.
@(private)
highlight_line :: proc(line: string, lang: ^Language, in_comment: bool, kinds: []Token_Kind) -> (still_in_comment: bool) {
	mark :: proc(kinds: []Token_Kind, from, to: int, k: Token_Kind) {
		if kinds == nil { return }
		for i in from ..< min(to, len(kinds)) { kinds[i] = k }
	}
	open, close := lang.block_comment[0], lang.block_comment[1]
	i := 0
	if in_comment {
		end := strings.index(line, close)
		if end < 0 {
			mark(kinds, 0, len(line), .Comment)
			return true
		}
		mark(kinds, 0, end + len(close), .Comment)
		i = end + len(close)
	}
	for i < len(line) {
		c := line[i]
		rest := line[i:]
		switch {
		case lang.line_comment != "" && strings.has_prefix(rest, lang.line_comment):
			mark(kinds, i, len(line), .Comment)
			return false
		case open != "" && strings.has_prefix(rest, open):
			end := strings.index(line[i + len(open):], close)
			if end < 0 {
				mark(kinds, i, len(line), .Comment)
				return true
			}
			to := i + len(open) + end + len(close)
			mark(kinds, i, to, .Comment)
			i = to
		case strings.index_byte(lang.quotes, c) >= 0:
			j := i + 1
			for j < len(line) && line[j] != c {
				if lang.escape != 0 && line[j] == lang.escape { j += 1 }
				j += 1
			}
			to := min(j + 1, len(line))
			mark(kinds, i, to, .String)
			i = to
		case is_digit(c) && (i == 0 || !is_word(line[i - 1])):
			j := i
			for j < len(line) && (is_word(line[j]) || (line[j] == '.' && j + 1 < len(line) && is_digit(line[j + 1]))) { j += 1 }
			mark(kinds, i, j, .Number)
			i = j
		case is_word(c) || (c == '#' && i + 1 < len(line) && is_word(line[i + 1])): // # for C's #include
			j := i + 1
			for j < len(line) && is_word(line[j]) { j += 1 }
			word := line[i:j]
			switch {
			case contains_word(lang.keywords, word): mark(kinds, i, j, .Keyword)
			case contains_word(lang.types, word):    mark(kinds, i, j, .Type)
			}
			i = j
		case:
			i += 1
		}
	}
	return false
}

@(private)
is_digit :: proc(c: u8) -> bool { return c >= '0' && c <= '9' }

@(private)
is_word :: proc(c: u8) -> bool {
	return c == '_' || is_digit(c) || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c >= 0x80
}

@(private)
contains_word :: proc(words: []string, w: string) -> bool {
	for x in words {
		if x == w { return true }
	}
	return false
}

// Cells of a line with tabs expanded.
@(private)
line_width :: proc(l: string, tab: int) -> int {
	col := 0
	for rest := l; len(rest) > 0; {
		cluster, w, next := text.next_grapheme(rest)
		col += tab - col % tab if cluster == "\t" else w
		rest = next
	}
	return col
}

// Built-in languages.

LANG_ODIN := Language{
	name = "Odin",
	keywords = {"package", "import", "foreign", "proc", "struct", "enum", "union", "bit_set", "bit_field", "map", "matrix", "distinct", "dynamic",
		"if", "else", "when", "for", "in", "not_in", "switch", "case", "break", "continue", "fallthrough", "return", "defer", "or_else", "or_return",
		"or_break", "or_continue", "using", "do", "where", "cast", "transmute", "auto_cast", "context", "size_of", "align_of", "offset_of", "type_of", "typeid_of"},
	types = {"int", "uint", "i8", "i16", "i32", "i64", "i128", "u8", "u16", "u32", "u64", "u128", "uintptr", "f16", "f32", "f64", "bool", "b8", "b16", "b32", "b64",
		"string", "cstring", "rune", "rawptr", "typeid", "any", "complex64", "complex128", "quaternion256", "true", "false", "nil"},
	line_comment = "//",
	block_comment = {"/*", "*/"},
	quotes = "\"'`",
	escape = '\\',
}

LANG_C := Language{
	name = "C",
	keywords = {"if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return", "goto", "sizeof", "typedef", "struct", "union", "enum",
		"static", "extern", "const", "volatile", "inline", "register", "restrict", "auto", "#include", "#define", "#ifdef", "#ifndef", "#endif", "#if", "#else", "#pragma"},
	types = {"void", "char", "short", "int", "long", "float", "double", "signed", "unsigned", "bool", "size_t", "ssize_t", "int8_t", "int16_t", "int32_t", "int64_t",
		"uint8_t", "uint16_t", "uint32_t", "uint64_t", "NULL", "true", "false"},
	line_comment = "//",
	block_comment = {"/*", "*/"},
	quotes = "\"'",
	escape = '\\',
}

LANG_GO := Language{
	name = "Go",
	keywords = {"package", "import", "func", "return", "if", "else", "for", "range", "switch", "case", "default", "break", "continue", "fallthrough", "goto",
		"go", "defer", "select", "chan", "map", "struct", "interface", "type", "var", "const"},
	types = {"bool", "string", "int", "int8", "int16", "int32", "int64", "uint", "uint8", "uint16", "uint32", "uint64", "uintptr", "byte", "rune", "float32",
		"float64", "complex64", "complex128", "error", "any", "true", "false", "nil", "iota"},
	line_comment = "//",
	block_comment = {"/*", "*/"},
	quotes = "\"'`",
	escape = '\\',
}

LANG_PYTHON := Language{
	name = "Python",
	keywords = {"def", "class", "return", "if", "elif", "else", "for", "while", "in", "not", "and", "or", "is", "import", "from", "as", "with", "try", "except",
		"finally", "raise", "pass", "break", "continue", "lambda", "yield", "global", "nonlocal", "assert", "del", "async", "await", "match", "case"},
	types = {"int", "float", "str", "bytes", "bool", "list", "dict", "set", "tuple", "object", "None", "True", "False", "self"},
	line_comment = "#",
	quotes = "\"'",
	escape = '\\',
}

LANG_JAVASCRIPT := Language{
	name = "JavaScript",
	keywords = {"function", "return", "if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "const", "let", "var", "new",
		"delete", "typeof", "instanceof", "in", "of", "class", "extends", "super", "this", "import", "export", "from", "as", "async", "await", "yield",
		"try", "catch", "finally", "throw", "interface", "type", "enum", "implements"},
	types = {"true", "false", "null", "undefined", "NaN", "Infinity", "number", "string", "boolean", "object", "any", "void", "never", "unknown"},
	line_comment = "//",
	block_comment = {"/*", "*/"},
	quotes = "\"'`",
	escape = '\\',
}

LANG_SHELL := Language{
	name = "Shell",
	keywords = {"if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done", "case", "esac", "in", "function", "return", "local", "export",
		"set", "unset", "shift", "exit", "echo", "cd", "source"},
	types = {"true", "false"},
	line_comment = "#",
	quotes = "\"'",
	escape = '\\',
}

