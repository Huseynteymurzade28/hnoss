package widgets

import "core:fmt"
import "core:unicode/utf8"
import "../buffer"
import "../input"
import "../layout"
import "../pen"
import "../style"
import "../text"

List_State :: struct {
	selected:  int,  // index of the selected item (into `items`, also while filtering)
	offset:    int,  // first visible row (of the matching items, while filtering)
	activated: bool, // Enter was pressed, or the selection double-clicked, this frame
	query_buf: [64]u8, // the filter typed so far (see list_query), UTF-8
	query_len: int,
}

List_Options :: struct {
	marker:    Maybe(string), // drawn before the selected item (default "› ")
	markup:    bool,          // items are markup instead of plain text
	scrollbar: bool,          // when the items don't fit
	filter:    bool,          // typing narrows the items (j and k then type, too)
	hints:     []string,      // parallel to the items: drawn right-aligned in muted, e.g. a size
}

// A scrollable, selectable list. While focused: ↑ ↓ (or k j), PgUp PgDn,
// Home End move, Enter or a double click activates. Clicking selects (and focuses), the wheel
// scrolls. Returns true when the selection changed.
//
// With `opts.filter`, printable keys and paste build a query instead (so j
// and k type), Backspace and Ctrl+U edit it and Esc clears it; Backspace
// and Esc on an empty query are left to the app. Only the items that have
// the query's characters in order, ignoring case (see fuzzy_score), are
// shown, in their order, with the best scoring match of each in
// theme.match, and the query on the bottom row; `opts.hints` are not
// matched. `state.selected` stays an index into `items`: a selection the
// query hides moves to the next match. With no matches, Enter does nothing.
// Markup items are matched as written, tags included, and not highlighted.
list :: proc(ui: ^Ui, area: Rect, items: []string, state: ^List_State, opts := List_Options{}) -> (changed: bool) {
	state.activated = false
	if area.width <= 0 || area.height <= 0 {
		return false
	}
	old := state.selected
	body := area

	// The query keys go first, so a burst of typing and arrows in one frame
	// moves through the matches of the final query.
	query_changed := opts.filter && edit_query(ui, state)
	query := list_query(state)
	filtering := opts.filter && query != ""

	// While filtering, rows are positions in `shown`; the selection is
	// mapped to one for select_rows and back.
	shown: []int
	if filtering {
		shown = matching(items, query)
		state.selected = nearest_match(shown, state.selected)
		if body.height >= 2 {
			draw_query(ui, layout.cut_bottom(&body, 1), query, len(shown), len(items))
		}
	}
	n := len(shown) if filtering else len(items)
	bar: Rect
	if opts.scrollbar && n > body.height {
		bar = layout.cut_right(&body, 1)
	}
	if query_changed {
		// bring the selection into view once; afterwards the wheel may move away
		row := state.selected if !filtering else position_of(shown, state.selected)
		state.offset = clamp(state.offset, row - body.height + 1, row)
	}

	if filtering && len(shown) == 0 {
		// keys and clicks are still the list's, but there is nothing to select
		offset := state.offset
		select_rows(ui, state, body, 0, 0)
		state.selected, state.offset = old, offset
		buffer.set_string(ui.buf, body.x, body.y, "no matches", ui.theme.muted, body.width)
		return false
	}

	if filtering { state.selected = position_of(shown, state.selected) }
	select_rows(ui, state, body, 0, n)
	row_style := ui.theme.selected if focused(ui, state) else ui.theme.selected_unfocused
	marker := opts.marker.? or_else "› "
	hot := hover_row(ui, state, body, state.offset)
	if filtering {
		draw_rows(ui, body, items, state.selected, state.offset, row_style, marker, opts.markup, shown, query, hot, opts.hints)
		state.selected = shown[state.selected]
	} else {
		draw_rows(ui, body, items, state.selected, state.offset, row_style, marker, opts.markup, hot = hot, hints = opts.hints)
	}

	if bar.width > 0 {
		scrollbar(ui, bar, n, body.height, &state.offset)
	}
	return state.selected != old
}

