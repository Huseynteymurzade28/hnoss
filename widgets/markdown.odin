package widgets

import "core:mem/virtual"
import "core:strings"
import "../buffer"
import "../layout"
import "../pen"
import "../style"
import "../text"

// A parsed Markdown document, ready to draw any number of times. Parse it
// with markdown_parse (again whenever the text changes) and free it with
// markdown_destroy. Everything it holds, the text included, lives in its
// own arena; drawing it allocates nothing but a pen's scratch line in the
// temp allocator.
//
// The subset: ATX and setext headings, paragraphs with hard breaks,
// **bold**, *italic*, ~~struck~~, `code`, [links](url), <autolinks>,
// ![images](url) (their alt text), backslash escapes; bulleted, numbered
// and task lists, nested by indentation; > quotes, nested too; fenced
// and indented code blocks, highlighted when the fence names a language
// code_view knows; horizontal rules; GFM tables. HTML is shown as text.
Markdown :: struct {
	blocks: [dynamic]Md_Block,
	spans:  [dynamic]Md_Span,
	lines:  [dynamic]string, // code blocks' lines
	tables: [dynamic]Md_Table,
	arena:  virtual.Arena,
	ready:  bool, // the arena is set up

	// The layout at the width it was last drawn: block tops and heights.
	width:  int,
	height: int,
}

Markdown_Options :: struct {
	scrollbar: bool, // in the rightmost column, when the text overflows
	max_width: int,  // text no wider than this (readable lines); 0: the whole area
}

// Parses `src` into `doc`, dropping what it held. The text is copied.
markdown_parse :: proc(doc: ^Markdown, src: string) {
	if doc.ready {
		virtual.arena_free_all(&doc.arena)
	} else {
		_ = virtual.arena_init_growing(&doc.arena)
		doc.ready = true
	}
	a := virtual.arena_allocator(&doc.arena)
	doc.blocks = make([dynamic]Md_Block, a)
	doc.spans = make([dynamic]Md_Span, a)
	doc.lines = make([dynamic]string, a)
	doc.tables = make([dynamic]Md_Table, a)
	doc.width, doc.height = -1, 0
	md_parse(doc, strings.clone(src, a))
}

markdown_destroy :: proc(doc: ^Markdown) {
	if doc.ready {
		virtual.arena_destroy(&doc.arena)
	}
	doc^ = {}
}

// The lines `doc` takes at `width` cells: to size a scroll_view for it.
markdown_height :: proc(doc: ^Markdown, width: int) -> int {
	md_layout(doc, width)
	return doc.height
}

// A Markdown document (see Markdown), wrapped to the area. With a state it
// scrolls: ↑ ↓ PgUp PgDn Home End while focused, the wheel when hovered;
// a click takes focus. Without one it draws from the top, so it can go in a
// scroll_view sized with markdown_height. Links are OSC 8 hyperlinks,
// clickable in terminals that support them. Returns the number of lines.
//
//	help: hnoss.Markdown
//	hnoss.markdown_parse(&help, #load("help.md", string))
//	defer hnoss.markdown_destroy(&help)
//	...
//	hnoss.markdown_view(ui, inner, &help, &help_scroll, {scrollbar = true})
markdown_view :: proc(ui: ^Ui, area: Rect, doc: ^Markdown, state: ^Scroll_State = nil, opts := Markdown_Options{}) -> (lines: int) {
	if area.width <= 0 || area.height <= 0 {
		return 0
	}
	body := area
	bar: Rect
	if opts.scrollbar && state != nil && markdown_height(doc, md_text_width(body.width, opts)) > body.height {
		bar = layout.cut_right(&body, 1)
	}
	width := md_text_width(body.width, opts)
	md_layout(doc, width)
	body.width = width

	offset := 0
	if state != nil {
		max_off := max(doc.height - body.height, 0)
		page := max(body.height - 1, 1)
		it: Key_Iter
		for k, i in next_key(ui, state, &it) {
			used := true
			#partial switch k.code {
			case .Up:        state.offset -= 1
			case .Down:      state.offset += 1
			case .Page_Up:   state.offset -= page
			case .Page_Down: state.offset += page
			case .Home:      state.offset = 0
			case .End:       state.offset = max_off
			case:            used = false
			}
			if used { consume(ui, i) }
		}
		scroll_with_mouse(ui, state, area, &state.offset)
		state.offset = clamp(state.offset, 0, max_off)
		offset = state.offset
	}

	clip := ui.buf.clip
	defer buffer.set_clip(ui.buf, clip)
	view := layout.rect_intersection(body, clip)
	buffer.set_clip(ui.buf, view)
	for &b in doc.blocks {
		y := body.y - offset + b.top
		if y >= layout.rect_bottom(view) { break }
		if y + b.height <= view.y { continue }
		md_draw_block(ui, doc, &b, {body.x, y, body.width, b.height})
	}
	buffer.set_clip(ui.buf, clip)

	if bar.width > 0 {
		scrollbar(ui, bar, doc.height, body.height, &state.offset)
	}
	return doc.height
}

