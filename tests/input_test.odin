package tests

import "core:testing"
import "core:time"
import "../input"

// Feeds `bytes` in one go, then flushes, and returns the events.
@(private = "file")
parse :: proc(bytes: string, flush := true) -> []input.Event {
	p: input.Parser
	input.parser_init(&p, context.temp_allocator)
	events := make([dynamic]input.Event, context.temp_allocator)
	input.feed(&p, transmute([]u8)bytes, &events)
	if flush {
		input.flush(&p, &events)
	}
	return events[:]
}

@(private = "file")
expect_events :: proc(t: ^testing.T, bytes: string, want: ..input.Event, loc := #caller_location) {
	got := parse(bytes)
	if !testing.expectf(t, len(got) == len(want), "%q: got %d events %v, want %v", bytes, len(got), got, want, loc = loc) {
		return
	}
	for i in 0 ..< len(want) {
		testing.expectf(t, got[i] == want[i], "%q: event %d = %v, want %v", bytes, i, got[i], want[i], loc = loc)
	}
}

@(private = "file")
key :: proc(code: input.Key_Code, mods: input.Key_Modifiers = {}) -> input.Event {
	return input.Key{code = code, mods = mods}
}

@(private = "file")
ch :: proc(r: rune, mods: input.Key_Modifiers = {}) -> input.Event {
	return input.Key{code = .Char, char = r, mods = mods}
}

@(test)
input_plain_text_and_utf8 :: proc(t: ^testing.T) {
	expect_events(t, "aZ", ch('a'), ch('Z'))
	expect_events(t, "ö世🎉", ch('ö'), ch('世'), ch('🎉'))
}

@(test)
input_control_keys :: proc(t: ^testing.T) {
	expect_events(t, "\r", key(.Enter))
	expect_events(t, "\t", key(.Tab))
	expect_events(t, "\x7f", key(.Backspace))
	expect_events(t, "\x08", key(.Backspace))
	expect_events(t, "\x03", ch('c', {.Ctrl}))
	expect_events(t, "\n", ch('j', {.Ctrl}))
	expect_events(t, "\x00", ch(' ', {.Ctrl}))
	expect_events(t, "\x1c\x1f", ch('\\', {.Ctrl}), ch('_', {.Ctrl}))
}

@(test)
input_lone_esc_waits_for_flush :: proc(t: ^testing.T) {
	testing.expect_value(t, len(parse("\x1b", flush = false)), 0)
	expect_events(t, "\x1b", key(.Esc))
	expect_events(t, "\x1b\x1b", key(.Esc), key(.Esc))
}

@(test)
input_alt_keys :: proc(t: ^testing.T) {
	expect_events(t, "\x1ba", ch('a', {.Alt}))
	expect_events(t, "\x1b\x7f", key(.Backspace, {.Alt}))
	expect_events(t, "\x1b\x01", ch('a', {.Alt, .Ctrl}))
	expect_events(t, "\x1bö", ch('ö', {.Alt}))
	// An unfinished CSI / SS3 introducer at the end is Alt+[ / Alt+O.
	expect_events(t, "\x1b[", ch('[', {.Alt}))
	expect_events(t, "\x1bO", ch('O', {.Alt}))
}

@(test)
input_arrows_and_nav :: proc(t: ^testing.T) {
	expect_events(t, "\x1b[A\x1b[B\x1b[C\x1b[D", key(.Up), key(.Down), key(.Right), key(.Left))
	expect_events(t, "\x1bOA\x1bOH\x1bOF", key(.Up), key(.Home), key(.End)) // application mode
	expect_events(t, "\x1b[H\x1b[F\x1b[1~\x1b[4~", key(.Home), key(.End), key(.Home), key(.End))
	expect_events(t, "\x1b[2~\x1b[3~\x1b[5~\x1b[6~", key(.Insert), key(.Delete), key(.Page_Up), key(.Page_Down))
	expect_events(t, "\x1b[Z", key(.Back_Tab, {.Shift}))
}

