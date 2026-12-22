package tests

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:math/rand"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"
import "../anim"
import "../buffer"
import "../input"
import "../layout"
import "../style"
import "../widgets"

// A tiny harness: a buffer, persistent widget memory and a cursor, so a
// test can run "frames" with hand-made events.
@(private = "file")
Harness :: struct {
	buf:    buffer.Buffer,
	mem:    widgets.Memory,
	cursor: widgets.Cursor,
}

@(private = "file")
harness :: proc(w, h: int) -> ^Harness {
	hs := new(Harness, context.temp_allocator)
	buffer.init(&hs.buf, {0, 0, w, h}, context.temp_allocator)
	return hs
}

@(private = "file")
frame :: proc(hs: ^Harness, events: ..input.Event) -> ^widgets.Ui {
	buffer.reset(&hs.buf)
	hs.cursor = {}
	evs := make([]input.Event, len(events), context.temp_allocator)
	copy(evs, events)
	return widgets.begin(&hs.buf, evs, &hs.mem, &hs.cursor)
}

@(private = "file")
key :: proc(code: input.Key_Code, mods: input.Key_Modifiers = {}) -> input.Event {
	return input.Key{code = code, mods = mods}
}

@(private = "file")
ch :: proc(r: rune, mods: input.Key_Modifiers = {}) -> input.Event {
	return input.Key{code = .Char, char = r, mods = mods}
}

@(private = "file")
click :: proc(x, y: int, kind := input.Mouse_Kind.Press) -> input.Event {
	return input.Mouse{kind = kind, button = .Left if kind != .Release else .Left, x = x, y = y}
}

@(private = "file")
move :: proc(x, y: int) -> input.Event {
	return input.Mouse{kind = .Move, x = x, y = y}
}

@(private = "file")
wheel :: proc(x, y: int, down: bool) -> input.Event {
	return input.Mouse{kind = .Scroll, button = .Wheel_Down if down else .Wheel_Up, x = x, y = y}
}

@(private = "file")
expect_rows :: proc(t: ^testing.T, got: []string, want: ..string, loc := #caller_location) {
	for i in 0 ..< max(len(got), len(want)) {
		g := got[i] if i < len(got) else "<none>"
		w := want[i] if i < len(want) else ""
		testing.expectf(t, g == w, "row %d = %q, want %q", i, g, w, loc = loc)
	}
}

@(test)
widget_box_borders_and_title :: proc(t: ^testing.T) {
	hs := harness(12, 4)
	ui := frame(hs)
	inner := widgets.box(ui, ui.area, "Hi")
	testing.expect_value(t, inner, widgets.Rect{1, 1, 10, 2})
	expect_screen(t, &hs.buf, `
		╭ Hi ──────╮
		│          │
		│          │
		╰──────────╯
	`)

	ui = frame(hs)
	widgets.box(ui, ui.area, "a very long title", {border = .Double, align = .Right})
	expect_rows(t, screen_rows(&hs.buf)[:1], "╔ a very … ╗")
}

@(test)
widget_paragraph_scrolls_with_focus_and_wheel :: proc(t: ^testing.T) {
	hs := harness(10, 2)
	st: widgets.Scroll_State
	text := "one\ntwo\nthree\nfour\nfive"

	// Not focused: keys are ignored and left for the app.
	ui := frame(hs, key(.Down))
	widgets.paragraph(ui, ui.area, text, &st)
	testing.expect_value(t, st.offset, 0)
	testing.expect_value(t, len(widgets.unhandled(ui)), 1)

	widgets.focus(ui, &st)
	ui = frame(hs, key(.Down), key(.Down))
	total := widgets.paragraph(ui, ui.area, text, &st)
	testing.expect_value(t, total, 5)
	testing.expect_value(t, len(widgets.unhandled(ui)), 0)
	expect_rows(t, screen_rows(&hs.buf), "three", "four")

	ui = frame(hs, key(.End))
	widgets.paragraph(ui, ui.area, text, &st)
	expect_rows(t, screen_rows(&hs.buf), "four", "five")

	ui = frame(hs, wheel(1, 1, false))
	widgets.paragraph(ui, ui.area, text, &st)
	testing.expect_value(t, st.offset, 0) // clamped at the top
}

@(test)
widget_paragraph_scrollbar :: proc(t: ^testing.T) {
	hs := harness(6, 4)
	st: widgets.Scroll_State
	ui := frame(hs)
	widgets.paragraph(ui, ui.area, "1\n2\n3\n4\n5\n6\n7\n8", &st, {scrollbar = true})
	expect_screen(t, &hs.buf, `
		1    ┃
		2    ┃
		3    │
		4    │
	`)
}

@(test)
widget_scrollbar_click_and_drag :: proc(t: ^testing.T) {
	hs := harness(1, 10)
	offset := 0
	// 100 lines, 10 visible: thumb is 1 cell, travel 9, max offset 90.
	ui := frame(hs, click(0, 9))
	changed := widgets.scrollbar(ui, ui.area, 100, 10, &offset)
	testing.expect(t, changed)
	testing.expect_value(t, offset, 90)
	testing.expect_value(t, hs.mem.active, rawptr(&offset))

	// Dragging keeps working outside the bar's column.
	ui = frame(hs, input.Mouse{kind = .Drag, button = .Left, x = 7, y = 0})
	widgets.scrollbar(ui, ui.area, 100, 10, &offset)
	testing.expect_value(t, offset, 0)

	ui = frame(hs, input.Mouse{kind = .Release, button = .Left, x = 7, y = 3})
	widgets.scrollbar(ui, ui.area, 100, 10, &offset)
	testing.expect_value(t, hs.mem.active, nil)
	testing.expect_value(t, len(widgets.unhandled(ui)), 0)
}

@(test)
widget_focus_order_cycles_with_tab :: proc(t: ^testing.T) {
	hs := harness(4, 1)
	a, b, c: widgets.Scroll_State
	ui := frame(hs)
	widgets.focus_order(ui, {&a, &b, &c})
	testing.expect(t, widgets.focused(ui, &a))

	ui = frame(hs, key(.Tab), key(.Tab))
	widgets.focus_order(ui, {&a, &b, &c})
	testing.expect(t, widgets.focused(ui, &c))

	ui = frame(hs, key(.Back_Tab), ch('x'))
	widgets.focus_order(ui, {&a, &b, &c})
	testing.expect(t, widgets.focused(ui, &b))
	rest := widgets.unhandled(ui)
	testing.expect_value(t, len(rest), 1)
	testing.expect_value(t, rest[0], ch('x'))
}

// Key releases never move a widget; they are left for the app.
@(test)
widget_key_releases_are_left_unhandled :: proc(t: ^testing.T) {
	hs := harness(10, 3)
	items := []string{"alpha", "beta", "gamma"}
	st: widgets.List_State
	a, b: widgets.Scroll_State
	up := input.Key{code = .Down, kind = .Release}
	tab := input.Key{code = .Tab, kind = .Release}
	ui := frame(hs, up, tab)
	widgets.focus_order(ui, {&a, &b})
	widgets.focus(ui, &st)
	widgets.list(ui, ui.area, items, &st)
	testing.expect_value(t, st.selected, 0)
	rest := widgets.unhandled(ui)
	testing.expect_value(t, len(rest), 2)
	testing.expect_value(t, rest[0], input.Event(up))
}

@(test)
widget_list_keys_scroll_and_activate :: proc(t: ^testing.T) {
	hs := harness(10, 3)
	items := []string{"alpha", "beta", "gamma", "delta", "epsilon"}
	st: widgets.List_State
	ui := frame(hs)
	widgets.focus(ui, &st)
	widgets.list(ui, ui.area, items, &st)
	expect_screen(t, &hs.buf, `
		› alpha
		  beta
		  gamma
	`)

	ui = frame(hs, key(.Down), ch('j'), ch('j'), ch('x'))
	changed := widgets.list(ui, ui.area, items, &st)
	testing.expect(t, changed)
	testing.expect_value(t, st.selected, 3)
	testing.expect_value(t, st.offset, 1) // scrolled so "delta" is visible
	expect_screen(t, &hs.buf, `
		  beta
		  gamma
		› delta
	`)
	testing.expect_value(t, len(widgets.unhandled(ui)), 1) // 'x' is not ours

	ui = frame(hs, key(.End), key(.Enter))
	widgets.list(ui, ui.area, items, &st)
	testing.expect_value(t, st.selected, 4)
	testing.expect(t, st.activated)

	ui = frame(hs)
	widgets.list(ui, ui.area, items, &st)
	testing.expect(t, !st.activated) // only for the frame Enter was pressed
}

@(test)
list_double_click_activates :: proc(t: ^testing.T) {
	hs := harness(10, 3)
	items := []string{"alpha", "beta", "gamma"}
	st: widgets.List_State

	ui := frame(hs, click(0, 1))
	widgets.list(ui, ui.area, items, &st)
	testing.expect_value(t, st.selected, 1)
	testing.expect(t, !st.activated)

	double := input.Mouse{kind = .Press, button = .Left, x = 0, y = 2, clicks = 2}
	ui = frame(hs, double)
	widgets.list(ui, ui.area, items, &st)
	testing.expect_value(t, st.selected, 2)
	testing.expect(t, st.activated)
}

@(test)
widget_list_mouse :: proc(t: ^testing.T) {
	hs := harness(10, 3)
	items := []string{"a", "b", "c", "d", "e", "f"}
	st: widgets.List_State
	ui := frame(hs, click(4, 2))
	widgets.list(ui, ui.area, items, &st)
	testing.expect_value(t, st.selected, 2)
	testing.expect(t, widgets.focused(ui, &st))

	ui = frame(hs, wheel(1, 1, true))
	widgets.list(ui, ui.area, items, &st)
	testing.expect_value(t, st.offset, 3) // wheel moves the view, not the selection
	testing.expect_value(t, st.selected, 2)

	ui = frame(hs, click(4, 9)) // outside: ignored
	widgets.list(ui, ui.area, items, &st)
	testing.expect_value(t, st.selected, 2)
	testing.expect_value(t, len(widgets.unhandled(ui)), 1)
}

// Several events in one frame end where the same events one frame each
// would: every event starts from a selection and offset in range (#29).
@(test)
widget_list_events_in_one_frame :: proc(t: ^testing.T) {
	hs := harness(10, 4)
	items := []string{"a", "b", "c", "d", "e", "f", "g", "h", "i", "j"}
	st: widgets.List_State
	run :: proc(hs: ^Harness, items: []string, st: ^widgets.List_State, events: ..input.Event) {
		ui := frame(hs, ..events)
		widgets.focus(ui, st)
		widgets.list(ui, ui.area, items, st)
	}

	run(hs, items, &st, key(.Up), key(.Down))
	testing.expect_value(t, st.selected, 1)
	run(hs, items, &st, key(.End))
	run(hs, items, &st, key(.Down), key(.Up))
	testing.expect_value(t, st.selected, 8)
	run(hs, items, &st, key(.Page_Down), key(.Page_Up))
	testing.expect_value(t, st.selected, 6)
	run(hs, items, &st, key(.Home), key(.Page_Up), key(.Page_Down))
	testing.expect_value(t, st.selected, 3)

	st = {}
	run(hs, items, &st, wheel(2, 1, false), click(2, 3))
	testing.expect_value(t, st.selected, 3)
	run(hs, items, &st, wheel(2, 1, true), wheel(2, 1, true), wheel(2, 1, true), click(2, 0))
	testing.expect_value(t, st.offset, 6)
	testing.expect_value(t, st.selected, 6)

	// A state from a longer list starts the frame clamped to the shorter one.
	st = {selected = 9, offset = 6}
	run(hs, items[:5], &st, click(2, 1))
	testing.expect_value(t, st.offset, 1)
	testing.expect_value(t, st.selected, 2)
}

@(test)
widget_table_events_in_one_frame :: proc(t: ^testing.T) {
	hs := harness(10, 4) // header + 3 rows
	cols := []widgets.Column{{title = "N", width = layout_fill()}}
	rows := [][]string{{"a"}, {"b"}, {"c"}, {"d"}, {"e"}}
	st: widgets.Table_State
	ui := frame(hs, wheel(2, 2, false), click(2, 3))
	widgets.table(ui, ui.area, cols, rows, &st)
	testing.expect_value(t, st.selected, 2) // row 0 is the header

	ui = frame(hs, key(.Up), key(.Up), key(.Up), key(.Down))
	widgets.table(ui, ui.area, cols, rows, &st)
	testing.expect_value(t, st.selected, 1)
}

@(test)
list_filter_typing_narrows_and_keeps_original_index :: proc(t: ^testing.T) {
	hs := harness(16, 4)
	items := []string{"Bakı", "Gəncə", "Şəki", "Quba", "Qəbələ", "Sumqayıt"}
	st: widgets.List_State
	opts := widgets.List_Options{filter = true}
	run :: proc(hs: ^Harness, items: []string, st: ^widgets.List_State, opts: widgets.List_Options, events: ..input.Event) -> ^widgets.Ui {
		ui := frame(hs, ..events)
		widgets.focus(ui, st)
		widgets.list(ui, ui.area, items, st, opts)
		return ui
	}

	// j and k type; "b" matches Bakı, Quba, Qəbələ (case-insensitive substring)
	run(hs, items, &st, opts, ch('B'))
	testing.expect_value(t, widgets.list_query(&st), "B")
	testing.expect_value(t, st.selected, 0)
	expect_screen(t, &hs.buf, `
		› Bakı
		  Quba
		  Qəbələ
		/ B          3/6
	`)
	expect_style(t, &hs.buf, {add = {.Underlined}}, `
		  #
		    #
		    #
	`)

	run(hs, items, &st, opts, key(.Down), key(.Down))
	testing.expect_value(t, st.selected, 4) // Qəbələ, an index into items

	// only Qəbələ has "bə": the selection was on it and stays
	run(hs, items, &st, opts, ch('ə'))
	testing.expect_value(t, st.selected, 4)
	expect_screen(t, &hs.buf, `
		› Qəbələ


		/ Bə         1/6
	`)

	// "sq" is no substring but s…q in order matches Sumqayıt; the hidden
	// selection moves to it, the next match
	run(hs, items, &st, opts, key(.Backspace), key(.Backspace), ch('s'), ch('q'))
	testing.expect_value(t, widgets.list_query(&st), "sq")
	testing.expect_value(t, st.selected, 5)
	expect_style(t, &hs.buf, {add = {.Underlined}}, `
		  #  #
	`)

	// nothing matches: Enter does not activate, the selection is kept
	ui := run(hs, items, &st, opts, ch('z'), key(.Enter), key(.Down))
	testing.expect(t, !st.activated)
	testing.expect_value(t, st.selected, 5)
	testing.expect_value(t, len(widgets.unhandled(ui)), 0)
	expect_screen(t, &hs.buf, `
		no matches


		/ sqz        0/6
	`)

	// Esc clears; on an empty query Esc and Backspace are the app's
	ui = run(hs, items, &st, opts, key(.Esc))
	testing.expect_value(t, widgets.list_query(&st), "")
	testing.expect_value(t, st.selected, 5)
	testing.expect_value(t, st.offset, 2) // brought into view
	ui = run(hs, items, &st, opts, key(.Esc), key(.Backspace))
	testing.expect_value(t, len(widgets.unhandled(ui)), 2)

	// paste appends (one line), Ctrl+U clears
	run(hs, items, &st, opts, input.Paste{text = "gə\n"})
	testing.expect_value(t, widgets.list_query(&st), "gə ")
	run(hs, items, &st, opts, ch('u', {.Ctrl}))
	testing.expect_value(t, widgets.list_query(&st), "")
}

@(test)
list_filter_mouse_maps_to_items :: proc(t: ^testing.T) {
	hs := harness(16, 4)
	items := []string{"alpha", "beta", "gamma", "delta"}
	st: widgets.List_State
	widgets.list_set_query(&st, "ta")
	ui := frame(hs, click(3, 1))
	widgets.list(ui, ui.area, items, &st, {filter = true})
	testing.expect_value(t, st.selected, 3) // row 1 of beta, delta
	testing.expect(t, widgets.focused(ui, &st))

	// without `filter` the query is ignored and j/k move
	ui = frame(hs, ch('k'))
	widgets.list(ui, ui.area, items, &st)
	testing.expect_value(t, st.selected, 2)
}

@(test)
list_set_query_cuts_at_a_character :: proc(t: ^testing.T) {
	st: widgets.List_State
	long := "ççççççççççççççççççççççççççççççççççç" // 35 × 2 bytes
	widgets.list_set_query(&st, long)
	testing.expect_value(t, len(widgets.list_query(&st)), 64)
	widgets.list_set_query(&st, "")
	testing.expect_value(t, widgets.list_query(&st), "")
}

@(test)
widget_list_empty :: proc(t: ^testing.T) {
	hs := harness(10, 3)
	st: widgets.List_State
	ui := frame(hs, key(.Down), key(.Enter))
	widgets.focus(ui, &st)
	widgets.list(ui, ui.area, {}, &st)
	testing.expect_value(t, st.selected, 0)
	testing.expect(t, !st.activated)
}

@(test)
widget_table_columns_and_selection :: proc(t: ^testing.T) {
	hs := harness(20, 4)
	cols := []widgets.Column{
		{title = "Name", width = layout_fill()},
		{title = "CPU", width = 5, align = .Right},
	}
	rows := [][]string{{"odin", "12%"}, {"bash", "3%"}, {"a-very-long-name", "100%"}}
	st: widgets.Table_State
	ui := frame(hs, click(3, 2))
	widgets.table(ui, ui.area, cols, rows, &st)
	testing.expect_value(t, st.selected, 1) // row 0 is the header
	// Name column: 20 - 5 - 1 gap = 14 cells.
	expect_screen(t, &hs.buf, `
		Name             CPU
		odin             12%
		bash              3%
		a-very-long-n…  100%
	`)
}

@(private = "file")
layout_fill :: proc() -> layout.Size { return layout.fill() }

@(test)
widget_gauge_eighths_and_label :: proc(t: ^testing.T) {
	hs := harness(10, 1)
	ui := frame(hs)
	widgets.gauge(ui, ui.area, 0.55) // 5.5 cells = 44 eighths: 5 full + "▌", label centered at col 3
	expect_rows(t, screen_rows(&hs.buf), "███55%")
	// The label's first two cells sit on the filled part and are inverted.
	expect_style(t, &hs.buf, {bg = ui.theme.gauge_filled.fg}, "   ##")
	expect_style(t, &hs.buf, {bg = ui.theme.gauge_empty.bg}, "###  #####")

	ui = frame(hs)
	widgets.gauge(ui, ui.area, 0.43, "")
	expect_rows(t, screen_rows(&hs.buf), "████▎") // 4.3 cells: .3 * 8 ≈ 2 eighths
	ui = frame(hs)
	widgets.gauge(ui, ui.area, 2, "x")
	testing.expect_value(t, buffer.cell_symbol(buffer.get(&hs.buf, 9, 0)), "█") // clamped to 100%
}

@(test)
widget_sparkline :: proc(t: ^testing.T) {
	hs := harness(6, 2)
	ui := frame(hs)
	widgets.sparkline(ui, ui.area, {0, 1, 2, 4, 8}, max_value = 8)
	// 2 rows = 16 levels: 0, 2, 4, 8, 16 eighths; right-aligned in 6 columns.
	expect_rows(t, screen_rows(&hs.buf), "     █", "  ▂▄██")
}

@(test)
widget_tabs :: proc(t: ^testing.T) {
	hs := harness(30, 1)
	titles := []string{"CPU", "Memory", "Net"}
	sel := 0
	ui := frame(hs)
	widgets.tabs(ui, ui.area, titles, &sel)
	expect_rows(t, screen_rows(&hs.buf), " CPU │ Memory │ Net")

	ui = frame(hs, click(16, 0)) // on "Net"
	changed := widgets.tabs(ui, ui.area, titles, &sel)
	testing.expect(t, changed)
	testing.expect_value(t, sel, 2)

	ui = frame(hs, key(.Left), key(.Left), key(.Left))
	widgets.tabs(ui, ui.area, titles, &sel)
	testing.expect_value(t, sel, 0) // clamped
}

@(private = "file")
typed :: proc(s: string) -> []input.Event {
	out := make([dynamic]input.Event, context.temp_allocator)
	for r in s { append(&out, ch(r)) }
	return out[:]
}

@(test)
widget_input_typing_and_editing :: proc(t: ^testing.T) {
	hs := harness(20, 1)
	st: widgets.Input_State
	defer widgets.input_destroy(&st)
	ui := frame(hs)
	widgets.focus(ui, &st)

	ui = frame(hs, ..typed("Salam dünya"))
	testing.expect(t, widgets.input(ui, ui.area, &st))
	testing.expect_value(t, widgets.input_text(&st), "Salam dünya")
	testing.expect_value(t, hs.cursor, widgets.Cursor{11, 0, true, .Bar, false})
	testing.expect_value(t, len(widgets.unhandled(ui)), 0) // all typed keys consumed

	// Four ← from the end land just before "ü" (one step, though two bytes),
	// so Backspace removes the "d".
	ui = frame(hs, key(.Left), key(.Left), key(.Left), key(.Left), key(.Backspace))
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "Salam ünya")

	ui = frame(hs, ch('w', {.Ctrl})) // previous word, with its trailing space
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "ünya")

	ui = frame(hs, key(.End))
	widgets.input(ui, ui.area, &st)
	ui = frame(hs, ..typed(" əğış"))
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "ünya əğış")
	ui = frame(hs, key(.Home), key(.Delete), ch('u', {.Ctrl}), ch('k', {.Ctrl}))
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "")
}

@(test)
widget_input_words_paste_submit :: proc(t: ^testing.T) {
	hs := harness(30, 1)
	st: widgets.Input_State
	defer widgets.input_destroy(&st)
	widgets.input_set(&st, "one two  three")
	ui := frame(hs)
	widgets.focus(ui, &st)

	ui = frame(hs, key(.Left, {.Ctrl}), key(.Left, {.Ctrl}))
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, st.cursor, 4) // start of "two"

	ui = frame(hs, input.Paste{"A\nB\tC\x07"}, key(.Enter))
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "one A B Ctwo  three")
	testing.expect(t, st.submitted)
	expect_rows(t, screen_rows(&hs.buf), "one A B Ctwo  three")

	widgets.input_set(&st, "")
	ui = frame(hs, input.Paste{"x\u009b2J\u0085y\x7fé"})
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "x2Jyé")
}

@(test)
widget_text_area_paste_drops_c1 :: proc(t: ^testing.T) {
	hs := harness(20, 1)
	st: widgets.Input_State
	defer widgets.input_destroy(&st)
	ui := frame(hs)
	widgets.focus(ui, &st)
	// C1 and DEL go; NBSP (C2 A0) and a lone C2 byte stay.
	ui = frame(hs, input.Paste{"x\u009b2J\u0085y\x7fé\u00a0\xc2"})
	widgets.text_area(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "x2Jyé\u00a0\xc2")
}

@(test)
widget_input_skips_zero_width_cluster :: proc(t: ^testing.T) {
	hs := harness(6, 1)
	st: widgets.Input_State
	defer widgets.input_destroy(&st)
	widgets.input_set(&st, "\u0301") // a lone combining mark, as a dead key sends it
	ui := frame(hs)
	widgets.input(ui, ui.area, &st)
	for x in 0 ..< 6 {
		testing.expectf(t, buffer.get(&hs.buf, x, 0).width > 0, "cell %d has width 0", x)
	}
}

@(test)
widget_input_not_focused_ignores_keys :: proc(t: ^testing.T) {
	hs := harness(10, 1)
	st: widgets.Input_State
	defer widgets.input_destroy(&st)
	ui := frame(hs, ch('q'))
	widgets.input(ui, ui.area, &st, {placeholder = "search…"})
	testing.expect_value(t, widgets.input_text(&st), "")
	testing.expect_value(t, len(widgets.unhandled(ui)), 1)
	testing.expect(t, !hs.cursor.visible)
	expect_rows(t, screen_rows(&hs.buf), "search…")
}

@(test)
widget_input_scrolls_wide_text_and_mask :: proc(t: ^testing.T) {
	hs := harness(5, 1)
	st: widgets.Input_State
	defer widgets.input_destroy(&st)
	widgets.input_set(&st, "世界abc") // 7 cells
	ui := frame(hs)
	widgets.focus(ui, &st)
	ui = frame(hs)
	widgets.input(ui, ui.area, &st)
	// Caret after 7 cells in a 5-cell field: scroll 3, the cut 界 is not drawn.
	testing.expect_value(t, st.scroll, 3)
	expect_rows(t, screen_rows(&hs.buf), " abc")
	testing.expect_value(t, hs.cursor.x, 4)

	ui = frame(hs, key(.Home))
	widgets.input(ui, ui.area, &st)
	expect_rows(t, screen_rows(&hs.buf), "世界a")

	ui = frame(hs)
	widgets.input(ui, ui.area, &st, {mask = "•"})
	expect_rows(t, screen_rows(&hs.buf), "•••••")
}

