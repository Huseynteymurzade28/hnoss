package widgets

import "core:strings"
import "core:unicode/utf8"
import "../buffer"
import "../input"
import "../layout"
import "../text"

// State of a single-line text field. `text` grows with the allocator it
// was created with (context.allocator on first use); free it with
// input_destroy.
Input_State :: struct {
	text:      [dynamic]u8, // UTF-8
	cursor:    int,         // byte offset, always on a grapheme boundary
	scroll:    int,         // first visible cell (in a text_area: row)
	submitted: bool,        // Enter was pressed this frame (not in a text_area)
	goal:      Maybe(int),  // text_area: the column ↑↓ aim for
	anchor:    Maybe(int),  // the other end of the selection, if any (byte offset)
	history:   Edit_History, // undo / redo
}

Input_Options :: struct {
	placeholder: string, // shown (muted) while the field is empty
	mask:        string, // e.g. "•" for passwords: drawn once per grapheme
}

// A one-line text field. While focused, it takes printable keys and paste
// and supports:
//   ← →  Home End  Ctrl+A Ctrl+E     move (by grapheme)
//   Ctrl+← Ctrl+→  Alt+B Alt+F        move by word
//   Shift + any of those               select
//   Backspace Delete Ctrl+D            delete a grapheme (or the selection)
//   Ctrl+W Alt+Backspace               delete the previous word
//   Ctrl+U Ctrl+K                      delete to start / to end
//   Ctrl+C Ctrl+X Ctrl+V               copy / cut / paste (see copy_to_clipboard)
//   Ctrl+Z or Ctrl+_                   undo (Ctrl+Z only without Ctrl_Z_Suspends)
//   Ctrl+Y Ctrl+Shift+Z                redo (both left to the app when there is nothing to do)
//   Esc                                drop the selection
//   Enter                              sets state.submitted
// Typing or pasting replaces the selection. Ctrl+C, Ctrl+X and Esc are left
// to the app when nothing is selected, Ctrl+V when nothing was copied; a
// masked field never copies. Clicking focuses it and places the cursor,
// dragging selects, a double click selects a word, a triple click all of
// it, Shift+click extends the selection. Shows the terminal cursor at the
// caret. Returns true when the text changed.
input :: proc(ui: ^Ui, area: Rect, state: ^Input_State, opts := Input_Options{}) -> (changed: bool) {
	state.submitted = false
	if area.width <= 0 || area.height <= 0 {
		return false
	}
	state.cursor = clamp(state.cursor, 0, len(state.text))

	if focused(ui, state) {
		for ev, i in ui.events {
			if ui.handled[i] || released(ev) { continue }
			switch e in ev {
			case input.Key:
				used, edited := edit_key(ui.mem, state, e, secret = opts.mask != "")
				if used { consume(ui, i) }
				changed ||= edited
			case input.Paste:
				if insert(state, single_line(e.text)) { changed = true }
				consume(ui, i)
			case input.Mouse, input.Resize, input.Focus:
			}
		}
	}

	it: Key_Iter
	for m, i in next_mouse(ui, state, area, &it) {
		pos := byte_at_cell(state, opts, m.x - area.x + state.scroll)
		#partial switch m.kind {
		case .Press:
			if m.button != .Left { continue }
			ui.mem.focus = state
			ui.mem.active = state
			// a double click in a masked field selects all of it: words would
			// give away where its spaces are
			clicks: u8 = 3 if opts.mask != "" && m.clicks == 2 else m.clicks
			click_select(state, pos, clicks, .Shift in m.mods)
		case .Drag:
			if ui.mem.active != state { continue }
			drag_select(state, pos)
		case .Release:
			if ui.mem.active != state { continue }
			ui.mem.active = nil
		case:
			continue
		}
		consume(ui, i)
	}

	// Keep the caret on screen (the last cell is kept for it at the end).
	caret := cells_before(state, opts, state.cursor)
	W := area.width
	if caret - state.scroll >= W { state.scroll = caret - W + 1 }
	if caret < state.scroll { state.scroll = caret }
	state.scroll = max(state.scroll, 0)

	row := Rect{area.x, area.y, W, 1}
	buffer.fill(ui.buf, row, ui.theme.input)
	if len(state.text) == 0 && opts.placeholder != "" {
		buffer.set_string(ui.buf, area.x, area.y, opts.placeholder, ui.theme.muted, W)
	} else {
		sel_from, sel_to, has_sel := selection_range(state)
		has_sel &&= focused(ui, state)
		col, pos := 0, 0
		s := string(state.text[:])
		for len(s) > 0 {
			cluster, w, rest := text.next_grapheme(s)
			s = rest
			at := pos
			pos += len(cluster)
			if opts.mask != "" {
				cluster, w = opts.mask, text.width(opts.mask)
			}
			if w > 0 && col >= state.scroll && col + w <= state.scroll + W {
				st := ui.theme.selected if has_sel && at >= sel_from && at < sel_to else ui.theme.input
				buffer.set_symbol(ui.buf, area.x + col - state.scroll, area.y, cluster, w, st)
			}
			col += w
			if col >= state.scroll + W { break }
		}
	}

	if x := area.x + caret - state.scroll; focused(ui, state) && layout.rect_contains(ui.buf.clip, x, area.y) {
		ui.cursor^ = {x, area.y, true, .Bar, false}
	}
	return changed
}