// Gives item `index` (0 ≤ index < count) of a list_virtual, and its hint
// ("" for none; see List_Options.hints). Only the rows on screen are asked
// for, each once a frame; the strings need only last until the frame ends
// (the temp allocator will do).
List_Source :: #type proc(data: rawptr, index: int) -> (item: string, hint: string)

// A list over `count` items that are never all in memory: `source` is
// asked for the items on screen only, so a frame costs the same for a
// million items as for a hundred. Keys, mouse, the marker, markup and the
// scrollbar work as in `list`, and `state.selected` is an item number.
// `opts.filter` and `opts.hints` are not used: a filter would have to read
// every item each frame (filter your data and pass the count of what's
// left), and hints come from `source`.
//
//	line :: proc(data: rawptr, i: int) -> (string, string) {
//		return fmt.tprintf("line %d", i + 1), ""
//	}
//	hnoss.list_virtual(ui, inner, 1_000_000, line, nil, &state, {scrollbar = true})
list_virtual :: proc(ui: ^Ui, area: Rect, count: int, source: List_Source, data: rawptr, state: ^List_State, opts := List_Options{}) -> (changed: bool) {
	state.activated = false
	if area.width <= 0 || area.height <= 0 {
		return false
	}
	n := max(count, 0)
	old := state.selected
	body := area
	bar: Rect
	if opts.scrollbar && n > body.height {
		bar = layout.cut_right(&body, 1)
	}
	select_rows(ui, state, body, 0, n)

	// Only the rows on screen, drawn as a list of their own from row 0.
	shown := clamp(n - state.offset, 0, body.height)
	items := make([]string, shown, context.temp_allocator)
	hints := make([]string, shown, context.temp_allocator)
	for i in 0 ..< shown {
		items[i], hints[i] = source(data, state.offset + i)
	}
	row_style := ui.theme.selected if focused(ui, state) else ui.theme.selected_unfocused
	marker := opts.marker.? or_else "› "
	hot := hover_row(ui, state, body, state.offset)
	if hot >= 0 { hot -= state.offset }
	draw_rows(ui, body, items, state.selected - state.offset, 0, row_style, marker, opts.markup, hot = hot, hints = hints)

	if bar.width > 0 {
		scrollbar(ui, bar, n, body.height, &state.offset)
	}
	return state.selected != old
}

// The filter typed into a list with `filter` set ("" when none).
list_query :: proc(state: ^List_State) -> string {
	return string(state.query_buf[:clamp(state.query_len, 0, len(state.query_buf))])
}

// Replaces a list's filter (cut to fit at a character boundary; "" clears it).
list_set_query :: proc(state: ^List_State, query: string) {
	state.query_len = 0
	query_append(state, query)
}

@(private)
query_append :: proc(state: ^List_State, s: string) {
	state.query_len = clamp(state.query_len, 0, len(state.query_buf))
	for r in s {
		if r < 0x20 || r == 0x7f { continue }
		b, n := utf8.encode_rune(r)
		if state.query_len + n > len(state.query_buf) { return }
		copy(state.query_buf[state.query_len:], b[:n])
		state.query_len += n
	}
}

// Takes the keys and paste that edit the query. Returns true when it changed.
@(private)
edit_query :: proc(ui: ^Ui, state: ^List_State) -> (changed: bool) {
	if !focused(ui, state) {
		return false
	}
	for ev, i in ui.events {
		if ui.handled[i] || released(ev) { continue }
		before := state.query_len
		used := true
		#partial switch e in ev {
		case input.Key:
			ctrl, alt := .Ctrl in e.mods, .Alt in e.mods
			#partial switch e.code {
			case .Char:
				switch {
				case !ctrl && !alt:
					b, n := utf8.encode_rune(e.char)
					query_append(state, string(b[:n]))
				case ctrl && e.char == 'u' && before > 0: state.query_len = 0
				case: used = false
				}
			case .Backspace:
				if before > 0 {
					_, n := utf8.decode_last_rune(list_query(state))
					state.query_len -= n
				} else {
					used = false
				}
			case .Esc:
				used = before > 0
				state.query_len = 0
			case:
				used = false
			}
		case input.Paste:
			query_append(state, single_line(e.text))
		case:
			used = false
		}
		if used {
			consume(ui, i)
			changed ||= state.query_len != before
		}
	}
	return
}