@(private)
Md_Kind :: enum u8 {
	Paragraph,
	Heading,
	Item,  // a list item's first paragraph, with its marker
	Code,
	Rule,
	Table,
}

@(private)
Md_Block :: struct {
	kind:   Md_Kind,
	level:  int,    // a heading's 1-6
	quote:  int,    // how many quotes it is in
	x:      int,    // cells in from the quote bars: list indentation
	marker: string, // an item's "•", "3.", "[x]"
	first:  int,    // spans (inline blocks), lines (code) or the table
	count:  int,
	lang:   ^Language, // a code block's, if known
	gap:    bool,      // a blank line before it
	joined: int,       // quotes it shares with the block before: their bars go through the gap

	top, height: int, // layout, in lines
}

@(private)
Md_Flag :: enum u8 {
	Bold,
	Italic,
	Strike,
	Code,
	Link,
	Image,
	Break, // a hard line break (no text)
}

@(private)
Md_Span :: struct {
	text:  string,
	flags: bit_set[Md_Flag; u8],
	link:  string,
}

@(private)
Md_Table :: struct {
	columns: []Column,
	rows:    [][]string,
	state:   Table_State,
}

@(private)
md_text_width :: proc(width: int, opts: Markdown_Options) -> int {
	return min(width, opts.max_width) if opts.max_width > 0 else width
}

// ---- Parsing ----

// The open list items: where each one's text starts, in the source and on
// the screen.
@(private)
Md_List_Level :: struct {
	src_indent: int,
	x:          int,
}

@(private)
Md_Parser :: struct {
	doc:       ^Markdown,
	open:      int,  // index of the block taking more lines (a paragraph, item or code), -1: none
	fence:     string, // the open fence's marker ("```", "~~~~"), "" for indented code
	fence_in:  int,    // its indentation, stripped from its lines
	flags:     bit_set[Md_Flag; u8], // inline state carried across a block's lines
	blank:     bool,   // the last line was blank
	quote:     int,    // the last line's quote depth
	levels:    [dynamic]Md_List_Level,
}