@(test)
widget_input_click_places_cursor :: proc(t: ^testing.T) {
	hs := harness(20, 1)
	st: widgets.Input_State
	defer widgets.input_destroy(&st)
	widgets.input_set(&st, "hello")
	ui := frame(hs, click(2, 0))
	widgets.input(ui, ui.area, &st)
	testing.expect(t, widgets.focused(ui, &st))
	testing.expect_value(t, st.cursor, 2)
	ui = frame(hs, click(15, 0))
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, st.cursor, 5)
}

@(test)
widget_input_selection_keys :: proc(t: ^testing.T) {
	hs := harness(20, 1)
	st: widgets.Input_State
	defer widgets.input_destroy(&st)
	widgets.input_set(&st, "salam dünya")
	ui := frame(hs)
	widgets.focus(ui, &st)

	// Shift+Ctrl+← twice from the end selects both words, Shift+→ gives one back.
	ui = frame(hs, key(.Left, {.Ctrl, .Shift}), key(.Right, {.Shift}))
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_selection(&st), "ünya")
	expect_style(t, &hs.buf, widgets.DEFAULT_THEME.selected, `
		       ####
	`)

	// Typing replaces it; ← without Shift collapses a selection to its start.
	ui = frame(hs, ch('X'), key(.Home, {.Shift}))
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "salam dX")
	testing.expect_value(t, widgets.input_selection(&st), "salam dX")
	ui = frame(hs, key(.Left), key(.Right, {.Shift}), key(.Backspace))
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "alam dX")
	testing.expect_value(t, st.cursor, 0)

	// Esc drops a selection, and is left to the app when there is none.
	ui = frame(hs, key(.End, {.Shift}), key(.Esc), key(.Esc))
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_selection(&st), "")
	testing.expect_value(t, len(widgets.unhandled(ui)), 1)
}

@(test)
widget_input_undo_redo :: proc(t: ^testing.T) {
	hs := harness(20, 1)
	st: widgets.Input_State
	defer widgets.input_destroy(&st)
	ui := frame(hs)
	widgets.focus(ui, &st)

	// A word and the spaces after it are one step; the Backspaces another.
	ui = frame(hs, ..typed("bir iki"))
	widgets.input(ui, ui.area, &st)
	ui = frame(hs, key(.Backspace), key(.Backspace))
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "bir i")

	undo := ch('_', {.Ctrl})
	ui = frame(hs, undo)
	testing.expect(t, widgets.input(ui, ui.area, &st))
	testing.expect_value(t, widgets.input_text(&st), "bir iki")
	ui = frame(hs, undo)
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "bir ")
	ui = frame(hs, ch('z', {.Ctrl}))
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "")
	ui = frame(hs, undo) // nothing left: no change, and the key goes to the app
	testing.expect(t, !widgets.input(ui, ui.area, &st))
	testing.expect_value(t, len(widgets.unhandled(ui)), 1)

	ui = frame(hs, ch('y', {.Ctrl}), ch('z', {.Ctrl, .Shift}))
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "bir iki")
	testing.expect_value(t, st.cursor, 7)

	// A new edit drops what could be redone.
	ui = frame(hs, undo, ch('!'), ch('y', {.Ctrl}))
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "bir !")

	// A move ends the step being typed.
	ui = frame(hs, key(.Home), ch('A'), key(.End), ch('B'), undo)
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "Abir !")
}

@(test)
widget_input_clipboard :: proc(t: ^testing.T) {
	hs := harness(20, 1)
	defer delete(hs.mem.clipboard)
	st: widgets.Input_State
	defer widgets.input_destroy(&st)
	widgets.input_set(&st, "Gəncə Şəki")
	ui := frame(hs)
	widgets.focus(ui, &st)

	// Nothing selected: Ctrl+C and Ctrl+V go to the app.
	ui = frame(hs, ch('c', {.Ctrl}), ch('v', {.Ctrl}))
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, len(widgets.unhandled(ui)), 2)
	testing.expect(t, !hs.mem.copied)

	ui = frame(hs, key(.Left, {.Ctrl, .Shift}), ch('x', {.Ctrl}))
	testing.expect(t, widgets.input(ui, ui.area, &st))
	testing.expect_value(t, widgets.input_text(&st), "Gəncə ")
	testing.expect_value(t, widgets.clipboard_text(ui), "Şəki")
	testing.expect(t, hs.mem.copied)

	ui = frame(hs, key(.Home), ch('v', {.Ctrl}), ch(' '))
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "Şəki Gəncə ")

	// A password field never lets its text out.
	hs.mem.copied = false
	widgets.input_select_all(&st)
	ui = frame(hs, ch('c', {.Ctrl}))
	widgets.input(ui, ui.area, &st, {mask = "•"})
	testing.expect(t, !hs.mem.copied)
	testing.expect_value(t, widgets.clipboard_text(ui), "Şəki")
}

@(test)
widget_input_mouse_selection :: proc(t: ^testing.T) {
	hs := harness(20, 1)
	st: widgets.Input_State
	defer widgets.input_destroy(&st)
	widgets.input_set(&st, "one two three")

	drag :: proc(x, y: int) -> input.Event {
		return input.Mouse{kind = .Drag, button = .Left, x = x, y = y}
	}
	ui := frame(hs, click(1, 0), drag(6, 0), drag(30, 3)) // past the end, off the field
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_selection(&st), "ne two three")
	ui = frame(hs, click(30, 3, .Release), drag(2, 0)) // released: no more dragging
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_selection(&st), "ne two three")

	double := input.Mouse{kind = .Press, button = .Left, x = 5, y = 0, clicks = 2}
	ui = frame(hs, double)
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_selection(&st), "two")

	shift_click := input.Mouse{kind = .Press, button = .Left, x = 11, y = 0, clicks = 1, mods = {.Shift}}
	ui = frame(hs, shift_click)
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_selection(&st), "two thr")

	triple := input.Mouse{kind = .Press, button = .Left, x = 5, y = 0, clicks = 3}
	ui = frame(hs, triple)
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_selection(&st), "one two three")

	// In a masked field a double click selects everything, not a word.
	ui = frame(hs, click(0, 0), double)
	widgets.input(ui, ui.area, &st, {mask = "•"})
	testing.expect_value(t, widgets.input_selection(&st), "one two three")
}

@(test)
widget_text_area_selection :: proc(t: ^testing.T) {
	hs := harness(10, 3)
	st: widgets.Input_State
	defer widgets.input_destroy(&st)
	widgets.input_set(&st, "ab\ncd\nef")
	ui := frame(hs)
	widgets.focus(ui, &st)

	// From the end of "ab" down two rows: the line breaks show as a cell.
	ui = frame(hs, key(.Up), key(.Up), key(.Down, {.Shift}))
	widgets.text_area(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_selection(&st), "\ncd")
	expect_style(t, &hs.buf, widgets.DEFAULT_THEME.selected, `
		  #
		##
	`)

	ui = frame(hs, key(.Enter))
	widgets.text_area(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "ab\n\nef")
	ui = frame(hs, ch('_', {.Ctrl}))
	widgets.text_area(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "ab\ncd\nef")

	triple := input.Mouse{kind = .Press, button = .Left, x = 1, y = 2, clicks = 3}
	ui = frame(hs, triple)
	widgets.text_area(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_selection(&st), "ef")
}

@(test)
widget_graph_braille :: proc(t: ^testing.T) {
	hs := harness(2, 1)
	ui := frame(hs)
	// 4 samples in 2 cells; heights 1..4 dots out of 4.
	widgets.graph(ui, ui.area, {1, 2, 3, 4}, {max_value = 4})
	// cell 0: left 1 dot (0x40), right 2 dots (0x80|0x20) -> U+28E0
	// cell 1: left 3 dots (0x40|0x04|0x02), right 4 (0x80|0x20|0x10|0x08) -> U+28FE
	expect_rows(t, screen_rows(&hs.buf), "⣠⣾")

	ui = frame(hs)
	widgets.graph(ui, ui.area, {4}, {max_value = 4, downward = true})
	expect_rows(t, screen_rows(&hs.buf), " \u28b8") // the newest sample fills the very last dot column
}

@(test)
style_gradient_stops :: proc(t: ^testing.T) {
	stops := []style.Rgb{{0, 0, 0}, {200, 100, 0}, {200, 200, 200}}
	testing.expect_value(t, style.gradient(stops, 0), style.Color(style.Rgb{0, 0, 0}))
	testing.expect_value(t, style.gradient(stops, 0.25), style.Color(style.Rgb{100, 50, 0}))
	testing.expect_value(t, style.gradient(stops, 1), style.Color(style.Rgb{200, 200, 200}))
	testing.expect_value(t, style.gradient(stops, 7), style.Color(style.Rgb{200, 200, 200}))
	testing.expect_value(t, style.hex(0xff8800), style.Rgb{255, 136, 0})
}

@(test)
widget_checkbox :: proc(t: ^testing.T) {
	hs := harness(20, 1)
	on := false
	ui := frame(hs)
	testing.expect(t, !widgets.checkbox(ui, ui.area, "Wi-Fi", &on))
	expect_rows(t, screen_rows(&hs.buf), "[ ] Wi-Fi")

	// Keys do nothing until it has focus; a click toggles and focuses.
	ui = frame(hs, ch(' '))
	testing.expect(t, !widgets.checkbox(ui, ui.area, "Wi-Fi", &on))
	ui = frame(hs, click(2, 0))
	testing.expect(t, widgets.checkbox(ui, ui.area, "Wi-Fi", &on))
	testing.expect(t, on)
	testing.expect(t, widgets.focused(ui, &on))
	expect_rows(t, screen_rows(&hs.buf), "[✓] Wi-Fi")

	ui = frame(hs, ch(' '), key(.Enter), key(.Enter))
	testing.expect(t, widgets.checkbox(ui, ui.area, "Wi-Fi", &on))
	testing.expect(t, !on) // three toggles
	testing.expect_value(t, len(widgets.unhandled(ui)), 0)
}

@(test)
widget_toggle :: proc(t: ^testing.T) {
	hs := harness(20, 1)
	on := true
	ui := frame(hs)
	widgets.toggle(ui, ui.area, "Dark mode", &on)
	expect_rows(t, screen_rows(&hs.buf), "━━● Dark mode")
	ui = frame(hs, click(0, 0))
	testing.expect(t, widgets.toggle(ui, ui.area, "Dark mode", &on))
	expect_rows(t, screen_rows(&hs.buf), "●━━ Dark mode")
}

@(test)
widget_radio :: proc(t: ^testing.T) {
	hs := harness(20, 4)
	options := []string{"Bakı", "Gəncə", "Şəki"}
	sel := 0
	ui := frame(hs)
	widgets.radio(ui, ui.area, options, &sel)
	expect_screen(t, &hs.buf, `
		◉ Bakı
		○ Gəncə
		○ Şəki
	`)

	ui = frame(hs, click(3, 2))
	testing.expect(t, widgets.radio(ui, ui.area, options, &sel))
	testing.expect_value(t, sel, 2)
	testing.expect(t, widgets.focused(ui, &sel))

	ui = frame(hs, click(3, 3)) // below the options: focuses, keeps the choice
	testing.expect(t, !widgets.radio(ui, ui.area, options, &sel))

	ui = frame(hs, key(.Down), key(.Up), key(.Up), ch('k'), ch('k'))
	widgets.radio(ui, ui.area, options, &sel)
	testing.expect_value(t, sel, 0) // clamped
	ui = frame(hs, key(.End))
	widgets.radio(ui, ui.area, options, &sel)
	testing.expect_value(t, sel, 2)
}

@(test)
widget_button :: proc(t: ^testing.T) {
	hs := harness(12, 3)
	ok: widgets.Button_State
	ui := frame(hs)
	testing.expect(t, !widgets.button(ui, ui.area, "OK", &ok))
	expect_rows(t, screen_rows(&hs.buf), "", "     OK", "")

	// Presses on release over the button, not on the press.
	ui = frame(hs, click(5, 1))
	testing.expect(t, !widgets.button(ui, ui.area, "OK", &ok))
	testing.expect(t, widgets.focused(ui, &ok))
	expect_style(t, &hs.buf, {bg = ui.theme.button_pressed.bg}, `
		############
		############
		############
	`)
	ui = frame(hs, click(6, 1, .Release))
	testing.expect(t, widgets.button(ui, ui.area, "OK", &ok))
	testing.expect(t, ok.pressed)

	// Dragging off before releasing cancels.
	ui = frame(hs, click(5, 1), click(30, 1, .Drag), click(30, 1, .Release))
	testing.expect(t, !widgets.button(ui, ui.area, "OK", &ok))
	testing.expect_value(t, len(widgets.unhandled(ui)), 0)

	// Keys while focused.
	ui = frame(hs, key(.Enter))
	testing.expect(t, widgets.button(ui, ui.area, "OK", &ok))
	ui = frame(hs, ch(' '))
	testing.expect(t, widgets.button(ui, ui.area, "OK", &ok))
	ui = frame(hs, ch('x'))
	testing.expect(t, !widgets.button(ui, ui.area, "OK", &ok))
}

@(test)
widget_hover :: proc(t: ^testing.T) {
	hs := harness(12, 4)
	a, b: widgets.Button_State
	top, bottom := widgets.Rect{0, 0, 12, 2}, widgets.Rect{0, 2, 12, 2}
	draw :: proc(ui: ^widgets.Ui, a, b: ^widgets.Button_State, top, bottom: widgets.Rect) {
		widgets.button(ui, top, "A", a)
		widgets.button(ui, bottom, "B", b)
	}
	hover := widgets.DEFAULT_THEME.hover

	// A terminal that only reports clicks leaves no hover behind one.
	ui := frame(hs, input.Mouse{kind = .Scroll, button = .Wheel_Down, x = 3, y = 0})
	draw(ui, &a, &b, top, bottom)
	testing.expect(t, !widgets.hovered(ui, &a))

	// The button under the pointer is drawn in theme.hover and stays so
	// on frames with no events.
	ui = frame(hs, move(3, 0))
	draw(ui, &a, &b, top, bottom)
	testing.expect(t, widgets.hovered(ui, &a))
	testing.expect(t, !widgets.hovered(ui, &b))
	widgets.end(ui)
	ui = frame(hs)
	testing.expect(t, widgets.hovered(ui, &a)) // from the last frame, before it is drawn
	draw(ui, &a, &b, top, bottom)
	expect_style(t, &hs.buf, {fg = hover.fg}, `
		############
		############
	`)
	widgets.end(ui)

	// Moving on moves the hover; a widget asked before it is drawn this
	// frame is no longer hovered once it is.
	ui = frame(hs, move(3, 3))
	draw(ui, &a, &b, top, bottom)
	testing.expect(t, !widgets.hovered(ui, &a))
	testing.expect(t, widgets.hovered(ui, &b))
	widgets.end(ui)

	// A widget that is not drawn any more is not hovered.
	ui = frame(hs)
	widgets.button(ui, top, "A", &a)
	widgets.end(ui)
	testing.expect(t, !widgets.hovered(ui, &b))

	// Focus and a held press show over the hover.
	ui = frame(hs, move(3, 0), click(3, 0))
	draw(ui, &a, &b, top, bottom)
	testing.expect(t, widgets.hovered(ui, &a))
	testing.expect_value(t, buffer.get(&hs.buf, 0, 0).bg, ui.theme.button_pressed.bg)
	// While it is dragged, nothing else is hovered.
	ui = frame(hs, click(3, 3, .Drag))
	draw(ui, &a, &b, top, bottom)
	testing.expect(t, !widgets.hovered(ui, &a))
	testing.expect(t, !widgets.hovered(ui, &b))
	ui = frame(hs, click(3, 3, .Release))
	draw(ui, &a, &b, top, bottom)
	testing.expect(t, widgets.hovered(ui, &b))

	// Losing the terminal's focus clears it, until the mouse is seen again.
	ui = frame(hs, input.Focus{gained = false})
	draw(ui, &a, &b, top, bottom)
	testing.expect(t, !widgets.hovered(ui, &b))
	ui = frame(hs, input.Focus{gained = true})
	draw(ui, &a, &b, top, bottom)
	testing.expect(t, !widgets.hovered(ui, &b))
	ui = frame(hs, move(3, 3))
	draw(ui, &a, &b, top, bottom)
	testing.expect(t, widgets.hovered(ui, &b))
	widgets.end(ui)

	// Outside the clip (scrolled out of a scroll view) nothing is hovered.
	ui = frame(hs)
	clip := buffer.set_clip(&hs.buf, top)
	draw(ui, &a, &b, top, bottom)
	buffer.set_clip(&hs.buf, clip)
	testing.expect(t, !widgets.hovered(ui, &b))
	widgets.end(ui)

	// Under a modal the widgets behind it are not hovered; the ones in it are.
	open := true
	ui = frame(hs)
	draw(ui, &a, &b, top, bottom)
	widgets.modal(ui, bottom, &open)
	widgets.end(ui)
	ui = frame(hs)
	draw(ui, &a, &b, top, bottom)
	testing.expect(t, !widgets.hovered(ui, &b))
	widgets.modal(ui, bottom, &open)
	inside: widgets.Button_State
	widgets.button(ui, bottom, "C", &inside)
	testing.expect(t, widgets.hovered(ui, &inside))
	widgets.end(ui)

	// Nor under a toast.
	open = false
	ui = frame(hs, move(9, 1))
	draw(ui, &a, &b, top, bottom)
	testing.expect(t, widgets.hovered(ui, &a))
	widgets.toast(ui, "Hi")
	widgets.end(ui)
	ui = frame(hs)
	draw(ui, &a, &b, top, bottom)
	testing.expect(t, !widgets.hovered(ui, &a))
}

@(test)
widget_hover_rows_tabs_choices :: proc(t: ^testing.T) {
	hs := harness(12, 4)
	hover := style.Style{fg = widgets.DEFAULT_THEME.hover.fg}
	items := []string{"Bakı", "Gəncə", "Şəki", "Quba", "Şuşa", "Lənkəran"}

	// List: the row under the pointer, counted from the scroll offset; the
	// selected row keeps its own style.
	ls := widgets.List_State{offset = 1, selected = 1}
	ui := frame(hs, move(2, 2))
	widgets.list(ui, ui.area, items, &ls)
	testing.expect(t, widgets.hovered(ui, &ls))
	expect_style(t, &hs.buf, hover, `


		############
	`)
	ui = frame(hs, move(2, 0))
	widgets.list(ui, ui.area, items, &ls)
	expect_style(t, &hs.buf, hover, "")

	// Table: the header is not a row.
	ts: widgets.Table_State
	cols := []widgets.Column{{title = "City", width = layout.fill()}}
	rows := [][]string{{"Bakı"}, {"Gəncə"}, {"Şəki"}}
	ui = frame(hs, move(2, 0))
	widgets.table(ui, ui.area, cols, rows, &ts)
	testing.expect(t, !widgets.hovered(ui, &ts))
	ui = frame(hs, move(2, 2))
	widgets.table(ui, ui.area, cols, rows, &ts)
	expect_style(t, &hs.buf, {fg = hover.fg, sub = {.Bold}}, `


		############
	`)
	// Past the last row there is nothing to light up.
	ui = frame(hs, move(2, 3))
	widgets.table(ui, ui.area, cols[:], rows[:1], &ts)
	expect_style(t, &hs.buf, {fg = hover.fg, sub = {.Bold}}, "")

	// Tabs: the title under the pointer, not the selected one or a separator.
	tab := 0
	ui = frame(hs, move(5, 0))
	widgets.tabs(ui, ui.area, {"A", "BC", "D"}, &tab)
	expect_screen(t, &hs.buf, " A │ BC │ D")
	expect_style(t, &hs.buf, {fg = hover.fg, sub = {.Bold}}, "    ####")
	ui = frame(hs, move(3, 0))
	widgets.tabs(ui, ui.area, {"A", "BC", "D"}, &tab)
	expect_style(t, &hs.buf, {fg = hover.fg, sub = {.Bold}}, "")

	// Checkbox, and the radio row under the pointer.
	on: bool
	ui = frame(hs, move(8, 0))
	widgets.checkbox(ui, {0, 0, 12, 1}, "Wrap", &on)
	testing.expect_value(t, buffer.get(&hs.buf, 4, 0).fg, hover.fg)
	choice := 0
	ui = frame(hs, move(8, 1))
	widgets.radio(ui, ui.area, {"One", "Two", "Three"}, &choice)
	testing.expect_value(t, buffer.get(&hs.buf, 2, 1).fg, hover.fg)
	testing.expect(t, buffer.get(&hs.buf, 2, 2).fg != hover.fg)

	// A select's field, like a button.
	ss: widgets.Select_State
	ui = frame(hs, move(8, 0))
	widgets.select(ui, {0, 0, 12, 1}, items, &ss)
	testing.expect_value(t, buffer.get(&hs.buf, 1, 0).fg, hover.fg)
}

@(test)
widget_modal :: proc(t: ^testing.T) {
	hs := harness(30, 10)
	items := []string{"Bakı", "Gəncə", "Şəki"}
	list: widgets.List_State
	area := widgets.Rect{10, 3, 12, 4}
	open := true

	// The frame it opens: the list (drawn before it) still gets its keys.
	ui := frame(hs)
	widgets.focus(ui, &list)
	ui = frame(hs, key(.Down))
	widgets.list(ui, ui.area, items, &list)
	inner := widgets.modal(ui, area, &open, "Hi")
	testing.expect_value(t, list.selected, 1)
	testing.expect_value(t, inner, widgets.Rect{11, 4, 10, 2})

	// While open, widgets under it see nothing; clicks inside don't close it.
	ui = frame(hs, key(.Down), click(12, 5))
	widgets.list(ui, ui.area, items, &list)
	widgets.modal(ui, area, &open, "Hi")
	testing.expect_value(t, list.selected, 1)
	testing.expect(t, open)
	testing.expect_value(t, len(widgets.unhandled(ui)), 2) // handed back, unused

	ui = frame(hs, click(0, 0))
	widgets.modal(ui, area, &open, "Hi")
	testing.expect(t, !open)
	open = true
	ui = frame(hs, key(.Esc))
	widgets.modal(ui, area, &open, "Hi")
	testing.expect(t, !open)

	// The very next frame after closing, widgets get events again.
	ui = frame(hs, key(.Down))
	widgets.list(ui, ui.area, items, &list)
	testing.expect_value(t, list.selected, 2)
}

@(private = "file")
scroll_lines :: proc(ui: ^widgets.Ui, view: ^widgets.View_State, list: ^widgets.List_State) {
	c := widgets.scroll_view(ui, {0, 0, 8, 4}, view, 0, 10)
	widgets.label(ui, c, "0\n1\n2\n3\n4\n5\n6\n7\n8\n9")
	widgets.list(ui, {c.x + 2, c.y + 5, 5, 2}, {"a", "b"}, list)
	widgets.scroll_view_end(ui, view)
}

@(test)
widget_scroll_view :: proc(t: ^testing.T) {
	hs := harness(8, 8)
	view: widgets.View_State
	list: widgets.List_State

	// 10 lines in a 4-line viewport; the list (content rows 5-6) is below it,
	// so it is clipped and a click where it would be doesn't reach it.
	ui := frame(hs, click(3, 6))
	scroll_lines(ui, &view, &list)
	expect_screen(t, &hs.buf, `
		0      ┃
		1      │
		2      │
		3      │
	`)
	testing.expect_value(t, hs.buf.clip, hs.buf.area)
	testing.expect(t, !widgets.focused(ui, &list))
	testing.expect_value(t, len(widgets.unhandled(ui)), 1)

	ui = frame(hs, wheel(1, 1, true))
	scroll_lines(ui, &view, &list)
	testing.expect_value(t, view.y, 3)
	expect_screen(t, &hs.buf, `
		3      │
		4      │
		5 › a  ┃
		6   b  │
	`)

	// Now on screen, the list takes the click and the focus.
	ui = frame(hs, click(3, 3))
	scroll_lines(ui, &view, &list)
	testing.expect_value(t, list.selected, 1)
	testing.expect(t, widgets.focused(ui, &list))

	// A click on the view's own content focuses it; then keys scroll it.
	ui = frame(hs, click(0, 0))
	scroll_lines(ui, &view, &list)
	testing.expect(t, widgets.focused(ui, &view))
	ui = frame(hs, key(.End))
	scroll_lines(ui, &view, &list)
	expect_screen(t, &hs.buf, `
		6 › b  │
		7      │
		8      │
		9      ┃
	`)
}

@(test)
widget_scroll_view_sideways :: proc(t: ^testing.T) {
	hs := harness(4, 3)
	view: widgets.View_State
	draw :: proc(ui: ^widgets.Ui, view: ^widgets.View_State) {
		c := widgets.scroll_view(ui, ui.area, view, 10, 0)
		widgets.label(ui, c, "abcdefghij", wrap = .Clip)
		widgets.scroll_view_end(ui, view)
	}
	widgets.focus(frame(hs), &view)
	ui := frame(hs, key(.Right))
	draw(ui, &view)
	expect_screen(t, &hs.buf, `
		bcde

		─━──
	`)

	ui = frame(hs, input.Mouse{kind = .Scroll, button = .Wheel_Down, x = 0, y = 0, mods = {.Shift}})
	draw(ui, &view)
	testing.expect_value(t, view.x, 4)
	expect_screen(t, &hs.buf, `
		efgh

		──━─
	`)
}