@(test)
input_modifiers_via_csi :: proc(t: ^testing.T) {
	expect_events(t, "\x1b[1;2A", key(.Up, {.Shift}))
	expect_events(t, "\x1b[1;3D", key(.Left, {.Alt}))
	expect_events(t, "\x1b[1;5C", key(.Right, {.Ctrl}))
	expect_events(t, "\x1b[1;8H", key(.Home, {.Shift, .Alt, .Ctrl}))
	expect_events(t, "\x1b[3;5~", key(.Delete, {.Ctrl}))
	expect_events(t, "\x1b[1;9A", key(.Up, {.Super}))
}

@(test)
input_function_keys :: proc(t: ^testing.T) {
	expect_events(t, "\x1bOP\x1bOQ\x1bOR\x1bOS", key(.F1), key(.F2), key(.F3), key(.F4))
	expect_events(t, "\x1b[11~\x1b[15~\x1b[17~\x1b[21~\x1b[23~\x1b[24~",
		key(.F1), key(.F5), key(.F6), key(.F10), key(.F11), key(.F12))
	expect_events(t, "\x1b[1;2P", key(.F1, {.Shift}))
	expect_events(t, "\x1b[15;5~", key(.F5, {.Ctrl}))
}

@(test)
input_csi_u :: proc(t: ^testing.T) {
	expect_events(t, "\x1b[13;5u", key(.Enter, {.Ctrl}))
	expect_events(t, "\x1b[97;5u", ch('a', {.Ctrl}))
}

@(test)
input_sgr_mouse :: proc(t: ^testing.T) {
	expect_events(t, "\x1b[<0;10;5M", input.Mouse{kind = .Press, button = .Left, x = 9, y = 4})
	expect_events(t, "\x1b[<0;10;5m", input.Mouse{kind = .Release, button = .Left, x = 9, y = 4})
	expect_events(t, "\x1b[<2;1;1M", input.Mouse{kind = .Press, button = .Right})
	expect_events(t, "\x1b[<32;3;4M", input.Mouse{kind = .Drag, button = .Left, x = 2, y = 3})
	expect_events(t, "\x1b[<35;3;4M", input.Mouse{kind = .Move, x = 2, y = 3})
	expect_events(t, "\x1b[<64;1;1M\x1b[<65;1;1M", input.Mouse{kind = .Scroll, button = .Wheel_Up},
		input.Mouse{kind = .Scroll, button = .Wheel_Down})
	expect_events(t, "\x1b[<20;300;200M", input.Mouse{kind = .Press, button = .Left, x = 299, y = 199, mods = {.Shift, .Ctrl}})
}

@(test)
input_bracketed_paste :: proc(t: ^testing.T) {
	got := parse("x\x1b[200~hello\x1b[A\r\nworld\x1b[201~y")
	testing.expect_value(t, len(got), 3)
	testing.expect_value(t, got[0], ch('x'))
	p, ok := got[1].(input.Paste)
	testing.expect(t, ok)
	testing.expect_value(t, p.text, "hello\x1b[A\r\nworld") // escape sequences stay literal
	testing.expect_value(t, got[2], ch('y'))
}

@(test)
input_sequences_split_across_reads :: proc(t: ^testing.T) {
	p: input.Parser
	input.parser_init(&p, context.temp_allocator)
	events := make([dynamic]input.Event, context.temp_allocator)

	// CSI split in the middle, then a UTF-8 char split in the middle.
	input.feed(&p, transmute([]u8)string("\x1b[1;"), &events)
	testing.expect_value(t, len(events), 0)
	testing.expect(t, input.has_pending(&p))
	input.feed(&p, transmute([]u8)string("5A\xe4\xb8"), &events)
	input.feed(&p, transmute([]u8)string("\x96"), &events)
	testing.expect_value(t, len(events), 2)
	testing.expect_value(t, events[0], key(.Up, {.Ctrl}))
	testing.expect_value(t, events[1], ch('世'))
	testing.expect(t, !input.has_pending(&p))

	// Paste whose end marker arrives split.
	clear(&events)
	input.feed(&p, transmute([]u8)string("\x1b[200~ab"), &events)
	input.feed(&p, transmute([]u8)string("c\x1b[20"), &events)
	testing.expect_value(t, len(events), 0)
	input.feed(&p, transmute([]u8)string("1~"), &events)
	testing.expect_value(t, len(events), 1)
	testing.expect_value(t, events[0].(input.Paste).text, "abc")
}