@(private)
md_parse :: proc(doc: ^Markdown, src: string) {
	p := Md_Parser{doc = doc, open = -1, blank = true}
	p.levels = make([dynamic]Md_List_Level, context.temp_allocator)
	all := strings.split_lines(src, context.temp_allocator)
	for i := 0; i < len(all); i += 1 {
		raw := strings.trim_right(all[i], "\r")
		quote, line := md_strip_quotes(raw)
		next := ""
		if i + 1 < len(all) { _, next = md_strip_quotes(strings.trim_right(all[i + 1], "\r")) }

		// Inside a fenced code block, everything up to the closing fence is code.
		if p.open >= 0 && doc.blocks[p.open].kind == .Code && p.fence != "" {
			if quote >= doc.blocks[p.open].quote {
				t := strings.trim_left(line, " ")
				if strings.has_prefix(t, p.fence) && strings.trim_space(t[len(p.fence):]) == "" && t[0] == p.fence[0] {
					p.open = -1
					continue
				}
				append(&doc.lines, md_unindent(line, p.fence_in))
				doc.blocks[p.open].count += 1
				continue
			}
			p.open = -1
		}

		if quote != p.quote {
			md_close(&p)
			if quote < p.quote { clear(&p.levels) }
			p.quote = quote
		}
		if strings.trim_space(line) == "" {
			if p.open >= 0 && doc.blocks[p.open].kind == .Code && p.fence == "" {
				append(&doc.lines, "") // a blank line inside indented code
				doc.blocks[p.open].count += 1
			} else {
				md_close(&p)
			}
			p.blank = true
			continue
		}
		indent := md_indent(line)
		t := line[min(indent_bytes(line), len(line)):]

		// Lists end at a line that isn't indented into them.
		if p.blank || p.open < 0 {
			for len(p.levels) > 0 && indent < p.levels[len(p.levels) - 1].src_indent && !md_is_item(t) {
				pop(&p.levels)
			}
		}
		x := p.levels[len(p.levels) - 1].x if len(p.levels) > 0 else 0
		base := p.levels[len(p.levels) - 1].src_indent if len(p.levels) > 0 else 0

		// Indented code: four spaces past the list's text, not continuing a paragraph.
		if indent - base >= 4 && (p.open < 0 || doc.blocks[p.open].kind == .Code) {
			if p.open < 0 {
				p.open = md_block(&p, {kind = .Code, x = x, first = len(doc.lines)})
				p.fence = ""
			}
			append(&doc.lines, md_unindent(line, base + 4))
			doc.blocks[p.open].count += 1
			continue
		}
		// Trailing blanks of indented code are not part of it.
		if p.open >= 0 && doc.blocks[p.open].kind == .Code {
			b := &doc.blocks[p.open]
			for b.count > 0 && doc.lines[b.first + b.count - 1] == "" {
				b.count -= 1
				pop(&doc.lines)
			}
			md_close(&p)
		}

		switch {
		case strings.has_prefix(t, "```") || strings.has_prefix(t, "~~~"):
			md_close(&p)
			n := 0
			for n < len(t) && t[n] == t[0] { n += 1 }
			lang := strings.trim_space(t[n:])
			if sp := strings.index_byte(lang, ' '); sp >= 0 { lang = lang[:sp] }
			p.open = md_block(&p, {kind = .Code, x = x, first = len(doc.lines), lang = md_language(lang)})
			p.fence, p.fence_in = t[:n], indent

		case md_is_rule(t) && !(p.open >= 0 && doc.blocks[p.open].kind == .Paragraph && t[0] == '-'):
			md_close(&p)
			clear(&p.levels)
			md_block(&p, {kind = .Rule})

		case t[0] == '#' && md_heading_level(t) > 0:
			md_close(&p)
			level := md_heading_level(t)
			title := strings.trim_space(t[level:])
			title = strings.trim_right(title, "#") if strings.trim_right(title, "#") != "" else title
			title = strings.trim_space(title)
			b := md_block(&p, {kind = .Heading, level = level, x = x, first = len(doc.spans)})
			md_inline(&p, title)
			doc.blocks[b].count = len(doc.spans) - doc.blocks[b].first

		case p.open >= 0 && doc.blocks[p.open].kind == .Paragraph && md_setext(t) > 0:
			b := &doc.blocks[p.open]
			b.kind, b.level = .Heading, md_setext(t)
			md_close(&p)

		case strings.contains_rune(t, '|') && md_is_delimiter_row(next):
			md_close(&p)
			i = md_table(&p, all, i, x)

		case md_is_item(t):
			md_close(&p)
			marker, rest := md_item(t)
			// Close the items this one is not inside of; the one left is its parent.
			for len(p.levels) > 0 && p.levels[len(p.levels) - 1].src_indent > indent {
				pop(&p.levels)
			}
			mx := p.levels[len(p.levels) - 1].x if len(p.levels) > 0 else 0
			text_in := indent + len(t) - len(rest) if rest != "" else indent + len(marker) + 1
			shown := marker
			switch {
			case marker[0] >= '0' && marker[0] <= '9': // as written
			case strings.has_prefix(rest, "[ ] "):     shown, rest = "☐", rest[4:]
			case strings.has_prefix(rest, "[x] "), strings.has_prefix(rest, "[X] "):
				shown, rest = "☑", rest[4:]
			case:                                      shown = BULLETS[len(p.levels) % len(BULLETS)]
			}
			append(&p.levels, Md_List_Level{src_indent = text_in, x = mx + text.width(shown) + 1})
			// Items of a list follow each other without a gap, unless the
			// source has a blank line between them.
			in_list := len(doc.blocks) > 0 && (doc.blocks[len(doc.blocks) - 1].kind == .Item || doc.blocks[len(doc.blocks) - 1].x > 0)
			b := md_block(&p, {kind = .Item, x = mx, marker = shown, first = len(doc.spans)})
			doc.blocks[b].gap = b > 0 && (p.blank || !in_list)
			md_inline(&p, rest)
			doc.blocks[b].count = len(doc.spans) - doc.blocks[b].first
			p.open = b

		case p.open >= 0 && !p.blank:
			// The next line of a paragraph or item: a soft break.
			b := &doc.blocks[p.open]
			if b.count == 0 || .Break not_in doc.spans[b.first + b.count - 1].flags {
				append(&doc.spans, Md_Span{text = " "})
			}
			md_inline(&p, t)
			b.count = len(doc.spans) - b.first

		case:
			md_close(&p)
			b := md_block(&p, {kind = .Paragraph, x = x, first = len(doc.spans)})
			md_inline(&p, t)
			doc.blocks[b].count = len(doc.spans) - doc.blocks[b].first
			p.open = b
		}
		p.blank = false
	}
}

