package hnoss

import "core:time"
import "backend"
import "buffer"
import "input"
import "pen"

// Inline mode: the program owns `height` rows of the main screen, starting
// at `top`. Frames are drawn at their real place on the screen, so the diff
// and the mouse need nothing special; what's left is to find that place
// and to make room there.
@(private)
Inline :: struct {
	height:     int, // what init was asked for; 0 = not inline
	top:        int, // first screen row of the area
	cols, rows: int, // the terminal size that `top` was found for
	cursor:     int, // the row of the area end_frame left the cursor on
	lost:       bool, // something else wrote to the terminal: find a new place
	above:      [dynamic]Above, // lines to print above the area, see print_above
}

@(private)
Above :: struct {
	text:   string, // owned
	markup: bool,
}

// Prints lines above the inline area, like a log that scrolls up into the
// terminal's scrollback while the area stays put. `src` is markup (see
// pen.markup), wrapped to the terminal's width; with `markup = false` it is
// printed as it is, which is what text from elsewhere needs.
//
// The lines show up with the next frame (or deinit). Does nothing outside
// inline mode.
print_above :: proc(t: ^Terminal, src: string, markup := true) {
	if t.inline.height <= 0 {
		return
	}
	owned := make([]u8, len(src), t.allocator)
	copy(owned, src)
	append(&t.inline.above, Above{string(owned), markup})
}

// Finds the first place for the area: from the cursor's line on, or the
// next line if there is something before the cursor.
@(private)
inline_start :: proc(t: ^Terminal, cols, rows: int) {
	b := &t.backend
	t.inline.lost = false
	x, y, ok := ask_cursor(t)
	if !ok {
		// Somewhere unknown: the bottom of the screen is always free once
		// scrolled.
		x, y = 1, rows - 1
		buffer.move_to(&b.out, 0, y)
	}
	if x > 0 {
		backend.write(b, "\r\n")
		y += 1
	}
	inline_reserve(t, min(y, rows - 1), cols, rows)
}

// Makes room for the area from `row`, where the cursor is, scrolling the
// screen if there isn't enough below.
@(private = "file")
inline_reserve :: proc(t: ^Terminal, row, cols, rows: int) {
	h := min(t.inline.height, rows)
	for _ in 1 ..< h {
		backend.write(&t.backend, "\n") // raw mode: straight down
	}
	bottom := min(row + h - 1, rows - 1)
	t.inline.top = bottom - h + 1
	t.inline.cols, t.inline.rows = cols, rows
	t.needs_clear = true
	backend.set_inline_rows(&t.backend, t.inline.top, bottom)
}

// Brings the area up to date with resizes, suspends and print_above.
// Returns where it is now.
@(private)
inline_update :: proc(t: ^Terminal, cols, rows: int) -> Rect {
	in_ := &t.inline
	b := &t.backend
	switch {
	case in_.lost:
		inline_start(t, cols, rows)
	case cols != in_.cols || rows != in_.rows:
		// The terminal moved the lines around (and rewrapped them), and
		// the cursor along with them: it tells where the area is now.
		top := min(in_.top, rows - 1)
		if _, y, ok := ask_cursor(t); ok {
			top = y - in_.cursor
		}
		top = clamp(top, 0, rows - 1)
		in_.cursor = 0
		backend.write(b, backend.RESET_SGR)
		buffer.move_to(&b.out, 0, top)
		backend.write(b, backend.CLEAR_BELOW)
		inline_reserve(t, top, cols, rows)
	}
	area := Rect{0, in_.top, cols, min(in_.height, rows)}
	if len(in_.above) > 0 {
		write_above(t)
		area.y = in_.top
	}
	// Only moved: the buffers keep what they show.
	for &buf in t.buffers {
		if buf.area.width == area.width && buf.area.height == area.height {
			buf.area = area
			buf.clip = area
		}
	}
	return area
}