@(test)
widget_text_area_wraps_and_moves_by_row :: proc(t: ^testing.T) {
	hs := harness(8, 4)
	st: widgets.Input_State
	defer widgets.input_destroy(&st)
	widgets.input_set(&st, "bir iki üç dörd beş")
	ui := frame(hs)
	widgets.focus(ui, &st)
	widgets.text_area(ui, ui.area, &st)
	// 7 columns of text, the 8th kept for the caret.
	expect_rows(t, screen_rows(&hs.buf), "bir iki", "üç dörd", "beş", "")
	testing.expect_value(t, hs.cursor, widgets.Cursor{3, 2, true, .Bar, false})

	// ↑ keeps the column, across rows of different byte lengths.
	ui = frame(hs, key(.Up))
	widgets.text_area(ui, ui.area, &st)
	testing.expect_value(t, st.cursor, len("bir iki üç "))
	ui = frame(hs, key(.Up), ch('X'))
	widgets.text_area(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "birX iki üç dörd beş")

	// A click on the end of a wrapped row stays on that row.
	ui = frame(hs, click(7, 1))
	widgets.text_area(ui, ui.area, &st)
	testing.expect_value(t, hs.cursor.y, 1)
}

@(test)
widget_text_area_lines_paste_scroll :: proc(t: ^testing.T) {
	hs := harness(10, 3)
	st: widgets.Input_State
	defer widgets.input_destroy(&st)
	ui := frame(hs)
	widgets.focus(ui, &st)

	ui = frame(hs, ch('a'), key(.Enter), ch('b'), key(.Home), key(.Backspace))
	changed := widgets.text_area(ui, ui.area, &st)
	testing.expect(t, changed)
	testing.expect_value(t, widgets.input_text(&st), "ab")
	testing.expect(t, !st.submitted)

	ui = frame(hs, key(.End), input.Paste{"\r\n1\r2\n3\t!\n4\x07\n5"})
	widgets.text_area(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "ab\n1\n2\n3    !\n4\n5")
	// The caret's row is scrolled into view.
	expect_rows(t, screen_rows(&hs.buf), "3    !", "4", "5")
	testing.expect_value(t, hs.cursor, widgets.Cursor{1, 2, true, .Bar, false})

	ui = frame(hs, key(.Home, {.Ctrl}))
	widgets.text_area(ui, ui.area, &st, {scrollbar = true})
	expect_rows(t, screen_rows(&hs.buf), "ab       ┃", "1        │", "2        │")

	// Ctrl+K at a line's end joins the next line.
	ui = frame(hs, key(.End), ch('k', {.Ctrl}))
	widgets.text_area(ui, ui.area, &st)
	testing.expect_value(t, widgets.input_text(&st), "ab1\n2\n3    !\n4\n5")
}

@(test)
widget_text_area_placeholder_unfocused :: proc(t: ^testing.T) {
	hs := harness(10, 2)
	st: widgets.Input_State
	ui := frame(hs, ch('x'))
	widgets.text_area(ui, ui.area, &st, {placeholder = "Not yaz…"})
	expect_rows(t, screen_rows(&hs.buf), "Not yaz…", "")
	testing.expect_value(t, len(st.text), 0)
	testing.expect(t, !hs.cursor.visible)
}

@(test)
widget_spinner_frame_from_elapsed_time :: proc(t: ^testing.T) {
	hs := harness(20, 1)
	ms :: time.Millisecond
	ui := frame(hs)
	widgets.spinner(ui, ui.area, 0, "Loading [b]pkgs[/]")
	expect_rows(t, screen_rows(&hs.buf), "⠋ Loading pkgs")
	testing.expect(t, style.Modifier.Bold in buffer.get(&hs.buf, 10, 0).modifiers)

	// Dots: 80 ms a frame, 10 frames, wrapping around.
	ui = frame(hs)
	widgets.spinner(ui, ui.area, 250 * ms)
	expect_rows(t, screen_rows(&hs.buf), "⠸")
	ui = frame(hs)
	widgets.spinner(ui, ui.area, 810 * ms)
	expect_rows(t, screen_rows(&hs.buf), "⠋")

	// Other kinds and a custom interval; a negative time is frame 0.
	ui = frame(hs)
	widgets.spinner(ui, ui.area, 2 * time.Second, "", {kind = .Line, interval = time.Second})
	expect_rows(t, screen_rows(&hs.buf), "|")
	ui = frame(hs)
	widgets.spinner(ui, ui.area, -time.Second, "", {kind = .Arc})
	expect_rows(t, screen_rows(&hs.buf), "◜")
	testing.expect_value(t, buffer.get(&hs.buf, 0, 0).fg, ui.theme.accent.fg)
}

@(test)
widget_spinner_label_clipped :: proc(t: ^testing.T) {
	hs := harness(8, 1)
	ui := frame(hs)
	widgets.spinner(ui, ui.area, 0, "Downloading")
	expect_rows(t, screen_rows(&hs.buf), "⠋ Downl…")
	ui = frame(hs)
	widgets.spinner(ui, {0, 0, 2, 1}, 0, "hidden")
	expect_rows(t, screen_rows(&hs.buf), "⠋")
}

@(test)
widget_select :: proc(t: ^testing.T) {
	hs := harness(14, 8)
	items := []string{"Bakı", "Gəncə", "Şəki"}
	sel: widgets.Select_State
	area := widgets.Rect{2, 1, 10, 1}

	ui := frame(hs)
	widgets.focus(ui, &sel)
	testing.expect(t, !widgets.select(ui, area, items, &sel))
	widgets.end(ui)
	expect_rows(t, screen_rows(&hs.buf), "", "   Bakı   ▾", "")

	// Enter opens it; the options are drawn by `end`, under the field.
	ui = frame(hs, key(.Enter))
	testing.expect(t, !widgets.select(ui, area, items, &sel))
	widgets.end(ui)
	testing.expect(t, sel.open)
	expect_rows(t, screen_rows(&hs.buf),
		"",
		"   Bakı   ▴",
		"  ╭────────╮",
		"  │› Bakı  │",
		"  │  Gəncə │",
		"  │  Şəki  │",
		"  ╰────────╯",
		"")

	// While open it takes every event, from widgets before and after it.
	list: widgets.List_State
	ui = frame(hs, key(.Down), ch('q'))
	widgets.list(ui, {0, 7, 14, 1}, items, &list)
	testing.expect(t, !widgets.select(ui, area, items, &sel))
	testing.expect_value(t, sel.highlight, 1)
	testing.expect_value(t, len(widgets.unhandled(ui)), 0)
	ui = frame(hs, key(.Enter))
	testing.expect(t, widgets.select(ui, area, items, &sel))
	testing.expect_value(t, sel.selected, 1)
	testing.expect(t, !sel.open)

	// Esc closes without picking; so does a click outside.
	ui = frame(hs, key(.Enter))
	widgets.select(ui, area, items, &sel)
	ui = frame(hs, key(.Down), key(.Esc))
	testing.expect(t, !widgets.select(ui, area, items, &sel))
	testing.expect(t, !sel.open)
	ui = frame(hs, click(3, 1))
	widgets.select(ui, area, items, &sel)
	testing.expect(t, sel.open)
	ui = frame(hs, click(0, 0))
	testing.expect(t, !widgets.select(ui, area, items, &sel))
	testing.expect(t, !sel.open)

	// A click on an option picks it.
	ui = frame(hs, click(3, 1))
	widgets.select(ui, area, items, &sel)
	ui = frame(hs, click(5, 5))
	testing.expect(t, widgets.select(ui, area, items, &sel))
	testing.expect_value(t, sel.selected, 2)
}

@(test)
widget_select_overlay_scrollbar :: proc(t: ^testing.T) {
	hs := harness(14, 6)
	items := []string{"1", "2", "3", "4", "5", "6"}
	sel: widgets.Select_State
	area := widgets.Rect{2, 0, 10, 1}
	opts := widgets.Select_Options{max_rows = 3}

	ui := frame(hs)
	widgets.focus(ui, &sel)
	ui = frame(hs, key(.Enter))
	widgets.select(ui, area, items, &sel, opts)
	widgets.end(ui)
	expect_screen(t, &hs.buf, `
		   1      ▴
		  ╭────────╮
		  │› 1    ┃│
		  │  2    ││
		  │  3    ││
		  ╰────────╯
	`)

	// The thumb follows the options as they scroll.
	ui = frame(hs, key(.End))
	widgets.select(ui, area, items, &sel, opts)
	widgets.end(ui)
	testing.expect_value(t, sel.offset, 3)
	expect_screen(t, &hs.buf, `
		   1      ▴
		  ╭────────╮
		  │  4    ││
		  │  5    ││
		  │› 6    ┃│
		  ╰────────╯
	`)

	// The overlay's scrollbar only draws: a press on it grabs nothing.
	ui = frame(hs, click(10, 2))
	widgets.select(ui, area, items, &sel, opts)
	widgets.end(ui)
	testing.expect_value(t, hs.mem.active, nil)
}

@(test)
widget_select_opens_above_and_inside_a_modal :: proc(t: ^testing.T) {
	hs := harness(14, 8)
	items := []string{"Bakı", "Gəncə", "Şəki", "Quba"}
	sel := widgets.Select_State{selected = 3}
	area := widgets.Rect{2, 6, 10, 1}
	dialog := true

	draw :: proc(ui: ^widgets.Ui, dialog: ^bool, area: widgets.Rect, items: []string, sel: ^widgets.Select_State) {
		widgets.modal(ui, ui.area, dialog)
		widgets.focus(ui, sel)
		widgets.select(ui, area, items, sel, {max_rows = 3})
		widgets.end(ui)
	}

	// No room below: the options go above, scrolled to the choice.
	ui := frame(hs, key(.Enter))
	draw(ui, &dialog, area, items, &sel)
	rows := screen_rows(&hs.buf)
	testing.expect_value(t, rows[1], "│ ╭────────╮ │")
	testing.expect_value(t, rows[4], "│ │› Quba ┃│ │")
	testing.expect_value(t, rows[5], "│ ╰────────╯ │")

	// Esc closes the options, not the dialog under them.
	ui = frame(hs, key(.Esc))
	draw(ui, &dialog, area, items, &sel)
	testing.expect(t, !sel.open)
	testing.expect(t, dialog)
}

// The tree of the tree tests: a branch with a nested branch, and leaves.
@(private = "file")
Tree_Fixture :: struct {
	src, wid:     bool,
	items:        [5]widgets.Tree_Item,
}

@(private = "file")
tree_fixture :: proc(f: ^Tree_Fixture) -> []widgets.Tree_Item {
	f.items = {
		{"src", 0, &f.src},
		{"widgets", 1, &f.wid},
		{"tree.odin", 2, nil},
		{"main.odin", 1, nil},
		{"README.md", 0, nil},
	}
	return f.items[:]
}

@(test)
widget_tree_expand_collapse_and_navigate :: proc(t: ^testing.T) {
	hs := harness(16, 5)
	fx: Tree_Fixture
	items := tree_fixture(&fx)
	st: widgets.Tree_State
	ui := frame(hs)
	widgets.focus(ui, &st)
	widgets.tree(ui, ui.area, items, &st)
	expect_screen(t, &hs.buf, `
		▸ src
		  README.md
	`)

	// → opens, → again moves to the first child, → opens that.
	ui = frame(hs, key(.Right), key(.Right), ch('l'))
	changed := widgets.tree(ui, ui.area, items, &st)
	testing.expect(t, changed)
	testing.expect(t, fx.src && fx.wid)
	testing.expect_value(t, st.selected, 1)
	expect_screen(t, &hs.buf, `
		▾ src
		  ▾ widgets
		      tree.odin
		    main.odin
		  README.md
	`)
	expect_style(t, &hs.buf, ui.theme.selected, `

		################
	`)

	// ↓ to a leaf; → on a leaf is not ours; ← goes to the parent; ← closes it.
	ui = frame(hs, key(.Down), key(.Right), key(.Left), key(.Left))
	widgets.tree(ui, ui.area, items, &st)
	testing.expect_value(t, st.selected, 1)
	testing.expect(t, !fx.wid)
	testing.expect_value(t, len(widgets.unhandled(ui)), 1)

	// Space toggles, Enter activates, End goes to the last visible row.
	ui = frame(hs, ch(' '), key(.End), key(.Enter))
	widgets.tree(ui, ui.area, items, &st)
	testing.expect(t, fx.wid)
	testing.expect_value(t, st.selected, 4)
	testing.expect(t, st.activated)

	// ← on a top-level leaf has nowhere to go.
	ui = frame(hs, key(.Left))
	widgets.tree(ui, ui.area, items, &st)
	testing.expect_value(t, len(widgets.unhandled(ui)), 1)
	testing.expect(t, !st.activated)
}

@(test)
widget_tree_selection_follows_a_closed_branch :: proc(t: ^testing.T) {
	hs := harness(16, 5)
	fx := Tree_Fixture{src = true, wid = true}
	items := tree_fixture(&fx)
	st := widgets.Tree_State{selected = 2} // tree.odin
	ui := frame(hs)
	widgets.tree(ui, ui.area, items, &st)
	testing.expect_value(t, st.selected, 2)

	fx.src = false // closed by the app: the selection moves up to "src"
	ui = frame(hs)
	widgets.tree(ui, ui.area, items, &st)
	testing.expect_value(t, st.selected, 0)

	st.selected = 99 // out of range: clamped to the last item
	ui = frame(hs)
	widgets.tree(ui, ui.area, items, &st)
	testing.expect_value(t, st.selected, 4)
}

@(test)
widget_tree_mouse :: proc(t: ^testing.T) {
	hs := harness(16, 3)
	fx := Tree_Fixture{src = true}
	items := tree_fixture(&fx)
	st: widgets.Tree_State

	ui := frame(hs, click(5, 1)) // on "widgets", not its arrow
	widgets.tree(ui, ui.area, items, &st)
	testing.expect(t, widgets.focused(ui, &st))
	testing.expect_value(t, st.selected, 1)
	testing.expect(t, !fx.wid)

	ui = frame(hs, click(2, 1)) // its arrow
	widgets.tree(ui, ui.area, items, &st)
	testing.expect(t, fx.wid)
	expect_screen(t, &hs.buf, `
		▾ src
		  ▾ widgets
		      tree.odin
	`)

	ui = frame(hs, wheel(1, 1, true))
	widgets.tree(ui, ui.area, items, &st)
	testing.expect_value(t, st.offset, 2) // 5 rows, 3 visible
	testing.expect_value(t, st.selected, 1)

	ui = frame(hs, click(0, 0)) // the arrow of "src", scrolled to row 2: "tree.odin" is a leaf
	widgets.tree(ui, ui.area, items, &st)
	testing.expect_value(t, st.selected, 2)
	testing.expect(t, fx.src)
}

@(test)
widget_tree_empty :: proc(t: ^testing.T) {
	hs := harness(10, 3)
	st := widgets.Tree_State{selected = 3, offset = 2}
	ui := frame(hs, key(.Down), key(.Enter), key(.Right))
	widgets.focus(ui, &st)
	widgets.tree(ui, ui.area, {}, &st)
	testing.expect_value(t, st.selected, 0)
	testing.expect_value(t, st.offset, 0)
	testing.expect(t, !st.activated)
}

@(test)
widget_tree_guides :: proc(t: ^testing.T) {
	hs := harness(16, 5)
	fx := Tree_Fixture{src = true, wid = true}
	items := tree_fixture(&fx)
	st: widgets.Tree_State
	ui := frame(hs)
	widgets.focus(ui, &st)
	widgets.tree(ui, ui.area, items, &st, {guides = true})
	expect_screen(t, &hs.buf, `
		▾ src
		├─▾ widgets
		│ └── tree.odin
		└── main.odin
		  README.md
	`)
	expect_style(t, &hs.buf, ui.theme.selected, `
		################
	`)

	// Rows below the view still count: "widgets" has a sibling under it.
	hs = harness(20, 2)
	st = {}
	ui = frame(hs)
	widgets.tree(ui, ui.area, items, &st, {guides = true})
	expect_screen(t, &hs.buf, `
		▾ src
		├─▾ widgets
	`)

	// Scrolled: the ancestors' lines come from rows above the view.
	st = {selected = 2, offset = 2}
	ui = frame(hs)
	widgets.tree(ui, ui.area, items, &st, {guides = true, indent = 3})
	expect_screen(t, &hs.buf, `
		│  └─── tree.odin
		└─── main.odin
	`)
}

@(test)
key_hints_drop_from_the_end :: proc(t: ^testing.T) {
	hints := []widgets.Key_Hint{{"q", "quit"}, {"/", "search"}, {"?", "help"}}

	hs := harness(30, 1)
	ui := frame(hs)
	widgets.key_hints(ui, ui.area, hints)
	expect_screen(t, &hs.buf, `
		q quit · / search · ? help
	`)
	expect_style(t, &hs.buf, ui.theme.key, `
		q        /          ?
	`)

	// "q quit · / search · ? help" is 26 cells; at 25 the last one goes.
	hs = harness(25, 1)
	ui = frame(hs)
	widgets.key_hints(ui, ui.area, hints)
	expect_screen(t, &hs.buf, `
		q quit · / search …
	`)

	hs = harness(4, 1)
	ui = frame(hs)
	widgets.key_hints(ui, ui.area, hints)
	expect_screen(t, &hs.buf, `
		…
	`)
}

@(test)
key_help_aligns_keys :: proc(t: ^testing.T) {
	hints := []widgets.Key_Hint{{"", "Moving"}, {"↑↓", "select"}, {"Ctrl+S", "save"}, {"q", "quit"}}
	hs := harness(16, 3)
	ui := frame(hs)
	widgets.key_help(ui, ui.area, hints)
	expect_screen(t, &hs.buf, `
		Moving
		    ↑↓  select
		Ctrl+S  save
	`)
}

@(test)
widget_log_view_follows_the_tail :: proc(t: ^testing.T) {
	hs := harness(20, 3)
	st: widgets.Log_State
	defer widgets.log_destroy(&st)
	widgets.log_append(&st, "1\n2\n3\n")
	widgets.log_appendf(&st, "%d", 4)
	widgets.log_append(&st, "5\r\n")
	testing.expect_value(t, widgets.log_len(&st), 5)

	ui := frame(hs)
	widgets.log_view(ui, ui.area, &st)
	expect_rows(t, screen_rows(&hs.buf), "3", "4", "5")

	widgets.log_append(&st, "6")
	ui = frame(hs)
	widgets.log_view(ui, ui.area, &st)
	expect_rows(t, screen_rows(&hs.buf), "4", "5", "6")
}

@(test)
widget_log_view_drops_the_oldest_lines :: proc(t: ^testing.T) {
	st := widgets.Log_State{max_lines = 3}
	defer widgets.log_destroy(&st)
	for i in 1 ..= 7 {
		widgets.log_appendf(&st, "line %d", i)
	}
	testing.expect_value(t, widgets.log_len(&st), 3)
	testing.expect_value(t, widgets.log_line(&st, 0), "line 5")
	testing.expect_value(t, widgets.log_line(&st, 2), "line 7")

	widgets.log_clear(&st)
	testing.expect_value(t, widgets.log_len(&st), 0)
	widgets.log_append(&st, "again")
	testing.expect_value(t, widgets.log_line(&st, 0), "again")
}

@(test)
widget_log_view_scrolling_up_holds_the_view :: proc(t: ^testing.T) {
	hs := harness(20, 3)
	st: widgets.Log_State
	defer widgets.log_destroy(&st)
	widgets.log_append(&st, "1\n2\n3\n4\n5")

	// Not following once scrolled up; new lines don't move the view and
	// are counted in the note on the bottom row.
	widgets.focus(frame(hs), &st)
	ui := frame(hs, key(.Up))
	widgets.log_view(ui, ui.area, &st)
	testing.expect(t, st.paused)
	expect_rows(t, screen_rows(&hs.buf), "2", "3", "4")

	widgets.log_append(&st, "6\n7")
	ui = frame(hs)
	widgets.log_view(ui, ui.area, &st)
	expect_screen(t, &hs.buf, `
		2
		3
		4     ↓ 2 new lines
	`)

	// End follows again.
	ui = frame(hs, key(.End))
	widgets.log_view(ui, ui.area, &st)
	testing.expect(t, !st.paused)
	testing.expect_value(t, st.unseen, 0)
	expect_rows(t, screen_rows(&hs.buf), "5", "6", "7")

	// k / Home / the wheel scroll up, j and wheel back to the bottom follow.
	ui = frame(hs, ch('g'))
	widgets.log_view(ui, ui.area, &st)
	expect_rows(t, screen_rows(&hs.buf), "1", "2", "3")
	ui = frame(hs, ch('j'), wheel(0, 0, true))
	widgets.log_view(ui, ui.area, &st)
	testing.expect(t, !st.paused)
	expect_rows(t, screen_rows(&hs.buf), "5", "6", "7")
	ui = frame(hs, wheel(0, 0, false))
	widgets.log_view(ui, ui.area, &st)
	expect_rows(t, screen_rows(&hs.buf), "2", "3", "4")

	// A click on the note follows too.
	widgets.log_append(&st, "8")
	ui = frame(hs)
	widgets.log_view(ui, ui.area, &st)
	expect_rows(t, screen_rows(&hs.buf), "2", "3", "4      ↓ 1 new line")
	ui = frame(hs, click(15, 2))
	widgets.log_view(ui, ui.area, &st)
	expect_rows(t, screen_rows(&hs.buf), "6", "7", "8")
}

@(test)
widget_log_view_cannot_pause_when_everything_fits :: proc(t: ^testing.T) {
	hs := harness(10, 4)
	st: widgets.Log_State
	defer widgets.log_destroy(&st)
	widgets.log_append(&st, "a\nb")
	widgets.focus(frame(hs), &st)
	ui := frame(hs, key(.Up), key(.Page_Up))
	widgets.log_view(ui, ui.area, &st)
	testing.expect(t, !st.paused)
	expect_rows(t, screen_rows(&hs.buf), "a", "b")
}

@(test)
widget_log_view_wraps_by_rows :: proc(t: ^testing.T) {
	hs := harness(4, 3)
	st: widgets.Log_State
	defer widgets.log_destroy(&st)
	widgets.log_append(&st, "x\naaaa bbbb\ny")

	// 4 rows of text in 3: the long line's first row is the top one.
	ui := frame(hs)
	widgets.log_view(ui, ui.area, &st)
	expect_rows(t, screen_rows(&hs.buf), "aaaa", "bbbb", "y")

	widgets.focus(ui, &st)
	ui = frame(hs, key(.Up))
	widgets.log_view(ui, ui.area, &st)
	expect_rows(t, screen_rows(&hs.buf), "x", "aaaa", "bbbb")

	// Scrolling into the middle of a wrapped line, then back to the tail.
	ui = frame(hs, key(.Down))
	widgets.log_view(ui, ui.area, &st)
	testing.expect(t, !st.paused)
	expect_rows(t, screen_rows(&hs.buf), "aaaa", "bbbb", "y")

	ui = frame(hs)
	widgets.log_view(ui, ui.area, &st, {wrap = .Clip})
	expect_rows(t, screen_rows(&hs.buf), "x", "aaaa", "y")
}

@(test)
widget_log_view_markup_is_opt_in :: proc(t: ^testing.T) {
	hs := harness(12, 2)
	st: widgets.Log_State
	defer widgets.log_destroy(&st)
	widgets.log_append(&st, "[b]bold[/]\n[INFO] ok")

	ui := frame(hs)
	widgets.log_view(ui, ui.area, &st)
	expect_rows(t, screen_rows(&hs.buf), "[b]bold[/]", "[INFO] ok")

	ui = frame(hs)
	widgets.log_view(ui, ui.area, &st, {markup = true})
	expect_rows(t, screen_rows(&hs.buf)[:1], "bold")
	expect_style(t, &hs.buf, {add = {.Bold}}, `
		####
	`)
}

@(test)
widget_log_view_paused_view_survives_dropped_lines :: proc(t: ^testing.T) {
	hs := harness(10, 2)
	st := widgets.Log_State{max_lines = 4}
	defer widgets.log_destroy(&st)
	widgets.log_append(&st, "1\n2\n3\n4")
	widgets.focus(frame(hs), &st)
	ui := frame(hs, key(.Home))
	widgets.log_view(ui, ui.area, &st)
	expect_rows(t, screen_rows(&hs.buf), "1", "2")

	// "1" drops off: the view holds on to "2"; then everything it showed
	// is gone and it starts from the oldest line kept.
	widgets.log_append(&st, "5")
	ui = frame(hs)
	widgets.log_view(ui, ui.area, &st)
	expect_rows(t, screen_rows(&hs.buf), "2", "3     ↓ 1") // the short note: the long one doesn't fit
	widgets.log_append(&st, "6\n7\n8")
	ui = frame(hs)
	widgets.log_view(ui, ui.area, &st)
	testing.expect(t, st.paused)
	expect_rows(t, screen_rows(&hs.buf)[:1], "5")
}

