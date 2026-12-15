package widgets

import "core:fmt"
import "core:time"
import "core:time/datetime"
import "core:time/timezone"
import "../buffer"
import "../input"
import "../layout"
import "../pen"
import "../style"
import "../text"

// A day: year, month 1-12, day 1-31. The zero value is no day.
Date :: datetime.Date

Calendar_State :: struct {
	selected: Date, // the chosen day; zero until one is chosen
	cursor:   Date, // the day the keys move; its month is the one shown. Zero: the selected day, or today
	open:     bool, // date_picker: the calendar is showing
}

Calendar_Options :: struct {
	sunday_first: bool,       // weeks start on Sunday instead of Monday
	today:        Date,       // the day marked as today; zero: the local date
	marked:       []Date,     // days with something on them (events): a dot after the number
	months:       [12]string, // the months' names, January first; "" keeps the English one
	weekdays:     [7]string,  // two-column day names, Monday first; "" keeps "Mo" .. "Su"
	placeholder:  string,     // date_picker: shown while no day is chosen (markup)
}

// The size of the month grid: 7 days of 3 columns, a title row, a row of
// day names and 6 weeks. A bigger area keeps the grid at its top, centered.
CALENDAR_WIDTH :: 21
CALENDAR_HEIGHT :: 8

// A month to pick a day from:
//
//	‹  December 2026   ›
//	Mo Tu We Th Fr Sa Su
//	30  1  2  3  4  5  6
//	 7  8  9 10 11 12 13
//	...
//
// Today is in the accent color, the chosen day in the selected style and
// marked days have a dot. While focused, ← → move the cursor a day, ↑ ↓ a
// week (h l k j too), PgUp PgDn a month, Shift+PgUp PgDn a year, Home End
// to the month's first and last day, t to today; Enter or Space choose the
// cursor's day. A click on a day chooses it, on ‹ › or the wheel changes
// the month. Returns true when `state.selected` changed.
//
//	day: hnoss.Calendar_State
//	...
//	if hnoss.calendar(ui, area, &day, {marked = events}) { ... day.selected ... }
calendar :: proc(ui: ^Ui, area: Rect, state: ^Calendar_State, opts := Calendar_Options{}) -> (changed: bool) {
	if area.width <= 0 || area.height <= 0 {
		return false
	}
	old := state.selected
	today := calendar_today(ui, opts)
	if !date_valid(state.cursor) {
		state.cursor = state.selected if date_valid(state.selected) else today
	}
	grid := calendar_grid(area)

	it: Key_Iter
	for k, i in next_key(ui, state, &it) {
		if calendar_key(state, k, today) != .Ignored {
			consume(ui, i)
		}
	}
	mit: Key_Iter
	for m, i in next_mouse(ui, nil, grid, &mit) {
		if m.kind == .Press && m.button == .Left {
			ui.mem.focus = state
		}
		if calendar_mouse(state, m, grid, opts.sunday_first) != .Ignored {
			consume(ui, i)
		}
	}

	px, py, hot := hover(ui, state, grid)
	draw_calendar(ui, grid, state^, opts, today, focused(ui, state), px, py, hot)
	return state.selected != old
}

