package widgets

import "base:runtime"
import "core:strings"

// Selection, undo/redo and the clipboard, shared by `input` and `text_area`.

// How many undo steps a field keeps; older ones are dropped.
UNDO_LIMIT :: 200

// The undo and redo steps of an Input_State. Each step is a copy of the
// text from before (undo) or after (redo) an edit.
Edit_History :: struct {
	undo, redo: [dynamic]Edit_Snapshot,
	group:      Edit_Group, // the kind of the last edit, which the next one may continue
}

Edit_Snapshot :: struct {
	text:   string,
	cursor: int,
	anchor: Maybe(int),
}

// Edits of one group in a row are undone together: a word typed, a run of
// Backspaces. .None always starts a step of its own.
Edit_Group :: enum u8 {
	None,
	Typing,
	Deleting_Back,
	Deleting_Forward,
}

// The selected text, or "" (the selection is between state.anchor and
// state.cursor).
input_selection :: proc(state: ^Input_State) -> string {
	from, to, ok := selection_range(state)
	return string(state.text[from:to]) if ok else ""
}

input_select_all :: proc(state: ^Input_State) {
	state.anchor = 0
	state.cursor = len(state.text)
	state.history.group = .None
}

// Undoes the last edit. Returns false when there is nothing to undo.
input_undo :: proc(state: ^Input_State) -> bool {
	h := &state.history
	if len(h.undo) == 0 { return false }
	push_snapshot(state, &h.redo)
	restore_snapshot(state, pop(&h.undo))
	return true
}

// Redoes the last undone edit. Returns false when there is nothing to redo.
input_redo :: proc(state: ^Input_State) -> bool {
	h := &state.history
	if len(h.redo) == 0 { return false }
	push_snapshot(state, &h.undo)
	restore_snapshot(state, pop(&h.redo))
	return true
}

// Forgets every undo and redo step.
input_clear_history :: proc(state: ^Input_State) {
	h := &state.history
	a := edit_allocator(state)
	for s in h.undo { delete(s.text, a) }
	for s in h.redo { delete(s.text, a) }
	delete(h.undo)
	delete(h.redo)
	h^ = {}
}

// Puts `text` on the system clipboard (OSC 52, sent by end_frame) and keeps
// a copy that Ctrl+V pastes into a text field, as most terminals don't let
// programs read their clipboard.
copy_to_clipboard :: proc(ui: ^Ui, text: string) {
	copy_text(ui.mem, text)
}

// What copy_to_clipboard (or Ctrl+C / Ctrl+X in a field) copied last.
clipboard_text :: proc(ui: ^Ui) -> string {
	return string(ui.mem.clipboard[:])
}

@(private)
copy_text :: proc(m: ^Memory, text: string) {
	clear(&m.clipboard)
	append(&m.clipboard, text)
	m.copied = true
}

// The selection as bytes [from, to); without one, both are the cursor.
@(private)
selection_range :: proc(state: ^Input_State) -> (from, to: int, ok: bool) {
	a, has := state.anchor.?
	if !has || a == state.cursor {
		return state.cursor, state.cursor, false
	}
	a = clamp(a, 0, len(state.text))
	return min(a, state.cursor), max(a, state.cursor), true
}

// Moves the cursor; `extend` keeps (or starts) a selection from where it was.
@(private)
move :: proc(state: ^Input_State, to: int, extend: bool) {
	if extend {
		if state.anchor == nil { state.anchor = state.cursor }
	} else {
		state.anchor = nil
	}
	state.cursor = to
	state.history.group = .None
}

// Replaces bytes [from, to) with `s` and puts the cursor after it. One undo
// step, unless it continues the last edit's `group`.
@(private)
replace :: proc(state: ^Input_State, from, to: int, s: string, group := Edit_Group.None) -> bool {
	if from >= to && len(s) == 0 { return false }
	h := &state.history
	if group == .None || group != h.group {
		push_snapshot(state, &h.undo)
		drop_snapshots(state, &h.redo)
	}
	h.group = group
	remove_range(&state.text, from, to)
	if len(s) > 0 { inject_at(&state.text, from, s) }
	state.cursor = from + len(s)
	state.anchor = nil
	return true
}

// Inserts at the cursor, over the selection if there is one.
@(private)
insert :: proc(state: ^Input_State, s: string, group := Edit_Group.None) -> bool {
	from, to, _ := selection_range(state)
	return replace(state, from, to, s, group)
}

@(private)
delete_range :: proc(state: ^Input_State, from, to: int, group := Edit_Group.None) -> bool {
	if from >= to { return false }
	return replace(state, from, to, "", group)
}

// A typed character: the word goes into one undo step with the spaces after
// it, the next word starts a new one.
@(private)
type_text :: proc(state: ^Input_State, s: string) -> bool {
	if _, _, has := selection_range(state); has {
		return insert(state, s)
	}
	if s != " " && state.cursor > 0 && state.text[state.cursor - 1] == ' ' {
		state.history.group = .None
	}
	return insert(state, s, .Typing)
}

// A left press at byte `pos`: one click places the cursor, two select the
// word, three the line; with Shift, the selection reaches to it.
@(private)
click_select :: proc(state: ^Input_State, pos: int, clicks: u8, extend: bool) {
	s := string(state.text[:])
	switch {
	case extend:
		move(state, pos, true)
	case clicks == 2:
		from, to := pos, pos
		for from > 0 && !is_blank(s[from - 1]) { from -= 1 }
		for to < len(s) && !is_blank(s[to]) { to += 1 }
		move(state, from, false)
		move(state, to, true)
	case clicks >= 3:
		from := strings.last_index_byte(s[:pos], '\n') + 1
		to := len(s)
		if nl := strings.index_byte(s[pos:], '\n'); nl >= 0 { to = pos + nl }
		move(state, from, false)
		move(state, to, true)
	case:
		move(state, pos, false)
	}
}

// A drag with the left button: the selection runs from where it started.
@(private)
drag_select :: proc(state: ^Input_State, pos: int) {
	move(state, pos, true)
}

@(private)
edit_allocator :: proc(state: ^Input_State) -> runtime.Allocator {
	a := state.text.allocator
	return a if a.procedure != nil else context.allocator
}

@(private)
push_snapshot :: proc(state: ^Input_State, stack: ^[dynamic]Edit_Snapshot) {
	a := edit_allocator(state)
	if stack.allocator.procedure == nil { stack.allocator = a }
	if len(stack) >= UNDO_LIMIT {
		delete(stack[0].text, a)
		ordered_remove(stack, 0)
	}
	append(stack, Edit_Snapshot{strings.clone(string(state.text[:]), a), state.cursor, state.anchor})
}

@(private)
restore_snapshot :: proc(state: ^Input_State, snap: Edit_Snapshot) {
	clear(&state.text)
	append(&state.text, snap.text)
	delete(snap.text, edit_allocator(state))
	state.cursor = snap.cursor
	state.anchor = snap.anchor
	state.history.group = .None
}

@(private)
drop_snapshots :: proc(state: ^Input_State, stack: ^[dynamic]Edit_Snapshot) {
	a := edit_allocator(state)
	for s in stack { delete(s.text, a) }
	clear(stack)
}
