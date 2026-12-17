package widgets

import "core:fmt"
import "core:slice"
import "../buffer"
import ev "../input"
import "../layout"
import "../pen"
import "../style"
import "../text"

Palette_State :: struct {
	open:     bool,        // showing; palette_open sets it, Esc, a click outside or a choice clear it
	query:    Input_State, // what is typed
	selected: int,         // the highlighted match (a position in the ranked matches)
	offset:   int,         // first match shown
	restore:  rawptr,      // the focus to give back on closing
}

Palette_Options :: struct {
	title:       string,   // markup on the border (default "Commands")
	placeholder: string,   // in the empty query (default "Type a command…")
	hints:       []string, // parallel to the items, drawn on the right in muted: key bindings
	width:       int,      // of the box (default: 60, at most the frame less 4)
	max_rows:    int,      // matches shown at once (default 10); the rest scroll
}

// A command palette: a modal search box over a list of commands, drawn
// near the top of the frame. Typing ranks the commands by fuzzy_score as
// you go (in their order when the query is empty), with the matched
// characters in theme.match. ↑ ↓ (Ctrl+P Ctrl+N), PgUp PgDn move, Enter or
// a click runs the highlighted one and closes it, Esc or a click outside
// closes it; the query has every key of `input`. Open it with palette_open
// and draw it last, after everything it covers. In a frame under 5 rows or
// 10 columns it closes at once. Returns the index (into `items`) of the
// command run this frame.
//
//	if hnoss.is_char(ev, 'p', {.Ctrl}) { hnoss.palette_open(ui, &pal) }
//	...
//	if i, ok := hnoss.palette(ui, commands, &pal); ok { run(i) }
palette :: proc(ui: ^Ui, items: []string, state: ^Palette_State, opts := Palette_Options{}) -> (chosen: int, ok: bool) {
	if !state.open {
		return -1, false
	}
	modal_begin(ui, &state.open)
	ui.mem.focus = &state.query

	// The keys first: the query decides the matches, and they the height.
	max_rows := opts.max_rows if opts.max_rows > 0 else 10
	page := max(max_rows - 1, 1)
	enter := false
	for e, i in ui.events {
		if ui.handled[i] || released(e) { continue }
		used := true
		#partial switch k in e {
		case ev.Key:
			#partial switch k.code {
			case .Up:        state.selected -= 1
			case .Down:      state.selected += 1
			case .Page_Up:   state.selected -= page
			case .Page_Down: state.selected += page
			case .Enter:     enter = true
			case .Esc, .Tab, .Back_Tab:
				used = k.code != .Esc // Esc is the modal's; Tab goes nowhere
			case:
				switch {
				case k.code == .Char && k.char == 'p' && k.mods == {.Ctrl}: state.selected -= 1
				case k.code == .Char && k.char == 'n' && k.mods == {.Ctrl}: state.selected += 1
				case:
					edited: bool
					used, edited = edit_key(ui.mem, &state.query, k)
					if edited { state.selected, state.offset = 0, 0 }
				}
			}
		case ev.Paste:
			insert(&state.query, single_line(k.text))
			state.selected, state.offset = 0, 0
		case:
			used = false
		}
		if used { consume(ui, i) }
	}
	matches := palette_matches(items, input_text(&state.query))
	n := len(matches)

	// A margin around the box when there is room for one; a small frame
	// (an inline area, a short SSH window) gets the box edge to edge.
	room_w := ui.area.width - 4 if ui.area.width >= 14 else ui.area.width
	room_h := ui.area.height - 2 if ui.area.height >= 7 else ui.area.height
	width := min(opts.width if opts.width > 0 else 60, room_w)
	height := min(clamp(n, 1, max_rows) + 4, room_h) // border, query, rule
	if width < 10 || height < 5 {
		// No room even for one row: close, or it would hold the focus and
		// every key unseen, with no Esc to get out.
		palette_close(ui, state)
		return -1, false
	}
	area := Rect{ui.area.x + (ui.area.width - width) / 2, ui.area.y + max(ui.area.height / 6, 1), width, height}
	area.y = min(area.y, ui.area.y + ui.area.height - height)
	// Inside the border: the query, a rule, the matches.
	field := Rect{area.x + 1, area.y + 1, area.width - 2, 1}
	rule := Rect{area.x + 1, area.y + 2, area.width - 2, 1}
	rows := Rect{area.x + 1, area.y + 3, area.width - 2, area.height - 4}
	state.selected = clamp(state.selected, 0, max(n - 1, 0))
	if state.selected < state.offset { state.offset = state.selected }
	if state.selected >= state.offset + rows.height { state.offset = state.selected - rows.height + 1 }
	state.offset = clamp(state.offset, 0, max(n - rows.height, 0))

	// What closes it is decided before drawing, so the frame that closes it
	// doesn't show it: Esc, a press outside, a press on a row or Enter (which
	// run one). The wheel scrolls.
	run := -1
	hot := -1
	if _, y, on := hover(ui, state, rows); on {
		if r := state.offset + y - rows.y; r < n { hot = r }
	}
	for e, i in ui.events {
		if ui.handled[i] || released(e) || !state.open { continue }
		#partial switch v in e {
		case ev.Key:
			if v.code != .Esc { continue }
			state.open = false
		case ev.Mouse:
			switch {
			case !layout.rect_contains(area, v.x, v.y):
				if v.kind == .Press { state.open = false }
			case !layout.rect_contains(rows, v.x, v.y):
				continue // the query field's
			case v.kind == .Press && v.button == .Left:
				if r := state.offset + v.y - rows.y; r < n { run = r }
			case v.kind == .Scroll && v.button == .Wheel_Up:
				state.offset = max(state.offset - 3, 0)
			case v.kind == .Scroll && v.button == .Wheel_Down:
				state.offset = clamp(state.offset + 3, 0, max(n - rows.height, 0))
			case:
				continue
			}
		case:
			continue
		}
		consume(ui, i)
	}
	if enter && n > 0 { run = state.selected }
	if run >= 0 {
		palette_close(ui, state)
		return matches[run].index, true
	}
	if !state.open {
		palette_close(ui, state)
		return -1, false
	}

	title := opts.title if opts.title != "" else "Commands"
	modal_draw(ui, area, &state.open, title)
	// The query and its caret (its keys are taken already; a click in it
	// still moves the caret).
	input(ui, field, &state.query, {placeholder = opts.placeholder if opts.placeholder != "" else "Type a command…"})

	// Drawing.
	for x in rule.x ..< rule.x + rule.width {
		buffer.set_symbol(ui.buf, x, rule.y, "─", 1, ui.theme.border)
	}
	if n == 0 {
		buffer.set_string(ui.buf, rows.x, rows.y, "no matches", ui.theme.muted, rows.width)
	}
	count := fmt.tprintf("%d/%d", n, len(items))
	if text.width(count) + 2 <= rule.width {
		buffer.set_string(ui.buf, rule.x + rule.width - text.width(count) - 1, rule.y, count, ui.theme.muted, text.width(count))
	}
	query := input_text(&state.query)
	for r in state.offset ..< min(state.offset + rows.height, n) {
		y := rows.y + r - state.offset
		row := Rect{rows.x, y, rows.width, 1}
		base := ui.theme.text
		match := ui.theme.match
		switch {
		case r == state.selected:
			buffer.fill(ui.buf, row, ui.theme.selected)
			base = style.patch(base, ui.theme.selected)
			match = style.patch(ui.theme.selected, ui.theme.match)
		case r == hot:
			base = style.patch(base, ui.theme.hover)
		}
		idx := matches[r].index
		if idx < len(opts.hints) && opts.hints[idx] != "" {
			hint := opts.hints[idx]
			hw := min(text.width(hint), row.width / 2)
			right := layout.cut_right(&row, hw + 1)
			hint_style := base if r == state.selected else style.patch(base, ui.theme.muted)
			p := pen.begin(ui.buf, right, .Ellipsis, .Right, base = hint_style)
			pen.write(&p, hint)
			pen.finish(&p)
		}
		layout.cut_left(&row, 1)
		p := pen.begin(ui.buf, row, .Ellipsis, base = base)
		if query == "" {
			pen.write(&p, items[idx])
		} else {
			write_highlighted(&p, items[idx], query, match)
		}
		pen.finish(&p)
	}
	return -1, false
}