@(test)
widget_log_view_scrollbar :: proc(t: ^testing.T) {
	hs := harness(6, 4)
	st: widgets.Log_State
	defer widgets.log_destroy(&st)
	widgets.log_append(&st, "1\n2\n3\n4\n5\n6\n7\n8")
	ui := frame(hs)
	widgets.log_view(ui, ui.area, &st, {scrollbar = true})
	testing.expect(t, !st.paused) // drawing the bar alone doesn't pause
	expect_screen(t, &hs.buf, `
		5    │
		6    │
		7    ┃
		8    ┃
	`)
	// Dragging the thumb to the top.
	ui = frame(hs, click(5, 0))
	widgets.log_view(ui, ui.area, &st, {scrollbar = true})
	testing.expect(t, st.paused)
	expect_rows(t, screen_rows(&hs.buf)[:1], "1    ┃")
}

@(test)
widget_bar_chart_vertical :: proc(t: ^testing.T) {
	hs := harness(11, 6)
	ui := frame(hs)
	// 4 bar rows (6 - value row - label row) = 32 eighths for 8.
	widgets.bar_chart(ui, ui.area, {{"a", 8}, {"b", 4}, {"c", 1.5}})
	expect_screen(t, &hs.buf, `
		 8
		███
		███  4
		███ ███ 1.5
		███ ███ ▆▆▆
		 a   b   c
	`)
	expect_style(t, &hs.buf, widgets.DEFAULT_THEME.muted, `


		       
		
		
		 #   #   #
	`)
}

@(test)
widget_bar_chart_vertical_options :: proc(t: ^testing.T) {
	hs := harness(8, 3)
	ui := frame(hs)
	// Fixed width 1, no gap, no labels, no values; max_value scales; a
	// value that doesn't fit its bar's width is left out, not cut.
	widgets.bar_chart(ui, ui.area, {{"", 3}, {"", 6}, {"", 0.1}, {"", 0}},
		{max_value = 6, bar_width = 1, gap = 0, hide_values = true})
	expect_screen(t, &hs.buf, `
		 █
		▄█
		██▁
	`)

	ui = frame(hs)
	widgets.bar_chart(ui, ui.area, {{"x", 100}, {"y", 50}}, {bar_width = 2})
	expect_screen(t, &hs.buf, `
		   50
		██ ▄▄
		x  y
	`) // "100" doesn't fit in 2 cells: no value rather than a wrong one

	// Bars that don't fit are left out; `format` formats the values.
	hs = harness(7, 3)
	ui = frame(hs)
	widgets.bar_chart(ui, ui.area, {{"", 2}, {"", 2}, {"", 2}}, {bar_width = 3, format = "%vk"})
	expect_screen(t, &hs.buf, `
		2k  2k
		███ ███
		███ ███
	`)
}

@(test)
widget_bar_chart_horizontal :: proc(t: ^testing.T) {
	hs := harness(16, 3)
	ui := frame(hs)
	// Label column 4 (+1), value column 2 (+1): 8 cells of bar.
	widgets.bar_chart(ui, ui.area, {{"Bakı", 16}, {"Şəki", 9}, {"Quba", 1}}, {horizontal = true})
	expect_screen(t, &hs.buf, `
		Bakı ████████ 16
		Şəki ████▌ 9
		Quba ▌ 1
	`)

	// Thicker bars with gaps; the label sits on the middle row.
	hs = harness(10, 5)
	ui = frame(hs)
	widgets.bar_chart(ui, ui.area, {{"a", 1}, {"b", 2}}, {horizontal = true, bar_width = 2, gap = 1, hide_values = true})
	expect_screen(t, &hs.buf, `
		  ████
		a ████
		
		  ████████
		b ████████
	`)
}

@(test)
widget_bar_chart_colors :: proc(t: ^testing.T) {
	hs := harness(3, 2)
	red := style.Rgb{255, 0, 0}
	blue := style.Rgb{0, 0, 255}
	ui := frame(hs)
	widgets.bar_chart(ui, ui.area, {{"", 2}, {"", 2}},
		{bar_width = 1, gradient = {red, blue}, colors = {{}, {fg = style.Named_Color.Green}}, hide_values = true})
	// The gradient runs base to tip; a bar's own color wins (an empty
	// Style there still counts: theme.accent, no gradient).
	testing.expect_value(t, buffer.get(&hs.buf, 0, 1).fg, widgets.DEFAULT_THEME.accent.fg)
	testing.expect_value(t, buffer.get(&hs.buf, 2, 0).fg, style.Color(style.Named_Color.Green))
	ui = frame(hs)
	widgets.bar_chart(ui, ui.area, {{"", 2}}, {bar_width = 1, gradient = {red, blue}, hide_values = true})
	testing.expect_value(t, buffer.get(&hs.buf, 0, 1).fg, style.Color(style.gradient({red, blue}, 0.25)))
	testing.expect_value(t, buffer.get(&hs.buf, 0, 0).fg, style.Color(style.gradient({red, blue}, 0.75)))
}

@(test)
widget_slider :: proc(t: ^testing.T) {
	hs := harness(16, 1)
	v := 40.0
	ui := frame(hs)
	// 16 cells: "100" takes 3 and a gap, so the track is 12 (knob at 0..11).
	testing.expect(t, !widgets.slider(ui, ui.area, &v, 0, 100, {step = 10, show_value = true}))
	expect_rows(t, screen_rows(&hs.buf), "━━━━●───────  40")

	// Keys need focus; a press on the track focuses it and jumps there.
	ui = frame(hs, key(.Right))
	testing.expect(t, !widgets.slider(ui, ui.area, &v, 0, 100, {step = 10, show_value = true}))
	ui = frame(hs, click(11, 0))
	testing.expect(t, widgets.slider(ui, ui.area, &v, 0, 100, {step = 10, show_value = true}))
	testing.expect_value(t, v, 100)
	testing.expect(t, widgets.focused(ui, &v))
	expect_rows(t, screen_rows(&hs.buf), "━━━━━━━━━━━● 100")

	// Dragging keeps following past the track's end, snapped to steps.
	ui = frame(hs, input.Mouse{kind = .Drag, button = .Left, x = 3, y = 0})
	widgets.slider(ui, ui.area, &v, 0, 100, {step = 10, show_value = true})
	testing.expect_value(t, v, 30) // 3/11 of 100 is 27
	ui = frame(hs, input.Mouse{kind = .Release, button = .Left, x = 40, y = 5})
	widgets.slider(ui, ui.area, &v, 0, 100, {step = 10, show_value = true})
	testing.expect(t, hs.mem.active == nil)

	ui = frame(hs, key(.Left), ch('h'), key(.Page_Up), key(.Up))
	widgets.slider(ui, ui.area, &v, 0, 100, {step = 10, show_value = true})
	testing.expect_value(t, v, 100) // 30 - 10 - 10, then +100 stops at the end
	testing.expect_value(t, len(widgets.unhandled(ui)), 1) // ↑ is left for the app
	ui = frame(hs, key(.Home), wheel(5, 0, false))
	widgets.slider(ui, ui.area, &v, 0, 100, {step = 10, show_value = true})
	testing.expect_value(t, v, 10)

	// Fractional steps format with their decimals; the range's end stays reachable.
	f := 0.3
	ui = frame(hs)
	widgets.slider(ui, ui.area, &f, 0, 1, {step = 0.25, show_value = true})
	testing.expect_value(t, f, 0.25)
	expect_rows(t, screen_rows(&hs.buf), "━━━●─────── 0.25")
	g := 0.95
	ui = frame(hs)
	widgets.slider(ui, ui.area, &g, 0, 1, {step = 0.3})
	testing.expect_value(t, g, 0.9)
	ui = frame(hs, key(.End))
	widgets.focus(ui, &g)
	widgets.slider(ui, ui.area, &g, 0, 1, {step = 0.3})
	testing.expect_value(t, g, 1)
}

@(test)
widget_number_input :: proc(t: ^testing.T) {
	hs := harness(10, 1)
	n := widgets.Number_State{value = 42}
	opts := widgets.Number_Options{min = 0, max = 100}
	ui := frame(hs)
	testing.expect(t, !widgets.number_input(ui, ui.area, &n, opts))
	expect_rows(t, screen_rows(&hs.buf), "42     − +")
	testing.expect(t, !hs.cursor.visible)

	// Focused: the caret goes after the text; ↑ ↓ PgUp step and clamp.
	ui = frame(hs, key(.Up), key(.Up))
	widgets.focus(ui, &n)
	testing.expect(t, widgets.number_input(ui, ui.area, &n, opts))
	testing.expect_value(t, n.value, 44)
	testing.expect(t, hs.cursor.visible && hs.cursor.x == 2)
	ui = frame(hs, key(.Page_Up), key(.Page_Up), key(.Page_Up), key(.Page_Up), key(.Page_Up), key(.Page_Up))
	widgets.number_input(ui, ui.area, &n, opts)
	testing.expect_value(t, n.value, 100)

	// Typing only takes what keeps it a number; Enter commits and clamps.
	ui = frame(hs, key(.Backspace), key(.Backspace), key(.Backspace), ch('-'), ch('7'), ch('x'), ch('.'), ch('5'))
	testing.expect(t, !widgets.number_input(ui, ui.area, &n, opts))
	expect_rows(t, screen_rows(&hs.buf)[:1], "75     − +")
	testing.expect_value(t, len(widgets.unhandled(ui)), 0) // rejected keys are still the field's
	ui = frame(hs, key(.Enter))
	testing.expect(t, widgets.number_input(ui, ui.area, &n, opts))
	testing.expect(t, n.submitted)
	testing.expect_value(t, n.value, 75)
	ui = frame(hs, ch('0'), key(.Enter))
	testing.expect(t, widgets.number_input(ui, ui.area, &n, opts))
	testing.expect_value(t, n.value, 100) // 750
	expect_rows(t, screen_rows(&hs.buf)[:1], "100    − +")

	// Esc puts the value back; with nothing to undo it is left for the app.
	ui = frame(hs, key(.Backspace), key(.Esc))
	widgets.number_input(ui, ui.area, &n, opts)
	expect_rows(t, screen_rows(&hs.buf)[:1], "100    − +")
	testing.expect_value(t, len(widgets.unhandled(ui)), 0)
	ui = frame(hs, key(.Esc))
	widgets.number_input(ui, ui.area, &n, opts)
	testing.expect_value(t, len(widgets.unhandled(ui)), 1)

	// Losing focus commits what was typed; text that isn't a number is dropped.
	ui = frame(hs, key(.Backspace), key(.Backspace))
	widgets.number_input(ui, ui.area, &n, opts)
	ui = frame(hs)
	widgets.focus(ui, nil)
	testing.expect(t, widgets.number_input(ui, ui.area, &n, opts))
	testing.expect_value(t, n.value, 1)
	ui = frame(hs, click(0, 0), key(.Backspace))
	widgets.number_input(ui, ui.area, &n, opts)
	ui = frame(hs)
	widgets.focus(ui, nil)
	testing.expect(t, !widgets.number_input(ui, ui.area, &n, opts))
	testing.expect_value(t, n.value, 1)

	// The buttons and the wheel step it.
	ui = frame(hs, click(9, 0), click(9, 0), click(7, 0), wheel(3, 0, false))
	widgets.number_input(ui, ui.area, &n, opts)
	testing.expect_value(t, n.value, 3)
}

@(test)
widget_number_input_too_long_to_edit :: proc(t: ^testing.T) {
	// 1e40 formats to 41 digits, more than the field's text holds (#109):
	// focusing and leaving it must not change it.
	hs := harness(10, 1)
	n := widgets.Number_State{value = 1e40}
	other: int
	ui := frame(hs)
	widgets.number_input(ui, ui.area, &n)
	ui = frame(hs, ch('5'))
	widgets.focus(ui, &n)
	testing.expect(t, !widgets.number_input(ui, ui.area, &n))
	testing.expect_value(t, len(widgets.unhandled(ui)), 1) // can't be typed into
	ui = frame(hs)
	widgets.focus(ui, &other)
	testing.expect(t, !widgets.number_input(ui, ui.area, &n))
	testing.expect_value(t, n.value, 1e40)

	// Steps still work on it.
	big := widgets.Number_Options{step = 1e39}
	ui = frame(hs, key(.Up))
	widgets.focus(ui, &n)
	testing.expect(t, widgets.number_input(ui, ui.area, &n, big))
	testing.expect_value(t, n.value, 1e40 + 1e39)
	ui = frame(hs)
	widgets.focus(ui, &other)
	widgets.number_input(ui, ui.area, &n, big)
	testing.expect_value(t, n.value, 1e40 + 1e39)
}

@(test)
widget_number_input_decimals :: proc(t: ^testing.T) {
	hs := harness(10, 1)
	n := widgets.Number_State{value = 1.25}
	opts := widgets.Number_Options{step = 0.5, decimals = 1}
	ui := frame(hs)
	widgets.number_input(ui, ui.area, &n, opts)
	testing.expect_value(t, n.value, 1.3) // rounded to one decimal
	expect_rows(t, screen_rows(&hs.buf), "1.3    − +")

	// One point, one decimal; a minus is fine without a min.
	ui = frame(hs, key(.Home), ch('-'), key(.End), ch('7'), ch('.'), key(.Down))
	widgets.focus(ui, &n)
	widgets.number_input(ui, ui.area, &n, opts)
	testing.expect_value(t, n.value, -1.8)
	expect_rows(t, screen_rows(&hs.buf), "-1.8   − +")

	// With a min of 0, no minus at all.
	m := widgets.Number_State{}
	ui = frame(hs, ch('-'), ch('3'))
	widgets.focus(ui, &m)
	widgets.number_input(ui, ui.area, &m, {min = 0})
	expect_rows(t, screen_rows(&hs.buf), "03     − +")
}

@(test)
widget_theme_background :: proc(t: ^testing.T) {
	// The default theme leaves the terminal's own background alone.
	hs := harness(4, 2)
	widgets.begin(&hs.buf, nil, &hs.mem, &hs.cursor)
	testing.expect_value(t, buffer.get(&hs.buf, 3, 1).bg, nil)

	// A preset fills the whole frame first, so widgets draw on its color.
	widgets.begin(&hs.buf, nil, &hs.mem, &hs.cursor, widgets.LIGHT_THEME)
	bg := widgets.LIGHT_THEME.background.bg
	testing.expect(t, bg != nil)
	testing.expect_value(t, buffer.get(&hs.buf, 0, 0).bg, bg)
	testing.expect_value(t, buffer.get(&hs.buf, 3, 1).bg, bg)
	testing.expect_value(t, buffer.get(&hs.buf, 3, 1).fg, widgets.LIGHT_THEME.background.fg)

	// High contrast uses only the 16 named colors, so no depth changes it.
	ok := true
	check :: proc(st: style.Style, ok: ^bool) {
		for c in ([2]style.Color{st.fg, st.bg}) {
			if c == nil { continue }
			if _, named := c.(style.Named_Color); !named { ok^ = false }
		}
	}
	th := widgets.HIGH_CONTRAST_THEME
	for st in ([?]style.Style{th.background, th.text, th.muted, th.accent, th.border, th.border_focused,
		th.title, th.selected, th.selected_unfocused, th.header, th.gauge_filled, th.gauge_empty,
		th.tab, th.tab_selected, th.input, th.check, th.button, th.button_focused, th.button_pressed, th.hover,
		th.modal, th.tooltip, th.scrollbar_track, th.scrollbar_thumb, th.key, th.match}) {
		check(st, &ok)
	}
	testing.expect(t, ok, "HIGH_CONTRAST_THEME uses a color that isn't a Named_Color")
}

@(private = "file")
at_ms :: proc(ms: int) -> time.Tick {
	return time.Tick{_nsec = i64(ms) * 1_000_000 + 1_000_000_000_000}
}

@(test)
widget_toast :: proc(t: ^testing.T) {
	hs := harness(30, 10)
	ui := frame(hs)
	ui.now = at_ms(0)
	widgets.toast(ui, "Saved notes.txt", .Success)
	widgets.toast(ui, "Disk almost full", .Warning, 2 * time.Second)
	widgets.end(ui)
	// Top-right, a cell from the edges, oldest on top.
	expect_screen(t, &hs.buf, `

		          ╭─────────────────╮
		          │✓ Saved notes.txt│
		          ╰─────────────────╯
		         ╭──────────────────╮
		         │! Disk almost full│
		         ╰──────────────────╯
	`)
	testing.expect_value(t, buffer.get(&hs.buf, 11, 2).fg, widgets.DEFAULT_THEME.success.fg)

	// Waits: 16 ms while sliding, else until the next one expires.
	testing.expect_value(t, widgets.toast_timeout(&hs.mem, at_ms(500), -1), 1501)
	testing.expect_value(t, widgets.toast_timeout(&hs.mem, at_ms(500), 100), 100)

	// A click on one dismisses it and doesn't reach what is under it.
	hs2 := harness(30, 10)
	ui = frame(hs2)
	ui.now = at_ms(0)
	widgets.toast(ui, "one")
	widgets.toast(ui, "two")
	widgets.end(ui)
	under := false
	ui = frame(hs2, click(25, 2))
	ui.now = at_ms(10)
	testing.expect(t, !widgets.checkbox(ui, {20, 2, 10, 1}, "x", &under))
	widgets.end(ui)
	testing.expect_value(t, hs2.mem.toasts.count, 1)
	testing.expect_value(t, len(widgets.unhandled(ui)), 0)

	// "two" slides up into the empty place, a little each frame.
	testing.expect(t, widgets.toast_timeout(&hs2.mem, at_ms(10), -1) == 16)
	rows := screen_rows(&hs2.buf)
	testing.expect(t, rows[4] != "" , "the toast is still on its way up")
	for ms := 26; ms < 1000; ms += 16 {
		ui = frame(hs2)
		ui.now = at_ms(ms)
		widgets.end(ui)
	}
	expect_screen(t, &hs2.buf, `

		                 ╭──────────╮
		                 │• two     │
		                 ╰──────────╯
	`)

	// And everything expires.
	ui = frame(hs2)
	ui.now = at_ms(4000)
	widgets.end(ui)
	testing.expect_value(t, hs2.mem.toasts.count, 0)
	testing.expect_value(t, widgets.toast_timeout(&hs2.mem, at_ms(4000), -1), -1)
	expect_screen(t, &hs2.buf, ``)
}

@(test)
widget_toast_limits :: proc(t: ^testing.T) {
	hs := harness(30, 12)
	ui := frame(hs)
	ui.now = at_ms(0)
	for i in 0 ..< widgets.MAX_TOASTS + 2 {
		widgets.toast(ui, "first" if i == 0 else "x")
	}
	testing.expect_value(t, hs.mem.toasts.count, widgets.MAX_TOASTS)
	widgets.end(ui)
	// The oldest two went; of the six left only three fit (3 rows each,
	// from row 1), the rest wait below the screen's edge.
	rows := screen_rows(&hs.buf)
	testing.expect_value(t, rows[2], "                 │• x       │")
	testing.expect_value(t, rows[9], "                 ╰──────────╯")
	testing.expect_value(t, rows[10], "")
	testing.expect_value(t, hs.mem.toasts.items[3].area, widgets.Rect{}) // not clickable either

	// Long text wraps (up to 4 lines) in a box at most 44 cells wide.
	hs = harness(60, 12)
	ui = frame(hs)
	ui.now = at_ms(0)
	widgets.toast(ui, "The connection to the server was lost; trying again in five seconds", .Error)
	widgets.end(ui)
	expect_screen(t, &hs.buf, `

		               ╭──────────────────────────────────────────╮
		               │✗ The connection to the server was lost;  │
		               │  trying again in five seconds            │
		               ╰──────────────────────────────────────────╯
	`)

	// Text past TOAST_MAX_LEN bytes is cut at a character, not inside one.
	long: [widgets.TOAST_MAX_LEN + 1]u8
	for &b in long { b = 'a' }
	s := string(long[:])
	s2 := [2]string{s[:widgets.TOAST_MAX_LEN - 1], "ə"} // ə is 2 bytes, crossing the limit
	ui = frame(hs)
	widgets.toast(ui, fmt_concat(s2[:]))
	last := hs.mem.toasts.items[hs.mem.toasts.count - 1]
	testing.expect_value(t, last.len, widgets.TOAST_MAX_LEN - 1)
}

@(private = "file")
fmt_concat :: proc(parts: []string) -> string {
	out: [dynamic]u8
	out.allocator = context.temp_allocator
	for p in parts { append(&out, p) }
	return string(out[:])
}

@(private = "file")
frame_at :: proc(hs: ^Harness, ms: int, events: ..input.Event) -> ^widgets.Ui {
	ui := frame(hs, ..events)
	ui.now = at_ms(ms)
	return ui
}

@(test)
widget_tooltip :: proc(t: ^testing.T) {
	hs := harness(24, 5)
	save: widgets.Button_State
	field := widgets.Rect{0, 1, 8, 1}
	draw :: proc(hs: ^Harness, ms: int, save: ^widgets.Button_State, field: widgets.Rect, events: ..input.Event) {
		ui := frame_at(hs, ms, ..events)
		widgets.button(ui, field, "Save", save)
		widgets.tooltip(ui, save, field, "Write the [b]file[/]")
		widgets.end(ui)
	}
	closed := `

		  Save
	`
	open := `

		  Save
		 Write the file
	`

	// Nothing is waiting until the pointer is on the widget.
	draw(hs, 0, &save, field)
	testing.expect_value(t, widgets.tooltip_timeout(&hs.mem, at_ms(0), -1), -1)

	// It opens once the pointer has rested for the delay, on a frame with
	// no input; tooltip_timeout says when that frame is due.
	draw(hs, 0, &save, field, move(2, 1))
	expect_screen(t, &hs.buf, closed)
	testing.expect_value(t, widgets.tooltip_timeout(&hs.mem, at_ms(100), -1), 401)
	testing.expect_value(t, widgets.tooltip_timeout(&hs.mem, at_ms(100), 50), 50)
	testing.expect_value(t, widgets.timeout(&hs.mem, at_ms(100), -1), 401)
	draw(hs, 499, &save, field)
	expect_screen(t, &hs.buf, closed)
	draw(hs, 500, &save, field)
	expect_screen(t, &hs.buf, open)
	tip := widgets.DEFAULT_THEME.tooltip
	expect_style(t, &hs.buf, {fg = tip.fg, bg = tip.bg}, `


		################
	`)
	expect_style(t, &hs.buf, {add = {.Bold}}, `


		           ####
	`)
	testing.expect_value(t, widgets.tooltip_timeout(&hs.mem, at_ms(500), -1), -1)

	// Moving inside the widget keeps it; a key closes it, and it stays
	// closed while the pointer is still there.
	draw(hs, 600, &save, field, move(3, 1))
	expect_screen(t, &hs.buf, open)
	draw(hs, 700, &save, field, ch('x'))
	expect_screen(t, &hs.buf, closed)
	draw(hs, 800, &save, field, move(4, 1))
	draw(hs, 2000, &save, field)
	expect_screen(t, &hs.buf, closed)
	testing.expect_value(t, widgets.tooltip_timeout(&hs.mem, at_ms(2000), -1), -1)

	// Leaving and coming back starts over; moving away closes it at once.
	draw(hs, 2100, &save, field, move(20, 4))
	draw(hs, 2200, &save, field, move(2, 1))
	draw(hs, 2700, &save, field)
	expect_screen(t, &hs.buf, open)
	draw(hs, 2800, &save, field, move(20, 4))
	expect_screen(t, &hs.buf, closed)

	// The pointer has to rest: every move starts the wait again.
	draw(hs, 3000, &save, field, move(2, 1))
	draw(hs, 3400, &save, field, move(3, 1))
	draw(hs, 3600, &save, field)
	expect_screen(t, &hs.buf, closed)
	draw(hs, 3900, &save, field)
	expect_screen(t, &hs.buf, open)

	// A click closes it too (and still presses the button).
	draw(hs, 4000, &save, field, click(3, 1), click(3, 1, .Release))
	testing.expect(t, save.pressed)
	draw(hs, 5000, &save, field)
	expect_screen(t, &hs.buf, closed)
}