@(test)
input_focus_reports :: proc(t: ^testing.T) {
	expect_events(t, "\x1b[I", input.Focus{gained = true})
	expect_events(t, "\x1b[O", input.Focus{gained = false})
	expect_events(t, "a\x1b[Ob\x1b[Ic", ch('a'), input.Focus{}, ch('b'), input.Focus{gained = true}, ch('c'))

	// Split across reads: a lone ESC [ waits for the final byte.
	p: input.Parser
	input.parser_init(&p, context.temp_allocator)
	events := make([dynamic]input.Event, context.temp_allocator)
	input.feed(&p, transmute([]u8)string("\x1b["), &events)
	testing.expect_value(t, len(events), 0)
	input.feed(&p, transmute([]u8)string("O"), &events)
	testing.expect_value(t, len(events), 1)
	testing.expect_value(t, events[0], input.Event(input.Focus{}))
	testing.expect(t, input.is_focus(events[0], false))
	testing.expect(t, !input.is_focus(events[0], true))
}

@(test)
input_garbage_is_dropped :: proc(t: ^testing.T) {
	expect_events(t, "\x1b[?1;2c" + "a", ch('a'))       // DA reply
	expect_events(t, "\x1b[2I" + "b", ch('b'))          // CSI I with a param isn't focus
	expect_events(t, "\x80\xff" + "c", ch('c'))          // invalid UTF-8
	expect_events(t, "\x1b[99~" + "d", ch('d'))          // unknown ~ key
}

// Sequences kitty sends with the keyboard protocol's "disambiguate" flag.
@(test)
input_kitty_disambiguated_keys :: proc(t: ^testing.T) {
	expect_events(t, "\x1b[27u", key(.Esc))                       // Esc: no timeout needed
	expect_events(t, "\x1b[105;5u", ch('i', {.Ctrl}))            // Ctrl+I, not Tab
	expect_events(t, "\x1b[104;5u", ch('h', {.Ctrl}))            // Ctrl+H, not Backspace
	expect_events(t, "\x1b[109;5u", ch('m', {.Ctrl}))            // Ctrl+M, not Enter
	expect_events(t, "\x1b[13;2u", key(.Enter, {.Shift}))        // Shift+Enter
	expect_events(t, "\x1b[127;5u", key(.Backspace, {.Ctrl}))    // Ctrl+Backspace
	expect_events(t, "\x1b[9;2u", key(.Back_Tab, {.Shift})) // the same as CSI Z
	expect_events(t, "\x1b[120;3u", ch('x', {.Alt}))
	expect_events(t, "\x1b[97;6u", ch('a', {.Shift, .Ctrl}))
	expect_events(t, "\x1b[399;5u", ch('Ə', {.Ctrl}))             // non-ASCII codepoints too
	expect_events(t, "\x1b[99;69u", ch('c', {.Ctrl}))            // Caps Lock bit (64) is ignored
}

@(test)
input_kitty_keypad_and_unknown_keys :: proc(t: ^testing.T) {
	expect_events(t, "\x1b[57414u", key(.Enter))                 // KP_ENTER
	expect_events(t, "\x1b[57399u\x1b[57408u", ch('0'), ch('9')) // KP_0, KP_9
	expect_events(t, "\x1b[57413u", ch('+'))
	expect_events(t, "\x1b[57419u\x1b[57426u", key(.Up), key(.Delete))
	expect_events(t, "\x1b[57376u" + "a", ch('a'))               // F13: dropped
	expect_events(t, "\x1b[57441;2u" + "b", ch('b'))             // Left Shift on its own: dropped
}