// Opens the palette with an empty query, focused; the focus goes back to
// where it was when it closes.
palette_open :: proc(ui: ^Ui, state: ^Palette_State) {
	if state.open { return }
	state.open = true
	input_set(&state.query, "")
	state.selected, state.offset = 0, 0
	state.restore = ui.mem.focus
	ui.mem.focus = &state.query
}

palette_destroy :: proc(state: ^Palette_State) {
	input_destroy(&state.query)
	state^ = {}
}

@(private)
palette_close :: proc(ui: ^Ui, state: ^Palette_State) {
	state.open = false
	if ui.mem.focus == &state.query {
		ui.mem.focus = state.restore
	}
	state.restore = nil
}

@(private)
Palette_Match :: struct {
	index: int,
	score: int,
}

// The items matching `query`, best first (temp allocator); ties, and every
// item for an empty query, keep their order.
@(private)
palette_matches :: proc(items: []string, query: string) -> []Palette_Match {
	out := make([dynamic]Palette_Match, 0, len(items), context.temp_allocator)
	for s, i in items {
		if score, ok := fuzzy_score(s, query); ok {
			append(&out, Palette_Match{i, score})
		}
	}
	slice.stable_sort_by(out[:], proc(a, b: Palette_Match) -> bool { return a.score > b.score })
	return out[:]
}