@(private)
BULLETS := [3]string{"•", "◦", "▪"}

// Adds a block in the current quote; a blank line before it (or any block
// but the first) leaves a gap. Returns its index.
@(private)
md_block :: proc(p: ^Md_Parser, b: Md_Block) -> int {
	nb := b
	nb.quote = p.quote
	nb.gap = len(p.doc.blocks) > 0
	append(&p.doc.blocks, nb)
	p.flags = {}
	return len(p.doc.blocks) - 1
}

@(private)
md_close :: proc(p: ^Md_Parser) {
	if p.open >= 0 {
		b := &p.doc.blocks[p.open]
		// A hard break at the very end draws nothing. (A code block's first
		// and count are lines, not spans.)
		if b.kind != .Code && b.count > 0 && .Break in p.doc.spans[b.first + b.count - 1].flags {
			b.count -= 1
		}
	}
	p.open = -1
	p.flags = {}
}

// The quote depth of a line and the line inside the quotes.
@(private)
md_strip_quotes :: proc(line: string) -> (depth: int, rest: string) {
	rest = line
	for {
		t := strings.trim_left(rest, " ")
		if len(rest) - len(t) > 3 || !strings.has_prefix(t, ">") { return }
		rest = t[1:]
		if strings.has_prefix(rest, " ") { rest = rest[1:] }
		depth += 1
	}
}

// Leading whitespace in columns (a tab to the next multiple of 4).
@(private)
md_indent :: proc(line: string) -> int {
	n := 0
	for c in transmute([]u8)line {
		switch c {
		case ' ':  n += 1
		case '\t': n += 4 - n % 4
		case:      return n
		}
	}
	return n
}

@(private)
indent_bytes :: proc(line: string) -> int {
	return len(line) - len(strings.trim_left(line, " \t"))
}

// `line` without up to `n` columns of leading whitespace.
@(private)
md_unindent :: proc(line: string, n: int) -> string {
	col, i := 0, 0
	for i < len(line) && col < n {
		switch line[i] {
		case ' ':  col += 1
		case '\t': col += 4 - col % 4
		case:      return line[i:]
		}
		i += 1
	}
	return line[i:]
}

@(private)
md_is_rule :: proc(t: string) -> bool {
	c := t[0]
	if c != '-' && c != '*' && c != '_' { return false }
	n := 0
	for r in transmute([]u8)strings.trim_space(t) {
		switch r {
		case c:   n += 1
		case ' ': // allowed between
		case:     return false
		}
	}
	return n >= 3
}

@(private)
md_heading_level :: proc(t: string) -> int {
	n := 0
	for n < len(t) && t[n] == '#' { n += 1 }
	if n > 6 || (n < len(t) && t[n] != ' ' && t[n] != '\t') { return 0 }
	return n
}

