package widgets

import "core:slice"
import "core:strconv"
import "core:strings"
import "../buffer"
import "../layout"
import "../pen"
import "../style"

Table_State :: struct {
	using list: List_State, // the selection and the scroll, as in a list (first, so it is the identity)
	sort:       Maybe(int), // the column the rows are sorted by; nil: as given
	descending: bool,
	sorted:     bool, // the sort changed and the rows need sorting: table_sort does it and clears this
	scroll_x:   int,  // cells scrolled to the right, when the columns don't fit
}

Column :: struct {
	title:     string, // markup
	width:     layout.Size,
	align:     pen.Align,
	min_width: int, // for a percent() or fill() column: the least it gets before the table scrolls sideways
}

Table_Options :: struct {
	scrollbar:  bool,
	gap:        int,  // cells between columns (0 means the default, 1)
	sortable:   bool, // a header click or < > I sort (see Table_State.sort)
	hscrollbar: bool, // a scrollbar along the bottom when the columns don't fit
	frozen:     int,  // the first columns stay in place while the rest scroll sideways
	no_selection: bool, // a read-only grid: no row is selected or hovered, the keys that would move them are left alone
}

// How far ← → scroll a table that is wider than its area.
TABLE_SCROLL_STEP :: 4

// Rows of cells under a header. Columns are sized like a split (cells,
// percent(), fill()). Navigation and mouse work like list. Returns true
// when the selection changed.
//
// When the columns' least widths (cells, or `min_width`) don't fit, they
// get those widths and the table scrolls sideways: ← → (h l) while focused,
// Shift+wheel or a sideways wheel, or the optional scrollbar. The first
// `opts.frozen` columns stay in place.
//
// With `opts.sortable`, clicking a header sorts by that column (again: the
// other way), and while focused < > move the sort to the previous / next
// column and I reverses it; the header shows ▲ or ▼. The table only keeps
// the order in the state and sets `state.sorted`: sort the rows with
// table_sort (or your own code) before drawing them.
//
//	if st.sorted { hnoss.table_sort(rows, &st) }
//	hnoss.table(ui, inner, cols, rows, &st, {sortable = true})
table :: proc(ui: ^Ui, area: Rect, columns: []Column, rows: [][]string, state: ^Table_State, opts := Table_Options{}) -> (changed: bool) {
	rs := rows
	get :: proc(data: rawptr, row: int) -> []string { return (^[][]string)(data)[row] }
	return table_impl(ui, area, columns, len(rs), get, &rs, state, opts)
}

// Gives the cells of row `row` (0 ≤ row < count) of a table_virtual. Only
// the rows on screen are asked for, each once a frame; the slice and its
// strings need only last until the call returns (the temp allocator will do).
Table_Source :: #type proc(data: rawptr, row: int) -> []string

// A table over `count` rows that are never all in memory: `source` is
// asked for the cells of the rows on screen only, so a frame costs the
// same for a million rows as for a hundred. Everything else works as in
// `table`, the selection and the scroll being row numbers. With
// `opts.sortable` the header keeps the sort in the state and sets
// `state.sorted` as usual, but sorting is the app's: reorder what `source`
// returns (an index permutation will do) and clear `state.sorted`.
//
//	cells :: proc(data: rawptr, row: int) -> []string {
//		out := make([]string, 2, context.temp_allocator)
//		out[0], out[1] = fmt.tprint(row + 1), names[row % len(names)]
//		return out
//	}
//	hnoss.table_virtual(ui, inner, cols, 1_000_000, cells, nil, &st)
table_virtual :: proc(ui: ^Ui, area: Rect, columns: []Column, count: int, source: Table_Source, data: rawptr, state: ^Table_State, opts := Table_Options{}) -> (changed: bool) {
	return table_impl(ui, area, columns, max(count, 0), source, data, state, opts)
}