// With Option.Key_Release_Events: flags 1|2|4|8|16, every key as CSI u
// with the event type as a sub-param of the modifiers and the text it typed.
@(test)
input_kitty_key_events :: proc(t: ^testing.T) {
	rel :: proc(ev: input.Event) -> input.Event {
		k := ev.(input.Key)
		k.kind = .Release
		return k
	}
	rep :: proc(ev: input.Event) -> input.Event {
		k := ev.(input.Key)
		k.kind = .Repeat
		return k
	}
	expect_events(t, "\x1b[97;;97u", ch('a'))                    // press, with its text
	expect_events(t, "\x1b[97;1:2;97u", rep(ch('a')))            // held down
	expect_events(t, "\x1b[97;1:3u", rel(ch('a')))               // let go: no text
	expect_events(t, "\x1b[97:65;2;65u", ch('A'))                // Shift+a types 'A'
	expect_events(t, "\x1b[97:65;2:3u", rel(ch('A')))            // and its release matches
	expect_events(t, "\x1b[97;65;65u", ch('A'))                  // Caps Lock
	expect_events(t, "\x1b[97;65:3u", rel(ch('A')))
	expect_events(t, "\x1b[601;;601u", ch('ə'))                  // a layout's own letters
	expect_events(t, "\x1b[39;;233u", ch('é'))                   // dead key: the text wins
	expect_events(t, "\x1b[97;5u", ch('a', {.Ctrl}))             // Ctrl keeps the base key
	expect_events(t, "\x1b[97:65;6u", ch('a', {.Shift, .Ctrl}))
	expect_events(t, "\x1b[32;;32u", ch(' '))
	expect_events(t, "\x1b[13;1:3u", rel(key(.Enter)))
	expect_events(t, "\x1b[1;1:3A", rel(key(.Up)))               // legacy-form keys too
	expect_events(t, "\x1b[1;5:2D", rep(key(.Left, {.Ctrl})))
	expect_events(t, "\x1b[15;1:3~", rel(key(.F5)))
	expect_events(t, "\x1b[57441;2:3u" + "b", ch('b'))           // modifier keys: dropped

	testing.expect(t, !input.is_char(rel(ch('q')), 'q'))
	testing.expect(t, input.is_char(rep(ch('q')), 'q'))
	testing.expect(t, !input.is_key(rel(key(.Esc)), .Esc))
	k, ok := input.is_release(rel(ch('q')))
	testing.expect(t, ok && k.char == 'q')
	_, ok = input.is_release(ch('q'))
	testing.expect(t, !ok)
}

@(test)
input_kitty_capability_reply :: proc(t: ^testing.T) {
	p: input.Parser
	input.parser_init(&p, context.temp_allocator)
	events := make([dynamic]input.Event, context.temp_allocator)
	testing.expect_value(t, p.keyboard_flags, -1)
	input.feed(&p, transmute([]u8)string("\x1b[?1u"), &events)
	testing.expect_value(t, p.keyboard_flags, 1)
	testing.expect_value(t, len(events), 0) // the reply is not an event
}