input_text :: proc(state: ^Input_State) -> string {
	return string(state.text[:])
}

// Replaces the text and puts the cursor at the end. The selection and the
// undo history are dropped.
input_set :: proc(state: ^Input_State, s: string) {
	clear(&state.text)
	append(&state.text, s)
	state.cursor = len(state.text)
	state.anchor = nil
	input_clear_history(state)
}

input_destroy :: proc(state: ^Input_State) {
	input_clear_history(state)
	delete(state.text)
	state^ = {}
}

// Applies one key. `used`: the key was meant for the field (so consume it);
// `edited`: the text changed. `multiline`: Ctrl+V keeps newlines; `secret`:
// nothing is copied out of it.
@(private)
edit_key :: proc(m: ^Memory, state: ^Input_State, k: input.Key, multiline := false, secret := false) -> (used, edited: bool) {
	s := string(state.text[:])
	ctrl := .Ctrl in k.mods
	alt := .Alt in k.mods
	shift := .Shift in k.mods
	sel_from, sel_to, has_sel := selection_range(state)
	used = true
	#partial switch k.code {
	case .Char:
		c := k.char
		switch {
		case !ctrl && !alt:
			buf, n := utf8.encode_rune(c)
			edited = type_text(state, string(buf[:n]))
		case ctrl && (c == 'y' || c == 'Z' || (c == 'z' && shift)):
			// with nothing to redo / undo the key is left to the app
			edited = input_redo(state)
			used = edited
		case ctrl && (c == 'z' || c == '_' || c == '/'):
			edited = input_undo(state)
			used = edited
		case ctrl && (c == 'c' || c == 'x'):
			if !has_sel || secret {
				used = false
				break
			}
			copy_text(m, s[sel_from:sel_to])
			if c == 'x' { edited = delete_range(state, sel_from, sel_to) }
		case ctrl && c == 'v':
			if len(m.clipboard) == 0 {
				used = false
				break
			}
			clip := string(m.clipboard[:])
			edited = insert(state, multi_line(clip) if multiline else single_line(clip))
		case ctrl && c == 'a': move(state, 0, shift)
		case ctrl && c == 'e': move(state, len(s), shift)
		case ctrl && c == 'u': edited = delete_range(state, 0, state.cursor)
		case ctrl && c == 'k': edited = delete_range(state, state.cursor, len(s))
		case ctrl && c == 'w':
			edited = delete_range(state, sel_from, sel_to) if has_sel else delete_range(state, word_start(s, state.cursor), state.cursor)
		case ctrl && c == 'd':
			edited = delete_range(state, sel_from, sel_to) if has_sel else delete_range(state, state.cursor, next_boundary(s, state.cursor), .Deleting_Forward)
		case alt && c == 'b': move(state, word_start(s, state.cursor), shift)
		case alt && c == 'f': move(state, word_end(s, state.cursor), shift)
		case: used = false
		}
	case .Backspace:
		switch {
		case has_sel:     edited = delete_range(state, sel_from, sel_to)
		case alt || ctrl: edited = delete_range(state, word_start(s, state.cursor), state.cursor)
		case:             edited = delete_range(state, prev_boundary(s, state.cursor), state.cursor, .Deleting_Back)
		}
	case .Delete:
		if has_sel {
			edited = delete_range(state, sel_from, sel_to)
		} else {
			edited = delete_range(state, state.cursor, next_boundary(s, state.cursor), .Deleting_Forward)
		}
	case .Left:
		switch {
		case has_sel && !shift: move(state, sel_from, false) // collapse to the start
		case ctrl || alt:       move(state, word_start(s, state.cursor), shift)
		case:                   move(state, prev_boundary(s, state.cursor), shift)
		}
	case .Right:
		switch {
		case has_sel && !shift: move(state, sel_to, false)
		case ctrl || alt:       move(state, word_end(s, state.cursor), shift)
		case:                   move(state, next_boundary(s, state.cursor), shift)
		}
	case .Home:
		move(state, 0, shift)
	case .End:
		move(state, len(s), shift)
	case .Esc:
		if has_sel { state.anchor = nil } else { used = false }
	case .Enter:
		state.submitted = true
	case:
		used = false
	}
	return
}