@(test)
widget_tooltip_placement :: proc(t: ^testing.T) {
	// No room below: above. Past the right edge: shifted left.
	hs := harness(20, 4)
	id: int
	corner := widgets.Rect{16, 3, 4, 1}
	for ms in ([2]int{0, 500}) {
		ui := frame_at(hs, ms, move(17, 3) if ms == 0 else nil)
		widgets.label(ui, corner, "Quit")
		widgets.tooltip(ui, &id, corner, "Leave the app")
		widgets.end(ui)
	}
	expect_screen(t, &hs.buf, `


		      Leave the app
		                Quit
	`)
	testing.expect_value(t, buffer.get(&hs.buf, 19, 2).bg, widgets.DEFAULT_THEME.tooltip.bg)
	testing.expect_value(t, buffer.get(&hs.buf, 4, 2).bg, nil)

	// Long text wraps in at most 40 cells, and the box is as wide as the
	// longest line; a custom delay.
	hs = harness(50, 5)
	top := widgets.Rect{2, 0, 6, 1}
	for ms in ([2]int{0, 100}) {
		ui := frame_at(hs, ms, move(3, 0) if ms == 0 else nil)
		widgets.tooltip(ui, &id, top, "Removes the city and everything that was written about it", 100 * time.Millisecond)
		widgets.end(ui)
	}
	expect_screen(t, &hs.buf, `

		   Removes the city and everything that
		   was written about it
	`)
	testing.expect_value(t, buffer.get(&hs.buf, 39, 2).bg, widgets.DEFAULT_THEME.tooltip.bg)
	testing.expect_value(t, buffer.get(&hs.buf, 40, 2).bg, nil)

	// Nothing under a modal; the widgets inside it have theirs.
	hs = harness(20, 6)
	open := true
	inside: int
	behind, dialog := widgets.Rect{0, 0, 6, 1}, widgets.Rect{0, 2, 20, 3}
	for ms in ([3]int{0, 10, 600}) {
		ui := frame_at(hs, ms, move(2, 0) if ms == 10 else nil)
		widgets.tooltip(ui, &id, behind, "behind")
		inner := widgets.modal(ui, dialog, &open)
		widgets.tooltip(ui, &inside, inner, "inside")
		widgets.end(ui)
	}
	testing.expect_value(t, screen_rows(&hs.buf)[1], "")
	for ms in ([2]int{700, 1200}) {
		ui := frame_at(hs, ms, move(2, 3) if ms == 700 else nil)
		widgets.tooltip(ui, &id, behind, "behind")
		inner := widgets.modal(ui, dialog, &open)
		widgets.tooltip(ui, &inside, inner, "inside")
		widgets.end(ui)
	}
	testing.expect_value(t, screen_rows(&hs.buf)[4], "╰ inside ──────────╯") // under the inner row, over the border
}

@(test)
status_bar_segments :: proc(t: ^testing.T) {
	bar := widgets.Status_Bar{mode = "NOR", left = {"main.odin", "git:main"}, right = {"utf-8", "12:4"}}

	hs := harness(42, 1)
	ui := frame(hs)
	free := widgets.status_bar(ui, ui.area, bar)
	expect_screen(t, &hs.buf, `
		 NOR  main.odin │ git:main   utf-8 │ 12:4
	`)
	expect_style(t, &hs.buf, style.patch(ui.theme.status_bar, ui.theme.selected), `
		#####
	`)
	// Between "git:main " and " utf-8".
	testing.expect_value(t, free, layout.Rect{27, 0, 1, 1})

	// Too narrow: the right side loses its front segment first, then the
	// left side is cut...
	hs = harness(30, 1)
	ui = frame(hs)
	widgets.status_bar(ui, ui.area, bar)
	expect_screen(t, &hs.buf, `
		 NOR  main.odin │ git:m… 12:4
	`)
	// ...or loses what doesn't fit at all.
	hs = harness(22, 1)
	ui = frame(hs)
	widgets.status_bar(ui, ui.area, bar)
	expect_screen(t, &hs.buf, `
		 NOR  main.odin  12:4
	`)
	// The mode badge stays even when nothing else fits.
	hs = harness(6, 1)
	ui = frame(hs)
	widgets.status_bar(ui, ui.area, bar)
	expect_screen(t, &hs.buf, `
		 NOR
	`)
}

@(test)
status_bar_center :: proc(t: ^testing.T) {
	hs := harness(20, 1)
	ui := frame(hs)
	free := widgets.status_bar(ui, ui.area, {left = {"a"}, center = "mid", right = {"z"}})
	expect_screen(t, &hs.buf, `
		 a      mid       z
	`)
	testing.expect_value(t, free, layout.Rect{})

	// No room for all of it: cut to what is left between the sides.
	hs = harness(11, 1)
	ui = frame(hs)
	widgets.status_bar(ui, ui.area, {left = {"abc"}, center = "centered", right = {"z"}})
	expect_screen(t, &hs.buf, `
		 abc ce… z
	`)
}

@(test)
heatmap_cells_labels_and_missing :: proc(t: ^testing.T) {
	stops := []style.Rgb{{0, 0, 0}, {255, 255, 255}}
	nan := math.nan_f64()
	// 2 rows x 3 columns, one missing.
	values := []f64{0, 5, 10, nan, 10, 0}

	hs := harness(9, 3)
	ui := frame(hs)
	widgets.heatmap(ui, ui.area, values, 3, {gradient = stops, row_labels = {"a", "bb"}, col_labels = {"x", "y", "z"}})
	expect_screen(t, &hs.buf, `
		   x y z
		a
		bb ·
	`)
	cell_bg :: proc(b: ^buffer.Buffer, x, y: int) -> style.Color { return buffer.get(b, x, y).bg }
	testing.expect_value(t, cell_bg(&hs.buf, 3, 1), style.Color(style.Rgb{0, 0, 0}))
	testing.expect_value(t, cell_bg(&hs.buf, 4, 1), style.Color(style.Rgb{0, 0, 0}))  // 2 cells per value
	testing.expect_value(t, cell_bg(&hs.buf, 5, 1), style.Color(style.Rgb{128, 128, 128}))
	testing.expect_value(t, cell_bg(&hs.buf, 5, 2), style.Color(style.Rgb{255, 255, 255}))
	testing.expect_value(t, cell_bg(&hs.buf, 7, 2), style.Color(style.Rgb{0, 0, 0}))
	testing.expect_value(t, cell_bg(&hs.buf, 3, 2), style.Color(nil)) // missing

	// A fixed scale clamps what falls outside it.
	ui = frame(hs)
	widgets.heatmap(ui, ui.area, values, 3, {gradient = stops, min_value = 5, max_value = 7.5})
	testing.expect_value(t, cell_bg(&hs.buf, 0, 0), style.Color(style.Rgb{0, 0, 0}))
	testing.expect_value(t, cell_bg(&hs.buf, 4, 0), style.Color(style.Rgb{255, 255, 255}))
}

@(test)
heatmap_half_blocks_and_legend :: proc(t: ^testing.T) {
	stops := []style.Rgb{{0, 0, 0}, {255, 255, 255}}
	// 3 rows x 2 columns: rows 0 and 1 share a terminal row, row 2 is alone.
	values := []f64{0, 10, 10, 0, 10, math.nan_f64()}

	hs := harness(14, 3)
	ui := frame(hs)
	widgets.heatmap(ui, ui.area, values, 2, {gradient = stops, cell_width = 1, half_blocks = true, legend = true})
	expect_screen(t, &hs.buf, `
		▀▀
		▀
		0           10
	`)
	c := buffer.get(&hs.buf, 0, 0)
	testing.expect_value(t, c.fg, style.Color(style.Rgb{0, 0, 0}))
	testing.expect_value(t, c.bg, style.Color(style.Rgb{255, 255, 255}))
	c = buffer.get(&hs.buf, 0, 1) // the last row has nothing under it
	testing.expect_value(t, c.fg, style.Color(style.Rgb{255, 255, 255}))
	testing.expect_value(t, c.bg, style.Color(nil))
	// The legend's bar runs from the first stop to the last.
	testing.expect_value(t, buffer.get(&hs.buf, 2, 2).bg, style.Color(style.Rgb{0, 0, 0}))
	testing.expect_value(t, buffer.get(&hs.buf, 10, 2).bg, style.Color(style.Rgb{255, 255, 255}))
}

// The dots of a canvas as rows of '#' and '.', for comparing shapes.
@(private = "file")
canvas_dots :: proc(c: ^widgets.Canvas) -> string {
	b := strings.builder_make(context.temp_allocator)
	for y in 0 ..< c.height {
		for x in 0 ..< c.width {
			strings.write_byte(&b, '#' if widgets.canvas_get(c, x, y) else '.')
		}
		strings.write_byte(&b, '\n')
	}
	return strings.to_string(b)
}

@(test)
canvas_dots_to_braille :: proc(t: ^testing.T) {
	hs := harness(2, 1)
	ui := frame(hs)
	c := widgets.canvas(ui.area)
	testing.expect_value(t, c.width, 4)
	testing.expect_value(t, c.height, 4)
	widgets.canvas_set(&c, 0, 0)                          // dot 1
	widgets.canvas_set(&c, 1, 3)                          // dot 8
	widgets.canvas_set(&c, 3, 1, style.Rgb{255, 0, 0})    // second cell, dot 5
	widgets.canvas_set(&c, 9, 9)                          // outside: ignored
	widgets.canvas_set(&c, -1, 0)
	widgets.canvas_draw(ui, &c)
	expect_screen(t, &hs.buf, `
		⢁⠐
	`)
	testing.expect_value(t, buffer.get(&hs.buf, 0, 0).fg, ui.theme.accent.fg)
	testing.expect_value(t, buffer.get(&hs.buf, 1, 0).fg, style.Color(style.Rgb{255, 0, 0}))

	widgets.canvas_unset(&c, 0, 0)
	testing.expect(t, !widgets.canvas_get(&c, 0, 0))
	testing.expect(t, widgets.canvas_get(&c, 1, 3))
}

@(test)
canvas_shapes :: proc(t: ^testing.T) {
	area := layout.Rect{0, 0, 4, 2} // 8 x 8 dots
	c := widgets.canvas(area)
	widgets.canvas_line(&c, 0, 0, 7, 3)
	widgets.canvas_line(&c, 7, 7, 7, 7) // a single dot
	widgets.canvas_line(&c, -50, -5, -1, -1) // off the canvas
	testing.expect_value(t, canvas_dots(&c), `##......
..##....
....##..
......##
........
........
........
.......#
`)

	c = widgets.canvas(area)
	widgets.canvas_rect(&c, 1, 1, 4, 3)
	widgets.canvas_rect(&c, 6, 5, 2, 2, fill = true)
	testing.expect_value(t, canvas_dots(&c), `........
.####...
.#..#...
.####...
........
......##
......##
........
`)

	c = widgets.canvas(area)
	widgets.canvas_circle(&c, 3, 3, 3)
	testing.expect_value(t, canvas_dots(&c), `..###...
.#...#..
#.....#.
#.....#.
#.....#.
.#...#..
..###...
........
`)
	c = widgets.canvas(area)
	widgets.canvas_circle(&c, 3, 3, 2, fill = true)
	testing.expect_value(t, canvas_dots(&c), `........
..###...
.#####..
.#####..
.#####..
..###...
........
........
`)
}

@(test)
canvas_polygon_fill_even_odd :: proc(t: ^testing.T) {
	c := widgets.canvas({0, 0, 4, 2})
	widgets.canvas_polygon(&c, {{0, 0}, {6, 0}, {6, 6}, {0, 6}}, fill = true)
	testing.expect_value(t, canvas_dots(&c), `#######.
#######.
#######.
#######.
#######.
#######.
#######.
........
`)
	c = widgets.canvas({0, 0, 4, 2})
	widgets.canvas_polygon(&c, {{0, 7}, {3, 0}, {7, 7}})
	testing.expect_value(t, canvas_dots(&c), `...#....
...##...
..#.#...
..#..#..
.#...#..
.#....#.
#.....#.
########
`)
}

@(test)
widget_split_pane :: proc(t: ^testing.T) {
	hs := harness(11, 3)
	st: widgets.Split_State

	// A zero state is an even split of the 10 cells left by the divider.
	ui := frame(hs)
	a, b := widgets.split_pane(ui, ui.area, .Horizontal, &st)
	testing.expect_value(t, st.ratio, 0.5)
	testing.expect_value(t, a, widgets.Rect{0, 0, 5, 3})
	testing.expect_value(t, b, widgets.Rect{6, 0, 5, 3})
	expect_screen(t, &hs.buf, `
		     │
		     │
		     │
	`)

	// Keys need focus; a press on the divider doesn't take it, and the
	// press and drag go to the split, not to what is drawn after it.
	ui = frame(hs, key(.Left))
	widgets.split_pane(ui, ui.area, .Horizontal, &st)
	testing.expect_value(t, st.ratio, 0.5)
	ui = frame(hs, click(5, 1), input.Mouse{kind = .Drag, button = .Left, x = 2, y = 9})
	a, b = widgets.split_pane(ui, ui.area, .Horizontal, &st)
	testing.expect_value(t, a.width, 2)
	testing.expect_value(t, b, widgets.Rect{3, 0, 8, 3})
	testing.expect_value(t, st.ratio, 0.2)
	testing.expect(t, !widgets.focused(ui, &st))
	testing.expect_value(t, len(widgets.unhandled(ui)), 0)
	expect_rows(t, screen_rows(&hs.buf), "  ┃", "  ┃", "  ┃") // heavy while dragged
	ui = frame(hs, click(40, 1, .Release))
	widgets.split_pane(ui, ui.area, .Horizontal, &st)
	testing.expect(t, hs.mem.active == nil)

	// The minimums hold against the mouse and the keys; a double click
	// centers it.
	opts := widgets.Split_Options{min_first = 3, min_second = 4}
	ui = frame(hs)
	a, _ = widgets.split_pane(ui, ui.area, .Horizontal, &st, opts)
	testing.expect_value(t, a.width, 3)
	testing.expect_value(t, st.ratio, 0.2) // a shown clamp doesn't change the state
	widgets.focus(ui, &st)
	ui = frame(hs, key(.End))
	a, _ = widgets.split_pane(ui, ui.area, .Horizontal, &st, opts)
	testing.expect_value(t, a.width, 6)
	ui = frame(hs, key(.Left, {.Shift}))
	a, _ = widgets.split_pane(ui, ui.area, .Horizontal, &st, opts)
	testing.expect_value(t, a.width, 3)
	ui = frame(hs, key(.Up), key(.Right))
	a, _ = widgets.split_pane(ui, ui.area, .Horizontal, &st, opts)
	testing.expect_value(t, a.width, 4)
	testing.expect_value(t, len(widgets.unhandled(ui)), 1) // ↑ is not for a side-by-side split
	dbl := input.Mouse{kind = .Press, button = .Left, x = 4, y = 0, clicks = 2}
	ui = frame(hs, dbl, click(4, 0, .Release))
	a, _ = widgets.split_pane(ui, ui.area, .Horizontal, &st, opts)
	testing.expect_value(t, a.width, 5)

	// Maximums, and an area too small for both minimums: the first wins.
	ui = frame(hs)
	a, _ = widgets.split_pane(ui, ui.area, .Horizontal, &st, {max_first = 2})
	testing.expect_value(t, a.width, 2)
	ui = frame(hs)
	a, _ = widgets.split_pane(ui, ui.area, .Horizontal, &st, {max_second = 1})
	testing.expect_value(t, a.width, 9)
	ui = frame(hs)
	a, b = widgets.split_pane(ui, ui.area, .Horizontal, &st, {min_first = 8, min_second = 8})
	testing.expect_value(t, a.width, 8)
	testing.expect_value(t, b.width, 2)
	ui = frame(hs)
	a, b = widgets.split_pane(ui, {0, 0, 0, 3}, .Horizontal, &st)
	testing.expect_value(t, b.width, 0)
}

@(test)
widget_split_pane_stacked_and_joined :: proc(t: ^testing.T) {
	hs := harness(12, 6)
	outer := widgets.Split_State{ratio = 0.3}
	inner: widgets.Split_State
	ui := frame(hs)
	area := widgets.box(ui, ui.area, "T", {border = .Plain})
	left, right := widgets.split_pane(ui, area, .Horizontal, &outer, {join = true})
	top, bottom := widgets.split_pane(ui, right, .Vertical, &inner, {join = true})
	testing.expect_value(t, left, widgets.Rect{1, 1, 3, 4})
	testing.expect_value(t, top, widgets.Rect{5, 1, 6, 2})
	testing.expect_value(t, bottom, widgets.Rect{5, 4, 6, 1})
	expect_screen(t, &hs.buf, `
		┌ T ┬──────┐
		│   │      │
		│   │      │
		│   ├──────┤
		│   │      │
		└───┴──────┘
	`)

	// The title is left alone; a focused divider is heavy, and so are the
	// junctions on it.
	widgets.focus(ui, &outer)
	ui = frame(hs, key(.Left))
	area = widgets.box(ui, ui.area, "Title", {border = .Plain})
	_, right = widgets.split_pane(ui, area, .Horizontal, &outer, {join = true})
	widgets.split_pane(ui, right, .Vertical, &inner, {join = true})
	expect_screen(t, &hs.buf, `
		┌ Title ───┐
		│  ┃       │
		│  ┃       │
		│  ┠───────┤
		│  ┃       │
		└──┸───────┘
	`)

	// Stacked: ↑ ↓ move it, ← → are left alone.
	widgets.focus(ui, &inner)
	ui = frame(hs, key(.Down), key(.Left))
	_, b := widgets.split_pane(ui, ui.area, .Vertical, &inner)
	testing.expect_value(t, b.height, 1) // 3 of the 5 rows, then one more
	testing.expect_value(t, len(widgets.unhandled(ui)), 1)
	expect_rows(t, screen_rows(&hs.buf)[4:5], "━━━━━━━━━━━━")
}

@(test)
keymap_actions_consume_their_keys :: proc(t: ^testing.T) {
	km: input.Keymap
	input.keymap_init(&km, {{"q", "quit", ""}, {"g g", "top", ""}}, context.temp_allocator)
	hs := harness(20, 2)

	ui := frame(hs, ch('q'), ch('x'))
	got := widgets.actions(ui, &km)
	testing.expect(t, len(got) == 1 && got[0] == "quit")
	testing.expect_value(t, len(widgets.unhandled(ui)), 1)

	// A chord across frames.
	ui = frame(hs, ch('g'))
	testing.expect_value(t, len(widgets.actions(ui, &km)), 0)
	testing.expect_value(t, len(widgets.unhandled(ui)), 0)
	testing.expect_value(t, widgets.keymap_timeout(&km, ui.now, -1), 1001)
	testing.expect_value(t, widgets.keymap_timeout(&km, ui.now, 16), 16)
	ui = frame(hs, ch('g'))
	got = widgets.actions(ui, &km)
	testing.expect(t, len(got) == 1 && got[0] == "top")
	testing.expect_value(t, widgets.keymap_timeout(&km, ui.now, -1), -1)

	// Keys a widget used set nothing off.
	st: widgets.Input_State
	defer widgets.input_destroy(&st)
	ui = frame(hs, ch('q'))
	widgets.focus(ui, &st)
	widgets.input(ui, ui.area, &st)
	testing.expect_value(t, len(widgets.actions(ui, &km)), 0)
}

@(test)
keymap_hints_follow_rebinding :: proc(t: ^testing.T) {
	km: input.Keymap
	input.keymap_init(&km, {
		{"", "", "File"},
		{"Ctrl+S", "save", "save"},
		{"F2", "save", ""},
		{"F9", "debug", ""},
		{"", "open", "open"},
		{"q", "quit", "quit"},
	}, context.temp_allocator)
	hs := harness(30, 5)
	ui := frame(hs)
	widgets.key_help(ui, ui.area, widgets.keymap_hints(&km))
	expect_screen(t, &hs.buf, `
		File
		Ctrl+S, F2  save
		         q  quit
	`)

	input.keymap_rebind(&km, "save", "Ctrl+X Ctrl+S")
	input.keymap_rebind(&km, "open", "o")
	ui = frame(hs)
	widgets.key_help(ui, ui.area, widgets.keymap_hints(&km))
	expect_screen(t, &hs.buf, `
		File
		Ctrl+X Ctrl+S  save
		            o  open
		            q  quit
	`)
}

@(test)
widget_tween_asks_for_frames_while_it_moves :: proc(t: ^testing.T) {
	tw: anim.Tween
	hs := harness(4, 1)

	ui := frame(hs)
	testing.expect_value(t, widgets.tween(ui, &tw, 0.5), 0.5)
	testing.expect_value(t, widgets.timeout(&hs.mem, ui.now, -1), -1)

	start := ui.now
	ui = frame(hs)
	ui.now = start
	testing.expect_value(t, widgets.tween(ui, &tw, 1), 0.5)
	testing.expect_value(t, widgets.timeout(&hs.mem, ui.now, -1), 16)
	testing.expect_value(t, widgets.timeout(&hs.mem, ui.now, 5), 5)

	ui = frame(hs)
	ui.now = {start._nsec + i64(anim.DEFAULT_DURATION / 2)}
	v := widgets.tween(ui, &tw, 1)
	testing.expect(t, v > 0.5 && v < 1)

	ui = frame(hs)
	ui.now = {start._nsec + i64(anim.DEFAULT_DURATION)}
	testing.expect_value(t, widgets.tween(ui, &tw, 1), 1)
	testing.expect_value(t, widgets.timeout(&hs.mem, ui.now, -1), -1)
}

// Reduced motion: a tween is where it is heading at once and asks for no
// frames, a spinner stays on its first frame and a toast doesn't slide.
@(test)
widget_reduce_motion_keeps_still :: proc(t: ^testing.T) {
	tw: anim.Tween
	hs := harness(30, 6)
	hs.mem.reduce_motion = true

	ui := frame(hs)
	testing.expect(t, widgets.reduce_motion(ui))
	widgets.tween(ui, &tw, 0)
	ui = frame(hs)
	testing.expect_value(t, widgets.tween(ui, &tw, 1), 1)
	testing.expect_value(t, widgets.timeout(&hs.mem, ui.now, -1), -1)

	ui = frame(hs)
	widgets.spinner(ui, {0, 0, 10, 1}, 250 * time.Millisecond, "wait")
	expect_rows(t, screen_rows(&hs.buf)[:1], "⠋ wait")

	ui = frame(hs)
	start := ui.now
	widgets.toast(ui, "one", .Info, time.Second)
	widgets.toast(ui, "two", .Info, 5 * time.Second)
	widgets.end(ui)
	ui = frame(hs)
	ui.now = {start._nsec + i64(2 * time.Second)} // "one" is gone: "two" moves up at once
	widgets.end(ui)
	testing.expect_value(t, hs.mem.toasts.count, 1)
	testing.expect(t, !hs.mem.toasts.items[0].moving)
}

@(test)
widget_modal_fades_in :: proc(t: ^testing.T) {
	hs := harness(12, 5)
	FADE :: 100 * time.Millisecond
	open := true
	start := time.tick_now()
	// The color behind the dialog, `ms` after it opened.
	behind :: proc(hs: ^Harness, open: ^bool, now: time.Tick) -> style.Color {
		ui := frame(hs)
		ui.now = now
		buffer.set_string(&hs.buf, 0, 0, "x", {fg = style.Rgb{90, 90, 90}})
		if open^ { widgets.modal(ui, {4, 1, 6, 3}, open, "", FADE) }
		return buffer.get(&hs.buf, 0, 0).fg
	}
	at :: proc(start: time.Tick, ms: int) -> time.Tick { return {start._nsec + i64(ms) * 1e6} }

	for _ in 0 ..< 2 { // again when it is opened again
		testing.expect_value(t, behind(hs, &open, start), style.Rgb{90, 90, 90})
		testing.expect_value(t, widgets.timeout(&hs.mem, start, -1), 16)
		c := behind(hs, &open, at(start, 30)).(style.Rgb)
		testing.expectf(t, c.r > 30 && c.r < 90, "%v", c)
		testing.expect_value(t, behind(hs, &open, at(start, 100)), style.Rgb{30, 30, 30})
		testing.expect_value(t, widgets.timeout(&hs.mem, at(start, 100), -1), -1)

		open = false
		behind(hs, &open, at(start, 120))
		behind(hs, &open, at(start, 130))
		open = true
		start = at(start, 200)
	}
}

@(test)
widget_form_checks :: proc(t: ^testing.T) {
	testing.expect_value(t, widgets.check_required("  "), "Required")
	testing.expect_value(t, widgets.check_required(" a "), "")
	testing.expect_value(t, widgets.check_length("Şəki", 3, 4), "")
	testing.expect_value(t, widgets.check_length("ab", 3), "At least 3 characters")
	testing.expect_value(t, widgets.check_length("abcde", 0, 4), "At most 4 characters")
	testing.expect_value(t, widgets.check_length("ab", 3, 5), "3 to 5 characters")
	testing.expect_value(t, widgets.check_range(5, 0, 10), "")
	testing.expect_value(t, widgets.check_range(11, 0, 10), "Between 0 and 10")
	testing.expect_value(t, widgets.check_pattern("", `\d+`), "")
	testing.expect_value(t, widgets.check_pattern("123", `\d+`), "")
	testing.expect_value(t, widgets.check_pattern("12a", `\d+`), "Invalid format") // the whole value must match
	testing.expect_value(t, widgets.check_pattern("a@b.az", `[^@ ]+@[^@ ]+\.[a-z]+`), "")
	testing.expect(t, strings.has_prefix(widgets.check_pattern("x", `(`), "Bad pattern"))
	city := widgets.Select_State{selected = 0}
	testing.expect_value(t, widgets.check_selected(&city), "Choose one")
	city.selected = 2
	testing.expect_value(t, widgets.check_selected(&city), "")
	testing.expect_value(t, widgets.first_error("", widgets.check(false, "no"), "later"), "no")
	testing.expect_value(t, widgets.first_error("", ""), "")
}