// "/ query          3/22" on one row.
@(private)
draw_query :: proc(ui: ^Ui, row: Rect, query: string, matches, total: int) {
	r := row
	count := fmt.tprintf("%d/%d", matches, total)
	right := layout.cut_right(&r, min(text.width(count) + 1, max(r.width - 3, 0)))
	p := pen.begin(ui.buf, r, .Ellipsis, base = ui.theme.text)
	pen.write(&p, "/ ", ui.theme.key)
	pen.write(&p, query)
	pen.finish(&p)
	p = pen.begin(ui.buf, right, .Clip, .Right, base = ui.theme.muted)
	pen.write(&p, count)
	pen.finish(&p)
}

// Indices of the items that match `query` (temp allocator).
@(private)
matching :: proc(items: []string, query: string) -> []int {
	out := make([dynamic]int, 0, 16, context.temp_allocator)
	for s, i in items {
		if fuzzy_match(s, query) { append(&out, i) }
	}
	return out[:]
}

// `selected` if it is in `shown`, else the first match after it, else the
// last match (or `selected` when nothing matches).
@(private)
nearest_match :: proc(shown: []int, selected: int) -> int {
	for idx in shown {
		if idx >= selected { return idx }
	}
	return shown[len(shown) - 1] if len(shown) > 0 else selected
}

@(private)
position_of :: proc(shown: []int, idx: int) -> int {
	for v, i in shown {
		if v == idx { return i }
	}
	return 0
}

// Whether `query` fuzzy-matches `s` (see fuzzy_score). On a match, `hits`
// (len(s) bytes, if given) is set true over the matched graphemes.
@(private)
fuzzy_match :: proc(s, query: string, hits: []bool = nil) -> bool {
	if hits == nil {
		_, ok := fuzzy_score(s, query)
		return ok
	}
	at := make([dynamic]int, 0, len(query), context.temp_allocator)
	_, ok := fuzzy_score(s, query, &at)
	for p in at {
		cluster, _, _ := text.next_grapheme(s[p:])
		for i in p ..< p + len(cluster) { hits[i] = true }
	}
	return ok
}

// Draws the items from `offset` down `body`, the `selected` one filled
// with `row_style` and preceded by `marker`. With `shown`, row i is
// items[shown[i]] (rows, `selected` and `offset` count positions in
// `shown`) and the characters matching `query` are drawn in theme.match.
// Row `hot`, unless it is the selected one, is drawn in theme.hover.
// `hints` (by item index) go on the right, in theme.muted, taking at most
// half the row.
@(private)
draw_rows :: proc(ui: ^Ui, body: Rect, items: []string, selected, offset: int, row_style: Style, marker: string, markup: bool, shown: []int = nil, query := "", hot := -1, hints: []string = nil) {
	mw := text.width(marker)
	n := len(shown) if shown != nil else len(items)
	for i in offset ..< min(offset + body.height, n) {
		y := body.y + i - offset
		base := ui.theme.text
		if i == selected {
			row := Rect{body.x, y, body.width, 1}
			buffer.fill(ui.buf, row, row_style)
			p := pen.begin(ui.buf, row, .Clip)
			pen.write(&p, marker)
			pen.finish(&p)
		} else if i == hot {
			buffer.fill(ui.buf, {body.x, y, body.width, 1}, ui.theme.hover)
			base = style.patch(base, ui.theme.hover)
		}
		idx := shown[i] if shown != nil else i
		s := items[idx]
		item := Rect{body.x + mw, y, body.width - mw, 1}
		if idx < len(hints) && hints[idx] != "" && item.width > 2 {
			hw := min(text.width(hints[idx]), item.width / 2)
			right := layout.cut_right(&item, hw + 1)
			layout.cut_left(&right, 1)
			hint_style := base if i == selected else style.patch(base, ui.theme.muted)
			p := pen.begin(ui.buf, right, .Ellipsis, .Right, base = hint_style)
			pen.write(&p, hints[idx])
			pen.finish(&p)
		}
		p := pen.begin(ui.buf, item, .Ellipsis, base = base)
		switch {
		case markup:
			pen.markup(&p, s)
		case query != "":
			write_highlighted(&p, s, query, ui.theme.match)
		case:
			pen.write(&p, s)
		}
		pen.finish(&p)
	}
}

