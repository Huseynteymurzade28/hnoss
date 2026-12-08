// Widget example: calendar and date_picker. Tab moves between them.
// Calendar (focused): ←→↑↓ (hjkl) move, PgUp PgDn a month, Shift+PgUp PgDn
// a year, Home End, t today, Enter/Space or a click choose, ‹ › or the
// wheel turn the month. Date pickers: Enter, Space or a click open one.
//   s  weeks start on Sunday / Monday
//   a  Azərbaycanca / English names
//   q  quit
package main

import "core:fmt"
import "core:os"
import hnoss "../.."
import "../../backend"

main :: proc() {
	context.assertion_failure_proc = backend.assertion_failure_proc

	term, err := hnoss.init(hnoss.DEFAULT_OPTIONS + {.Mouse_Capture})
	if err != .None {
		fmt.eprintfln("hnoss: init failed: %v", err)
		os.exit(1)
	}
	defer hnoss.deinit(&term)

	today := hnoss.local_today()
	events := []hnoss.Date{
		hnoss.date_add_days(today, 2),
		hnoss.date_add_days(today, 9),
		hnoss.date_add_days(today, 16),
		hnoss.date_add_months(today, 1),
	}
	day, from, until: hnoss.Calendar_State
	sunday_first, azerbaijani := false, false
	evs: []hnoss.Event
	loop: for {
		f := hnoss.begin_frame(&term)
		ui := hnoss.ui(f, evs)
		area := hnoss.inset(f.area, 1)
		footer := hnoss.cut_bottom(&area, 1)
		hnoss.label(ui, footer, "[dim]Tab next · arrows move · PgUp/PgDn month · t today · Enter pick · s week start · a names · q quit[/]")
		hnoss.focus_order(ui, {&day, &from, &until})

		opts := hnoss.Calendar_Options{sunday_first = sunday_first, marked = events}
		if azerbaijani {
			opts.months = {"Yanvar", "Fevral", "Mart", "Aprel", "May", "İyun", "İyul", "Avqust", "Sentyabr", "Oktyabr", "Noyabr", "Dekabr"}
			opts.weekdays = {"Be", "Ça", "Ç", "Ca", "C", "Ş", "B"}
		}

		left := hnoss.cut_left(&area, hnoss.CALENDAR_WIDTH + 4)
		inner := hnoss.box(ui, left, "[b]Calendar[/]", {focused = hnoss.focused(ui, &day)})
		hnoss.calendar(ui, hnoss.cut_top(&inner, hnoss.CALENDAR_HEIGHT), &day, opts)
		hnoss.cut_top(&inner, 1)
		chosen := hnoss.date_string(day.selected)
		if chosen == "" { chosen = "[dim]nothing yet[/]" }
		hnoss.label(ui, inner, fmt.tprintf("Chosen: [b]%s[/]\n[yellow]•[/] [dim]an event[/]", chosen))

		hnoss.cut_left(&area, 2)
		trip := hnoss.box(ui, area, "[b]Trip[/]", {focused = hnoss.focused(ui, &from) || hnoss.focused(ui, &until)})
		field :: proc(ui: ^hnoss.Ui, r: ^hnoss.Rect, name: string) -> hnoss.Rect {
			row := hnoss.cut_top(r, 2)
			hnoss.label(ui, hnoss.cut_left(&row, 8), name)
			return {row.x, row.y, min(row.width, 16), 1}
		}
		pick := opts
		pick.placeholder = "[dim]choose…[/]"
		hnoss.date_picker(ui, field(ui, &trip, "From"), &from, pick)
		hnoss.date_picker(ui, field(ui, &trip, "Until"), &until, pick)
		if hnoss.date_valid(from.selected) && hnoss.date_valid(until.selected) {
			nights := hnoss.date_diff(from.selected, until.selected)
			if nights < 0 {
				hnoss.label(ui, trip, "[red]Until is before From[/]")
			} else {
				hnoss.label(ui, trip, fmt.tprintf("[dim]→[/] %d night(s)", nights))
			}
		}

		for ev in hnoss.unhandled(ui) {
			switch {
			case hnoss.is_char(ev, 'q') || hnoss.is_char(ev, 'c', {.Ctrl}): break loop
			case hnoss.is_char(ev, 's'): sunday_first = !sunday_first
			case hnoss.is_char(ev, 'a'): azerbaijani = !azerbaijani
			}
		}
		hnoss.end_frame(&term)
		free_all(context.temp_allocator)
		evs = hnoss.poll_events(&term, -1)
		if term.error != .None {
			break
		}
	}
}