@(test)
click_tracker_counts_double_and_triple :: proc(t: ^testing.T) {
	tr: input.Click_Tracker
	ms :: proc(n: int) -> time.Tick { return time.Tick{i64(n) * i64(time.Millisecond)} }
	press :: proc(tr: ^input.Click_Tracker, x, y: int, at: time.Tick, button := input.Mouse_Button.Left) -> u8 {
		m := input.Mouse{kind = .Press, button = button, x = x, y = y}
		input.track_click(tr, &m, at)
		return m.clicks
	}
	testing.expect_value(t, press(&tr, 3, 1, ms(1000)), 1)
	rel := input.Mouse{kind = .Release, button = .Left, x = 3, y = 1}
	input.track_click(&tr, &rel, ms(1050))
	testing.expect_value(t, rel.clicks, 1)
	testing.expect_value(t, press(&tr, 3, 1, ms(1200)), 2)
	testing.expect_value(t, press(&tr, 3, 1, ms(1500)), 3)
	testing.expect_value(t, press(&tr, 3, 1, ms(1600)), 1) // a fourth starts over
	// Too slow, another cell, or another button: a single click again.
	testing.expect_value(t, press(&tr, 3, 1, ms(2100)), 1)
	testing.expect_value(t, press(&tr, 4, 1, ms(2200)), 1)
	testing.expect_value(t, press(&tr, 4, 1, ms(2300), .Right), 1)
	// A drag in between breaks the run.
	drag := input.Mouse{kind = .Drag, button = .Right, x = 4, y = 1}
	input.track_click(&tr, &drag, ms(2350))
	testing.expect_value(t, drag.clicks, 0)
	testing.expect_value(t, press(&tr, 4, 1, ms(2400), .Right), 1)
	// The wheel is never counted.
	wh := input.Mouse{kind = .Press, button = .Wheel_Up}
	input.track_click(&tr, &wh, ms(2450))
	testing.expect_value(t, wh.clicks, 0)
	// A custom interval.
	tr.interval = 100 * time.Millisecond
	testing.expect_value(t, press(&tr, 0, 0, ms(3000)), 1)
	testing.expect_value(t, press(&tr, 0, 0, ms(3150)), 1)
}

@(test)
input_sgr_mouse_missing_params_is_skipped :: proc(t: ^testing.T) {
	expect_events(t, "\x1b[<Ma", ch('a'))
	expect_events(t, "\x1b[<0;5Ma", ch('a'))
	expect_events(t, "\x1b[<?ma", ch('a'))
}

// Back and forward are not the left and middle buttons.
@(test)
input_sgr_mouse_extra_buttons_are_skipped :: proc(t: ^testing.T) {
	expect_events(t, "\x1b[<128;3;3M\x1b[<128;3;3ma", ch('a'))
	expect_events(t, "\x1b[<129;3;3Ma", ch('a'))
	expect_events(t, "\x1b[<160;3;3Ma", ch('a')) // dragging with one
}

@(test)
input_sgr_mouse_press_needs_a_button :: proc(t: ^testing.T) {
	expect_events(t, "\x1b[<3;2;2Ma", ch('a'))
	expect_events(t, "\x1b[<3;2;2m", input.Mouse{kind = .Release, x = 1, y = 1}) // a release may not know
}

@(test)
input_csi_u_rejects_invalid_codepoints :: proc(t: ^testing.T) {
	expect_events(t, "\x1b[55296ua", ch('a'))   // U+D800, a surrogate
	expect_events(t, "\x1b[57343ua", ch('a'))   // U+DFFF
	expect_events(t, "\x1b[1114112ua", ch('a')) // U+110000
	expect_events(t, "\x1b[1114111u", ch(rune(0x10ffff)))
}

// A UTF-8 sequence cut short neither waits for more nor takes the key
// after it along.
@(test)
input_truncated_utf8_keeps_the_next_key :: proc(t: ^testing.T) {
	expect_events(t, "\xe4a", ch('a'))
	expect_events(t, "\xf0\x9f\r", key(.Enter))
	expect_events(t, "\xe4\x1b[A", key(.Up))

	got := parse("\xe4a", flush = false)
	testing.expect_value(t, len(got), 1)
}

@(test)
input_replacement_character_is_a_key :: proc(t: ^testing.T) {
	expect_events(t, "\xef\xbf\xbd", ch(rune(0xfffd)))
	expect_events(t, "\xed\xa0\x80a", ch('a')) // an encoded surrogate is still invalid
}

@(test)
input_alt_o_before_another_sequence :: proc(t: ^testing.T) {
	expect_events(t, "\x1bO\x1b[A", ch('O', {.Alt}), key(.Up))
	expect_events(t, "\x1bO\r", ch('O', {.Alt}), key(.Enter))
	expect_events(t, "\x1bOö", ch('O', {.Alt}), ch('ö'))
}