@(private)
table_impl :: proc(ui: ^Ui, area: Rect, columns: []Column, count: int, source: Table_Source, data: rawptr, state: ^Table_State, opts: Table_Options) -> (changed: bool) {
	state.activated = false
	n := len(columns)
	if area.width <= 0 || area.height <= 0 || n == 0 {
		return false
	}
	gap := opts.gap if opts.gap > 0 else 1

	// The least width of every column, and whether they fit.
	least := make([]int, n, context.temp_allocator)
	need := gap * (n - 1)
	for c, i in columns {
		switch v in c.width {
		case int:            least[i] = max(v, 0)
		case layout.Percent: least[i] = max(c.min_width, 0)
		case layout.Fill:    least[i] = max(c.min_width, 0)
		}
		need += least[i]
	}
	body := area
	bar_needed := opts.scrollbar && count > area.height - 1
	width := area.width - (1 if bar_needed else 0)
	wide := need > width
	hbar_needed := opts.hscrollbar && wide && area.height >= 3
	if hbar_needed && opts.scrollbar && !bar_needed && count > area.height - 2 {
		bar_needed = true
		width -= 1
	}
	bar, hbar: Rect
	if bar_needed { bar = layout.cut_right(&body, 1) }
	if hbar_needed { hbar = layout.cut_bottom(&body, 1) }
	header := layout.cut_top(&body, 1)

	// Column positions from body.x, before any sideways scroll.
	pos := make([]int, n, context.temp_allocator)
	widths := make([]int, n, context.temp_allocator)
	total := body.width
	if wide {
		x := 0
		for w, i in least {
			pos[i], widths[i] = x, w
			x += w + gap
		}
		total = need
	} else {
		sizes := make([]layout.Size, n, context.temp_allocator)
		for c, i in columns { sizes[i] = c.width }
		for r, i in layout.split_slice(header, .Horizontal, sizes, gap) {
			pos[i], widths[i] = r.x - header.x, r.width
		}
	}
	frozen := clamp(opts.frozen, 0, n) if wide else 0
	frozen_w := pos[frozen - 1] + widths[frozen - 1] + gap if frozen > 0 else 0
	max_scroll := max(total - body.width, 0)
	state.scroll_x = clamp(state.scroll_x, 0, max_scroll)

	// Sideways keys and wheels and header clicks, before the list's
	// handling takes the keys and presses it knows.
	sort_by :: proc(ui: ^Ui, state: ^Table_State, col: int) {
		if state.sort == col {
			state.descending = !state.descending
		} else {
			state.sort, state.descending = col, false
		}
		state.sorted = true
		ui.mem.animating = true // the rows are sorted before the next frame's table
	}
	it: Key_Iter
	for k, i in next_key(ui, state, &it) {
		used := true
		#partial switch k.code {
		case .Left:  used = wide; state.scroll_x -= TABLE_SCROLL_STEP
		case .Right: used = wide; state.scroll_x += TABLE_SCROLL_STEP
		case .Char:
			cur, has := state.sort.?
			switch {
			case wide && k.char == 'h' && k.mods == {}: state.scroll_x -= TABLE_SCROLL_STEP
			case wide && k.char == 'l' && k.mods == {}: state.scroll_x += TABLE_SCROLL_STEP
			case opts.sortable && k.char == '<':
				sort_by(ui, state, (cur - 1 + n) % n if has else n - 1)
				state.descending = false
			case opts.sortable && k.char == '>':
				sort_by(ui, state, (cur + 1) % n if has else 0)
				state.descending = false
			case opts.sortable && k.char == 'I':
				sort_by(ui, state, cur) // same column: the other way
			case:
				used = false
			}
		case:
			used = false
		}
		if used {
			consume(ui, i)
			state.scroll_x = clamp(state.scroll_x, 0, max_scroll)
		}
	}
	screen_x :: proc(pos: []int, i, frozen, scroll, x0: int) -> int {
		return x0 + pos[i] - (scroll if i >= frozen else 0)
	}
	whole := Rect{body.x, header.y, body.width, body.height + 1}
	mit: Key_Iter
	for m, i in next_mouse(ui, nil, whole, &mit) {
		#partial switch m.kind {
		case .Scroll:
			sideways := m.button == .Wheel_Left || m.button == .Wheel_Right || .Shift in m.mods
			if !wide || !sideways { continue }
			left := m.button == .Wheel_Left || m.button == .Wheel_Up
			state.scroll_x = clamp(state.scroll_x + (-1 if left else 1) * TABLE_SCROLL_STEP, 0, max_scroll)
		case .Press:
			if !opts.sortable || m.button != .Left || m.y != header.y { continue }
			for c in 0 ..< n {
				x := screen_x(pos, c, frozen, state.scroll_x, body.x)
				if c >= frozen && x < body.x + frozen_w { continue } // scrolled under the frozen ones
				if m.x >= x && m.x < x + widths[c] {
					sort_by(ui, state, c)
					break
				}
			}
			ui.mem.focus = state
		case:
			continue
		}
		consume(ui, i)
	}

	old := state.selected
	if !opts.no_selection {
		select_rows(ui, &state.list, body, 1, count)
	}

	// Draws column `c`'s cell on row `y` (the header when `rows` is nil),
	// clipped to the frozen or the scrolled part.
	cell_rect :: proc(pos, widths: []int, c, frozen, scroll: int, body: Rect, y: int) -> Rect {
		return {screen_x(pos, c, frozen, scroll, body.x), y, widths[c], 1}
	}
	clip := ui.buf.clip
	defer buffer.set_clip(ui.buf, clip)
	frozen_area := Rect{body.x, header.y, min(frozen_w, body.width), body.height + 1}
	scrolled_area := Rect{body.x + frozen_w, header.y, max(body.width - frozen_w, 0), body.height + 1}

	for c in 0 ..< n {
		buffer.set_clip(ui.buf, layout.rect_intersection(frozen_area if c < frozen else scrolled_area, clip))
		r := cell_rect(pos, widths, c, frozen, state.scroll_x, body, header.y)
		if sort, ok := state.sort.?; ok && opts.sortable && sort == c && r.width >= 2 {
			arrow := "▼" if state.descending else "▲"
			if columns[c].align == .Right {
				buffer.set_symbol(ui.buf, r.x, r.y, arrow, 1, ui.theme.header)
				r.x += 2
				r.width -= 2
			} else {
				buffer.set_symbol(ui.buf, r.x + r.width - 1, r.y, arrow, 1, ui.theme.header)
				r.width -= 2
			}
		}
		p := pen.begin(ui.buf, r, .Ellipsis, columns[c].align, base = ui.theme.header)
		pen.markup(&p, columns[c].title)
		pen.finish(&p)
	}

	row_style := ui.theme.selected if focused(ui, state) else ui.theme.selected_unfocused
	hot := hover_row(ui, state, body, state.offset) if !opts.no_selection else -1
	for r in state.offset ..< min(state.offset + body.height, count) {
		cells := source(data, r)
		y := body.y + r - state.offset
		base := ui.theme.text
		buffer.set_clip(ui.buf, clip)
		if r == state.selected && !opts.no_selection {
			buffer.fill(ui.buf, {body.x, y, body.width, 1}, row_style)
		} else if r == hot {
			buffer.fill(ui.buf, {body.x, y, body.width, 1}, ui.theme.hover)
			base = style.patch(base, ui.theme.hover)
		}
		for c in 0 ..< min(n, len(cells)) {
			buffer.set_clip(ui.buf, layout.rect_intersection(frozen_area if c < frozen else scrolled_area, clip))
			p := pen.begin(ui.buf, cell_rect(pos, widths, c, frozen, state.scroll_x, body, y), .Ellipsis, columns[c].align, base = base)
			pen.write(&p, cells[c])
			pen.finish(&p)
		}
	}
	buffer.set_clip(ui.buf, clip)

	if bar.width > 0 {
		scrollbar(ui, {bar.x, body.y, 1, body.height}, count, body.height, &state.offset)
	}
	if hbar.width > 0 {
		// The scrolled part: what scrolls and the room it has.
		visible := body.width - frozen_w
		hscrollbar(ui, {hbar.x + frozen_w, hbar.y, max(visible, 0), 1}, total - frozen_w, visible, &state.scroll_x)
	}
	return state.selected != old
}