// 1 for a "===" underline, 2 for "---", 0 for neither.
@(private)
md_setext :: proc(t: string) -> int {
	s := strings.trim_space(t)
	if len(s) == 0 { return 0 }
	if strings.trim_left(s, "=") == "" { return 1 }
	if strings.trim_left(s, "-") == "" { return 2 }
	return 0
}

@(private)
md_is_item :: proc(t: string) -> bool {
	marker, _ := md_item(t)
	return marker != ""
}

// A list marker ("-", "12.") and the text after it, or "" if `t` is no item.
@(private)
md_item :: proc(t: string) -> (marker, rest: string) {
	if len(t) >= 2 && (t[0] == '-' || t[0] == '*' || t[0] == '+') && (t[1] == ' ' || t[1] == '\t') {
		return t[:1], strings.trim_left(t[2:], " \t")
	}
	if len(t) == 1 && (t[0] == '-' || t[0] == '*' || t[0] == '+') {
		return t, ""
	}
	n := 0
	for n < len(t) && n < 9 && t[n] >= '0' && t[n] <= '9' { n += 1 }
	if n > 0 && n + 1 < len(t) && (t[n] == '.' || t[n] == ')') && (t[n + 1] == ' ' || t[n + 1] == '\t') {
		return t[:n + 1], strings.trim_left(t[n + 2:], " \t")
	}
	return "", ""
}

// The language named on a code fence, if code_view has one.
@(private)
md_language :: proc(name: string) -> ^Language {
	switch strings.to_lower(name, context.temp_allocator) {
	case "odin":                                   return &LANG_ODIN
	case "c", "h", "cpp", "c++":                   return &LANG_C
	case "go":                                     return &LANG_GO
	case "python", "py":                           return &LANG_PYTHON
	case "javascript", "js", "typescript", "ts":   return &LANG_JAVASCRIPT
	case "sh", "bash", "shell", "zsh", "console":  return &LANG_SHELL
	}
	return nil
}

// ---- Inline ----

// Parses one line of inline text into spans. Emphasis that is not closed
// on this line carries on to the next lines of the block.
@(private)
md_inline :: proc(p: ^Md_Parser, line: string, link := "", extra: bit_set[Md_Flag; u8] = {}) {
	doc := p.doc
	s := line
	hard := false
	if link == "" {
		switch {
		case strings.has_suffix(s, "  "): hard = true; s = strings.trim_right(s, " ")
		case strings.has_suffix(s, "\\"): hard = true; s = s[:len(s) - 1]
		case: s = strings.trim_right(s, " \t")
		}
	}
	emit :: proc(p: ^Md_Parser, t: string, link: string, extra: bit_set[Md_Flag; u8]) {
		if t == "" { return }
		append(&p.doc.spans, Md_Span{text = t, flags = p.flags + extra, link = link})
	}
	start, i := 0, 0
	for i < len(s) {
		c := s[i]
		switch c {
		case '\\':
			if i + 1 < len(s) && is_md_punct(s[i + 1]) {
				emit(p, s[start:i], link, extra)
				start = i + 1
				i += 2
				continue
			}
		case '`':
			n := run_length(s, i)
			if end := find_run(s, i + n, '`', n); end >= 0 {
				emit(p, s[start:i], link, extra)
				code := s[i + n:end]
				if len(code) >= 2 && code[0] == ' ' && code[len(code) - 1] == ' ' && strings.trim_space(code) != "" {
					code = code[1:len(code) - 1]
				}
				emit(p, code, link, extra + {.Code})
				i = end + n
				start = i
				continue
			}
			i += n
			continue
		case '*', '_', '~':
			n := run_length(s, i)
			if c == '~' && n != 2 { i += n; continue }
			before := s[i - 1] if i > 0 else ' '
			after := s[i + n] if i + n < len(s) else ' '
			can_open := !is_md_space(after)
			can_close := !is_md_space(before)
			if c == '_' {
				can_open &&= !is_word(before)
				can_close &&= !is_word(after)
			}
			toggle: bit_set[Md_Flag; u8]
			switch {
			case c == '~':  toggle = {.Strike}
			case n >= 3:    toggle = {.Bold, .Italic}
			case n == 2:    toggle = {.Bold}
			case:           toggle = {.Italic}
			}
			closing := toggle <= p.flags
			if (closing && can_close) || (!closing && can_open && toggle & p.flags == {}) {
				emit(p, s[start:i], link, extra)
				if closing { p.flags -= toggle } else { p.flags += toggle }
				i += n
				start = i
				continue
			}
			i += n
			continue
		case '!', '[':
			img := c == '!'
			if img && (i + 1 >= len(s) || s[i + 1] != '[') { break }
			open := i + 1 if img else i
			if label, url, end, ok := md_link(s, open); ok && link == "" {
				emit(p, s[start:i], link, extra)
				if img {
					emit(p, label if label != "" else "image", url, extra + {.Image})
				} else {
					saved := p.flags
					md_inline(p, label, url, extra + {.Link})
					p.flags = saved
				}
				i = end
				start = i
				continue
			}
		case '<':
			if end := strings.index_byte(s[i:], '>'); end > 0 && link == "" {
				inner := s[i + 1:i + end]
				if (strings.has_prefix(inner, "http://") || strings.has_prefix(inner, "https://") || strings.has_prefix(inner, "mailto:")) && !strings.contains_any(inner, " <") {
					emit(p, s[start:i], link, extra)
					emit(p, strings.trim_prefix(inner, "mailto:"), inner, extra + {.Link})
					i += end + 1
					start = i
					continue
				}
			}
		}
		i += 1
	}
	emit(p, s[start:], link, extra)
	if hard {
		append(&doc.spans, Md_Span{flags = {.Break}})
	}
}