@(test)
widget_form_flow :: proc(t: ^testing.T) {
	hs := harness(12, 4)
	form: widgets.Form
	defer widgets.form_destroy(&form)
	name, mail: widgets.Input_State
	defer widgets.input_destroy(&name)
	defer widgets.input_destroy(&mail)

	draw :: proc(ui: ^widgets.Ui, form: ^widgets.Form, name, mail: ^widgets.Input_State) -> (bad_name, bad_mail: bool) {
		widgets.focus_order(ui, {name, mail})
		f1, f2: widgets.Rect
		f1, bad_name = widgets.form_field(ui, form, {0, 0, 12, 2}, name)
		widgets.input(ui, f1, name)
		widgets.form_check(ui, form, name, widgets.check_required(widgets.input_text(name)))
		f2, bad_mail = widgets.form_field(ui, form, {0, 2, 12, 2}, mail)
		widgets.input(ui, f2, mail)
		widgets.form_check(ui, form, mail, widgets.check_pattern(widgets.input_text(mail), `.+@.+`, "No @"))
		return
	}

	// Nothing shows before the field is left.
	ui := frame(hs)
	bad_name, bad_mail := draw(ui, &form, &name, &mail)
	testing.expect(t, !bad_name && !bad_mail)
	testing.expect_value(t, hs.mem.focus, rawptr(&name))

	// Tab out of the empty name: its error shows under it.
	ui = frame(hs, key(.Tab))
	draw(ui, &form, &name, &mail)
	ui = frame(hs, ..typed("x"))
	bad_name, bad_mail = draw(ui, &form, &name, &mail)
	testing.expect(t, bad_name && !bad_mail)
	expect_screen(t, &hs.buf, `
	            
	Required    
	x           
	            `)

	// Submitting shows every error and focuses the first invalid field.
	ui = frame(hs)
	draw(ui, &form, &name, &mail)
	testing.expect(t, !widgets.form_submit(ui, &form))
	testing.expect_value(t, hs.mem.focus, rawptr(&name))
	// Typing fixes the name in the same frame the check sees it; the field
	// was laid out as invalid, so another frame is asked for.
	ui = frame(hs, ..typed("Ali"))
	bad_name, bad_mail = draw(ui, &form, &name, &mail)
	testing.expect(t, bad_name && bad_mail)
	testing.expect(t, hs.mem.animating)
	testing.expect(t, !widgets.form_submit(ui, &form))
	testing.expect_value(t, hs.mem.focus, rawptr(&mail))
	_, err := widgets.form_error(ui, &form)
	testing.expect_value(t, err, "No @")
	ui = frame(hs)
	bad_name, bad_mail = draw(ui, &form, &name, &mail)
	testing.expect(t, !bad_name && bad_mail)
	expect_screen(t, &hs.buf, `
	Ali         
	            
	x           
	No @        `)

	ui = frame(hs, ..typed("@y"))
	draw(ui, &form, &name, &mail)
	testing.expect(t, widgets.form_submit(ui, &form))

	widgets.form_reset(&form)
	testing.expect(t, !form.tried && !form.fields[0].touched)
}

@(test)
widget_box_invalid :: proc(t: ^testing.T) {
	hs := harness(4, 3)
	ui := frame(hs)
	widgets.box(ui, ui.area, "", {focused = true, invalid = true})
	want := style.patch(widgets.DEFAULT_THEME.border_focused, widgets.DEFAULT_THEME.invalid)
	expect_style(t, &hs.buf, want, `
	####
	#  #
	####`)
}

@(test)
fuzzy_score_ranks_and_positions :: proc(t: ^testing.T) {
	_, ok := widgets.fuzzy_score("Git: Commit", "")
	testing.expect(t, ok)
	_, ok = widgets.fuzzy_score("Git: Commit", "xyz")
	testing.expect(t, !ok)
	_, ok = widgets.fuzzy_score("ab", "abc")
	testing.expect(t, !ok)

	// Word starts beat letters in the middle of a word.
	pos := make([dynamic]int, context.temp_allocator)
	_, ok = widgets.fuzzy_score("git commit", "gc", &pos)
	testing.expect(t, ok)
	testing.expect_value(t, len(pos), 2)
	testing.expect_value(t, pos[0], 0)
	testing.expect_value(t, pos[1], 4)

	// A run beats scattered letters, even when the scattered ones come first.
	clear(&pos)
	_, ok = widgets.fuzzy_score("a_b_c abc", "abc", &pos)
	testing.expect(t, ok)
	testing.expect_value(t, pos[0], 0) // three word starts: a, b, c
	clear(&pos)
	_, ok = widgets.fuzzy_score("xaxbxc abc", "abc", &pos)
	testing.expect_value(t, pos[0], 7)
	testing.expect_value(t, pos[2], 9)

	// Case is ignored, camelCase steps are word starts, positions are bytes.
	clear(&pos)
	_, ok = widgets.fuzzy_score("Şəki openFile", "şof", &pos)
	testing.expect(t, ok)
	testing.expect_value(t, pos[0], 0)
	testing.expect_value(t, pos[1], 7)  // Ş and ə are two bytes each
	testing.expect_value(t, pos[2], 11)

	a, _ := widgets.fuzzy_score("Open Recent File", "orf")
	b, _ := widgets.fuzzy_score("Format Document", "orf")
	testing.expect(t, a > b)
	c, _ := widgets.fuzzy_score("Toggle Sidebar", "tog")
	d, _ := widgets.fuzzy_score("Tab: Open Git", "tog")
	testing.expect(t, c > d)
}

@(test)
widget_palette_small_frame :: proc(t: ^testing.T) {
	commands := []string{"Open File", "Save File", "Quit"}
	pal: widgets.Palette_State
	defer widgets.palette_destroy(&pal)
	app: int

	// 6 rows: drawn top to bottom with the matches that fit, and Esc
	// closes it (#107).
	{
		hs := harness(20, 6)
		ui := frame(hs)
		widgets.focus(ui, &app)
		widgets.palette_open(ui, &pal)
		ui = frame(hs)
		widgets.palette(ui, commands, &pal)
		expect_screen(t, &hs.buf, `
		  ╭ Commands ────╮  
		  │Type a command│  
		  │──────────3/3─│  
		  │ Open File    │  
		  │ Save File    │  
		  ╰──────────────╯  `)
		ui = frame(hs, key(.Esc))
		widgets.palette(ui, commands, &pal)
		testing.expect(t, !pal.open)
		testing.expect_value(t, len(widgets.unhandled(ui)), 0)
		testing.expect_value(t, hs.mem.focus, rawptr(&app))
	}
	// 4 rows: no room for any match, so it closes and gives the focus back.
	{
		hs := harness(20, 4)
		ui := frame(hs)
		widgets.focus(ui, &app)
		widgets.palette_open(ui, &pal)
		ui = frame(hs, ch('q'))
		_, ok := widgets.palette(ui, commands, &pal)
		testing.expect(t, !ok && !pal.open)
		testing.expect_value(t, hs.mem.focus, rawptr(&app))
	}
}

@(test)
widget_palette :: proc(t: ^testing.T) {
	hs := harness(30, 10)
	commands := []string{"Open File", "Save File", "Toggle Sidebar", "Go to Line", "Quit"}
	hints := []string{"Ctrl+O", "Ctrl+S", "", "Ctrl+G", "Ctrl+Q"}
	pal: widgets.Palette_State
	defer widgets.palette_destroy(&pal)
	app: int
	ui := frame(hs)
	widgets.focus(ui, &app)

	// Closed: nothing drawn, nothing taken.
	_, ok := widgets.palette(ui, commands, &pal)
	testing.expect(t, !ok)
	widgets.palette_open(ui, &pal)
	testing.expect_value(t, hs.mem.focus, rawptr(&pal.query))

	ui = frame(hs)
	widgets.palette(ui, commands, &pal, {width = 26, max_rows = 3, hints = hints})
	expect_screen(t, &hs.buf, `
	                              
	  ╭ Commands ──────────────╮  
	  │Type a command…         │  
	  │────────────────────5/5─│  
	  │ Open File        Ctrl+O│  
	  │ Save File        Ctrl+S│  
	  │ Toggle Sidebar         │  
	  ╰────────────────────────╯  
	                              
	                              `)

	// Typing narrows and ranks.
	ui = frame(hs, ch('f'), ch('i'))
	widgets.palette(ui, commands, &pal, {width = 26, max_rows = 3})
	expect_screen(t, &hs.buf, `
	                              
	  ╭ Commands ──────────────╮  
	  │fi                      │  
	  │────────────────────2/5─│  
	  │ Open File              │  
	  │ Save File              │  
	  ╰────────────────────────╯  
	                              
	                              
	                              `)
	expect_style(t, &hs.buf, style.patch(widgets.DEFAULT_THEME.selected, widgets.DEFAULT_THEME.match), `
	                              
	                              
	                              
	                              
	         ##                   
	                              
	                              
	                              
	                              
	                              `)

	// ↓ Enter runs the second match, closes and gives the focus back.
	ui = frame(hs, key(.Down), key(.Enter))
	i: int
	i, ok = widgets.palette(ui, commands, &pal)
	testing.expect(t, ok)
	testing.expect_value(t, i, 1)
	testing.expect(t, !pal.open)
	testing.expect_value(t, hs.mem.focus, rawptr(&app))
	testing.expect_value(t, strings.trim_space(strings.join(screen_rows(&hs.buf), "", context.temp_allocator)), "") // not drawn as it closes

	// Esc closes without running; so does a click outside.
	widgets.palette_open(ui, &pal)
	ui = frame(hs)
	widgets.palette(ui, commands, &pal)
	ui = frame(hs, key(.Esc))
	_, ok = widgets.palette(ui, commands, &pal)
	testing.expect(t, !ok && !pal.open)
	testing.expect_value(t, hs.mem.focus, rawptr(&app))

	// A click on a row runs it.
	widgets.palette_open(ui, &pal)
	ui = frame(hs)
	widgets.palette(ui, commands, &pal, {width = 26, max_rows = 3})
	ui = frame(hs, click(5, 5))
	i, ok = widgets.palette(ui, commands, &pal, {width = 26, max_rows = 3})
	testing.expect(t, ok)
	testing.expect_value(t, i, 1)
}

@(test)
widget_table_sort_words_like_nan_inf :: proc(t: ^testing.T) {
	// "nano", "Nancy", "info.txt" are words, not NaN and Inf (#106): the
	// result must not depend on the order the rows came in.
	want := []string{"3", "7", "42", "apple", "info.txt", "Nancy", "nano"}
	orders := [][]string{
		{"nano", "42", "Nancy", "7", "apple", "info.txt", "3"},
		{"3", "info.txt", "apple", "7", "Nancy", "42", "nano"},
	}
	for order in orders {
		rows := make([][]string, len(order), context.temp_allocator)
		for c, i in order { rows[i] = slice.clone([]string{c}, context.temp_allocator) }
		st: widgets.Table_State
		st.sort = 0
		widgets.table_sort(rows, &st)
		for w, i in want {
			testing.expectf(t, rows[i][0] == w, "from %v: row %d = %q, want %q", order, i, rows[i][0], w)
		}
	}
}

@(test)
widget_table_sort :: proc(t: ^testing.T) {
	hs := harness(16, 4)
	cols := []widgets.Column{{title = "City", width = layout.fill()}, {title = "Pop", width = 6, align = .Right}}
	rows := [][]string{{"Şəki", "68"}, {"bakı", "2300"}, {"Gəncə", "335"}}
	st: widgets.Table_State
	st.selected = 1 // bakı
	ui := frame(hs)
	widgets.focus(ui, &st)

	// A click on "Pop" sorts by it, ascending, as numbers.
	ui = frame(hs, click(14, 0))
	widgets.table(ui, ui.area, cols, rows, &st, {sortable = true})
	testing.expect(t, st.sorted)
	testing.expect_value(t, st.sort.? or_else -1, 1)
	widgets.table_sort(rows, &st)
	testing.expect(t, !st.sorted)
	testing.expect_value(t, rows[0][0], "Şəki")
	testing.expect_value(t, rows[2][0], "bakı")
	testing.expect_value(t, st.selected, 2) // still bakı

	ui = frame(hs)
	widgets.table(ui, ui.area, cols, rows, &st, {sortable = true})
	expect_screen(t, &hs.buf, `
	City      ▲  Pop
	Şəki          68
	Gəncə        335
	bakı        2300`)

	// Again: descending. < moves to City (ascending, ignoring case), I reverses.
	ui = frame(hs, click(14, 0))
	widgets.table(ui, ui.area, cols, rows, &st, {sortable = true})
	widgets.table_sort(rows, &st)
	testing.expect_value(t, rows[0][0], "bakı")
	ui = frame(hs, ch('<'))
	widgets.table(ui, ui.area, cols, rows, &st, {sortable = true})
	widgets.table_sort(rows, &st)
	testing.expect_value(t, rows[0][0], "bakı")
	testing.expect_value(t, rows[1][0], "Gəncə")
	ui = frame(hs, ch('I'))
	widgets.table(ui, ui.area, cols, rows, &st, {sortable = true})
	widgets.table_sort(rows, &st)
	testing.expect_value(t, rows[0][0], "Şəki")
	ui = frame(hs)
	widgets.table(ui, ui.area, cols, rows, &st, {sortable = true})
	expect_screen(t, &hs.buf, `
	City    ▼    Pop
	Şəki          68
	Gəncə        335
	bakı        2300`)
}

@(test)
widget_table_scroll_sideways :: proc(t: ^testing.T) {
	hs := harness(12, 4)
	cols := []widgets.Column{{title = "ID", width = 2}, {title = "Name", width = 5}, {title = "City", width = 5}, {title = "Note", width = layout.fill(), min_width = 4}}
	rows := [][]string{{"1", "Ayla", "Bakı", "hi"}, {"2", "Tural", "Quba", "yo"}}
	st: widgets.Table_State
	ui := frame(hs)
	widgets.focus(ui, &st)
	opts := widgets.Table_Options{frozen = 1, hscrollbar = true}
	widgets.table(ui, ui.area, cols, rows, &st, opts)
	expect_screen(t, &hs.buf, `
	ID Name  Cit
	1  Ayla  Bak
	2  Tural Qub
	   ━━━━━────`)

	// → scrolls the columns after the frozen ID (Name is cut on the left,
	// under it); ← is used, not left to the app.
	ui = frame(hs, key(.Right))
	widgets.table(ui, ui.area, cols, rows, &st, opts)
	testing.expect_value(t, st.scroll_x, 4)
	expect_screen(t, &hs.buf, `
	ID   City  N
	1    Bakı  h
	2  l Quba  y
	   ──━━━━━──`)
	ui = frame(hs, key(.Right), key(.Left), key(.Left), key(.Left))
	widgets.table(ui, ui.area, cols, rows, &st, opts)
	testing.expect_value(t, st.scroll_x, 0)
	testing.expect_value(t, len(widgets.unhandled(ui)), 0)

	// When everything fits, ← → are the app's.
	hs2 := harness(30, 3)
	ui = frame(hs2, key(.Right))
	widgets.focus(ui, &st)
	widgets.table(ui, ui.area, cols, rows, &st, opts)
	testing.expect_value(t, len(widgets.unhandled(ui)), 1)
}

@(test)
widget_code_view :: proc(t: ^testing.T) {
	hs := harness(24, 4)
	src := "package main\n\n/* a\n   b */ x := 42 // hi\ns := \"if\"\n\tif x {}\n"
	st: widgets.Code_State
	ui := frame(hs)
	widgets.focus(ui, &st)
	widgets.code_view(ui, ui.area, src, &st, {language = &widgets.LANG_ODIN})
	expect_screen(t, &hs.buf, `
	1 package main          
	2                       
	3 /* a                  
	4    b */ x := 42 // hi `)
	th := widgets.DEFAULT_THEME
	expect_style(t, &hs.buf, style.patch(style.patch(th.text, th.current_line), th.code_keyword), `
	  #######               
	                        
	                        
	                        `)
	expect_style(t, &hs.buf, style.patch(th.text, th.code_comment), `
	                        
	                        
	  ####                  
	  #######         ##### `)
	expect_style(t, &hs.buf, style.patch(th.text, th.code_number), `
	                        
	                        
	                        
	               ##       `)
	testing.expect_value(t, widgets.code_line_count(src), 6)

	// j and End move the current line and scroll; a string hides its keyword,
	// a tab is four cells.
	ui = frame(hs, key(.End))
	testing.expect(t, widgets.code_view(ui, ui.area, src, &st, {language = &widgets.LANG_ODIN}))
	testing.expect_value(t, st.line, 5)
	expect_screen(t, &hs.buf, `
	3 /* a                  
	4    b */ x := 42 // hi 
	5 s := "if"             
	6     if x {}           `)
	expect_style(t, &hs.buf, style.patch(th.text, th.code_string), `
	                        
	                        
	       ####             
	                        `)

	// → scrolls sideways when the lines don't fit.
	narrow := harness(12, 4)
	narrow.mem.focus = &st
	ui = frame(narrow, key(.Right))
	widgets.code_view(ui, ui.area, src, &st, {language = &widgets.LANG_ODIN})
	testing.expect_value(t, st.scroll_x, 4)
	expect_screen(t, &narrow.buf, `
	3           
	4  */ x := 4
	5  "if"     
	6 if x {}   `)
}

@(test)
widget_code_view_diff :: proc(t: ^testing.T) {
	hs := harness(12, 4)
	diff := "@@ -1 +1 @@\n-old\n+new\n same"
	st: widgets.Code_State
	st.line = 3
	ui := frame(hs)
	widgets.code_view(ui, ui.area, diff, &st, {diff = true, no_line_numbers = true})
	th := widgets.DEFAULT_THEME
	expect_style(t, &hs.buf, style.patch(th.text, th.diff_remove), `
	            
	####        
	            
	            `)
	expect_style(t, &hs.buf, style.patch(th.text, th.diff_add), `
	            
	            
	####        
	            `)
}

@(test)
widget_list_hints :: proc(t: ^testing.T) {
	hs := harness(20, 3)
	items := []string{"alpha", "a long item name", "c"}
	hints := []string{"1 K", "22 K", ""}
	st: widgets.List_State
	ui := frame(hs)
	widgets.list(ui, {0, 0, 20, 3}, items, &st, {hints = hints})
	expect_screen(t, &hs.buf, `
	› alpha          1 K
	  a long item … 22 K
	  c                 `)
	expect_style(t, &hs.buf, widgets.DEFAULT_THEME.muted, `
	                    
	                ####
	                    `)
}

@(test)
widget_file_picker :: proc(t: ^testing.T) {
	tmp, terr := os.make_directory_temp("", "hnoss-picker-*", context.temp_allocator)
	if !testing.expect_value(t, terr, nil) { return }
	defer os.remove_all(tmp)
	join :: proc(a, b: string) -> string {
		p, _ := os.join_path({a, b}, context.temp_allocator)
		return p
	}
	sub := join(tmp, "sub")
	testing.expect_value(t, os.make_directory(sub), nil)
	testing.expect_value(t, os.write_entire_file_from_string(join(sub, "inner.txt"), "x"), nil)
	testing.expect_value(t, os.write_entire_file_from_string(join(tmp, ".hidden"), ""), nil)
	testing.expect_value(t, os.write_entire_file_from_string(join(tmp, "A.txt"), "hello"), nil)
	testing.expect_value(t, os.write_entire_file_from_string(join(tmp, "b.odin"), strings.repeat("x", 2048, context.temp_allocator)), nil)
	testing.expect_value(t, os.symlink(sub, join(tmp, "link")), nil)

	hs := harness(30, 8)
	area := layout.Rect{0, 0, 30, 8}
	fp: widgets.File_Picker_State
	defer widgets.file_picker_destroy(&fp)
	testing.expect_value(t, widgets.file_picker_open(&fp, tmp), nil)
	rows :: proc(hs: ^Harness) -> string {
		return strings.join(screen_rows(&hs.buf)[1:], "\n", context.temp_allocator)
	}

	// Directories first (a link to one counts), then the files by name,
	// ignoring case; no dotfiles; sizes on the right.
	ui := frame(hs)
	widgets.focus(ui, &fp)
	widgets.file_picker(ui, area, &fp, {columns = {.Size}})
	testing.expect(t, strings.has_suffix(screen_rows(&hs.buf)[0], os.base(tmp)))
	testing.expect_value(t, rows(hs), "› ../\n  link/\n  sub/\n  A.txt                    5 B\n  b.odin                 2.0 K\n\n")

	// Enter opens a directory; Backspace goes back up, to it.
	ui = frame(hs, key(.Down), key(.Down), key(.Enter))
	widgets.file_picker(ui, area, &fp)
	testing.expect(t, strings.has_suffix(fp.dir, "sub"))
	testing.expect_value(t, rows(hs), "› ../\n  inner.txt\n\n\n\n\n")
	ui = frame(hs, key(.Backspace))
	widgets.file_picker(ui, area, &fp)
	e, _, ok := widgets.file_picker_selected(&fp)
	testing.expect(t, ok && e.name == "sub" && e.is_dir)

	// Alt+H shows the dotfiles and keeps the selection.
	ui = frame(hs, ch('h', {.Alt}))
	widgets.file_picker(ui, area, &fp)
	testing.expect_value(t, rows(hs), "  ../\n  link/\n› sub/\n  .hidden\n  A.txt\n  b.odin\n")
	e, _, _ = widgets.file_picker_selected(&fp)
	testing.expect_value(t, e.name, "sub")

	// Extensions narrow the files; Enter on one returns its path.
	ui = frame(hs, key(.End), key(.Enter))
	path: string
	path, ok = widgets.file_picker(ui, area, &fp, {extensions = {".ODIN"}})
	testing.expect_value(t, rows(hs), "  ../\n  link/\n  sub/\n› b.odin\n\n\n")
	testing.expect(t, ok)
	testing.expect_value(t, path, join(fp.dir, "b.odin"))

	// A directory that can't be read leaves it where it was, with the error on top.
	dir := strings.clone(fp.dir, context.temp_allocator)
	testing.expect(t, widgets.file_picker_open(&fp, join(tmp, "nope")) != nil)
	testing.expect_value(t, fp.dir, dir)
	ui = frame(hs)
	widgets.file_picker(ui, area, &fp)
	testing.expect(t, strings.has_prefix(screen_rows(&hs.buf)[0], "nope: "))

	// The filter types; Backspace edits it before it goes up.
	ui = frame(hs, ch('i'), ch('n'))
	widgets.file_picker(ui, area, &fp, {filter = true})
	testing.expect_value(t, rows(hs), "  link/\n› .hidden\n  b.odin\n\n\n\n/ in                       3/6")
	ui = frame(hs, key(.Backspace), key(.Backspace), key(.Backspace))
	widgets.file_picker(ui, area, &fp, {filter = true})
	testing.expect_value(t, fp.dir, os.dir(dir))
}

@(private = "file")
MENU_OPEN, MENU_SAVE, MENU_SAVE_AS, MENU_QUIT, MENU_UNDO, MENU_REDO, MENU_CUT, MENU_PNG, MENU_SVG, MENU_ABOUT :: 1, 2, 3, 4, 5, 6, 7, 8, 9, 10

@(private = "file")
Menu_Fixture :: struct {
	export: [2]widgets.Menu_Item,
	file:   [6]widgets.Menu_Item,
	edit:   [3]widgets.Menu_Item,
	help:   [1]widgets.Menu_Item,
	menus:  [3]widgets.Menu,
}

@(private = "file")
menu_fixture :: proc(f: ^Menu_Fixture) -> []widgets.Menu {
	f.export = {{label = "&PNG", id = MENU_PNG}, {label = "&SVG", id = MENU_SVG}}
	f.file = {
		{label = "&Open…", id = MENU_OPEN, shortcut = "Ctrl+O"},
		{label = "&Save", id = MENU_SAVE, shortcut = "Ctrl+S"},
		{label = "Save &As…", id = MENU_SAVE_AS, disabled = true},
		{label = "&Export", submenu = f.export[:]},
		{separator = true},
		{label = "&Quit", id = MENU_QUIT},
	}
	f.edit = {{label = "&Undo", id = MENU_UNDO}, {label = "&Redo", id = MENU_REDO}, {label = "Cu&t", id = MENU_CUT}}
	f.help = {{label = "&About", id = MENU_ABOUT}}
	f.menus = {{"&File", f.file[:]}, {"&Edit", f.edit[:]}, {"&Help", f.help[:]}}
	return f.menus[:]
}

@(private = "file")
right_click :: proc(x, y: int) -> input.Event {
	return input.Mouse{kind = .Press, button = .Right, x = x, y = y}
}

@(test)
menu_bar_opens_and_draws :: proc(t: ^testing.T) {
	hs := harness(30, 10)
	f: Menu_Fixture
	menus := menu_fixture(&f)
	bar: widgets.Menu_State
	bar_area := widgets.Rect{0, 0, 30, 1}

	ui := frame(hs)
	_, ok := widgets.menu_bar(ui, bar_area, menus, &bar)
	widgets.end(ui)
	testing.expect(t, !ok && !bar.open)
	expect_screen(t, &hs.buf, `
		 File  Edit  Help
	`)
	// Each title's mnemonic is underlined.
	expect_style(t, &hs.buf, {add = {.Underlined}}, `
		 #     #     #
	`)

	// Alt+F opens File under its title with the first item highlighted.
	// Disabled items are muted, the separator is a rule, Export has an arrow.
	ui = frame(hs, ch('f', {.Alt}))
	_, ok = widgets.menu_bar(ui, bar_area, menus, &bar)
	widgets.end(ui)
	testing.expect(t, bar.open && !ok)
	testing.expect_value(t, bar.menu, 0)
	testing.expect_value(t, bar.highlight[0], 0)
	testing.expect_value(t, len(widgets.unhandled(ui)), 0)
	expect_screen(t, &hs.buf, `
		 File  Edit  Help
		╭────────────────────╮
		│ Open…     Ctrl+O   │
		│ Save      Ctrl+S   │
		│ Save As…           │
		│ Export           ▸ │
		├────────────────────┤
		│ Quit               │
		╰────────────────────╯
	`)
	// The open title and the highlighted item are selected.
	expect_style(t, &hs.buf, widgets.DEFAULT_THEME.selected, `
		######

		 ####################
	`)
}