// Paste into a one-line field: newlines and tabs become spaces, other
// control characters (C0, DEL, C1) are dropped.
@(private)
single_line :: proc(s: string) -> string {
	sb := strings.builder_make(context.temp_allocator)
	for r in s {
		switch {
		case r == '\n' || r == '\t': strings.write_byte(&sb, ' ')
		case text.is_control(r):
		case: strings.write_rune(&sb, r)
		}
	}
	return strings.to_string(sb)
}

@(private)
next_boundary :: proc(s: string, i: int) -> int {
	if i >= len(s) { return len(s) }
	c, _, _ := text.next_grapheme(s[i:])
	return i + len(c)
}

@(private)
prev_boundary :: proc(s: string, i: int) -> int {
	last := 0
	for pos := 0; pos < i; {
		last = pos
		pos = next_boundary(s, pos)
	}
	return last
}

// Start of the word before i (skipping spaces first), like readline.
@(private)
word_start :: proc(s: string, i: int) -> int {
	j := i
	for j > 0 && is_blank(s[j - 1]) { j -= 1 }
	for j > 0 && !is_blank(s[j - 1]) { j -= 1 }
	return j
}

@(private)
word_end :: proc(s: string, i: int) -> int {
	j := i
	for j < len(s) && is_blank(s[j]) { j += 1 }
	for j < len(s) && !is_blank(s[j]) { j += 1 }
	return j
}

@(private)
is_blank :: proc(b: u8) -> bool {
	return b == ' ' || b == '\n'
}

// Display cells taken by the text before byte offset `upto`.
@(private)
cells_before :: proc(state: ^Input_State, opts: Input_Options, upto: int) -> int {
	cells := 0
	s := string(state.text[:upto])
	mw := text.width(opts.mask)
	for len(s) > 0 {
		_, w, rest := text.next_grapheme(s)
		s = rest
		cells += mw if opts.mask != "" else w
	}
	return cells
}

// Byte offset of the grapheme boundary nearest to display cell `cell`.
@(private)
byte_at_cell :: proc(state: ^Input_State, opts: Input_Options, cell: int) -> int {
	s := string(state.text[:])
	mw := text.width(opts.mask)
	col, pos := 0, 0
	for pos < len(s) {
		c, w, _ := text.next_grapheme(s[pos:])
		if opts.mask != "" { w = mw }
		if col + w / 2 >= cell { break } // closer to this grapheme's left edge
		col += w
		pos += len(c)
	}
	return pos
}