// "[label](url)" starting at `open` (the '['): its parts and where it ends.
@(private)
md_link :: proc(s: string, open: int) -> (label, url: string, end: int, ok: bool) {
	depth := 0
	for j := open; j < len(s); j += 1 {
		switch s[j] {
		case '\\': j += 1
		case '[':  depth += 1
		case ']':
			depth -= 1
			if depth > 0 { continue }
			if j + 1 >= len(s) || s[j + 1] != '(' { return }
			close := strings.index_byte(s[j + 2:], ')')
			if close < 0 { return }
			url = strings.trim_space(s[j + 2:j + 2 + close])
			if sp := strings.index_any(url, " \t"); sp >= 0 { url = url[:sp] } // drop a "title"
			url = strings.trim_suffix(strings.trim_prefix(url, "<"), ">")
			return s[open + 1:j], url, j + 3 + close, true
		}
	}
	return
}

@(private)
run_length :: proc(s: string, i: int) -> int {
	n := 0
	for i + n < len(s) && s[i + n] == s[i] { n += 1 }
	return n
}

// Where a run of exactly `n` `c`s starts in s[from:], or -1.
@(private)
find_run :: proc(s: string, from: int, c: u8, n: int) -> int {
	for j := from; j < len(s); {
		if s[j] != c { j += 1; continue }
		m := run_length(s, j)
		if m == n { return j }
		j += m
	}
	return -1
}

@(private)
is_md_space :: proc(c: u8) -> bool { return c == ' ' || c == '\t' }

@(private)
is_md_punct :: proc(c: u8) -> bool {
	return strings.index_byte("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~", c) >= 0
}

// ---- Tables ----

@(private)
md_is_delimiter_row :: proc(line: string) -> bool {
	t := strings.trim_space(line)
	if !strings.contains_rune(t, '-') { return false }
	dash := false
	for c in transmute([]u8)t {
		switch c {
		case '-':            dash = true
		case '|', ':', ' ', '\t':
		case:                return false
		}
	}
	return dash && (strings.contains_rune(t, '|') || strings.has_prefix(t, ":"))
}

// The cells of a table row, trimmed, without the outer pipes.
@(private)
md_cells :: proc(line: string) -> []string {
	t := strings.trim_space(line)
	t = strings.trim_prefix(t, "|")
	if strings.has_suffix(t, "|") && !strings.has_suffix(t, "\\|") { t = t[:len(t) - 1] }
	cells := make([dynamic]string, context.temp_allocator)
	start := 0
	for i := 0; i < len(t); i += 1 {
		switch t[i] {
		case '\\': i += 1
		case '|':
			append(&cells, strings.trim_space(t[start:i]))
			start = i + 1
		}
	}
	append(&cells, strings.trim_space(t[start:]))
	return cells[:]
}