@(test)
menu_bar_keyboard :: proc(t: ^testing.T) {
	hs := harness(40, 12)
	f: Menu_Fixture
	menus := menu_fixture(&f)
	bar: widgets.Menu_State
	bar_area := widgets.Rect{0, 0, 40, 1}
	step :: proc(hs: ^Harness, area: widgets.Rect, menus: []widgets.Menu, bar: ^widgets.Menu_State, events: ..input.Event) -> (int, bool) {
		ui := frame(hs, ..events)
		id, ok := widgets.menu_bar(ui, area, menus, bar)
		widgets.end(ui)
		return id, ok
	}

	// F10 opens the first menu. ↓ skips the disabled item and goes into Export's row.
	step(hs, bar_area, menus, &bar, key(.F10))
	testing.expect(t, bar.open)
	step(hs, bar_area, menus, &bar, key(.Down), key(.Down))
	testing.expect_value(t, bar.highlight[0], 3)

	// → opens the submenu beside its item; ← closes it.
	step(hs, bar_area, menus, &bar, key(.Right))
	testing.expect_value(t, bar.level, 1)
	testing.expect_value(t, bar.highlight[1], 0)
	rows := screen_rows(&hs.buf)
	testing.expect_value(t, rows[4], "│ Save As…           │╭─────╮")
	testing.expect_value(t, rows[5], "│ Export           ▸ ││ PNG │")
	step(hs, bar_area, menus, &bar, key(.Left))
	testing.expect_value(t, bar.level, 0)
	testing.expect(t, bar.open)

	// ↓ past the separator, wrapping around to the top; ↑ wraps back.
	step(hs, bar_area, menus, &bar, key(.Down))
	testing.expect_value(t, bar.highlight[0], 5)
	step(hs, bar_area, menus, &bar, key(.Down))
	testing.expect_value(t, bar.highlight[0], 0)
	step(hs, bar_area, menus, &bar, key(.Up), key(.Home))
	testing.expect_value(t, bar.highlight[0], 0)
	step(hs, bar_area, menus, &bar, key(.End))
	testing.expect_value(t, bar.highlight[0], 5)

	// → on an item without a submenu goes to the next menu, ← back, wrapping.
	step(hs, bar_area, menus, &bar, key(.Right))
	testing.expect_value(t, bar.menu, 1)
	testing.expect_value(t, bar.highlight[0], 0)
	step(hs, bar_area, menus, &bar, key(.Left), key(.Left))
	testing.expect_value(t, bar.menu, 2)
	// Alt+letter switches menus while open.
	step(hs, bar_area, menus, &bar, ch('e', {.Alt}))
	testing.expect_value(t, bar.menu, 1)

	// Enter chooses the highlighted item and closes; the rest of the frame is dropped.
	id, ok := step(hs, bar_area, menus, &bar, key(.Down), key(.Enter), key(.Down))
	testing.expect(t, ok)
	testing.expect_value(t, id, MENU_REDO)
	testing.expect(t, !bar.open)

	// A mnemonic chooses at once, in the deepest menu; an item with a
	// submenu opens it. Disabled items have none.
	step(hs, bar_area, menus, &bar, ch('f', {.Alt}))
	_, ok = step(hs, bar_area, menus, &bar, ch('a'))
	testing.expect(t, !ok && bar.open)
	step(hs, bar_area, menus, &bar, ch('E'))
	testing.expect_value(t, bar.level, 1)
	id, ok = step(hs, bar_area, menus, &bar, ch('s'))
	testing.expect(t, ok)
	testing.expect_value(t, id, MENU_SVG)

	// Esc closes a submenu, then the menu.
	step(hs, bar_area, menus, &bar, key(.F10))
	step(hs, bar_area, menus, &bar, ch('e'))
	testing.expect_value(t, bar.level, 1)
	step(hs, bar_area, menus, &bar, key(.Esc))
	testing.expect(t, bar.open && bar.level == 0)
	step(hs, bar_area, menus, &bar, key(.Esc))
	testing.expect(t, !bar.open)
}

@(test)
menu_bar_mouse :: proc(t: ^testing.T) {
	hs := harness(40, 12)
	f: Menu_Fixture
	menus := menu_fixture(&f)
	bar: widgets.Menu_State
	bar_area := widgets.Rect{0, 0, 40, 1}
	list: widgets.List_State
	items := []string{"a", "b"}
	step :: proc(hs: ^Harness, area: widgets.Rect, menus: []widgets.Menu, bar: ^widgets.Menu_State, list: ^widgets.List_State, items: []string, events: ..input.Event) -> (int, bool) {
		ui := frame(hs, ..events)
		id, ok := widgets.menu_bar(ui, area, menus, bar)
		widgets.list(ui, {0, 10, 40, 2}, items, list)
		widgets.end(ui)
		return id, ok
	}

	// A click on a title opens it with nothing highlighted.
	step(hs, bar_area, menus, &bar, &list, items, click(7, 0))
	testing.expect(t, bar.open)
	testing.expect_value(t, bar.menu, 1)
	testing.expect_value(t, bar.highlight[0], -1)

	// Moving onto another title opens that one; onto an item highlights it.
	step(hs, bar_area, menus, &bar, &list, items, move(2, 0), move(4, 2))
	testing.expect_value(t, bar.menu, 0)
	testing.expect_value(t, bar.highlight[0], 0)
	// Onto a disabled item: nothing is highlighted.
	step(hs, bar_area, menus, &bar, &list, items, move(4, 4))
	testing.expect_value(t, bar.highlight[0], -1)
	// Onto an item with a submenu: it opens, nothing highlighted in it.
	step(hs, bar_area, menus, &bar, &list, items, move(4, 5))
	testing.expect_value(t, bar.level, 1)
	testing.expect_value(t, bar.highlight[1], -1)
	step(hs, bar_area, menus, &bar, &list, items, move(24, 6))
	testing.expect_value(t, bar.highlight[1], 1)
	// Back to another item of the first menu closes the submenu.
	step(hs, bar_area, menus, &bar, &list, items, move(4, 2))
	testing.expect_value(t, bar.level, 0)

	// While open the menu takes every event: the list under it sees no click.
	step(hs, bar_area, menus, &bar, &list, items, move(4, 5))
	id, ok := step(hs, bar_area, menus, &bar, &list, items, click(24, 6), click(2, 11))
	testing.expect(t, ok)
	testing.expect_value(t, id, MENU_SVG)
	testing.expect_value(t, list.selected, 0)

	// A click on a disabled item or the separator does nothing.
	step(hs, bar_area, menus, &bar, &list, items, click(2, 0))
	_, ok = step(hs, bar_area, menus, &bar, &list, items, click(4, 4), click(4, 6))
	testing.expect(t, !ok && bar.open)
	// A click on the open title closes it, and so does one outside.
	step(hs, bar_area, menus, &bar, &list, items, click(2, 0))
	testing.expect(t, !bar.open)
	step(hs, bar_area, menus, &bar, &list, items, click(2, 0))
	step(hs, bar_area, menus, &bar, &list, items, click(30, 10))
	testing.expect(t, !bar.open)
	testing.expect_value(t, list.selected, 0)
}

@(test)
context_menu_opens_at_the_click_and_stays_on_screen :: proc(t: ^testing.T) {
	hs := harness(24, 8)
	items := []widgets.Menu_Item{
		{label = "&Copy", id = 1, shortcut = "C"},
		{label = "&Paste", id = 2},
		{separator = true},
		{label = "&Delete", id = 3},
	}
	ctx: widgets.Menu_State

	// A left click does nothing; a right one opens it at the pointer.
	ui := frame(hs, click(2, 1))
	widgets.context_menu(ui, ui.area, items, &ctx)
	testing.expect(t, !ctx.open)
	ui = frame(hs, right_click(2, 1))
	widgets.context_menu(ui, ui.area, items, &ctx)
	widgets.end(ui)
	testing.expect(t, ctx.open)
	testing.expect_value(t, ctx.x, 2)
	testing.expect_value(t, ctx.y, 1)
	expect_screen(t, &hs.buf, `

		  ╭───────────╮
		  │ Copy    C │
		  │ Paste     │
		  ├───────────┤
		  │ Delete    │
		  ╰───────────╯
	`)

	// Near the corner it shifts left and up.
	ui = frame(hs, click(0, 0))
	widgets.context_menu(ui, ui.area, items, &ctx)
	testing.expect(t, !ctx.open)
	ui = frame(hs, right_click(20, 6))
	widgets.context_menu(ui, ui.area, items, &ctx)
	widgets.end(ui)
	expect_screen(t, &hs.buf, `


		           ╭───────────╮
		           │ Copy    C │
		           │ Paste     │
		           ├───────────┤
		           │ Delete    │
		           ╰───────────╯
	`)

	// Its keys are a menu's; ↓ skips the separator.
	ui = frame(hs, key(.Down), key(.Down), key(.Down))
	widgets.context_menu(ui, ui.area, items, &ctx)
	testing.expect_value(t, ctx.highlight[0], 3)
	ui = frame(hs, key(.Enter))
	id, ok := widgets.context_menu(ui, ui.area, items, &ctx)
	testing.expect(t, ok)
	testing.expect_value(t, id, 3)

	// Outside `area` the right button is left alone; context_menu_open opens it anyway.
	ui = frame(hs, right_click(2, 1))
	widgets.context_menu(ui, {10, 0, 14, 8}, items, &ctx)
	testing.expect(t, !ctx.open)
	widgets.context_menu_open(&ctx, 2, 1)
	ui = frame(hs)
	widgets.context_menu(ui, {10, 0, 14, 8}, items, &ctx)
	ui = frame(hs, ch('p'))
	id, ok = widgets.context_menu(ui, {10, 0, 14, 8}, items, &ctx)
	testing.expect(t, ok)
	testing.expect_value(t, id, 2)
}

@(test)
menu_label_ampersands :: proc(t: ^testing.T) {
	hs := harness(20, 1)
	menus := []widgets.Menu{{"Fish && C&hips", nil}, {"_x", nil}}
	bar: widgets.Menu_State
	ui := frame(hs)
	widgets.menu_bar(ui, ui.area, menus, &bar)
	expect_screen(t, &hs.buf, `
		 Fish & Chips  _x
	`)
	expect_style(t, &hs.buf, {add = {.Underlined}}, `
		         #
	`)
}

// A right press on a list or tree row selects it and is left for a
// context_menu drawn after, which opens on that row.
@(test)
context_menu_after_a_list_and_a_tree :: proc(t: ^testing.T) {
	hs := harness(30, 8)
	items := []string{"a", "b", "c"}
	menu := []widgets.Menu_Item{{label = "&Open", id = 1}}
	list: widgets.List_State
	ctx: widgets.Menu_State

	ui := frame(hs, right_click(1, 2))
	widgets.list(ui, {0, 0, 10, 3}, items, &list)
	widgets.context_menu(ui, {0, 0, 10, 3}, menu, &ctx)
	testing.expect_value(t, list.selected, 2)
	testing.expect(t, !list.activated)
	testing.expect(t, ctx.open)
	testing.expect_value(t, ctx.y, 2)

	f: Tree_Fixture
	nodes := tree_fixture(&f)
	tree: widgets.Tree_State
	ctx = {}
	// On a branch's arrow it selects without toggling.
	ui = frame(hs, right_click(0, 0))
	widgets.tree(ui, {0, 0, 20, 5}, nodes, &tree)
	widgets.context_menu(ui, {0, 0, 20, 5}, menu, &ctx)
	testing.expect(t, !f.src)
	testing.expect(t, ctx.open)
	ctx = {}
	ui = frame(hs, right_click(5, 1))
	widgets.tree(ui, {0, 0, 20, 5}, nodes, &tree)
	widgets.context_menu(ui, {0, 0, 20, 5}, menu, &ctx)
	testing.expect_value(t, tree.selected, 4) // README.md, after the closed src
	testing.expect(t, ctx.open)
}

@(test)
date_arithmetic :: proc(t: ^testing.T) {
	testing.expect_value(t, widgets.date_add_days({2026, 12, 31}, 1), widgets.Date{2027, 1, 1})
	testing.expect_value(t, widgets.date_add_days({2024, 3, 1}, -1), widgets.Date{2024, 2, 29})
	testing.expect_value(t, widgets.date_add_months({2026, 1, 31}, 1), widgets.Date{2026, 2, 28})
	testing.expect_value(t, widgets.date_add_months({2024, 1, 31}, 1), widgets.Date{2024, 2, 29})
	testing.expect_value(t, widgets.date_add_months({2026, 1, 15}, -1), widgets.Date{2025, 12, 15})
	testing.expect_value(t, widgets.date_add_months({2026, 12, 15}, 13), widgets.Date{2028, 1, 15})
	testing.expect_value(t, widgets.date_add_months({2026, 3, 15}, -27), widgets.Date{2023, 12, 15})
	testing.expect_value(t, widgets.date_diff({2026, 12, 8}, {2027, 1, 8}), 31)
	testing.expect_value(t, widgets.date_diff({2024, 3, 1}, {2024, 2, 1}), -29)
	testing.expect_value(t, widgets.date_weekday({2026, 12, 8}), .Tuesday)
	testing.expect_value(t, widgets.date_string({2026, 3, 5}), "2026-03-05")
	testing.expect_value(t, widgets.date_string({}), "")
	testing.expect(t, !widgets.date_valid({}))
	testing.expect(t, !widgets.date_valid({2026, 2, 30}))
	testing.expect(t, widgets.date_valid(widgets.local_today()))
}

@(test)
widget_calendar :: proc(t: ^testing.T) {
	hs := harness(21, 8)
	area := widgets.Rect{0, 0, 21, 8}
	today := widgets.Date{2026, 12, 8}
	events := []widgets.Date{{2026, 12, 24}, {2027, 1, 1}}
	cal: widgets.Calendar_State

	// The cursor starts on today; nothing is chosen yet.
	ui := frame(hs)
	testing.expect(t, !widgets.calendar(ui, area, &cal, {today = today, marked = events}))
	testing.expect_value(t, cal.cursor, today)
	expect_screen(t, &hs.buf, `
		‹   December 2026   ›
		Mo Tu We Th Fr Sa Su
		30  1  2  3  4  5  6
		 7  8  9 10 11 12 13
		14 15 16 17 18 19 20
		21 22 23 24•25 26 27
		28 29 30 31  1• 2  3
		 4  5  6  7  8  9 10
	`)
	expect_style(t, &hs.buf, {fg = .Cyan, add = {.Bold}}, `



		   ##
	`)

	// Keys move the cursor: a day, a week, a month; Enter chooses.
	ui = frame(hs, key(.Right), key(.Down), key(.Page_Down))
	widgets.focus(ui, &cal)
	testing.expect(t, !widgets.calendar(ui, area, &cal, {today = today}))
	testing.expect_value(t, cal.cursor, widgets.Date{2027, 1, 16})
	ui = frame(hs, key(.End), key(.Page_Up, {.Shift}), key(.Enter))
	testing.expect(t, widgets.calendar(ui, area, &cal, {today = today}))
	testing.expect_value(t, cal.selected, widgets.Date{2026, 1, 31})
	testing.expect_value(t, len(widgets.unhandled(ui)), 0)
	ui = frame(hs, ch('t'), key(.Home), ch('l'), ch('j'), ch(' '))
	testing.expect(t, widgets.calendar(ui, area, &cal, {today = today}))
	testing.expect_value(t, cal.selected, widgets.Date{2026, 12, 9})

	// Sunday first, with the caller's names.
	names := widgets.Calendar_Options{today = today, sunday_first = true}
	names.months[11] = "Dekabr"
	names.weekdays = {"Be", "Ça", "Ç", "Ca", "C", "Ş", "B"}
	ui = frame(hs)
	widgets.calendar(ui, area, &cal, names)
	expect_rows(t, screen_rows(&hs.buf)[:3], "‹    Dekabr 2026    ›", "B  Be Ça Ç  Ca C  Ş", "29 30  1  2  3  4  5")

	// A click on a day chooses it, even in the next month; ‹ › and the wheel turn the month.
	ui = frame(hs, click(13, 7))
	testing.expect(t, widgets.calendar(ui, area, &cal, {today = today}))
	testing.expect_value(t, cal.selected, widgets.Date{2027, 1, 8})
	testing.expect_value(t, cal.cursor.month, 1)
	ui = frame(hs, click(0, 0), click(0, 0), input.Mouse{kind = .Scroll, button = .Wheel_Down, x = 5, y = 4})
	testing.expect(t, !widgets.calendar(ui, area, &cal, {today = today}))
	testing.expect_value(t, cal.cursor, widgets.Date{2026, 12, 8})
	ui = frame(hs, click(20, 0))
	widgets.calendar(ui, area, &cal, {today = today})
	testing.expect_value(t, cal.cursor, widgets.Date{2027, 1, 8})

	// Unfocused, keys are left alone.
	ui = frame(hs, key(.Right))
	widgets.focus(ui, nil)
	widgets.calendar(ui, area, &cal, {today = today})
	testing.expect_value(t, len(widgets.unhandled(ui)), 1)
}

@(test)
widget_date_picker :: proc(t: ^testing.T) {
	hs := harness(26, 12)
	area := widgets.Rect{1, 0, 14, 1}
	opts := widgets.Calendar_Options{today = {2026, 12, 8}, placeholder = "Pick a day"}
	dp: widgets.Calendar_State

	ui := frame(hs)
	widgets.focus(ui, &dp)
	testing.expect(t, !widgets.date_picker(ui, area, &dp, opts))
	widgets.end(ui)
	expect_rows(t, screen_rows(&hs.buf)[:1], "  Pick a day ▾")

	// Enter opens it under the field, on today.
	ui = frame(hs, key(.Enter))
	widgets.date_picker(ui, area, &dp, opts)
	widgets.end(ui)
	testing.expect(t, dp.open)
	expect_screen(t, &hs.buf, `
		  Pick a day ▴
		 ╭─────────────────────╮
		 │‹   December 2026   ›│
		 │Mo Tu We Th Fr Sa Su │
		 │30  1  2  3  4  5  6 │
		 │ 7  8  9 10 11 12 13 │
		 │14 15 16 17 18 19 20 │
		 │21 22 23 24 25 26 27 │
		 │28 29 30 31  1  2  3 │
		 │ 4  5  6  7  8  9 10 │
		 ╰─────────────────────╯
	`)

	// While open it takes every event; Enter chooses and closes.
	ui = frame(hs, key(.Right), ch('q'))
	testing.expect(t, !widgets.date_picker(ui, area, &dp, opts))
	testing.expect_value(t, len(widgets.unhandled(ui)), 0)
	ui = frame(hs, key(.Enter))
	testing.expect(t, widgets.date_picker(ui, area, &dp, opts))
	testing.expect(t, !dp.open)
	testing.expect_value(t, dp.selected, widgets.Date{2026, 12, 9})
	widgets.end(ui)
	expect_rows(t, screen_rows(&hs.buf)[:2], "  2026-12-09 ▾", "")

	// Esc closes without choosing; a click outside too; ‹ keeps it open.
	ui = frame(hs, click(3, 0))
	widgets.date_picker(ui, area, &dp, opts)
	testing.expect_value(t, dp.cursor, widgets.Date{2026, 12, 9})
	ui = frame(hs, key(.Left), key(.Esc), key(.Enter))
	testing.expect(t, !widgets.date_picker(ui, area, &dp, opts))
	testing.expect(t, !dp.open)
	ui = frame(hs, key(.Enter))
	widgets.date_picker(ui, area, &dp, opts)
	ui = frame(hs, click(2, 2))
	widgets.date_picker(ui, area, &dp, opts)
	testing.expect(t, dp.open)
	testing.expect_value(t, dp.cursor.month, 11)
	ui = frame(hs, click(25, 11))
	testing.expect(t, !widgets.date_picker(ui, area, &dp, opts))
	testing.expect(t, !dp.open)

	// A click on a day chooses it.
	ui = frame(hs, key(.Enter))
	widgets.date_picker(ui, area, &dp, opts)
	ui = frame(hs, click(5, 6))
	testing.expect(t, widgets.date_picker(ui, area, &dp, opts))
	testing.expect_value(t, dp.selected, widgets.Date{2026, 12, 15})
	testing.expect(t, !dp.open)
}

@(private = "file")
MD_SAMPLE :: "# Title\n\nSome **bold** and *it*, `code`,\na [link](https://x.org).\n\n- one\n- two\n  - deep\n- [x] done\n\n> quoted\n\n```odin\nx := 1 // c\n```\n\n| A | B |\n|---|--:|\n| a | 22 |\n\n---\nend\n"

@(test)
widget_markdown :: proc(t: ^testing.T) {
	hs := harness(24, 22)
	doc: widgets.Markdown
	widgets.markdown_parse(&doc, MD_SAMPLE)
	defer widgets.markdown_destroy(&doc)

	ui := frame(hs)
	// Drawing allocates nothing but temp memory.
	{
		context.allocator = runtime.panic_allocator()
		testing.expect_value(t, widgets.markdown_view(ui, {0, 0, 24, 22}, &doc), 21)
	}
	expect_screen(t, &hs.buf, `
		Title
		━━━━━━━━━━━━━━━━━━━━━━━━

		Some bold and it, code,
		a link.

		• one
		• two
		  ◦ deep
		☑ done

		│ quoted

		 x := 1 // c

		A   B
		a  22

		────────────────────────

		end
	`)
	has :: proc(hs: ^Harness, x, y: int, st: style.Style) -> bool {
		return cell_has_style(buffer.get(&hs.buf, x, y), st)
	}
	testing.expect(t, has(hs, 0, 0, {add = {.Bold}}))             // the heading
	testing.expect(t, has(hs, 5, 3, {add = {.Bold}}) && !has(hs, 4, 3, {add = {.Bold}}))
	testing.expect(t, has(hs, 14, 3, {add = {.Italic}}))
	testing.expect(t, has(hs, 18, 3, {bg = .Bright_Black}))       // `code`
	testing.expect(t, has(hs, 2, 4, {fg = .Cyan, add = {.Underlined}}))
	testing.expect_value(t, buffer.link_url(&hs.buf, buffer.get(&hs.buf, 3, 4).link), "https://x.org")
	testing.expect(t, has(hs, 0, 6, {fg = .Cyan}))                // the bullet
	testing.expect(t, has(hs, 0, 11, {fg = .Bright_Black}))       // the quote's bar
	testing.expect(t, has(hs, 2, 11, {fg = .Bright_Black}))       // quoted text is muted
	testing.expect(t, has(hs, 8, 13, {fg = .Bright_Black, bg = .Bright_Black, add = {.Italic}})) // an Odin comment
	testing.expect(t, has(hs, 20, 13, {bg = .Bright_Black}))      // the block's background
	testing.expect(t, !has(hs, 0, 16, {bg = .Cyan}))              // no selected row in a table
	testing.expect_value(t, widgets.markdown_height(&doc, 24), 21)
	testing.expect_value(t, widgets.markdown_height(&doc, 10), 23)

	// Re-parsing replaces the document.
	widgets.markdown_parse(&doc, "Hello")
	ui = frame(hs)
	testing.expect_value(t, widgets.markdown_view(ui, {0, 0, 24, 22}, &doc), 1)
	expect_screen(t, &hs.buf, `
		Hello
	`)
}

@(test)
widget_markdown_scrolls :: proc(t: ^testing.T) {
	hs := harness(20, 4)
	doc: widgets.Markdown
	widgets.markdown_parse(&doc, "a\n\nb\n\nc\n\nd\n\ne")
	defer widgets.markdown_destroy(&doc)
	st: widgets.Scroll_State

	ui := frame(hs, key(.Down), key(.Down))
	widgets.focus(ui, &st)
	testing.expect_value(t, widgets.markdown_view(ui, {0, 0, 20, 4}, &doc, &st, {scrollbar = true}), 9)
	testing.expect_value(t, st.offset, 2)
	expect_rows(t, screen_rows(&hs.buf), "b                  │", "                   ┃", "c                  │", "                   │")
	ui = frame(hs, key(.End))
	widgets.markdown_view(ui, {0, 0, 20, 4}, &doc, &st, {scrollbar = true})
	testing.expect_value(t, st.offset, 5)
	ui = frame(hs, input.Mouse{kind = .Scroll, button = .Wheel_Up, x = 1, y = 1})
	widgets.markdown_view(ui, {0, 0, 20, 4}, &doc, &st)
	testing.expect_value(t, st.offset, 2)
	// max_width keeps lines short.
	widgets.markdown_parse(&doc, "one two three four")
	ui = frame(hs)
	widgets.markdown_view(ui, {0, 0, 20, 4}, &doc, nil, {max_width = 9})
	expect_rows(t, screen_rows(&hs.buf), "one two", "three", "four", "")
}

