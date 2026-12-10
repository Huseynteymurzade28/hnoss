package tests

import "core:testing"
import hnoss ".."
import "../backend"
import "../buffer"
import "../input"

@(test)
cursor_report_is_a_reply_only_when_awaited :: proc(t: ^testing.T) {
	p: input.Parser
	input.parser_init(&p, context.temp_allocator)
	events := make([dynamic]input.Event, context.temp_allocator)

	// Typing around it is kept, and it may arrive in pieces.
	input.await_cursor(&p)
	for chunk in ([]string{"a\x1b[1", "2;5Rb"}) {
		input.feed(&p, transmute([]u8)chunk, &events)
	}
	testing.expect(t, !p.awaiting_cursor)
	testing.expect_value(t, p.cursor_x, 4)
	testing.expect_value(t, p.cursor_y, 11)
	testing.expect_value(t, len(events), 2)

	// Not awaited, it's Shift+F3 again.
	shift_f3 := "\x1b[1;2R"
	clear(&events)
	input.feed(&p, transmute([]u8)shift_f3, &events)
	testing.expect_value(t, len(events), 1)
	testing.expect(t, input.is_key(events[0], .F3, {.Shift}))
	testing.expect_value(t, p.cursor_y, 11)
}

@(test)
other_keys_are_not_cursor_reports :: proc(t: ^testing.T) {
	p: input.Parser
	input.parser_init(&p, context.temp_allocator)
	events := make([dynamic]input.Event, context.temp_allocator)
	input.await_cursor(&p)
	keys := "\x1b[A\x1b[1;5C\x1bORR\x1b[0;0R"
	input.feed(&p, transmute([]u8)keys, &events)
	testing.expect(t, p.awaiting_cursor)
	testing.expect_value(t, len(events), 5)
}

@(test)
print_above_needs_inline_mode :: proc(t: ^testing.T) {
	term: hnoss.Terminal
	hnoss.print_above(&term, "nothing")
	testing.expect_value(t, len(term.inline.above), 0)
}

@(test)
diff_of_an_area_further_down_moves_there :: proc(t: ^testing.T) {
	prev, next: buffer.Buffer
	area := buffer.Rect{0, 7, 10, 3}
	buffer.init(&prev, area, context.temp_allocator)
	buffer.init(&next, area, context.temp_allocator)
	buffer.set_string(&next, 2, 8, "hi")
	out := make([dynamic]u8, context.temp_allocator)
	buffer.diff(&prev, &next, &out)
	testing.expect_value(t, string(out[:]), "\x1b[9;3Hhi")
}

@(test)
inline_is_not_a_default_option :: proc(t: ^testing.T) {
	testing.expect(t, hnoss.DEFAULT_OPTIONS & {.Inline, .Inline_Clear} == backend.Options{})
}