// A cell's text without its markup (the table draws plain text).
@(private)
md_plain :: proc(p: ^Md_Parser, cell: string) -> string {
	doc := p.doc
	mark := len(doc.spans)
	saved := p.flags
	p.flags = {}
	md_inline(p, cell)
	p.flags = saved
	sb := strings.builder_make(virtual.arena_allocator(&doc.arena))
	for sp in doc.spans[mark:] { strings.write_string(&sb, sp.text) }
	resize(&doc.spans, mark)
	return strings.to_string(sb)
}

// Parses the table whose header is all[i]; returns the index of its last line.
@(private)
md_table :: proc(p: ^Md_Parser, all: []string, i: int, x: int) -> int {
	doc := p.doc
	a := virtual.arena_allocator(&doc.arena)
	_, header := md_strip_quotes(strings.trim_right(all[i], "\r"))
	_, delim := md_strip_quotes(strings.trim_right(all[i + 1], "\r"))
	heads := md_cells(header)
	aligns := md_cells(delim)
	n := len(heads)
	cols := make([]Column, n, a)
	widths := make([]int, n, context.temp_allocator)
	for h, c in heads {
		cols[c].title = md_escape_markup(md_plain(p, h), a)
		widths[c] = text.width(md_plain(p, h))
		if c < len(aligns) {
			al := aligns[c]
			left, right := strings.has_prefix(al, ":"), strings.has_suffix(al, ":")
			cols[c].align = .Center if left && right else .Right if right else .Left
		}
	}
	rows := make([dynamic][]string, a)
	j := i + 2
	for ; j < len(all); j += 1 {
		q, line := md_strip_quotes(strings.trim_right(all[j], "\r"))
		if q != p.quote || strings.trim_space(line) == "" || !strings.contains_rune(line, '|') { break }
		cells := md_cells(line)
		row := make([]string, n, a)
		for c in 0 ..< n {
			if c < len(cells) {
				row[c] = md_plain(p, cells[c])
				widths[c] = max(widths[c], text.width(row[c]))
			}
		}
		append(&rows, row)
	}
	for &c, k in cols { c.width = widths[k] }
	append(&doc.tables, Md_Table{columns = cols, rows = rows[:]})
	md_block(p, {kind = .Table, x = x, first = len(doc.tables) - 1})
	return j - 1
}

// `s` with the markup's '[' doubled, so a column title shows as written.
@(private)
md_escape_markup :: proc(s: string, a := context.allocator) -> string {
	if !strings.contains_rune(s, '[') { return s }
	out, _ := strings.replace_all(s, "[", "[[", a)
	return out
}

// ---- Layout and drawing ----

// Where every block goes at `width`, unless that is already known.
@(private)
md_layout :: proc(doc: ^Markdown, width: int) {
	if doc.width == width { return }
	doc.width = width
	y := 0
	for &b, i in doc.blocks {
		b.joined = min(b.quote, doc.blocks[i - 1].quote) if i > 0 else 0
		if b.gap { y += 1 }
		b.top = y
		w := max(width - b.quote * 2 - b.x, 1)
		switch b.kind {
		case .Paragraph, .Heading, .Item:
			p := pen.begin(nil, {0, 0, max(w - (text.width(b.marker) + 1 if b.kind == .Item else 0), 1), 0})
			md_write_spans(&p, nil, doc.spans[b.first:][:b.count], {})
			b.height = max(pen.finish(&p), 1)
			if b.kind == .Heading && b.level <= 2 { b.height += 1 } // the rule under it
		case .Code:
			b.height = max(b.count, 1)
		case .Rule:
			b.height = 1
		case .Table:
			b.height = 1 + len(doc.tables[b.first].rows)
		}
		y += b.height
	}
	doc.height = y
}

