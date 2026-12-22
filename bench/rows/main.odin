// Times frames of list_virtual and table_virtual over a million rows, each
// frame paging down, against a plain list given all million strings (built
// once, outside the timing, and once a frame, as an app without a virtual
// list would have to).
// Run: ./build.sh bench   (or odin run bench/rows -o:speed)
package main

import "core:fmt"
import "core:mem/virtual"
import "core:time"
import "../../buffer"
import "../../input"
import "../../layout"
import "../../widgets"

W :: 200
H :: 60
COUNT :: 1_000_000
ITER :: 200

main :: proc() {
	buf: buffer.Buffer
	buffer.init(&buf, {0, 0, W, H})
	defer buffer.destroy(&buf)
	mem: widgets.Memory
	cursor: widgets.Cursor
	page_down := []input.Event{input.Key{code = .Page_Down}}

	line :: proc(_: rawptr, i: int) -> (string, string) {
		return fmt.tprintf("line %d", i + 1), fmt.tprintf("%d KiB", i % 977)
	}
	cells :: proc(_: rawptr, row: int) -> []string {
		out := make([]string, 4, context.temp_allocator)
		out[0], out[1], out[2], out[3] = fmt.tprint(row + 1), fmt.tprintf("name %d", row * 7 % COUNT), fmt.tprint(row % 977), "ok"
		return out
	}
	columns := []widgets.Column{{title = "#", width = 8, align = .Right}, {title = "Name", width = layout.fill()}, {title = "Size", width = 6, align = .Right}, {title = "", width = 4}}

	frame :: proc(buf: ^buffer.Buffer, mem: ^widgets.Memory, cursor: ^widgets.Cursor, events: []input.Event, state: rawptr) -> ^widgets.Ui {
		buffer.reset(buf)
		ui := widgets.begin(buf, events, mem, cursor)
		widgets.focus(ui, state)
		return ui
	}

	sw: time.Stopwatch
	list: widgets.List_State
	for _ in 0 ..< ITER {
		time.stopwatch_start(&sw)
		ui := frame(&buf, &mem, &cursor, page_down, &list)
		widgets.list_virtual(ui, buf.area, COUNT, line, nil, &list, {scrollbar = true})
		widgets.end(ui)
		time.stopwatch_stop(&sw)
		free_all(context.temp_allocator)
	}
	report("list_virtual, 1M rows", sw, ITER)

	time.stopwatch_reset(&sw)
	table: widgets.Table_State
	for _ in 0 ..< ITER {
		time.stopwatch_start(&sw)
		ui := frame(&buf, &mem, &cursor, page_down, &table)
		widgets.table_virtual(ui, buf.area, columns, COUNT, cells, nil, &table, {scrollbar = true, sortable = true})
		widgets.end(ui)
		time.stopwatch_stop(&sw)
		free_all(context.temp_allocator)
	}
	report("table_virtual, 1M rows", sw, ITER)

	// The same list given every string: built once...
	arena: virtual.Arena
	_ = virtual.arena_init_growing(&arena)
	defer virtual.arena_destroy(&arena)
	items := make([]string, COUNT, virtual.arena_allocator(&arena))
	for &s, i in items { s = fmt.aprintf("line %d", i + 1, allocator = virtual.arena_allocator(&arena)) }
	time.stopwatch_reset(&sw)
	list = {}
	for _ in 0 ..< ITER {
		time.stopwatch_start(&sw)
		ui := frame(&buf, &mem, &cursor, page_down, &list)
		widgets.list(ui, buf.area, items, &list, {scrollbar = true})
		widgets.end(ui)
		time.stopwatch_stop(&sw)
		free_all(context.temp_allocator)
	}
	report("list, 1M strings kept", sw, ITER)

	// ...and once a frame.
	SLOW :: 5
	time.stopwatch_reset(&sw)
	list = {}
	for _ in 0 ..< SLOW {
		time.stopwatch_start(&sw)
		fresh := make([]string, COUNT, context.temp_allocator)
		for &s, i in fresh { s = fmt.tprintf("line %d", i + 1) }
		ui := frame(&buf, &mem, &cursor, page_down, &list)
		widgets.list(ui, buf.area, fresh, &list, {scrollbar = true})
		widgets.end(ui)
		time.stopwatch_stop(&sw)
		free_all(context.temp_allocator)
	}
	report("list, 1M strings built a frame", sw, SLOW)
}

report :: proc(name: string, sw: time.Stopwatch, iter: int) {
	d := time.stopwatch_duration(sw)
	fmt.printfln("%-32s %7.3f ms/frame  (%dx%d)", name, time.duration_milliseconds(d) / f64(iter), W, H)
}