// Writes `s` with the graphemes that match `query` in `st`.
@(private)
write_highlighted :: proc(p: ^pen.Pen, s, query: string, st: Style) {
	hits := make([]bool, len(s), context.temp_allocator)
	fuzzy_match(s, query, hits)
	for start := 0; start < len(s); {
		end := start
		for end < len(s) && hits[end] == hits[start] { end += 1 }
		pen.write(p, s[start:end], st if hits[start] else {})
		start = end
	}
}

// The row (counted from the first item) the pointer is on, in the `rows`
// of the list or table `id` scrolled to `offset`; -1 when it isn't on one.
@(private)
hover_row :: proc(ui: ^Ui, id: rawptr, rows: Rect, offset: int) -> int {
	_, y, hot := hover(ui, id, rows)
	return offset + y - rows.y if hot else -1
}

// Keyboard and mouse handling shared by list and table: `rows` is the
// area the items occupy (after any header), `header` rows above it are
// part of the widget but not selectable.
@(private)
select_rows :: proc(ui: ^Ui, state: ^List_State, rows: Rect, header, n: int) {
	h := rows.height
	page := max(h - 1, 1)
	last := max(n - 1, 0)
	top := max(n - h, 0)

	// Every event starts from a state in range (the first one too, after n
	// or the area changed), so a burst of events in one frame ends where the
	// same events one frame each would.
	state.selected = clamp(state.selected, 0, last)
	state.offset = clamp(state.offset, 0, top)

	it: Key_Iter
	for k, i in next_key(ui, state, &it) {
		used := true
		#partial switch k.code {
		case .Up:        state.selected -= 1
		case .Down:      state.selected += 1
		case .Page_Up:   state.selected -= page
		case .Page_Down: state.selected += page
		case .Home:      state.selected = 0
		case .End:       state.selected = n - 1
		case .Enter:     state.activated = n > 0
		case .Char:
			switch {
			case k.char == 'k' && k.mods == {}: state.selected -= 1
			case k.char == 'j' && k.mods == {}: state.selected += 1
			case: used = false
			}
		case:
			used = false
		}
		if used {
			consume(ui, i)
			state.selected = clamp(state.selected, 0, last)
			// keep the selection on screen
			if state.selected < state.offset { state.offset = state.selected }
			if state.selected >= state.offset + h { state.offset = state.selected - h + 1 }
			state.offset = clamp(state.offset, 0, top)
		}
	}

	whole := Rect{rows.x, rows.y - header, rows.width, rows.height + header}
	mit: Key_Iter
	for m, i in next_mouse(ui, nil, whole, &mit) {
		#partial switch m.kind {
		case .Press:
			ui.mem.focus = state
			if (m.button == .Left || m.button == .Right) && m.y >= rows.y {
				if idx := state.offset + m.y - rows.y; idx < n {
					state.selected = idx
					state.activated ||= m.button == .Left && m.clicks == 2
				}
			}
			// A right press selects the row and is left for a context_menu drawn after.
			if m.button != .Right { consume(ui, i) }
		case .Scroll:
			#partial switch m.button {
			case .Wheel_Up:   state.offset -= 3
			case .Wheel_Down: state.offset += 3
			}
			state.offset = clamp(state.offset, 0, top)
			consume(ui, i)
		}
	}
}