// A field showing the chosen day ("2026-12-08", or the placeholder) that
// opens a calendar under it (or above, when there is more room there), over
// every other widget. Enter, Space or a click open it. While open it takes
// all input, with the keys and clicks of `calendar`; choosing a day closes
// it, and so do Esc and a click outside. Returns true when `state.selected`
// changed.
date_picker :: proc(ui: ^Ui, area: Rect, state: ^Calendar_State, opts := Calendar_Options{}) -> (changed: bool) {
	if area.width <= 0 || area.height <= 0 {
		state.open = false
		return false
	}
	old := state.selected
	today := calendar_today(ui, opts)
	popup := place_popup(ui.area, area, CALENDAR_WIDTH + 2, CALENDAR_HEIGHT + 2)
	grid := calendar_grid(layout.inset(popup, 1))

	if state.open && ui.popup == &state.open {
		ui.popup = nil
		for ev in ui.popup_events {
			if released(ev) { continue }
			#partial switch e in ev {
			case input.Key:
				#partial switch calendar_key(state, e, today) {
				case .Chose:
					state.open = false
				case .Ignored:
					if e.code == .Esc { state.open = false }
				}
			case input.Mouse:
				switch {
				case calendar_mouse(state, e, grid, opts.sunday_first) == .Chose:
					state.open = false
				case e.kind == .Press && !layout.rect_contains(popup, e.x, e.y):
					state.open = false // a click anywhere else
				}
			}
			if !state.open { break } // the rest of the frame's events go with it
		}
	} else {
		was_open := state.open
		it: Key_Iter
		for k, i in next_key(ui, state, &it) {
			if k.code == .Enter || (k.code == .Char && k.char == ' ' && k.mods == {}) {
				state.open = true
				consume(ui, i)
			}
		}
		mit: Key_Iter
		for m, i in next_mouse(ui, nil, area, &mit) {
			if m.kind == .Press && m.button == .Left {
				ui.mem.focus = state
				state.open = !state.open
				consume(ui, i)
			}
		}
		if state.open && !was_open {
			state.cursor = state.selected if date_valid(state.selected) else today
		}
	}

	_, _, hot := hover(ui, state, area)
	st := ui.theme.button
	switch {
	case state.open || focused(ui, state): st = ui.theme.button_focused
	case hot:                              st = style.patch(st, ui.theme.hover)
	}
	buffer.fill(ui.buf, area, st)
	y := area.y + (area.height - 1) / 2
	p := pen.begin(ui.buf, {area.x + 1, y, area.width - 3, 1}, .Ellipsis, base = st)
	if date_valid(state.selected) {
		pen.write(&p, date_string(state.selected))
	} else {
		pen.markup(&p, opts.placeholder, style.patch(st, ui.theme.muted))
	}
	pen.finish(&p)
	if area.width >= 3 {
		buffer.set_symbol(ui.buf, area.x + area.width - 2, y, "▴" if state.open else "▾", 1, st)
	}

	if state.open {
		if !date_valid(state.cursor) { state.cursor = today }
		ui.mem.popup = &state.open
		ui.overlay = Calendar_Overlay{popup, grid, state^, opts, today}
	}
	return state.selected != old
}

// The day as "2006-01-02" (temp allocator); "" for the zero day.
date_string :: proc(d: Date) -> string {
	if !date_valid(d) { return "" }
	return fmt.tprintf("%04d-%02d-%02d", d.year, d.month, d.day)
}

// `d` moved by `n` days (back if negative).
date_add_days :: proc(d: Date, n: int) -> Date {
	if !date_valid(d) { return d }
	return datetime.unsafe_ordinal_to_date(datetime.unsafe_date_to_ordinal(d) + i64(n))
}

// The days from `a` to `b`: negative when `b` is earlier.
date_diff :: proc(a, b: Date) -> int {
	if !date_valid(a) || !date_valid(b) { return 0 }
	return int(datetime.unsafe_date_to_ordinal(b) - datetime.unsafe_date_to_ordinal(a))
}

// `d` moved by `n` months, on the same day or the month's last when it is
// shorter: Jan 31 + 1 month is Feb 28 (29).
date_add_months :: proc(d: Date, n: int) -> Date {
	if !date_valid(d) { return d }
	m := i64(d.month) - 1 + i64(n)
	year := d.year + floor_div(m, 12)
	month := i8(m - floor_div(m, 12) * 12 + 1)
	year = clamp(year, 1, 9999)
	last, _ := datetime.last_day_of_month(year, month)
	return {year, month, min(d.day, last)}
}

// The day of the week of `d`.
date_weekday :: proc(d: Date) -> datetime.Weekday {
	return datetime.day_of_week(datetime.unsafe_date_to_ordinal(d))
}

// Whether `d` is a real day (the zero day is not).
date_valid :: proc(d: Date) -> bool {
	return datetime.validate(d) == nil
}