@(test)
widget_markdown_inline :: proc(t: ^testing.T) {
	hs := harness(40, 3)
	doc: widgets.Markdown
	defer widgets.markdown_destroy(&doc)
	show :: proc(hs: ^Harness, doc: ^widgets.Markdown, src: string) -> string {
		widgets.markdown_parse(doc, src)
		ui := frame(hs)
		widgets.markdown_view(ui, {0, 0, 40, 3}, doc)
		return screen_rows(&hs.buf)[0]
	}
	testing.expect_value(t, show(hs, &doc, `5 * 3 * 2 and \*not\* snake_case_name`), "5 * 3 * 2 and *not* snake_case_name")
	testing.expect_value(t, show(hs, &doc, "``a ` b`` ~one~ ![logo](l.png) <b>"), "a ` b ~one~ logo <b>")
	testing.expect_value(t, show(hs, &doc, "### Third ###"), "Third")
	testing.expect_value(t, show(hs, &doc, "<mailto:me@x.org> [a [b] c](u)"), "me@x.org a [b] c")
	testing.expect_value(t, buffer.link_url(&hs.buf, buffer.get(&hs.buf, 9, 0).link), "u")
	testing.expect_value(t, show(hs, &doc, "**bold\nstill** no"), "bold still no")
	expect_style(t, &hs.buf, {add = {.Bold}}, `
		#### #####
	`)
	testing.expect_value(t, show(hs, &doc, "    indented code"), " indented code")
	testing.expect_value(t, show(hs, &doc, "3) three\n10. ten"), "3) three")
	testing.expect_value(t, show(hs, &doc, ""), "")
}

// Closing indented code read its lines as spans (#102): a line after it
// panicked, or, after a hard break earlier on, its last line was dropped.
@(test)
widget_markdown_code_then_text :: proc(t: ^testing.T) {
	hs := harness(20, 8)
	doc: widgets.Markdown
	defer widgets.markdown_destroy(&doc)
	widgets.markdown_parse(&doc, "    code\nx")
	ui := frame(hs)
	widgets.markdown_view(ui, {0, 0, 20, 8}, &doc)
	expect_screen(t, &hs.buf, `
		 code

		x
	`)
	widgets.markdown_parse(&doc, "a  \nb\n\n    one\n    two\n\nx")
	ui = frame(hs)
	widgets.markdown_view(ui, {0, 0, 20, 8}, &doc)
	expect_screen(t, &hs.buf, `
		a
		b

		 one
		 two

		x
	`)
}

@(test)
widget_table_no_selection :: proc(t: ^testing.T) {
	hs := harness(10, 3)
	cols := []widgets.Column{{title = "A", width = 3}}
	rows := [][]string{{"x"}, {"y"}}
	st: widgets.Table_State
	ui := frame(hs, key(.Down), move(1, 2))
	widgets.focus(ui, &st)
	widgets.table(ui, {0, 0, 10, 3}, cols, rows, &st, {no_selection = true})
	testing.expect_value(t, st.selected, 0)
	testing.expect_value(t, len(widgets.unhandled(ui)), 2)
	// No row is selected or hovered (the header is cyan already).
	for y in 1 ..< 3 {
		testing.expect(t, !cell_has_style(buffer.get(&hs.buf, 0, y), {bg = .Cyan}))
		testing.expect(t, !cell_has_style(buffer.get(&hs.buf, 0, y), {fg = .Cyan}))
	}
}

@(test)
widget_autocomplete :: proc(t: ^testing.T) {
	hs := harness(20, 6)
	commands := []string{"commit", "checkout", "cherry-pick", "push", "pull"}
	ac: widgets.Autocomplete_State
	defer widgets.autocomplete_destroy(&ac)
	area := widgets.Rect{0, 0, 14, 1}
	opts := widgets.Autocomplete_Options{separators = " "}

	ui := frame(hs)
	widgets.focus(ui, &ac)
	testing.expect(t, !widgets.autocomplete(ui, area, commands, &ac, opts))
	widgets.end(ui)
	testing.expect(t, !ac.open)

	// Typing opens the matches under the field and previews the first.
	ui = frame(hs, ..typed("git ch"))
	testing.expect(t, widgets.autocomplete(ui, area, commands, &ac, opts))
	widgets.end(ui)
	testing.expect(t, ac.open)
	expect_rows(t, screen_rows(&hs.buf),
		"git checkout",
		"╭────────────╮",
		"│› checkout  │",
		"│  cherry-pi…│",
		"╰────────────╯",
		"")
	expect_style(t, &hs.buf, style.patch(widgets.DEFAULT_THEME.input, widgets.DEFAULT_THEME.muted), `
	      ######        
	                    
	                    
	                    
	                    
	                    `)
	testing.expect_value(t, hs.cursor.x, 6)

	// ↓ moves to the next, Tab takes it: only the word is replaced.
	ui = frame(hs, key(.Down), key(.Tab))
	testing.expect(t, widgets.autocomplete(ui, area, commands, &ac, opts))
	widgets.end(ui)
	testing.expect(t, !ac.open)
	testing.expect_value(t, widgets.input_text(&ac.input), "git cherry-pick")
	testing.expect_value(t, len(widgets.unhandled(ui)), 0)

	// One undo step brings the typed word back.
	ui = frame(hs, ch('z', {.Ctrl}))
	widgets.autocomplete(ui, area, commands, &ac, opts)
	widgets.end(ui)
	testing.expect_value(t, widgets.input_text(&ac.input), "git ch")

	// Closed, Tab and Enter are not the list's: Tab is left to the app,
	// Enter submits.
	ui = frame(hs, key(.Esc))
	widgets.autocomplete(ui, area, commands, &ac, opts)
	widgets.end(ui)
	ui = frame(hs, key(.Tab), key(.Enter))
	widgets.autocomplete(ui, area, commands, &ac, opts)
	widgets.end(ui)
	testing.expect(t, !ac.open)
	testing.expect(t, ac.input.submitted)
	testing.expect_value(t, len(widgets.unhandled(ui)), 1)
	testing.expect_value(t, widgets.input_text(&ac.input), "git ch")

	// ↓ opens it on an empty word too, with every command.
	ui = frame(hs, ch(' '), key(.Down))
	widgets.autocomplete(ui, area, commands, &ac, opts)
	widgets.end(ui)
	testing.expect(t, ac.open)
	expect_rows(t, screen_rows(&hs.buf),
		"t ch", // still scrolled from "git cherry-pick"
		"╭────────────╮",
		"│› commit   ┃│",
		"│  checkout ││",
		"│  cherry-p…││",
		"╰────────────╯")
}

@(test)
widget_autocomplete_popup_takes_the_mouse_and_leaves_keys :: proc(t: ^testing.T) {
	hs := harness(20, 6)
	tags := []string{"bug", "build", "docs"}
	ac: widgets.Autocomplete_State
	defer widgets.autocomplete_destroy(&ac)
	area := widgets.Rect{0, 0, 14, 1}

	ui := frame(hs, ch('b'))
	widgets.focus(ui, &ac)
	widgets.autocomplete(ui, area, tags, &ac)
	widgets.end(ui)
	testing.expect(t, ac.open)

	// While open, keys it doesn't use still reach the app, and widgets
	// drawn before it see no clicks on its rows.
	list: widgets.List_State
	ui = frame(hs, ch('c', {.Ctrl}))
	widgets.autocomplete(ui, area, tags, &ac)
	widgets.end(ui)
	got := widgets.unhandled(ui)
	testing.expect(t, len(got) == 1 && got[0].(input.Key).char == 'c')
	testing.expect(t, ac.open)

	// A click on the second row takes it.
	ui = frame(hs, click(3, 3))
	widgets.list(ui, {0, 0, 20, 6}, tags, &list)
	testing.expect(t, widgets.autocomplete(ui, area, tags, &ac))
	widgets.end(ui)
	testing.expect_value(t, widgets.input_text(&ac.input), "build")
	testing.expect_value(t, list.selected, 0)
	testing.expect(t, !ac.open)

	// A click outside closes it without taking anything.
	ui = frame(hs, key(.Backspace))
	widgets.autocomplete(ui, area, tags, &ac)
	widgets.end(ui)
	testing.expect(t, ac.open)
	ui = frame(hs, click(18, 5))
	testing.expect(t, !widgets.autocomplete(ui, area, tags, &ac))
	widgets.end(ui)
	testing.expect(t, !ac.open)
	testing.expect_value(t, widgets.input_text(&ac.input), "buil")

	// The wheel scrolls it; the selection may scroll out of view.
	many := []string{"a1", "a2", "a3", "a4", "a5", "a6"}
	widgets.input_set(&ac.input, "")
	ui = frame(hs, key(.Down))
	widgets.autocomplete(ui, area, many, &ac, {max_rows = 3})
	widgets.end(ui)
	testing.expect(t, ac.open)
	ui = frame(hs, wheel(3, 2, true))
	widgets.autocomplete(ui, area, many, &ac, {max_rows = 3})
	widgets.end(ui)
	testing.expect_value(t, ac.offset, 3)
	testing.expect_value(t, ac.selected, 0)
	ui = frame(hs, key(.Down))
	widgets.autocomplete(ui, area, many, &ac, {max_rows = 3})
	widgets.end(ui)
	testing.expect_value(t, ac.offset, 1) // ...until it moves
	ui = frame(hs, key(.Esc))
	widgets.autocomplete(ui, area, many, &ac, {max_rows = 3})
	widgets.end(ui)

	// Losing the focus closes it.
	widgets.input_set(&ac.input, "buil")
	ui = frame(hs, key(.Down))
	widgets.autocomplete(ui, area, tags, &ac)
	widgets.end(ui)
	testing.expect(t, ac.open)
	ui = frame(hs)
	widgets.focus(ui, &list)
	widgets.autocomplete(ui, area, tags, &ac)
	widgets.end(ui)
	testing.expect(t, !ac.open)
}

@(private = "file")
Files :: struct {
	dirs:  map[string][]string,
	asked: [dynamic]string, // the directories the source was asked about
}

@(test)
widget_autocomplete_source_completes_paths :: proc(t: ^testing.T) {
	hs := harness(30, 6)
	files: Files
	files.dirs = make(map[string][]string, context.temp_allocator)
	files.dirs[""] = {"docs/", "src/", "README.md"}
	files.dirs["src/"] = {"main.odin", "ui.odin"}
	files.asked = make([dynamic]string, context.temp_allocator)
	source :: proc(data: rawptr, before, token: string) -> []string {
		f := (^Files)(data)
		append(&f.asked, before)
		return f.dirs[before]
	}
	opts := widgets.Autocomplete_Options{separators = "/", source = source, source_data = &files}
	ac: widgets.Autocomplete_State
	defer widgets.autocomplete_destroy(&ac)
	area := widgets.Rect{0, 0, 20, 1}

	// "s" offers src/, Tab takes it; the next directory is offered as the
	// slash is accepted, in the same frame.
	ui := frame(hs, ch('s'))
	widgets.focus(ui, &ac)
	widgets.autocomplete(ui, area, nil, &ac, opts)
	widgets.end(ui)
	testing.expect(t, ac.open)
	ui = frame(hs, key(.Tab), ch('u'))
	widgets.autocomplete(ui, area, nil, &ac, opts)
	widgets.end(ui)
	testing.expect_value(t, widgets.input_text(&ac.input), "src/u")
	expect_rows(t, screen_rows(&hs.buf),
		"src/ui.odin",
		"╭──────────────────╮",
		"│› ui.odin         │",
		"╰──────────────────╯",
		"",
		"")
	testing.expect(t, slice.contains(files.asked[:], "src/"))

	ui = frame(hs, key(.Enter))
	widgets.autocomplete(ui, area, nil, &ac, opts)
	widgets.end(ui)
	testing.expect_value(t, widgets.input_text(&ac.input), "src/ui.odin")
	testing.expect(t, !ac.input.submitted) // Enter took the suggestion
}

@(private = "file")
Rows_Asked :: struct {
	calls: int,
	most:  int, // the highest row asked for
}

@(test)
widget_list_virtual_draws_like_list :: proc(t: ^testing.T) {
	items := []string{"Bakı", "Gəncə", "Şəki", "Lənkəran", "Quba", "Şuşa"}
	hints := []string{"1", "", "3", "", "5", ""}
	opts := widgets.List_Options{scrollbar = true}
	source :: proc(data: rawptr, i: int) -> (string, string) {
		items := []string{"Bakı", "Gəncə", "Şəki", "Lənkəran", "Quba", "Şuşa"}
		hints := []string{"1", "", "3", "", "5", ""}
		_ = data
		return items[i], hints[i]
	}
	a, b := harness(16, 4), harness(16, 4)
	sa, sb: widgets.List_State
	steps := [][]input.Event{{}, {key(.Down), key(.Down)}, {key(.End)}, {wheel(2, 1, false)}, {click(3, 2)}}
	for evs, step in steps {
		ui := frame(a, ..evs)
		widgets.focus(ui, &sa)
		ca := widgets.list(ui, ui.area, items, &sa, {scrollbar = true, hints = hints})
		ui = frame(b, ..evs)
		widgets.focus(ui, &sb)
		cb := widgets.list_virtual(ui, ui.area, len(items), source, nil, &sb, opts)
		testing.expectf(t, ca == cb && sa.selected == sb.selected && sa.offset == sb.offset, "step %d: %v %v %v / %v %v %v", step, ca, sa.selected, sa.offset, cb, sb.selected, sb.offset)
		expect_rows(t, screen_rows(&b.buf), ..screen_rows(&a.buf))
	}
}

@(test)
widget_list_virtual_asks_only_for_rows_on_screen :: proc(t: ^testing.T) {
	hs := harness(20, 5)
	asked: Rows_Asked
	source :: proc(data: rawptr, i: int) -> (string, string) {
		a := (^Rows_Asked)(data)
		a.calls += 1
		a.most = max(a.most, i)
		return fmt.tprintf("row %d", i), ""
	}
	st: widgets.List_State
	ui := frame(hs, key(.End))
	widgets.focus(ui, &st)
	testing.expect(t, widgets.list_virtual(ui, ui.area, 1_000_000, source, &asked, &st))
	testing.expect_value(t, st.selected, 999_999)
	testing.expect_value(t, st.offset, 999_995)
	testing.expect_value(t, asked.calls, 5)
	testing.expect_value(t, asked.most, 999_999)
	expect_rows(t, screen_rows(&hs.buf), "  row 999995", "  row 999996", "  row 999997", "  row 999998", "› row 999999")

	// A click selects the row under it; Enter activates.
	ui = frame(hs, click(4, 1), key(.Enter))
	widgets.list_virtual(ui, ui.area, 1_000_000, source, &asked, &st)
	testing.expect_value(t, st.selected, 999_996)
	testing.expect(t, st.activated)

	// The count shrinking keeps the selection in range.
	ui = frame(hs)
	widgets.list_virtual(ui, ui.area, 3, source, &asked, &st)
	testing.expect_value(t, st.selected, 2)
	testing.expect_value(t, st.offset, 0)
	ui = frame(hs)
	widgets.list_virtual(ui, ui.area, 0, source, &asked, &st)
	expect_rows(t, screen_rows(&hs.buf), "", "", "", "", "")
}

@(test)
widget_table_virtual_draws_like_table :: proc(t: ^testing.T) {
	rows := [][]string{{"1", "Bakı", "2.3"}, {"2", "Gəncə", "0.3"}, {"3", "Şəki", "0.06"}, {"4", "Quba", "0.04"}}
	source :: proc(data: rawptr, row: int) -> []string {
		return (^[][]string)(data)[row]
	}
	cols := []widgets.Column{{title = "#", width = 2}, {title = "City", width = layout.fill()}, {title = "M", width = 5, align = .Right}}
	opts := widgets.Table_Options{scrollbar = true, sortable = true}
	a, b := harness(20, 4), harness(20, 4)
	sa, sb: widgets.Table_State
	steps := [][]input.Event{{}, {key(.Down)}, {key(.End)}, {ch('>')}, {click(5, 0)}}
	for evs, step in steps {
		ui := frame(a, ..evs)
		widgets.focus(ui, &sa)
		widgets.table(ui, ui.area, cols, rows, &sa, opts)
		ui = frame(b, ..evs)
		widgets.focus(ui, &sb)
		widgets.table_virtual(ui, ui.area, cols, len(rows), source, &rows, &sb, opts)
		testing.expectf(t, sa.selected == sb.selected && sa.offset == sb.offset && sa.sort == sb.sort && sa.sorted == sb.sorted, "step %d", step)
		expect_rows(t, screen_rows(&b.buf), ..screen_rows(&a.buf))
	}
	testing.expect_value(t, sb.sort, 1) // the header click sorted by City: the app's to do
	testing.expect(t, sb.sorted)
}

@(test)
diff_lines_is_a_minimal_diff :: proc(t: ^testing.T) {
	// Random small texts over a tiny alphabet, so lines repeat a lot: the
	// diff must rebuild both texts, and remove and add as few lines as the
	// longest common subsequence allows.
	r := rand.create(t.seed)
	gen := rand.default_random_generator(&r)
	words := []string{"a", "b", "c", "d"}
	for _ in 0 ..< 300 {
		mk :: proc(words: []string, gen: runtime.Random_Generator) -> []string {
			out := make([]string, rand.int_max(9, gen), context.temp_allocator)
			for &s in out { s = words[rand.int_max(len(words), gen)] }
			return out
		}
		a, b := mk(words, gen), mk(words, gen)
		old := strings.join(a, "\n", context.temp_allocator)
		new := strings.join(b, "\n", context.temp_allocator)
		lines := widgets.diff_lines(old, new, context.temp_allocator)
		got_a := make([dynamic]string, context.temp_allocator)
		got_b := make([dynamic]string, context.temp_allocator)
		edits := 0
		for l in lines {
			if l.kind != .Added { append(&got_a, l.text); testing.expect_value(t, l.old, len(got_a)) }
			if l.kind != .Removed { append(&got_b, l.text); testing.expect_value(t, l.new, len(got_b)) }
			if l.kind != .Same { edits += 1 }
		}
		testing.expect(t, slice.equal(got_a[:], a), old)
		testing.expect(t, slice.equal(got_b[:], b), new)
		// the LCS length, by the usual table
		lcs := make([][]int, len(a) + 1, context.temp_allocator)
		for &row in lcs { row = make([]int, len(b) + 1, context.temp_allocator) }
		for i := len(a) - 1; i >= 0; i -= 1 {
			for j := len(b) - 1; j >= 0; j -= 1 {
				lcs[i][j] = lcs[i + 1][j + 1] + 1 if a[i] == b[j] else max(lcs[i + 1][j], lcs[i][j + 1])
			}
		}
		if !testing.expectf(t, edits == len(a) + len(b) - 2 * lcs[0][0], "%q -> %q: %d edits", old, new, edits) {
			return
		}
	}
}

@(test)
diff_lines_numbers_and_order :: proc(t: ^testing.T) {
	lines := widgets.diff_lines("a\nb\nc\n", "a\nB\nc\nd\n", context.temp_allocator)
	want := []widgets.Diff_Line{{.Same, 1, 1, "a"}, {.Removed, 2, 0, "b"}, {.Added, 0, 2, "B"}, {.Same, 3, 3, "c"}, {.Added, 0, 4, "d"}}
	testing.expect(t, slice.equal(lines, want), fmt.tprint(lines))
	added, removed := widgets.diff_stats(lines)
	testing.expect(t, added == 2 && removed == 1)
	testing.expect_value(t, len(widgets.diff_lines("", "", context.temp_allocator)), 0)
	testing.expect_value(t, len(widgets.diff_lines("x\r\n", "x\n", context.temp_allocator)), 1)
}

@(test)
diff_parse_reads_git_output :: proc(t: ^testing.T) {
	patch := `diff --git a/x.txt b/x.txt
index 1234567..89abcde 100644
--- a/x.txt
+++ b/x.txt
@@ -3,3 +3,3 @@ fn
 three
--- four
+++ four
 five
\ No newline at end of file
@@ -10 +10,2 @@
 ten
+eleven
`
	lines := widgets.diff_parse(patch, context.temp_allocator)
	want := []widgets.Diff_Line{
		{.Header, 0, 0, "diff --git a/x.txt b/x.txt"},
		{.Header, 0, 0, "index 1234567..89abcde 100644"},
		{.Header, 0, 0, "--- a/x.txt"},
		{.Header, 0, 0, "+++ b/x.txt"},
		{.Hunk, 0, 0, "@@ -3,3 +3,3 @@ fn"},
		{.Same, 3, 3, "three"},
		{.Removed, 4, 0, "-- four"}, // a removed line that starts with "--"
		{.Added, 0, 4, "++ four"},
		{.Same, 5, 5, "five"},
		{.Hunk, 0, 0, "@@ -10 +10,2 @@"},
		{.Same, 10, 10, "ten"},
		{.Added, 0, 11, "eleven"},
	}
	testing.expect_value(t, len(lines), len(want))
	for w, i in want {
		if i < len(lines) { testing.expectf(t, lines[i] == w, "line %d: %v, want %v", i, lines[i], w) }
	}
}

@(test)
widget_diff_view_unified_folds_and_marks_words :: proc(t: ^testing.T) {
	hs := harness(30, 8)
	old := "one\ntwo\nthree\nfour\nfive\nsix\nlet x = 1\nseven\n"
	new := "one\ntwo\nthree\nfour\nfive\nsix\nlet y = 1\nseven\neight\n"
	lines := widgets.diff_lines(old, new, context.temp_allocator)
	st: widgets.Diff_State
	ui := frame(hs)
	widgets.diff_view(ui, ui.area, lines, &st, {context_lines = 1})
	expect_rows(t, screen_rows(&hs.buf),
		"      ⋯ 5 unchanged lines",
		"6 6   six",
		"7   - let x = 1",
		"  7 + let y = 1",
		"8 8   seven",
		"  9 + eight",
		"",
		"")
	theme := widgets.DEFAULT_THEME
	expect_style(t, &hs.buf, style.patch(style.patch(theme.text, theme.diff_add), theme.diff_add_word), `
	                              
	                              
	                              
	          #                   
	                              
	                              
	                              
	                              `)
	expect_style(t, &hs.buf, style.patch(theme.text, theme.diff_remove), `
	                              
	                              
	    # #### ####               
	                              
	                              
	                              
	                              
	                              `)
}

@(test)
widget_diff_view_side_by_side_and_jumps :: proc(t: ^testing.T) {
	hs := harness(31, 4)
	old := "a\nb\nc\nd\ne\nf\ng\nh\n"
	new := "a\nB\nc\nd\ne\nf\ng\nH\nI\n"
	lines := widgets.diff_lines(old, new, context.temp_allocator)
	st: widgets.Diff_State
	ui := frame(hs)
	widgets.focus(ui, &st)
	widgets.diff_view(ui, ui.area, lines, &st, {side_by_side = true})
	expect_rows(t, screen_rows(&hs.buf),
		"1   a          │1   a",
		"2 - b          │2 + B",
		"3   c          │3   c",
		"4   d          │4   d")

	// n goes to the next change, two rows under the top; N back.
	ui = frame(hs, ch('n'), ch('n'))
	widgets.diff_view(ui, ui.area, lines, &st, {side_by_side = true})
	testing.expect_value(t, st.offset, 5)
	expect_rows(t, screen_rows(&hs.buf),
		"6   f          │6   f",
		"7   g          │7   g",
		"8 - h          │8 + H",
		"               │9 + I")
	ui = frame(hs, ch('N'))
	widgets.diff_view(ui, ui.area, lines, &st, {side_by_side = true})
	testing.expect_value(t, st.offset, 0)
	ui = frame(hs, ch('N'))
	widgets.diff_view(ui, ui.area, lines, &st, {side_by_side = true})
	testing.expect_value(t, len(widgets.unhandled(ui)), 1) // no change before: left to the app
}

@(test)
diff_lines_past_the_edit_limit_stays_exact_on_unique_lines :: proc(t: ^testing.T) {
	// More changes than DIFF_MAX_EDITS, spread among equal lines: the
	// patience fallback still finds them one by one.
	a, b: strings.Builder
	strings.builder_init(&a, context.temp_allocator)
	strings.builder_init(&b, context.temp_allocator)
	changes := 0
	for i in 0 ..< 3 * widgets.DIFF_MAX_EDITS {
		fmt.sbprintf(&a, "line %d\n", i)
		if i % 2 == 0 {
			fmt.sbprintf(&b, "changed %d\n", i)
			changes += 1
		} else {
			fmt.sbprintf(&b, "line %d\n", i)
		}
	}
	lines := widgets.diff_lines(strings.to_string(a), strings.to_string(b), context.temp_allocator)
	added, removed := widgets.diff_stats(lines)
	testing.expect_value(t, added, changes)
	testing.expect_value(t, removed, changes)
	old_n, new_n := 0, 0
	for l in lines {
		if l.kind != .Added { old_n += 1; testing.expect_value(t, l.old, old_n) }
		if l.kind != .Removed { new_n += 1; testing.expect_value(t, l.new, new_n) }
	}
}