// Sorts `rows` by the state's sort column and direction (stable; nothing
// happens without one) and clears `state.sorted`. Cells that both start
// with a number ("12", "-3.5", "40 MiB") compare as numbers, others as
// text, ignoring case; a missing cell sorts first. The selection stays on
// the same row.
table_sort :: proc(rows: [][]string, state: ^Table_State) {
	state.sorted = false
	col, ok := state.sort.?
	if !ok || len(rows) == 0 {
		return
	}
	selected: rawptr
	if state.selected >= 0 && state.selected < len(rows) {
		selected = raw_data(rows[state.selected])
	}
	Key :: struct { col: int, descending: bool }
	key := Key{col, state.descending}
	context.user_ptr = &key
	slice.stable_sort_by(rows, proc(a, b: []string) -> bool {
		k := (^Key)(context.user_ptr)
		x := a[k.col] if k.col < len(a) else ""
		y := b[k.col] if k.col < len(b) else ""
		c := compare_cells(x, y)
		return c > 0 if k.descending else c < 0
	})
	for r, i in rows {
		if selected != nil && raw_data(r) == selected {
			state.selected = i
			break
		}
	}
}

// -1, 0 or 1: as numbers when both start with one, else as text.
@(private)
compare_cells :: proc(a, b: string) -> int {
	if starts_with_number(a) && starts_with_number(b) {
		x, _, _ := strconv.parse_f64_prefix(a)
		y, _, _ := strconv.parse_f64_prefix(b)
		switch {
		case x < y: return -1
		case x > y: return 1
		}
		return 0
	}
	la := strings.to_lower(a, context.temp_allocator)
	lb := strings.to_lower(b, context.temp_allocator)
	return strings.compare(la, lb)
}

// A digit, or a sign or '.' followed by one ("-3", ".5", "+.5"). Words that
// parse_f64_prefix also takes, such as "nano", "info" and "Infinity", don't
// count: NaN would compare equal to every number and break the sort.
@(private)
starts_with_number :: proc(s: string) -> bool {
	is_digit :: proc(s: string, i: int) -> bool { return i < len(s) && s[i] >= '0' && s[i] <= '9' }
	i := 0
	if i < len(s) && (s[i] == '+' || s[i] == '-') { i += 1 }
	if i < len(s) && s[i] == '.' { i += 1 }
	return is_digit(s, i)
}

