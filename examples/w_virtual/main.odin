// Widget example: virtual rows. A list and a table over a million rows each,
// made up as they are drawn: only the rows on screen are ever asked for.
// Tab switches between them; ↑↓ PgUp PgDn Home End, click and wheel as in
// any list. The table sorts by a header click or < > I.
//   q  quit
package main

import "core:fmt"
import "core:os"
import "core:slice"
import "core:time"
import hnoss "../.."
import "../../backend"

COUNT :: 1_000_000

SYLLABLES := [?]string{"ba", "da", "ga", "ka", "la", "ma", "na", "ra", "sa", "ta", "za", "şə"}

// Row i's name, from 2 or 3 syllables picked by i.
name_parts :: proc(i: int) -> (parts: [3]int, n: int) {
	h := u32(i) * 2654435761
	S :: len(SYLLABLES)
	parts = {int(h % S), int(h / S % S), int(h / (S * S) % S)}
	return parts, 2 + int(h >> 28 & 1)
}

score :: proc(i: int) -> int {
	return int((u32(i) * 40503 + 7) % 1000)
}

// The table's rows in display order: order[k] is the row shown k-th.
Data :: struct {
	order: []i32,
	keys:  []u64, // the sort column's key of every row, while sorting
}

line :: proc(_: rawptr, i: int) -> (string, string) {
	return fmt.tprintf("Line %d", i + 1), fmt.tprintf("%d", score(i))
}

cells :: proc(data: rawptr, k: int) -> []string {
	d := (^Data)(data)
	i := int(d.order[k])
	parts, n := name_parts(i)
	name := fmt.tprintf("%s%s%s", SYLLABLES[parts[0]], SYLLABLES[parts[1]], SYLLABLES[parts[2]] if n == 3 else "")
	out := make([]string, 3, context.temp_allocator)
	out[0], out[1], out[2] = fmt.tprint(i + 1), name, fmt.tprint(score(i))
	return out
}

// Sorts `order` by the state's column: each row's key once, then the indexes.
sort_rows :: proc(d: ^Data, st: ^hnoss.Table_State) {
	st.sorted = false
	col, ok := st.sort.?
	if !ok { return }
	for &k, i in d.keys {
		switch col {
		case 0: k = u64(i)
		case 1:
			// syllables are all one width, so comparing their indexes in order
			// (a missing third one first) is comparing the names
			parts, n := name_parts(i)
			S :: u64(len(SYLLABLES) + 1)
			k = ((u64(parts[0]) * S + u64(parts[1])) * S + (u64(parts[2]) + 1 if n == 3 else 0)) << 32 | u64(i)
		case 2: k = u64(score(i)) << 32 | u64(i)
		}
	}
	context.user_ptr = d
	slice.sort_by(d.order, proc(a, b: i32) -> bool {
		d := (^Data)(context.user_ptr)
		return d.keys[a] < d.keys[b]
	})
	if st.descending { slice.reverse(d.order) }
}

main :: proc() {
	context.assertion_failure_proc = backend.assertion_failure_proc

	term, err := hnoss.init(hnoss.DEFAULT_OPTIONS + {.Mouse_Capture})
	if err != .None {
		fmt.eprintfln("hnoss: init failed: %v", err)
		os.exit(1)
	}
	defer hnoss.deinit(&term)

	data := Data{make([]i32, COUNT), make([]u64, COUNT)}
	defer delete(data.order)
	defer delete(data.keys)
	for &o, i in data.order { o = i32(i) }

	columns := []hnoss.Column{
		{title = "[b]#[/]", width = 8, align = .Right},
		{title = "[b]Name[/]", width = hnoss.fill()},
		{title = "[b]Score[/]", width = 6, align = .Right},
	}
	list: hnoss.List_State
	table: hnoss.Table_State
	last: time.Duration
	events: []hnoss.Event
	loop: for {
		start := time.tick_now()
		f := hnoss.begin_frame(&term)
		ui := hnoss.ui(f, events)
		area := f.area
		footer := hnoss.cut_bottom(&area, 1)
		hnoss.label(ui, footer, fmt.tprintf(" [dim]Tab switch · ↑↓ PgUp PgDn Home End · < > I sort · q quit · last frame %.2f ms[/]", time.duration_milliseconds(last)))
		hnoss.focus_order(ui, {&list, &table})

		halves := hnoss.split(area, .Horizontal, [?]hnoss.Size{hnoss.percent(40), hnoss.fill()})
		inner := hnoss.box(ui, halves[0], "[b]list_virtual[/] · 1 000 000 lines", {focused = hnoss.focused(ui, &list)})
		hnoss.list_virtual(ui, inner, COUNT, line, nil, &list, {scrollbar = true})
		inner = hnoss.box(ui, halves[1], "[b]table_virtual[/] · 1 000 000 rows", {focused = hnoss.focused(ui, &table)})
		if table.sorted { sort_rows(&data, &table) }
		hnoss.table_virtual(ui, inner, columns, COUNT, cells, &data, &table, {scrollbar = true, sortable = true})

		for ev in hnoss.unhandled(ui) {
			if hnoss.is_char(ev, 'q') || hnoss.is_char(ev, 'c', {.Ctrl}) {
				break loop
			}
		}
		hnoss.end_frame(&term)
		last = time.tick_since(start)
		free_all(context.temp_allocator)
		events = hnoss.poll_events(&term, hnoss.timeout(&term, -1))
		if term.error != .None {
			break
		}
	}
}