// Today where the program runs.
local_today :: proc() -> Date {
	now, _ := time.time_to_datetime(time.now())
	if tz, ok := timezone.region_load("local", context.temp_allocator); ok {
		if local, ok2 := timezone.datetime_to_tz(now, tz); ok2 {
			return local.date
		}
	}
	return now.date
}

// The open calendar of a date_picker, drawn by `end`.
@(private)
Calendar_Overlay :: struct {
	area:  Rect, // with its border
	grid:  Rect,
	state: Calendar_State,
	opts:  Calendar_Options,
	today: Date,
}

@(private)
draw_calendar_overlay :: proc(ui: ^Ui, o: Calendar_Overlay) {
	blank(ui.buf, o.area)
	box(ui, o.area, "", {focused = true, fill = ui.theme.modal})
	p := ui.mem.pointer
	draw_calendar(ui, o.grid, o.state, o.opts, o.today, true, p.x, p.y, pointer_free(ui, p))
}

// Today, from the options or the clock. The clock's answer is kept for a
// minute: finding the local time zone reads a file.
@(private)
calendar_today :: proc(ui: ^Ui, opts: Calendar_Options) -> Date {
	if date_valid(opts.today) {
		return opts.today
	}
	c := &ui.mem.today
	if !date_valid(c.date) || time.tick_diff(c.at, ui.now) > time.Minute {
		c.date, c.at = local_today(), ui.now
	}
	return c.date
}

// The grid's place in `area`: at the top, centered across.
@(private)
calendar_grid :: proc(area: Rect) -> Rect {
	w := min(area.width, CALENDAR_WIDTH)
	return {area.x + (area.width - w) / 2, area.y, w, min(area.height, CALENDAR_HEIGHT)}
}

@(private)
Calendar_Action :: enum u8 {
	Ignored,
	Moved, // the cursor or the month shown
	Chose, // a day
}

@(private)
calendar_key :: proc(state: ^Calendar_State, k: input.Key, today: Date) -> Calendar_Action {
	d := state.cursor
	plain := k.mods == {}
	#partial switch k.code {
	case .Left:  d = date_add_days(d, -1)
	case .Right: d = date_add_days(d, 1)
	case .Up:    d = date_add_days(d, -7)
	case .Down:  d = date_add_days(d, 7)
	case .Page_Up:   d = date_add_months(d, -12 if .Shift in k.mods else -1)
	case .Page_Down: d = date_add_months(d, 12 if .Shift in k.mods else 1)
	case .Home: d.day = 1
	case .End:  d.day, _ = datetime.last_day_of_month(d.year, d.month)
	case .Enter:
		state.selected = d
		return .Chose
	case .Char:
		if !plain { return .Ignored }
		switch k.char {
		case 'h': d = date_add_days(d, -1)
		case 'l': d = date_add_days(d, 1)
		case 'k': d = date_add_days(d, -7)
		case 'j': d = date_add_days(d, 7)
		case 't': d = today
		case ' ':
			state.selected = d
			return .Chose
		case: return .Ignored
		}
	case:
		return .Ignored
	}
	if d.year >= 1 && d.year <= 9999 { state.cursor = d }
	return .Moved
}

@(private)
calendar_mouse :: proc(state: ^Calendar_State, m: input.Mouse, grid: Rect, sunday_first: bool) -> Calendar_Action {
	if !layout.rect_contains(grid, m.x, m.y) {
		return .Ignored
	}
	#partial switch m.kind {
	case .Scroll:
		#partial switch m.button {
		case .Wheel_Up:   state.cursor = date_add_months(state.cursor, -1)
		case .Wheel_Down: state.cursor = date_add_months(state.cursor, 1)
		case:             return .Ignored
		}
		return .Moved
	case .Press:
		if m.button != .Left { return .Ignored }
		x, y := m.x - grid.x, m.y - grid.y
		switch {
		case y == 0 && x < 2:
			state.cursor = date_add_months(state.cursor, -1)
		case y == 0 && x >= CALENDAR_WIDTH - 2:
			state.cursor = date_add_months(state.cursor, 1)
		case y >= 2:
			d := date_add_days(calendar_first_shown(state.cursor, sunday_first), (y - 2) * 7 + x / 3)
			state.cursor, state.selected = d, d
			return .Chose
		}
		return .Moved
	}
	return .Ignored
}