@(private)
md_draw_block :: proc(ui: ^Ui, doc: ^Markdown, b: ^Md_Block, area: Rect) {
	// The quotes' bars, the whole height of the block (and the gap above it,
	// when the block before is in the same quote).
	r := area
	for q in 0 ..< b.quote {
		for row in 0 ..< b.height {
			buffer.set_string(ui.buf, r.x + q * 2, r.y + row, "│", ui.theme.border)
		}
		if b.gap && q < b.joined {
			buffer.set_string(ui.buf, r.x + q * 2, r.y - 1, "│", ui.theme.border)
		}
	}
	r.x += b.quote * 2 + b.x
	r.width -= b.quote * 2 + b.x
	if r.width <= 0 { return }
	base := ui.theme.muted if b.quote > 0 else ui.theme.text
	spans := doc.spans[b.first:][:b.count] if b.kind != .Code && b.kind != .Table && b.kind != .Rule else nil

	switch b.kind {
	case .Paragraph:
		p := pen.begin(ui.buf, r, base = base)
		md_write_spans(&p, ui, spans, base)
		pen.finish(&p)

	case .Heading:
		st := style.patch(ui.theme.title, ui.theme.accent if b.level <= 2 else {})
		p := pen.begin(ui.buf, r, base = st)
		md_write_spans(&p, ui, spans, st)
		lines := pen.finish(&p)
		if b.level <= 2 {
			rule := "━" if b.level == 1 else "─"
			for x in 0 ..< r.width {
				buffer.set_string(ui.buf, r.x + x, r.y + lines, rule, ui.theme.border)
			}
		}

	case .Item:
		mw := text.width(b.marker)
		mst := ui.theme.accent
		if b.marker == "☑" { mst = ui.theme.check }
		buffer.set_string(ui.buf, r.x, r.y, b.marker, mst)
		p := pen.begin(ui.buf, {r.x + mw + 1, r.y, r.width - mw - 1, r.height}, base = base)
		md_write_spans(&p, ui, spans, base)
		pen.finish(&p)

	case .Code:
		buffer.fill(ui.buf, r, ui.theme.current_line)
		row_base := style.patch(ui.theme.text, ui.theme.current_line)
		in_comment := false
		kinds := make([dynamic]Token_Kind, context.temp_allocator)
		for l, row in doc.lines[b.first:][:b.count] {
			resize(&kinds, len(l))
			for &k in kinds { k = .Plain }
			if b.lang != nil { in_comment = highlight_line(l, b.lang, in_comment, kinds[:]) }
			col := 1 // a cell of padding
			for pos := 0; pos < len(l); {
				cluster, w, _ := text.next_grapheme(l[pos:])
				at := pos
				pos += len(cluster)
				if cluster == "\t" { w, cluster = 4 - (col - 1) % 4, " " }
				if col + w > r.width { break }
				st := token_style(ui, kinds[at], row_base)
				for j in 0 ..< (w if cluster == " " else 1) {
					buffer.set_symbol(ui.buf, r.x + col + j, r.y + row, cluster, 1 if cluster == " " else w, st)
				}
				col += w
			}
		}

	case .Rule:
		for x in 0 ..< r.width {
			buffer.set_string(ui.buf, r.x + x, r.y, "─", ui.theme.border)
		}

	case .Table:
		t := &doc.tables[b.first]
		table(ui, {r.x, r.y, r.width, b.height}, t.columns, t.rows, &t.state, {no_selection = true, gap = 2})
	}
}

// Writes a block's spans with their styles; `ui` nil only measures.
@(private)
md_write_spans :: proc(p: ^pen.Pen, ui: ^Ui, spans: []Md_Span, base: Style) {
	for sp in spans {
		if .Break in sp.flags {
			pen.newline(p)
			continue
		}
		if ui == nil {
			pen.write(p, sp.text)
			continue
		}
		st: Style
		if .Bold in sp.flags   { st.add += {.Bold} }
		if .Italic in sp.flags { st.add += {.Italic} }
		if .Strike in sp.flags { st.add += {.Crossed_Out} }
		if .Code in sp.flags   { st = style.patch(st, ui.theme.current_line) }
		if .Link in sp.flags   { st = style.patch(style.patch(st, ui.theme.accent), {add = {.Underlined}, link = sp.link}) }
		if .Image in sp.flags  { st = style.patch(style.patch(st, ui.theme.muted), {add = {.Italic}, link = sp.link}) }
		pen.write(p, sp.text, st)
	}
}