// Replaces the area by the queued lines, followed by room for the area
// again. The frame that follows ends the synchronized update.
@(private = "file")
write_above :: proc(t: ^Terminal) {
	in_ := &t.inline
	b := &t.backend
	backend.write(b, buffer.BEGIN_SYNC)
	backend.write(b, backend.RESET_SGR)
	y := in_.top
	buffer.move_to(&b.out, 0, y)
	backend.write(b, backend.CLEAR_BELOW)

	for a in in_.above {
		count := pen.begin(nil, {0, 0, in_.cols, 0})
		write_line(&count, a)
		n := max(pen.finish(&count), 1)

		lines, blank: Buffer
		defer buffer.destroy(&lines)
		defer buffer.destroy(&blank)
		area := Rect{0, 0, in_.cols, n}
		if buffer.init(&lines, area, t.allocator) != nil ||
		   buffer.init(&blank, {0, 0, in_.cols, 1}, t.allocator) != nil {
			panic("hnoss: out of memory printing lines")
		}
		p := pen.begin(&lines, area)
		write_line(&p, a)
		pen.finish(&p)

		// One row at a time, as each may scroll the screen.
		for i in 0 ..< n {
			row := lines
			row.cells = lines.cells[i * in_.cols:][:in_.cols]
			row.area = {0, y, in_.cols, 1}
			blank.area = row.area
			buffer.diff(&blank, &row, &b.out, t.color_depth, t.output_features)
			buffer.move_to(&b.out, 0, y)
			backend.write(b, "\n")
			y = min(y + 1, in_.rows - 1)
		}
		delete(a.text, t.allocator)
	}
	resize(&in_.above, 0)
	inline_reserve(t, y, in_.cols, in_.rows)

	write_line :: proc(p: ^Pen, a: Above) {
		if a.markup {
			pen.markup(p, a.text)
		} else {
			pen.write(p, a.text)
		}
	}
}

// Between frames the cursor is at the top of the area unless it is shown,
// so that a resize, which moves it along with the text, tells where the
// area went. Remembers its row.
@(private)
inline_park_cursor :: proc(t: ^Terminal) {
	if t.inline.height <= 0 {
		return
	}
	if t.cursor_shown {
		t.inline.cursor = t.frame.cursor.y - t.inline.top
	} else {
		buffer.move_to(&t.backend.out, 0, t.inline.top)
		t.inline.cursor = 0
	}
}

// Before deinit: prints what is still queued, and puts the last frame back
// if it was erased since.
@(private)
inline_finish :: proc(t: ^Terminal) {
	defer {
		for a in t.inline.above { delete(a.text, t.allocator) }
		delete(t.inline.above)
		t.inline.above = nil
	}
	if t.inline.height <= 0 || t.error != .None {
		return
	}
	b := &t.backend
	front := &t.buffers[1 - t.current]
	if len(t.inline.above) > 0 {
		sz, err := backend.size(b)
		if err != .None {
			return
		}
		inline_update(t, sz.cols, sz.rows)
	}
	if !t.needs_clear {
		return
	}
	if t.frame_count > 0 && front.area.y == t.inline.top && front.area.width == t.inline.cols {
		back := &t.buffers[t.current]
		buffer.reset(back)
		buffer.diff(back, front, &b.out, t.color_depth, t.output_features)
	}
	backend.write(b, buffer.END_SYNC)
}

// Asks the terminal where the cursor is. Keys that arrive meanwhile are
// kept for the next poll_events. Not ok if the terminal doesn't answer.
@(private = "file")
ask_cursor :: proc(t: ^Terminal) -> (x, y: int, ok: bool) {
	if t.parser.awaiting_cursor {
		return // it never answered last time; don't wait again
	}
	backend.write(&t.backend, input.CURSOR_QUERY)
	if backend.flush(&t.backend) != .None {
		return
	}
	input.await_cursor(&t.parser)
	start := time.tick_now()
	buf: [512]u8 // not read_buf, which poll_events may be in the middle of
	for t.parser.awaiting_cursor {
		left := CAPS_TIMEOUT_MS - int(time.duration_milliseconds(time.tick_since(start)))
		if left <= 0 {
			return
		}
		res, err := backend.read(&t.backend, buf[:], left)
		if err != .None {
			t.error = err
			return
		}
		input.feed(&t.parser, buf[:res.n], &t.early_events, t.allocator)
		if res.resized {
			if sz, serr := backend.size(&t.backend); serr == .None {
				append(&t.early_events, Resize{sz.cols, sz.rows})
			}
		}
	}
	return t.parser.cursor_x, t.parser.cursor_y, true
}