// The first day in the grid of the cursor's month: the week's first day on
// or before the 1st.
@(private)
calendar_first_shown :: proc(cursor: Date, sunday_first: bool) -> Date {
	first := Date{cursor.year, cursor.month, 1}
	return date_add_days(first, -calendar_column(first, sunday_first))
}

// The column of `d`'s weekday, 0 for the week's first day.
@(private)
calendar_column :: proc(d: Date, sunday_first: bool) -> int {
	wd := int(date_weekday(d))
	return wd if sunday_first else (wd + 6) % 7
}

@(private)
MONTH_NAMES := [12]string{"January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"}
@(private)
WEEKDAY_NAMES := [7]string{"Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"}

@(private)
draw_calendar :: proc(ui: ^Ui, grid: Rect, state: Calendar_State, opts: Calendar_Options, today: Date, has_focus: bool, px, py: int, hot: bool) {
	cursor := state.cursor
	lit := hot && layout.rect_contains(grid, px, py)
	hx, hy := px - grid.x, py - grid.y

	// ‹  December 2026   ›
	name := opts.months[cursor.month - 1]
	if name == "" { name = MONTH_NAMES[cursor.month - 1] }
	title := fmt.tprintf("%s %d", name, cursor.year)
	tw := text.width(title)
	buffer.set_string(ui.buf, grid.x + max((CALENDAR_WIDTH - tw) / 2, 0), grid.y, title, ui.theme.title, grid.width)
	arrow := proc(ui: ^Ui, x, y: int, s: string, lit: bool) {
		st := ui.theme.muted
		if lit { st = style.patch(st, ui.theme.hover) }
		buffer.set_string(ui.buf, x, y, s, st)
	}
	arrow(ui, grid.x, grid.y, "‹", lit && hy == 0 && hx < 2)
	if grid.width >= CALENDAR_WIDTH {
		arrow(ui, grid.x + CALENDAR_WIDTH - 1, grid.y, "›", lit && hy == 0 && hx >= CALENDAR_WIDTH - 2)
	}
	if grid.height < 2 { return }

	// Mo Tu We Th Fr Sa Su
	for col in 0 ..< 7 {
		i := (col + 6) % 7 if opts.sunday_first else col // into Monday-first names
		wd := opts.weekdays[i]
		if wd == "" { wd = WEEKDAY_NAMES[i] }
		buffer.set_string(ui.buf, grid.x + col * 3, grid.y + 1, wd, ui.theme.muted, max(grid.width - col * 3, 0))
	}

	d := calendar_first_shown(cursor, opts.sunday_first)
	for row in 0 ..< 6 {
		y := grid.y + 2 + row
		for col in 0 ..< 7 {
			defer d = date_add_days(d, 1)
			x := grid.x + col * 3
			if y >= layout.rect_bottom(grid) || x + 2 > layout.rect_right(grid) { continue }

			st := ui.theme.text
			if d.month != cursor.month { st = ui.theme.muted }
			if d == today { st = style.patch(style.patch(st, ui.theme.accent), {add = {.Bold}}) }
			switch {
			case has_focus && d == cursor: st = ui.theme.selected
			case d == state.selected:      st = ui.theme.selected_unfocused
			}
			if lit && hy == row + 2 && hx / 3 == col { st = style.patch(st, ui.theme.hover) }
			buffer.set_string(ui.buf, x, y, fmt.tprintf("%s%d", " " if d.day < 10 else "", d.day), st)
			for m in opts.marked {
				if m == d && x + 3 <= layout.rect_right(grid) {
					buffer.set_string(ui.buf, x + 2, y, "•", ui.theme.warning)
					break
				}
			}
		}
	}
}

@(private)
floor_div :: proc(a, b: i64) -> i64 {
	q := a / b
	if (a % b != 0) && ((a < 0) != (b < 0)) { q -= 1 }
	return q
}
